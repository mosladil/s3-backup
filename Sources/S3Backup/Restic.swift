import Foundation

/// What restic needs to talk to the repository.
struct ResticEnvironment {
    var binary: URL
    var repository: String
    var accessKeyID: String
    var secretAccessKey: String
    var password: String
    var region: String

    var variables: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["RESTIC_REPOSITORY"] = repository
        env["RESTIC_PASSWORD"] = password
        env["AWS_ACCESS_KEY_ID"] = accessKeyID
        env["AWS_SECRET_ACCESS_KEY"] = secretAccessKey
        if !region.isEmpty { env["AWS_DEFAULT_REGION"] = region }
        // Never let restic prompt on a terminal we don't have.
        env.removeValue(forKey: "RESTIC_PASSWORD_FILE")
        env.removeValue(forKey: "RESTIC_PASSWORD_COMMAND")
        return env
    }
}

struct ResticResult {
    var exitCode: Int32
    var stdout: String
    var stderr: String
}

enum ResticError: LocalizedError {
    case binaryNotFound
    case missingSetting(String)
    case repositoryNotFound
    case wrongPassword
    case failed(code: Int32, message: String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            "restic was not found. Install it with `brew install restic`, or set its path in Settings."
        case .missingSetting(let what):
            "\(what) is not set. Open Settings to fill it in."
        case .repositoryNotFound:
            "No restic repository exists at this location yet. Initialize it in Settings."
        case .wrongPassword:
            "The repository password is wrong."
        case .failed(let code, let message):
            message.isEmpty ? "restic exited with code \(code)." : message
        }
    }
}

/// Runs the restic command line tool.
enum Restic {
    /// Exit codes documented in restic's scripting guide.
    enum Exit {
        static let ok: Int32 = 0
        static let fatal: Int32 = 1
        static let incomplete: Int32 = 3       // backup made, but some files could not be read
        static let repoMissing: Int32 = 10
        static let locked: Int32 = 11
        static let wrongPassword: Int32 = 12
    }

    static let searchPaths = ["/opt/homebrew/bin/restic", "/usr/local/bin/restic", "/opt/local/bin/restic", "/usr/bin/restic"]

    static func locate(customPath: String) -> URL? {
        let fm = FileManager.default
        let custom = (customPath.trimmed as NSString).expandingTildeInPath
        if !custom.isEmpty { return fm.isExecutableFile(atPath: custom) ? URL(fileURLWithPath: custom) : nil }
        return searchPaths.first(where: fm.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    /// Runs restic, streaming stdout line by line to `onLine`. Cancelling the task sends SIGINT,
    /// which restic handles cleanly (it removes its lock).
    static func run(_ arguments: [String],
                    environment: ResticEnvironment,
                    onLine: (@MainActor (String) -> Void)? = nil) async throws -> ResticResult {
        let process = Process()
        process.executableURL = environment.binary
        process.arguments = arguments
        process.environment = environment.variables
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        let (exitStream, exitContinuation) = AsyncStream.makeStream(of: Int32.self)
        process.terminationHandler = { p in
            exitContinuation.yield(p.terminationStatus)
            exitContinuation.finish()
        }

        try process.run()

        let errHandle = errPipe.fileHandleForReading
        let stderrTask = Task.detached { (try? errHandle.readToEnd()) ?? Data() }

        var stdout = ""
        try await withTaskCancellationHandler {
            for try await line in outPipe.fileHandleForReading.bytes.lines {
                stdout += line + "\n"
                if let onLine { await onLine(line) }
            }
        } onCancel: {
            if process.isRunning { process.interrupt() }
        }

        var code: Int32 = -1
        for await c in exitStream { code = c }
        let stderr = String(decoding: await stderrTask.value, as: UTF8.self)
        return ResticResult(exitCode: code, stdout: stdout, stderr: stderr)
    }

    /// Picks the most useful line of restic's stderr for showing to the user.
    static func errorMessage(from result: ResticResult) -> String {
        let lines = result.stderr.split(separator: "\n").map(String.init).filter { !$0.trimmed.isEmpty }
        if let fatal = lines.last(where: { $0.lowercased().hasPrefix("fatal:") }) { return fatal }
        return lines.suffix(3).joined(separator: "\n")
    }
}

/// One JSON line from `restic backup --json`.
struct ResticMessage: Decodable {
    let messageType: String
    // status
    let percentDone: Double?
    let totalFiles: Int?
    let filesDone: Int?
    let totalBytes: Int64?
    let bytesDone: Int64?
    let currentFiles: [String]?
    // summary
    let filesNew: Int?
    let filesChanged: Int?
    let filesUnmodified: Int?
    let dataAdded: Int64?
    let totalFilesProcessed: Int?
    let totalBytesProcessed: Int64?
    let totalDuration: Double?
    let snapshotId: String?
    // error
    let error: ErrorBody?
    let item: String?

    struct ErrorBody: Decodable { let message: String? }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    static func parse(_ line: String) -> ResticMessage? {
        guard line.hasPrefix("{") else { return nil }
        return try? decoder.decode(ResticMessage.self, from: Data(line.utf8))
    }
}

import Foundation

/// A folder the user wants backed up. Each source is backed up in its own restic run,
/// on its own schedule, into the shared repository (so deduplication still works across folders).
struct BackupSource: Identifiable, Codable, Hashable {
    var id = UUID()
    var path: String
    /// restic --exclude patterns for this folder.
    var excludes: [String] = []
    var isEnabled = true
    var schedule: ScheduleInterval = .daily

    var name: String { URL(fileURLWithPath: path).lastPathComponent }
    var exists: Bool { DemoMode.isEnabled || FileManager.default.fileExists(atPath: path) }
    var isDirectory: Bool {
        if DemoMode.isEnabled { return URL(fileURLWithPath: path).pathExtension.isEmpty }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) ? isDir.boolValue : true
    }
    /// restic tag that marks this source's snapshots.
    var tag: String { "src-\(id.uuidString.lowercased())" }

    init(path: String) { self.path = path }

    enum CodingKeys: String, CodingKey { case id, path, excludes, isEnabled, schedule }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try c.decode(String.self, forKey: .path)
        excludes = try c.decodeIfPresent([String].self, forKey: .excludes) ?? []
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        schedule = try c.decodeIfPresent(ScheduleInterval.self, forKey: .schedule) ?? .daily
    }
}

/// Non-secret storage settings. Keys and the repository password live in SecretStore.
/// Works with any S3-compatible service: paste its endpoint URL (for Cloudflare R2 the
/// "S3 API" URL from the bucket's settings, which may include the bucket name).
struct S3Config: Codable, Equatable {
    var endpoint = ""
    /// Empty = automatic (`auto` for R2, `us-east-1` for AWS).
    var region = ""
    var bucket = ""
    var prefix = "restic"

    init() {}

    /// Endpoint host without scheme or path, e.g. `abc.eu.r2.cloudflarestorage.com`.
    var host: String {
        var h = endpoint.trimmed
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        return h.components(separatedBy: "/").first ?? ""
    }

    /// The bucket from the bucket field, or else from the endpoint URL's path.
    var effectiveBucket: String {
        if !bucket.trimmed.isEmpty { return bucket.trimmed }
        var h = endpoint.trimmed
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        let parts = h.components(separatedBy: "/").filter { !$0.isEmpty }
        return parts.count > 1 ? parts[1] : ""
    }

    var isR2: Bool { host.hasSuffix("r2.cloudflarestorage.com") }

    var effectiveRegion: String {
        if !region.trimmed.isEmpty { return region.trimmed }
        if isR2 { return "auto" }
        if host.hasSuffix("amazonaws.com") { return "us-east-1" }
        return ""
    }

    var isComplete: Bool { !host.isEmpty && !effectiveBucket.isEmpty }

    /// restic repository string, e.g. `s3:https://<account>.eu.r2.cloudflarestorage.com/my-bucket/restic`.
    var repository: String {
        let scheme = endpoint.trimmed.hasPrefix("http://") ? "http://" : "https://"
        var repo = "s3:\(scheme)\(host)/\(effectiveBucket)"
        let p = prefix.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !p.isEmpty { repo += "/\(p)" }
        return repo
    }

    enum CodingKeys: String, CodingKey { case endpoint, region, bucket, prefix, r2AccountID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        region = try c.decodeIfPresent(String.self, forKey: .region) ?? ""
        bucket = try c.decodeIfPresent(String.self, forKey: .bucket) ?? ""
        prefix = try c.decodeIfPresent(String.self, forKey: .prefix) ?? "restic"
        // Settings saved by the build that had an R2 account-ID field.
        let account = (try c.decodeIfPresent(String.self, forKey: .r2AccountID) ?? "").trimmed
        if endpoint.trimmed.isEmpty, !account.isEmpty {
            endpoint = "https://\(account).r2.cloudflarestorage.com"
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(endpoint, forKey: .endpoint)
        try c.encode(region, forKey: .region)
        try c.encode(bucket, forKey: .bucket)
        try c.encode(prefix, forKey: .prefix)
    }
}

enum ScheduleInterval: String, Codable, CaseIterable, Identifiable {
    case manual, hourly, every6Hours, daily, weekly

    var id: String { rawValue }

    var seconds: TimeInterval? {
        switch self {
        case .manual: nil
        case .hourly: 3600
        case .every6Hours: 6 * 3600
        case .daily: 24 * 3600
        case .weekly: 7 * 24 * 3600
        }
    }

    var label: String {
        switch self {
        case .manual: "Manually only"
        case .hourly: "Every hour"
        case .every6Hours: "Every 6 hours"
        case .daily: "Every day"
        case .weekly: "Every week"
        }
    }
}

enum RunStatus: String, Codable {
    case running, succeeded, partial, failed, cancelled

    var label: String {
        switch self {
        case .running: "Running"
        case .succeeded: "Succeeded"
        case .partial: "Completed with warnings"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }

    var symbol: String {
        switch self {
        case .running: "arrow.triangle.2.circlepath"
        case .succeeded: "checkmark.circle.fill"
        case .partial: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        case .cancelled: "stop.circle.fill"
        }
    }
}

enum RunTrigger: String, Codable { case manual, scheduled }

/// One entry in the backup history.
struct BackupRun: Identifiable, Codable, Hashable {
    var id = UUID()
    var sourceID: UUID?
    var sourceName: String?
    var trigger: RunTrigger
    var startedAt = Date()
    var finishedAt: Date?
    var status: RunStatus = .running
    var snapshotID: String?
    var filesNew = 0
    var filesChanged = 0
    var filesProcessed = 0
    var bytesProcessed: Int64 = 0
    var dataAdded: Int64 = 0
    var warnings: [String] = []
    var message: String?

    var duration: TimeInterval? { finishedAt.map { $0.timeIntervalSince(startedAt) } }
}

/// Live progress of a running backup, from restic's JSON status lines.
struct BackupProgress: Equatable {
    var fraction: Double = 0
    var filesDone = 0
    var totalFiles = 0
    var bytesDone: Int64 = 0
    var totalBytes: Int64 = 0
    var currentFile: String?
}

/// A restic snapshot, as returned by `restic snapshots --json`.
struct Snapshot: Decodable, Identifiable, Hashable {
    let id: String
    let shortID: String
    let time: Date
    let paths: [String]
    let hostname: String
    let tags: [String]?
    let summary: Summary?

    struct Summary: Decodable, Hashable {
        let dataAdded: Int64?
        let totalFilesProcessed: Int?
        let totalBytesProcessed: Int64?
    }

    enum CodingKeys: String, CodingKey { case id, shortId, time, paths, hostname, tags, summary }

    init(id: String, time: Date, paths: [String], hostname: String, tags: [String]?, summary: Summary?) {
        self.id = id; shortID = String(id.prefix(8)); self.time = time
        self.paths = paths; self.hostname = hostname; self.tags = tags; self.summary = summary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        shortID = try c.decodeIfPresent(String.self, forKey: .shortId) ?? String(id.prefix(8))
        let timeString = try c.decode(String.self, forKey: .time)
        time = Snapshot.parseDate(timeString) ?? .distantPast
        paths = try c.decodeIfPresent([String].self, forKey: .paths) ?? []
        hostname = try c.decodeIfPresent(String.self, forKey: .hostname) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        summary = try c.decodeIfPresent(Summary.self, forKey: .summary)
    }

    /// restic writes nanosecond fractions, which ISO8601DateFormatter can't read. Trim to milliseconds.
    static func parseDate(_ s: String) -> Date? {
        var str = s
        if let dot = str.firstIndex(of: "."),
           let tz = str[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) {
            let fracRange = str.index(after: dot)..<tz
            let ms = String(str[fracRange].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            str.replaceSubrange(fracRange, with: ms)
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: str) { return d }
        return ISO8601DateFormatter().date(from: s)
    }
}

/// Everything persisted to disk (secrets excluded).
struct PersistedState: Codable {
    var sources: [BackupSource] = []
    var s3 = S3Config()
    var resticPath = ""
    var history: [BackupRun] = []

    init(sources: [BackupSource], s3: S3Config, resticPath: String, history: [BackupRun]) {
        self.sources = sources; self.s3 = s3; self.resticPath = resticPath; self.history = history
    }

    enum CodingKeys: String, CodingKey { case sources, s3, resticPath, history }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = try c.decodeIfPresent([BackupSource].self, forKey: .sources) ?? []
        s3 = try c.decodeIfPresent(S3Config.self, forKey: .s3) ?? S3Config()
        resticPath = try c.decodeIfPresent(String.self, forKey: .resticPath) ?? ""
        history = (try? c.decodeIfPresent([BackupRun].self, forKey: .history)) ?? []
    }
}

/// One file or folder inside a snapshot, from `restic ls --json`.
struct SnapshotNode: Decodable, Identifiable, Hashable {
    let name: String
    let type: String
    let path: String
    let size: Int64?
    let mtime: String?

    var id: String { path }
    var isDirectory: Bool { type == "dir" }

    init(name: String, type: String, path: String, size: Int64?, mtime: String?) {
        self.name = name; self.type = type; self.path = path; self.size = size; self.mtime = mtime
    }
    var modified: Date? { mtime.flatMap(Snapshot.parseDate) }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension Int64 {
    var bytes: String { formatted(.byteCount(style: .file)) }
}

import Foundation

/// Demo mode: the app shows fictional sample data (for screenshots) and is cut off from
/// everything real. It doesn't read or write state.json, the secret store or the Keychain,
/// never runs restic, starts no scheduled backups, doesn't touch login items, and keeps its
/// preferences in a separate UserDefaults suite.
///
/// Turn it on with the launch argument `--demo` or the environment variable `S3BACKUP_DEMO=1`.
enum DemoMode {
    static let isEnabled: Bool = {
        let info = ProcessInfo.processInfo
        if info.arguments.contains("--demo") { return true }
        let env = info.environment["S3BACKUP_DEMO"]?.lowercased() ?? ""
        return ["1", "true", "yes"].contains(env)
    }()

    static let hostname = "demo-mac"
    static let home = "/Users/demo"

    static let s3: S3Config = {
        var config = S3Config()
        config.endpoint = "https://example-account.eu.r2.cloudflarestorage.com/demo-backups"
        config.prefix = "restic"
        return config
    }()

    static let resticPath = "/opt/homebrew/bin/restic"

    static let secrets = Secrets(accessKeyID: "DEMO0000000000000000",
                                 secretAccessKey: "demo-secret-access-key-not-real",
                                 repositoryPassword: "demo-password")
}

/// The fictional sources, history and snapshots shown in demo mode.
struct DemoData {
    var sources: [BackupSource] = []
    var history: [BackupRun] = []
    var snapshots: [Snapshot] = []

    static func make(now: Date = Date()) -> DemoData {
        func source(_ id: String, _ path: String, _ schedule: ScheduleInterval, excludes: [String] = []) -> BackupSource {
            var s = BackupSource(path: DemoMode.home + path)
            s.id = UUID(uuidString: id)!
            s.schedule = schedule
            s.excludes = excludes
            return s
        }
        let documents = source("D0C00000-0000-4000-8000-000000000001", "/Documents", .hourly, excludes: ["*.tmp", ".DS_Store"])
        let photos = source("D0C00000-0000-4000-8000-000000000002", "/Pictures/Photos Library export", .daily)
        let projects = source("D0C00000-0000-4000-8000-000000000003", "/Projects", .every6Hours,
                              excludes: ["node_modules", ".build", "DerivedData"])
        let taxes = source("D0C00000-0000-4000-8000-000000000004", "/Desktop/Taxes 2026.pdf", .weekly)

        let mb: Int64 = 1_000_000
        // (source, hours ago, duration in seconds, status, new, changed, processed, total bytes, added, trigger)
        typealias Row = (BackupSource, Double, Double, RunStatus, Int, Int, Int, Int64, Int64, RunTrigger)
        let rows: [Row] = [
            (documents, 0.35, 38, .succeeded, 3, 9, 4_812, 3_480 * mb, 6_100_000, .scheduled),
            (documents, 1.35, 21, .succeeded, 0, 0, 4_809, 3_474 * mb, 0, .scheduled),
            (projects, 2.1, 146, .succeeded, 41, 128, 23_906, 8_920 * mb, 52_700_000, .scheduled),
            (documents, 2.35, 31, .failed, 0, 0, 0, 0, 0, .scheduled),
            (documents, 3.35, 27, .succeeded, 1, 2, 4_809, 3_474 * mb, 840_000, .scheduled),
            (photos, 7.6, 612, .partial, 86, 0, 12_430, 61_300 * mb, 612_000_000, .scheduled),
            (projects, 8.1, 131, .succeeded, 12, 57, 23_874, 8_890 * mb, 18_300_000, .scheduled),
            (projects, 14.1, 118, .succeeded, 6, 22, 23_861, 8_880 * mb, 7_400_000, .scheduled),
            (projects, 20.1, 124, .succeeded, 19, 44, 23_855, 8_870 * mb, 11_900_000, .scheduled),
            (documents, 26.0, 44, .succeeded, 14, 31, 4_808, 3_470 * mb, 27_600_000, .manual),
            (photos, 31.6, 534, .succeeded, 52, 0, 12_344, 60_700 * mb, 388_000_000, .scheduled),
            (projects, 32.1, 129, .succeeded, 27, 61, 23_830, 8_850 * mb, 22_800_000, .scheduled),
            (photos, 55.6, 498, .succeeded, 31, 0, 12_292, 60_310 * mb, 241_000_000, .scheduled),
            (taxes, 74.0, 6, .succeeded, 1, 0, 1, 2_300_000, 2_300_000, .manual),
            (documents, 80.0, 3_420, .succeeded, 4_790, 0, 4_790, 3_430 * mb, 2_910 * mb, .manual),
        ]

        var data = DemoData(sources: [documents, photos, projects, taxes])
        for (i, row) in rows.enumerated() {
            let (src, hoursAgo, duration, status, new, changed, processed, bytes, added, trigger) = row
            var run = BackupRun(sourceID: src.id, sourceName: src.name, trigger: trigger)
            run.startedAt = now.addingTimeInterval(-hoursAgo * 3600)
            run.finishedAt = run.startedAt.addingTimeInterval(duration)
            run.status = status
            run.filesNew = new
            run.filesChanged = changed
            run.filesProcessed = processed
            run.bytesProcessed = bytes
            run.dataAdded = added
            switch status {
            case .failed:
                run.message = "Could not reach the storage: dial tcp: lookup example-account.eu.r2.cloudflarestorage.com: no such host"
            case .partial:
                run.message = "Some files could not be read and were skipped."
                run.warnings = [
                    "\(src.path)/2026-11 Lisbon/IMG_4821.HEIC: open: permission denied",
                    "\(src.path)/2026-11 Lisbon/IMG_4822.MOV: open: resource temporarily unavailable",
                ]
            default:
                break
            }
            if status == .succeeded || status == .partial {
                let id = Self.hexID(seed: i)
                run.snapshotID = id
                data.snapshots.append(Snapshot(id: id, time: run.startedAt, paths: [src.path],
                                               hostname: DemoMode.hostname,
                                               tags: ["s3backup-app", src.tag],
                                               summary: .init(dataAdded: added, totalFilesProcessed: processed,
                                                              totalBytesProcessed: bytes)))
            }
            data.history.append(run)
        }
        data.history.sort { $0.startedAt > $1.startedAt }
        data.snapshots.sort { $0.time > $1.time }
        // Keep about ten snapshots, as if older ones were pruned, but keep the only one of the tax file.
        let keep = Set(data.snapshots.prefix(10).map(\.id) + data.snapshots.filter { $0.paths == [taxes.path] }.map(\.id))
        data.snapshots.removeAll { !keep.contains($0.id) }
        return data
    }

    /// A stable, random-looking 64-character snapshot ID.
    private static func hexID(seed: Int) -> String {
        var state = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
        var out = ""
        while out.count < 64 {
            state ^= state >> 30; state &*= 0xBF58_476D_1CE4_E5B9
            state ^= state >> 27; state &*= 0x94D0_49BB_1331_11EB
            state ^= state >> 31
            out += String(format: "%016llx", state)
        }
        return String(out.prefix(64))
    }

    /// A made-up folder listing for the snapshot browser.
    static func listing(of directory: String) -> [SnapshotNode] {
        let base = directory.hasSuffix("/") ? directory : directory + "/"
        let name = URL(fileURLWithPath: directory).lastPathComponent
        let entries: [(String, Bool, Int64)]
        switch name {
        case "Documents":
            entries = [("Contracts", true, 0), ("Letters", true, 0), ("Recipes", true, 0),
                       ("Budget 2026.numbers", false, 412_000), ("Passport scan.pdf", false, 1_830_000),
                       ("Reading list.md", false, 6_200)]
        case "Projects":
            entries = [("garden-planner", true, 0), ("website", true, 0), ("notes-app", true, 0),
                       ("README.md", false, 2_100)]
        case "Photos Library export":
            entries = [("2026-09 Alps", true, 0), ("2026-10 Family", true, 0), ("2026-11 Lisbon", true, 0)]
        default:
            entries = [("IMG_4810.HEIC", false, 2_940_000), ("IMG_4811.HEIC", false, 3_120_000),
                       ("IMG_4812.HEIC", false, 2_780_000), ("notes.txt", false, 1_400)]
        }
        return entries.map { entry in
            SnapshotNode(name: entry.0, type: entry.1 ? "dir" : "file", path: base + entry.0,
                         size: entry.1 ? nil : entry.2, mtime: "2026-11-28T10:14:00.000+01:00")
        }
        .sorted { ($0.isDirectory ? 0 : 1, $0.name.localizedLowercase) < ($1.isDirectory ? 0 : 1, $1.name.localizedLowercase) }
    }
}

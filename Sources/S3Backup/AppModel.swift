import AppKit
import Foundation
import Observation
import ServiceManagement

enum RepositoryStatus: Equatable {
    case unknown
    case checking
    case ready
    case notInitialized
    /// The keys are encrypted and Touch ID wasn't given yet.
    case locked
    case error(String)

    var label: String {
        switch self {
        case .unknown: "Not checked"
        case .checking: "Checking…"
        case .ready: "Ready"
        case .notInitialized: "Not initialized"
        case .locked: "Locked"
        case .error(let message): message
        }
    }
}

/// App-wide state: sources, settings, scheduler, and restic operations.
@MainActor
@Observable
final class AppModel {
    // Persisted
    private(set) var sources: [BackupSource] = []
    private(set) var s3 = S3Config()
    private(set) var resticPath = ""
    private(set) var history: [BackupRun] = []

    // Runtime
    var snapshots: [Snapshot] = []
    var isLoadingSnapshots = false
    var repositoryStatus: RepositoryStatus = .unknown
    var currentRun: BackupRun?
    var progress: BackupProgress?
    /// Sources waiting to be backed up after the current one.
    private(set) var queue: [(id: BackupSource.ID, trigger: RunTrigger)] = []
    var nextRunDate: Date?
    var lastError: String?
    var isInitializing = false
    var isRestoring = false

    var isBusy: Bool { currentRun != nil || isInitializing || isRestoring }
    var isBackingUp: Bool { currentRun != nil || !queue.isEmpty }
    var enabledSources: [BackupSource] { sources.filter { $0.isEnabled && $0.exists } }
    var lastRun: BackupRun? { history.first { $0.status != .running } }
    var lastSuccessfulRun: BackupRun? { history.first { $0.status == .succeeded || $0.status == .partial } }
    var resticBinary: URL? {
        if isDemo { return URL(fileURLWithPath: DemoMode.resticPath) }
        return Restic.locate(customPath: resticPath)
    }
    /// Demo mode: fictional data, no disk, secrets, restic or scheduler (see `DemoMode`).
    let isDemo = DemoMode.isEnabled
    var queuedSourceIDs: Set<BackupSource.ID> { Set(queue.map(\.id)) }

    @ObservationIgnored private var backupTask: Task<Void, Never>?
    @ObservationIgnored private var schedulerTask: Task<Void, Never>?
    @ObservationIgnored private var firstScheduledRun = Date().addingTimeInterval(120)
    private static let historyLimit = 300

    private static var stateURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("S3Backup", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    init() {
        if isDemo {
            let demo = DemoData.make()
            sources = demo.sources
            history = demo.history
            snapshots = demo.snapshots
            s3 = DemoMode.s3
            repositoryStatus = .ready
            tick()
            return
        }
        load()
        // A run that was "running" when the app quit never finished.
        for i in history.indices where history[i].status == .running {
            history[i].status = .cancelled
            history[i].message = "The app quit while this backup was running."
        }
        startScheduler()
        Task {
            await unlockSecrets()
            await checkRepository()
            // Overview and Sources show snapshot counts, so load the list up front.
            if repositoryStatus == .ready { await refreshSnapshots() }
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: Self.stateURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let state = try? decoder.decode(PersistedState.self, from: data) else { return }
        sources = state.sources
        s3 = state.s3
        resticPath = state.resticPath
        history = state.history
    }

    private func save() {
        guard !isDemo else { return }
        let state = PersistedState(sources: sources, s3: s3, resticPath: resticPath, history: history)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(state).write(to: Self.stateURL, options: .atomic)
        } catch {
            lastError = "Could not save settings: \(error.localizedDescription)"
        }
    }

    // MARK: Sources

    func addSources(_ urls: [URL]) {
        let existing = Set(sources.map(\.path))
        for url in urls where !existing.contains(url.path) {
            sources.append(BackupSource(path: url.path))
        }
        save()
        tick()
    }

    func removeSources(_ ids: Set<BackupSource.ID>) {
        sources.removeAll { ids.contains($0.id) }
        queue.removeAll { ids.contains($0.id) }
        save()
        tick()
    }

    func updateSource(_ source: BackupSource) {
        guard let i = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[i] = source
        save()
        tick()
    }

    func setSourceEnabled(_ id: BackupSource.ID, _ enabled: Bool) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[i].isEnabled = enabled
        save()
        tick()
    }

    func setSourceSchedule(_ id: BackupSource.ID, _ schedule: ScheduleInterval) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[i].schedule = schedule
        save()
        tick()
    }

    func source(for snapshot: Snapshot) -> BackupSource? {
        if let tags = snapshot.tags, let s = sources.first(where: { tags.contains($0.tag) }) { return s }
        return sources.first { snapshot.paths == [$0.path] }
    }

    func lastRun(for source: BackupSource) -> BackupRun? {
        history.first { $0.sourceID == source.id && $0.status != .running }
    }

    // MARK: Settings

    func updateSettings(s3: S3Config, resticPath: String) {
        let repoChanged = s3.repository != self.s3.repository
        self.s3 = s3
        self.resticPath = resticPath
        save()
        if repoChanged { snapshots = [] }
        guard !isDemo else { return }
        Task { await checkRepository() }
    }

    func clearHistory() {
        history.removeAll { $0.status != .running }
        save()
    }

    var launchAtLogin: Bool {
        get { isDemo ? false : SMAppService.mainApp.status == .enabled }
        set {
            guard !isDemo else { return }
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                lastError = "Could not change Open at Login: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Secrets

    /// Asks for Touch ID once to decrypt the keys; they then stay in memory until the app quits.
    /// Returns false when the person cancelled.
    @discardableResult
    func unlockSecrets() async -> Bool {
        if isDemo { return true }
        guard SecretStore.isLocked else { return true }
        let result = await Task.detached(priority: .userInitiated) {
            Result { try SecretStore.unlock(reason: "unlock your backup keys") }
        }.value
        switch result {
        case .success:
            if repositoryStatus == .locked { repositoryStatus = .unknown }
            return true
        case .failure(let error):
            repositoryStatus = .locked
            if case SecretStoreError.cancelled = error {} else { lastError = error.localizedDescription }
            return false
        }
    }

    /// Unlocks and then checks the repository and loads snapshots, for the Unlock buttons.
    func unlockAndConnect() async {
        guard await unlockSecrets() else { return }
        await checkRepository()
        if repositoryStatus == .ready { await refreshSnapshots() }
    }

    // MARK: restic environment

    func makeEnvironment() throws -> ResticEnvironment {
        if isDemo { throw ResticError.missingSetting("Demo mode never runs restic, so this") }
        guard let binary = resticBinary else { throw ResticError.binaryNotFound }
        guard !s3.host.isEmpty else { throw ResticError.missingSetting("The S3 endpoint URL") }
        guard !s3.effectiveBucket.isEmpty else { throw ResticError.missingSetting("The bucket") }
        if SecretStore.isLocked { throw SecretStoreError.cancelled }
        guard let key = SecretStore.read(.accessKeyID), !key.isEmpty else { throw ResticError.missingSetting("The access key ID") }
        guard let secret = SecretStore.read(.secretAccessKey), !secret.isEmpty else { throw ResticError.missingSetting("The secret access key") }
        guard let password = SecretStore.read(.repositoryPassword), !password.isEmpty else { throw ResticError.missingSetting("The repository password") }
        return ResticEnvironment(binary: binary, repository: s3.repository, accessKeyID: key,
                                 secretAccessKey: secret, password: password, region: s3.effectiveRegion)
    }

    // MARK: Repository

    func checkRepository() async {
        if isDemo { repositoryStatus = .ready; return }
        let env: ResticEnvironment
        do {
            env = try makeEnvironment()
        } catch SecretStoreError.cancelled {
            repositoryStatus = .locked
            return
        } catch {
            repositoryStatus = .error(error.localizedDescription)
            return
        }
        repositoryStatus = .checking
        do {
            let result = try await Restic.run(["cat", "config", "--no-lock"], environment: env)
            switch result.exitCode {
            case Restic.Exit.ok: repositoryStatus = .ready
            case Restic.Exit.repoMissing: repositoryStatus = .notInitialized
            case Restic.Exit.wrongPassword: repositoryStatus = .error(ResticError.wrongPassword.localizedDescription)
            default:
                let msg = Restic.errorMessage(from: result)
                if msg.lowercased().contains("does not exist") || msg.lowercased().contains("unable to open config file") {
                    repositoryStatus = .notInitialized
                } else {
                    repositoryStatus = .error(msg.isEmpty ? "restic exited with code \(result.exitCode)" : msg)
                }
            }
        } catch {
            repositoryStatus = .error(error.localizedDescription)
        }
    }

    func initializeRepository() async {
        guard !isBusy, !isDemo else { return }
        lastError = nil
        isInitializing = true
        defer { isInitializing = false }
        do {
            let env = try makeEnvironment()
            let result = try await Restic.run(["init"], environment: env)
            guard result.exitCode == Restic.Exit.ok else {
                throw ResticError.failed(code: result.exitCode, message: Restic.errorMessage(from: result))
            }
            repositoryStatus = .ready
        } catch {
            lastError = error.localizedDescription
        }
        await checkRepository()
    }

    // MARK: Snapshots, browsing and restore

    func refreshSnapshots() async {
        guard !isLoadingSnapshots, !isDemo else { return }
        isLoadingSnapshots = true
        defer { isLoadingSnapshots = false }
        do {
            let env = try makeEnvironment()
            let result = try await Restic.run(["snapshots", "--json", "--no-lock"], environment: env)
            guard result.exitCode == Restic.Exit.ok else {
                if result.exitCode == Restic.Exit.repoMissing { throw ResticError.repositoryNotFound }
                throw ResticError.failed(code: result.exitCode, message: Restic.errorMessage(from: result))
            }
            let list = try ResticMessage.decoder.decode([Snapshot].self, from: Data(result.stdout.utf8))
            snapshots = list.sorted { $0.time > $1.time }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Lists the direct children of `directory` inside a snapshot.
    func listDirectory(snapshotID: String, directory: String) async throws -> [SnapshotNode] {
        if isDemo { return DemoData.listing(of: directory) }
        let env = try makeEnvironment()
        let result = try await Restic.run(["ls", "--json", "--no-lock", snapshotID, directory], environment: env)
        guard result.exitCode == Restic.Exit.ok else {
            throw ResticError.failed(code: result.exitCode, message: Restic.errorMessage(from: result))
        }
        let base = directory.hasSuffix("/") ? directory : directory + "/"
        return result.stdout.split(separator: "\n").compactMap { line -> SnapshotNode? in
            guard let node = try? ResticMessage.decoder.decode(SnapshotNode.self, from: Data(line.utf8)) else { return nil }
            // Keep only direct children (restic may also print the directory itself).
            guard node.path.hasPrefix(base), !node.path.dropFirst(base.count).contains("/") else { return nil }
            return node
        }
        .sorted { ($0.isDirectory ? 0 : 1, $0.name.localizedLowercase) < ($1.isDirectory ? 0 : 1, $1.name.localizedLowercase) }
    }

    /// Restores `paths` (or the whole snapshot when empty) into `target`. restic recreates the
    /// original folder structure under `target`, e.g. `target/Users/me/Documents/file.txt`.
    func restore(snapshotID: String, paths: [String], to target: URL) async throws {
        guard !isRestoring else { return }
        if isDemo { throw ResticError.failed(code: 0, message: "Restoring is turned off in demo mode.") }
        isRestoring = true
        defer { isRestoring = false }
        let env = try makeEnvironment()
        var args = ["restore", snapshotID, "--target", target.path]
        for p in paths { args += ["--include", p] }
        let result = try await Restic.run(args, environment: env)
        guard result.exitCode == Restic.Exit.ok else {
            throw ResticError.failed(code: result.exitCode, message: Restic.errorMessage(from: result))
        }
    }

    // MARK: Backup

    /// Queues sources for backup. `nil` means every enabled source.
    func startBackup(sourceIDs: [BackupSource.ID]? = nil, trigger: RunTrigger = .manual) {
        guard !isInitializing, !isRestoring, !isDemo else { return }
        let ids = sourceIDs ?? enabledSources.map(\.id)
        let pending = queuedSourceIDs.union(currentRun?.sourceID.map { [$0] } ?? [])
        for id in ids where !pending.contains(id) {
            queue.append((id, trigger))
        }
        guard backupTask == nil, !queue.isEmpty else { return }
        backupTask = Task { await processQueue() }
    }

    func cancelBackup() {
        queue.removeAll()
        backupTask?.cancel()
    }

    private func processQueue() async {
        var anySucceeded = false
        if SecretStore.isLocked, !(await unlockSecrets()) {
            queue.removeAll()
            backupTask = nil
            return
        }
        while !queue.isEmpty, !Task.isCancelled {
            let item = queue.removeFirst()
            guard let source = sources.first(where: { $0.id == item.id }) else { continue }
            let status = await runBackup(source: source, trigger: item.trigger)
            if status == .succeeded || status == .partial { anySucceeded = true }
        }
        queue.removeAll()
        backupTask = nil
        tick()
        if anySucceeded { await refreshSnapshots() }
    }

    private func runBackup(source: BackupSource, trigger: RunTrigger) async -> RunStatus {
        lastError = nil
        var run = BackupRun(sourceID: source.id, sourceName: source.name, trigger: trigger)
        currentRun = run
        progress = BackupProgress()
        history.insert(run, at: 0)

        func finish(_ status: RunStatus, message: String? = nil) {
            run.status = status
            run.finishedAt = Date()
            if let message { run.message = message }
            if let i = history.firstIndex(where: { $0.id == run.id }) { history[i] = run }
            if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
            currentRun = nil
            progress = nil
            save()
            if status == .failed, trigger == .manual { lastError = "\(source.name): \(run.message ?? "Backup failed.")" }
        }

        guard source.exists else {
            finish(.failed, message: "\(source.path) no longer exists.")
            return run.status
        }

        do {
            let env = try makeEnvironment()
            var args = ["backup", "--json", "--exclude-caches", "--tag", "s3backup-app", "--tag", source.tag]
            for pattern in source.excludes where !pattern.trimmed.isEmpty {
                args += ["--exclude", pattern.trimmed]
            }
            args.append(source.path)

            let result = try await Restic.run(args, environment: env) { [weak self] line in
                guard let self, let msg = ResticMessage.parse(line) else { return }
                switch msg.messageType {
                case "status":
                    self.progress = BackupProgress(
                        fraction: msg.percentDone ?? 0,
                        filesDone: msg.filesDone ?? 0,
                        totalFiles: msg.totalFiles ?? 0,
                        bytesDone: msg.bytesDone ?? 0,
                        totalBytes: msg.totalBytes ?? 0,
                        currentFile: msg.currentFiles?.first)
                case "summary":
                    run.snapshotID = msg.snapshotId
                    run.filesNew = msg.filesNew ?? 0
                    run.filesChanged = msg.filesChanged ?? 0
                    run.filesProcessed = msg.totalFilesProcessed ?? 0
                    run.bytesProcessed = msg.totalBytesProcessed ?? 0
                    run.dataAdded = msg.dataAdded ?? 0
                case "error":
                    let text = [msg.item, msg.error?.message].compactMap { $0 }.joined(separator: ": ")
                    if run.warnings.count < 50 { run.warnings.append(text) }
                default:
                    break
                }
            }

            if Task.isCancelled {
                finish(.cancelled, message: "Cancelled by user.")
                return run.status
            }
            switch result.exitCode {
            case Restic.Exit.ok:
                finish(.succeeded)
                repositoryStatus = .ready
            case Restic.Exit.incomplete:
                finish(.partial, message: "Some files could not be read and were skipped.")
            case Restic.Exit.repoMissing:
                repositoryStatus = .notInitialized
                finish(.failed, message: ResticError.repositoryNotFound.localizedDescription)
            case Restic.Exit.wrongPassword:
                finish(.failed, message: ResticError.wrongPassword.localizedDescription)
            default:
                let msg = Restic.errorMessage(from: result)
                finish(.failed, message: msg.isEmpty ? "restic exited with code \(result.exitCode)." : msg)
            }
        } catch {
            finish(Task.isCancelled ? .cancelled : .failed, message: error.localizedDescription)
        }
        return run.status
    }

    // MARK: Scheduler

    /// Checks once a minute which sources are due. Polling (instead of one long sleep)
    /// keeps the schedule right after the Mac wakes from sleep.
    func startScheduler() {
        guard !isDemo else { return }
        schedulerTask?.cancel()
        firstScheduledRun = Date().addingTimeInterval(120)
        schedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.tick()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// When the source's next scheduled backup is due, or nil if it isn't scheduled.
    func nextRun(for source: BackupSource) -> Date? {
        guard source.isEnabled, source.exists, let interval = source.schedule.seconds else { return nil }
        let runs = history.filter { $0.sourceID == source.id && $0.status != .running }
        // After a failure, retry in 15 minutes rather than waiting a whole interval.
        if let last = runs.first, last.status == .failed || last.status == .cancelled, let finished = last.finishedAt {
            return finished.addingTimeInterval(15 * 60)
        }
        if let ok = runs.first(where: { $0.status == .succeeded || $0.status == .partial }) {
            return ok.startedAt.addingTimeInterval(interval)
        }
        // Never backed up: first run shortly after the app starts.
        return firstScheduledRun
    }

    private func tick() {
        let now = Date()
        var next: Date?
        var due: [BackupSource.ID] = []
        for source in sources {
            guard let date = nextRun(for: source) else { continue }
            if date <= now { due.append(source.id) }
            next = min(next ?? date, max(date, now))
        }
        nextRunDate = next
        if !due.isEmpty, repositoryStatus == .ready, !isDemo {
            startBackup(sourceIDs: due, trigger: .scheduled)
        }
    }
}

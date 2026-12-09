import SwiftUI

/// Overview, as on the design canvas: status card, four tiles, recent runs.
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator

    var body: some View {
        PageScaffold(title: "Overview") {
            if model.isBackingUp {
                Button("Stop", systemImage: "stop.fill") { model.cancelBackup() }
                    .buttonStyle(PillButtonStyle())
                    .help("Stop the running backup")
            } else {
                Button("Back Up Now", systemImage: Theme.backupSymbol) { model.startBackup() }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .disabled(model.isBusy || model.enabledSources.isEmpty)
                    .help("Back up all enabled folders now")
            }
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let issue = setupIssue {
                        SetupBanner(text: issue.text, action: issue.action,
                                    symbol: model.repositoryStatus == .locked ? "touchid" : "sparkles") {
                            if model.repositoryStatus == .locked {
                                Task { await model.unlockAndConnect() }
                            } else {
                                navigator.page = issue.target
                            }
                        }
                    }
                    StatusCard()
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                        StatTile(title: "Last backup", value: lastBackupText, detail: lastBackupDetail)
                        StatTile(title: "Next backup", value: nextBackupText, detail: nextBackupDetail)
                        StatTile(title: "Sources", value: "\(model.enabledSources.count) of \(model.sources.count) enabled",
                                 detail: sourcesDetail)
                        StatTile(title: "Repository", value: repositoryValue, detail: repositoryDetail)
                    }
                    RecentRuns { navigator.page = .history }
                }
                .padding(24)
            }
        }
    }

    // MARK: Tiles

    private var lastBackupText: String {
        guard let run = model.lastSuccessfulRun, let date = run.finishedAt else { return "Never" }
        return date.formatted(.relative(presentation: .named))
    }

    private var lastBackupDetail: (String, Color)? {
        guard let run = model.lastRun else { return nil }
        return (run.status.shortLabel, run.status.color)
    }

    private var nextSource: BackupSource? {
        model.sources.compactMap { s in model.nextRun(for: s).map { (s, $0) } }.min { $0.1 < $1.1 }?.0
    }

    private var nextBackupText: String {
        guard let next = model.nextRunDate else { return "Not scheduled" }
        return next.timeIntervalSinceNow < 60 ? "Soon" : next.formatted(.relative(presentation: .named))
    }

    private var nextBackupDetail: (String, Color)? {
        guard let source = nextSource else { return nil }
        return ("\(source.name) · \(source.schedule.shortLabel.lowercased())", Theme.textSecondary)
    }

    private var sourcesDetail: (String, Color)? {
        let missing = model.sources.filter { !$0.exists }.count
        if missing > 0 { return ("\(missing) folder\(missing == 1 ? "" : "s") not found", Theme.warning) }
        if model.sources.isEmpty { return ("Add folders to back up", Theme.textSecondary) }
        return nil
    }

    private var repositoryValue: String {
        guard model.s3.isComplete else { return "Not set up" }
        let count = model.snapshots.count
        return count > 0 ? "\(count) snapshot\(count == 1 ? "" : "s")" : model.s3.effectiveBucket
    }

    private var repositoryDetail: (String, Color)? {
        switch model.repositoryStatus {
        case .ready: ("Connected", Theme.success)
        case .checking: ("Checking…", Theme.textSecondary)
        case .unknown: ("Not checked", Theme.textSecondary)
        case .notInitialized: ("Not initialized", Theme.warning)
        case .locked: ("Locked", Theme.warning)
        case .error: ("Can't connect", Theme.failure)
        }
    }

    private var setupIssue: (text: String, action: String, target: SidebarItem)? {
        if model.resticBinary == nil {
            return ("restic isn't installed. Install it with Homebrew (brew install restic) or set its path.", "Settings", .settings)
        }
        if model.repositoryStatus == .locked {
            return ("Your backup keys are locked. Unlock them with Touch ID to back up and browse snapshots.", "Unlock", .overview)
        }
        if !model.s3.isComplete {
            return ("Add your S3 bucket, keys and a repository password to get started.", "Settings", .settings)
        }
        if model.repositoryStatus == .notInitialized {
            return ("The restic repository in your bucket hasn't been created yet.", "Initialize", .settings)
        }
        if model.sources.isEmpty {
            return ("Add the folders or files you want to back up.", "Add Sources", .sources)
        }
        return nil
    }
}

private struct SetupBanner: View {
    let text: String
    let action: String
    var symbol = "sparkles"
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Theme.accent)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: onTap).buttonStyle(PillButtonStyle(kind: .primary))
        }
        .padding(16)
        .card(cornerRadius: 18, tint: Theme.accent)
    }
}

private struct StatusCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            SymbolBadge(symbol: symbol, color: tint, size: 72, animating: model.currentRun != nil)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                    if model.currentRun != nil, !model.queue.isEmpty {
                        Text("\(model.queue.count) more waiting").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }
                }
                if let progress = model.progress, model.currentRun != nil {
                    ProgressBar(value: progress.fraction)
                    Text(progressDetail(progress))
                        .font(.system(size: 13)).foregroundStyle(Theme.textMuted).monospacedDigit()
                    if let file = progress.currentFile {
                        Text(file).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                } else {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(24)
        .card(cornerRadius: 24)
    }

    private var symbol: String {
        if model.currentRun != nil { return Theme.backupSymbol }
        return model.lastRun?.status.glyph ?? "icloud"
    }

    private var tint: Color {
        if model.currentRun != nil { return Theme.accent }
        return model.lastRun?.status.color ?? Theme.textSecondary
    }

    private var title: String {
        if let run = model.currentRun { return "Backing up \(run.sourceName ?? "")…" }
        guard let last = model.lastRun else { return "No backups yet" }
        return "\(last.sourceName ?? "Last backup"): \(last.status.label.lowercased())"
    }

    private var subtitle: String {
        guard let last = model.lastRun else { return "Your first backup will upload everything once; later ones only send changes." }
        if let message = last.message, last.status != .succeeded { return message }
        let when = (last.finishedAt ?? last.startedAt).formatted(date: .abbreviated, time: .shortened)
        return "\(when) · \(last.filesNew) new, \(last.filesChanged) changed · \(last.dataAdded.bytes) added"
    }

    private func progressDetail(_ p: BackupProgress) -> String {
        let pct = Int((p.fraction * 100).rounded())
        return "\(pct) % · \(p.filesDone.formatted()) of \(p.totalFiles.formatted()) files · \(p.bytesDone.bytes) of \(p.totalBytes.bytes)"
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    let detail: (String, Color)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            Text(value).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
            Text(detail?.0 ?? " ").font(.system(size: 12, weight: .medium)).foregroundStyle(detail?.1 ?? .clear).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(16)
        .card(cornerRadius: 18)
    }
}

/// The last few finished runs, newest first.
private struct RecentRuns: View {
    @Environment(AppModel.self) private var model
    let showAll: () -> Void

    private var runs: [BackupRun] { Array(model.history.filter { $0.status != .running }.prefix(6)) }

    var body: some View {
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recent runs").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    Button("Show all history", action: showAll).buttonStyle(LinkButtonStyle())
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                    ForEach(runs) { run in
                        GridRow {
                            Theme.divider.frame(height: 1).gridCellColumns(5)
                        }
                        RunRow(run: run)
                    }
                }
            }
            .padding(.vertical, 8)
            .card(cornerRadius: 18)
        }
    }
}

private struct RunRow: View {
    let run: BackupRun

    var body: some View {
        GridRow {
            Image(systemName: run.status.glyph)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(run.status.color)
                .frame(width: 24)
                .padding(.leading, 20)
                .accessibilityLabel(run.status.label)
            Text(run.sourceName ?? "All folders").fontWeight(.medium).foregroundStyle(Theme.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text((run.finishedAt ?? run.startedAt).formatted(date: .abbreviated, time: .shortened))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(summary)
                .foregroundStyle(run.status == .succeeded ? Theme.textSecondary : run.status.color)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(run.status == .succeeded || run.status == .partial ? run.dataAdded.bytes : "—")
                .monospacedDigit().foregroundStyle(Theme.text)
                .frame(width: 90, alignment: .trailing)
                .padding(.trailing, 20)
        }
        .font(.system(size: 13))
        .padding(.vertical, 10)
    }

    private var summary: String {
        switch run.status {
        case .succeeded:
            let parts = [run.filesNew > 0 ? "\(run.filesNew) new" : nil, run.filesChanged > 0 ? "\(run.filesChanged) changed" : nil]
                .compactMap { $0 }
            return parts.isEmpty ? "No changes" : parts.joined(separator: " · ")
        case .partial:
            return run.warnings.isEmpty ? "Some files skipped" : "\(run.warnings.count) file\(run.warnings.count == 1 ? "" : "s") unreadable"
        default:
            return run.message ?? run.status.label
        }
    }
}

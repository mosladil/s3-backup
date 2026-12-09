import SwiftUI

/// The menu bar popover, as on the design canvas: one state at a time
/// (up to date, backing up, warnings, failed) and one primary action that fits it.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    private var failedRun: BackupRun? {
        guard model.currentRun == nil, let last = model.lastRun, last.status == .failed else { return nil }
        return last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text("S3 Backup").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                stateChip
            }

            if let progress = model.progress, model.currentRun != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Backing up \(model.currentRun?.sourceName ?? "")…")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    ProgressBar(value: progress.fraction, height: 6)
                    Text(progressText(progress))
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lastText).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2)
                    Text(nextText).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
            }

            HStack(spacing: 8) {
                if model.currentRun != nil {
                    Button("Stop") { model.cancelBackup() }
                        .buttonStyle(PillButtonStyle(fullWidth: true))
                } else if let failed = failedRun {
                    Button("Retry Now") {
                        if let id = failed.sourceID { model.startBackup(sourceIDs: [id]) } else { model.startBackup() }
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary, fullWidth: true))
                    .disabled(model.isBusy)
                } else {
                    Button("Back Up Now") { model.startBackup() }
                        .buttonStyle(PillButtonStyle(kind: .primary, fullWidth: true))
                        .disabled(model.isBusy || model.enabledSources.isEmpty)
                }
                Button("Open") {
                    openWindow(id: AppPreferences.mainWindowID)
                    NSApp.activate()
                }
                .buttonStyle(PillButtonStyle(fullWidth: true))
            }

            Theme.line.frame(height: 1)
            Button("Quit S3 Backup") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(16)
        .frame(width: 320)
        .tint(Theme.accent)
    }

    @ViewBuilder private var stateChip: some View {
        if let progress = model.progress, model.currentRun != nil {
            Text("\(Int((progress.fraction * 100).rounded())) %")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent).monospacedDigit()
        } else if let last = model.lastRun {
            switch last.status {
            case .succeeded: dot("Up to date", Theme.success)
            case .partial: dot("Warnings", Theme.warning)
            case .failed: dot("Failed", Theme.failure)
            default: EmptyView()
            }
        }
    }

    private func dot(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
        }
    }

    private func progressText(_ p: BackupProgress) -> String {
        var text = "\(p.filesDone.formatted()) of \(p.totalFiles.formatted()) files · \(p.bytesDone.bytes)"
        if !model.queue.isEmpty { text += " · \(model.queue.count) waiting" }
        return text
    }

    private var lastText: String {
        guard let run = model.lastRun else { return "No backups yet" }
        if run.status == .failed {
            return "\(run.sourceName ?? "Backup"): \(run.message ?? "failed")"
        }
        let when = (run.finishedAt ?? run.startedAt).formatted(.relative(presentation: .named))
        return "\(run.status.label) \(when)"
    }

    private var nextText: String {
        guard let next = model.nextRunDate else { return "No folders are scheduled" }
        if failedRun != nil { return "Retrying \(next.formatted(.relative(presentation: .named)))" }
        let name = model.sources.compactMap { s in model.nextRun(for: s).map { (s.name, $0) } }.min { $0.1 < $1.1 }?.0
        return "Next backup \(next.formatted(.relative(presentation: .named)))" + (name.map { " · \($0)" } ?? "")
    }
}

import SwiftUI

/// Every backup run, newest first, in the same card language as Overview's recent runs.
struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        PageScaffold(title: "History") {
            Button("Clear History", systemImage: "trash") { model.clearHistory() }
                .buttonStyle(PillButtonStyle())
                .disabled(model.history.isEmpty || model.isBusy)
        } content: {
            if model.history.isEmpty {
                EmptyPage(symbol: "list.bullet", title: "No backups yet",
                          text: "Every backup run, manual or scheduled, is listed here.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.history.enumerated()), id: \.element.id) { index, run in
                            if index > 0 { Theme.divider.frame(height: 1) }
                            HistoryRow(run: run)
                        }
                    }
                    .padding(.vertical, 6)
                    .card(cornerRadius: 18)
                    .padding(24)
                }
            }
        }
    }
}

private struct HistoryRow: View {
    let run: BackupRun
    @ViewState private var showWarnings = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: run.status.glyph)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(run.status.color)
                .frame(width: 24, height: 20)
                .accessibilityLabel(run.status.label)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(run.sourceName ?? "All folders").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(run.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    Text(run.trigger == .scheduled ? "Scheduled" : "Manual")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textMuted)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Theme.chip, in: .capsule)
                    Spacer()
                    if let d = run.duration {
                        Text(Duration.seconds(d).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).monospacedDigit()
                    }
                }
                if run.status == .succeeded || run.status == .partial {
                    Text("\(run.filesNew) new · \(run.filesChanged) changed · \(run.filesProcessed) files scanned · \(run.dataAdded.bytes) uploaded")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
                if let message = run.message {
                    Text(message).font(.system(size: 13))
                        .foregroundStyle(run.status == .failed ? Theme.failure : run.status == .partial ? Theme.warning : Theme.textSecondary)
                        .textSelection(.enabled)
                }
                if let id = run.snapshotID {
                    Text("Snapshot \(String(id.prefix(8)))").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                }
                if !run.warnings.isEmpty {
                    DisclosureGroup("\(run.warnings.count) warning\(run.warnings.count == 1 ? "" : "s")", isExpanded: $showWarnings) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(run.warnings, id: \.self) { Text($0).font(.system(size: 11, design: .monospaced)) }
                        }
                        .textSelection(.enabled)
                    }
                    .font(.system(size: 12))
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

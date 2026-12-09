import SwiftUI

/// Snapshots, as on the design canvas: a folder filter in the header, snapshots grouped by day,
/// and the selected snapshot's files with checkboxes and a restore bar.
struct SnapshotsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator
    @ViewState private var selection: Snapshot.ID?

    private var filter: BackupSource.ID? { navigator.snapshotFilter }

    private var rows: [Snapshot] {
        model.snapshots
            .filter { s in filter.map { model.source(for: s)?.id == $0 } ?? true }
            .sorted { $0.time > $1.time }
    }

    private var days: [(day: Date, snapshots: [Snapshot])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: rows) { calendar.startOfDay(for: $0.time) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!) }
    }

    private var selected: Snapshot? { rows.first { $0.id == selection } }

    var body: some View {
        PageScaffold(title: "Snapshots") {
            if model.sources.count > 0 { FolderFilter() }
        } actions: {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refreshSnapshots() } }
                .buttonStyle(CircleIconButtonStyle())
                .disabled(model.isLoadingSnapshots || model.repositoryStatus != .ready)
                .keyboardShortcut("r", modifiers: .command)
                .help("Reload the snapshots from the repository")
        } content: {
            if model.snapshots.isEmpty && !model.isLoadingSnapshots {
                EmptyPage(symbol: "clock.arrow.circlepath", title: "No snapshots yet",
                          text: model.repositoryStatus == .ready
                            ? "Each backup of a folder creates a snapshot. They will show here after the first backup."
                            : "Set up and initialize the repository in Settings first.")
            } else {
                HStack(spacing: 0) {
                    snapshotList
                        .frame(width: 268)
                        .overlay(alignment: .trailing) { Theme.line.frame(width: 1) }
                    Group {
                        if let snap = selected {
                            SnapshotBrowserView(snapshot: snap).id(snap.id)
                        } else if model.isLoadingSnapshots {
                            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            EmptyPage(symbol: "clock.arrow.circlepath", title: "Choose a snapshot",
                                      text: "Pick a snapshot on the left to browse its files and restore them.")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.surface)
                }
            }
        }
        .onChange(of: navigator.snapshotFilter) { selection = rows.first?.id }
        .onChange(of: model.snapshots) { if selected == nil { selection = rows.first?.id } }
        .task {
            if model.snapshots.isEmpty, model.repositoryStatus == .ready { await model.refreshSnapshots() }
            if selected == nil { selection = rows.first?.id }
        }
    }

    private var snapshotList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(days.enumerated()), id: \.element.day) { index, group in
                    Text(dayTitle(group.day))
                        .sectionLabelStyle()
                        .padding(.horizontal, 10)
                        .padding(.top, index == 0 ? 4 : 12).padding(.bottom, 8)
                    ForEach(group.snapshots) { snap in
                        SnapshotRow(snapshot: snap, showFolder: filter == nil, isSelected: snap.id == selection)
                            .onTapGesture { selection = snap.id }
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 14)
        }
        .overlay {
            if model.isLoadingSnapshots && model.snapshots.isEmpty { ProgressView() }
        }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.day().month(.wide))
    }
}

/// The design's segmented capsule next to the page title: All, then one segment per folder.
private struct FolderFilter: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator

    var body: some View {
        HStack(spacing: 0) {
            segment("All", id: nil)
            ForEach(model.sources) { segment($0.name, id: $0.id) }
        }
        .padding(2)
        .background(Theme.sidebar, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Folder")
    }

    private func segment(_ title: String, id: BackupSource.ID?) -> some View {
        let isOn = navigator.snapshotFilter == id
        return Button(title) { navigator.snapshotFilter = id }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? Theme.text : Theme.textMuted)
            .lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background {
                if isOn {
                    Capsule().fill(Theme.surface).shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                }
            }
            .contentShape(Capsule())
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SnapshotRow: View {
    @Environment(AppModel.self) private var model
    let snapshot: Snapshot
    let showFolder: Bool
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(snapshot.time.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium)).monospacedDigit()
                    .foregroundStyle(Theme.text)
                if showFolder {
                    Text(folder).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
            }
            Text(detail).font(.system(size: 12)).foregroundStyle(isSelected ? Theme.textMuted : Theme.textSecondary)
                .monospacedDigit().lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? Theme.accentSoft : .clear))
        .contentShape(Rectangle())
        .help(snapshot.paths.joined(separator: "\n"))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private var folder: String {
        model.source(for: snapshot)?.name ?? snapshot.paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
    }

    private var detail: String {
        guard let added = snapshot.summary?.dataAdded else { return snapshot.shortID }
        return added == 0 ? "No changes · \(snapshot.shortID)" : "\(added.bytes) added · \(snapshot.shortID)"
    }
}

/// A centered symbol, title and line of text for empty pages.
struct EmptyPage: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 32, weight: .light)).foregroundStyle(Theme.textFaint)
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

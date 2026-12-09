import SwiftUI
import UniformTypeIdentifiers

/// Sources, as on the design canvas: folder cards on the left, the selected folder's settings on the right.
struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var selection: BackupSource.ID?
    @ViewState private var showImporter = false
    @ViewState private var isDropTargeted = false

    private var selected: BackupSource? { model.sources.first { $0.id == selection } }

    var body: some View {
        PageScaffold(title: "Sources") {
            Button("Remove Source", systemImage: "minus") { removeSelected() }
                .buttonStyle(CircleIconButtonStyle())
                .disabled(selected == nil)
                .help("Remove the selected folder (its snapshots stay in the repository)")
            Button("Add Folders…", systemImage: "plus") { showImporter = true }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut("o", modifiers: .command)
        } content: {
            HStack(spacing: 0) {
                if model.sources.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(model.sources) { source in
                                SourceRow(source: source, isSelected: source.id == selection)
                                    .onTapGesture { selection = source.id }
                                    .contextMenu { menu(for: source) }
                            }
                            DropHint(isTargeted: isDropTargeted).padding(.top, 6)
                        }
                        .padding(20)
                    }
                    .onDeleteCommand(perform: removeSelected)
                    if let source = selected {
                        SourceInspector(source: source).id(source.id)
                    }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            model.addSources(files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.addSources(urls) }
        }
        .onAppear {
            if selected == nil { selection = model.sources.first?.id }
        }
        .onChange(of: model.sources.map(\.id)) {
            if selected == nil { selection = model.sources.first?.id }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            FolderGlyph(size: 44)
            Text("No sources yet").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Add the folders or files you want backed up to S3, or drop them here.")
                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            Button("Add Folders…", systemImage: "plus") { showImporter = true }
                .buttonStyle(PillButtonStyle(kind: .primary))
            DropHint(isTargeted: isDropTargeted).frame(maxWidth: 420).padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    @ViewBuilder private func menu(for source: BackupSource) -> some View {
        Button("Back Up Now") { model.startBackup(sourceIDs: [source.id]) }
            .disabled(!source.exists)
        Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: source.path) }
        Divider()
        Button("Remove", role: .destructive) { model.removeSources([source.id]) }
    }

    private func removeSelected() {
        guard let id = selection else { return }
        let index = model.sources.firstIndex { $0.id == id } ?? 0
        model.removeSources([id])
        selection = model.sources.indices.contains(index) ? model.sources[index].id : model.sources.last?.id
    }
}

private struct DropHint: View {
    let isTargeted: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 15, weight: .medium))
            Text("Drop folders here to add them")
        }
        .font(.system(size: 13))
        .foregroundStyle(isTargeted ? Theme.accent : Theme.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(18)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isTargeted ? Theme.accent : Theme.textFaint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
    }
}

private struct SourceRow: View {
    @Environment(AppModel.self) private var model
    let source: BackupSource
    let isSelected: Bool

    private var isRunning: Bool { model.currentRun?.sourceID == source.id }

    var body: some View {
        HStack(spacing: 14) {
            FolderGlyph(missing: !source.exists, isFile: source.exists && !source.isDirectory)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text(source.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
                statusLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(source.schedule.shortLabel)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Theme.chip, in: .rect(cornerRadius: 8, style: .continuous))
            Toggle("Back up \(source.name)", isOn: Binding(
                get: { source.isEnabled },
                set: { model.setSourceEnabled(source.id, $0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(Theme.accent)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .contentShape(Rectangle())
        .card(cornerRadius: 16, selected: isSelected)
        .opacity(source.isEnabled || !source.exists ? 1 : 0.7)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var statusLine: some View {
        if !source.exists {
            Text("Not found. Connect the drive or it will be skipped.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.warning)
        } else if isRunning {
            HStack(spacing: 8) {
                ProgressBar(value: model.progress?.fraction ?? 0, height: 5).frame(width: 120)
                Text("Backing up · \(Int(((model.progress?.fraction ?? 0) * 100).rounded())) %")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent).monospacedDigit()
            }
        } else {
            Text(statusText).font(.system(size: 12)).foregroundStyle(statusColor).lineLimit(1)
        }
    }

    private var statusColor: Color {
        guard let run = model.lastRun(for: source), run.status != .succeeded else { return Theme.textSecondary }
        return run.status.color
    }

    private var statusText: String {
        var parts: [String] = []
        if let run = model.lastRun(for: source) {
            let when = (run.finishedAt ?? run.startedAt).formatted(.relative(presentation: .named))
            parts.append("Last: \(run.status.label.lowercased()) \(when)")
        } else {
            parts.append("Never backed up")
        }
        if model.queuedSourceIDs.contains(source.id) {
            parts.append("Waiting")
        } else if let next = model.nextRun(for: source) {
            parts.append(next <= Date() ? "Next: now" : "Next: \(next.formatted(.relative(presentation: .named)))")
        }
        if !source.excludes.isEmpty {
            parts.append("\(source.excludes.count) exclude\(source.excludes.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }
}

/// The right-hand panel: schedule, exclude patterns, what the folder holds in the repository.
private struct SourceInspector: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator
    let source: BackupSource
    @ViewState private var newPattern = ""
    @ViewState private var isAdding = false
    @FocusState private var patternFocused: Bool

    private var snapshots: [Snapshot] { model.snapshots.filter { model.source(for: $0)?.id == source.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(source.name).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                Text(source.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Back up").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted)
                Picker("Back up", selection: Binding(
                    get: { source.schedule },
                    set: { model.setSourceSchedule(source.id, $0) }
                )) {
                    ForEach(ScheduleInterval.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Exclude").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted)
                FlowLayout(spacing: 6) {
                    ForEach(source.excludes, id: \.self) { pattern in
                        ExcludeChip(pattern: pattern) { remove(pattern) }
                    }
                    if !isAdding {
                        Button("+ Add pattern") { isAdding = true; patternFocused = true }
                            .buttonStyle(AddPatternButtonStyle())
                    }
                }
                if isAdding {
                    TextField("Pattern", text: $newPattern, prompt: Text("*.tmp"))
                        .font(.system(size: 12, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .focused($patternFocused)
                        .onSubmit(add)
                        .onExitCommand { isAdding = false; newPattern = "" }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("In the repository").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                Text(snapshots.isEmpty ? "No snapshots yet" : "\(snapshots.count) snapshot\(snapshots.count == 1 ? "" : "s")")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                if let last = snapshots.first?.summary?.totalBytesProcessed {
                    Text("Latest covers \(last.bytes)").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.canvas, in: .rect(cornerRadius: 12, style: .continuous))

            Spacer(minLength: 0)

            Button("Show snapshots") { navigator.showSnapshots(of: source.id) }
                .buttonStyle(PillButtonStyle(fullWidth: true))
        }
        .padding(20)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
        .overlay(alignment: .leading) { Theme.line.frame(width: 1) }
    }

    private func add() {
        let patterns = newPattern.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
        if !patterns.isEmpty {
            var updated = source
            for p in patterns where !updated.excludes.contains(p) { updated.excludes.append(p) }
            model.updateSource(updated)
        }
        newPattern = ""
        isAdding = false
    }

    private func remove(_ pattern: String) {
        var updated = source
        updated.excludes.removeAll { $0 == pattern }
        model.updateSource(updated)
    }
}

private struct ExcludeChip: View {
    let pattern: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(pattern).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
            Button("Remove \(pattern)", systemImage: "xmark", action: onRemove)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 4)
        .background(Theme.chip, in: .rect(cornerRadius: 6, style: .continuous))
    }
}

private struct AddPatternButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.surface, in: .rect(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Theme.textFaint, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Lays children out in rows, wrapping to the next row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let isFirst = rows[rows.count - 1].indices.isEmpty
            if !isFirst, rows[rows.count - 1].width + spacing + size.width > width { rows.append(Row()) }
            let added = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            rows[rows.count - 1].indices.append(i)
            rows[rows.count - 1].width += added
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

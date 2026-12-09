import AppKit
import SwiftUI

/// The files of one snapshot, folder by folder, as on the design canvas: breadcrumbs,
/// a table with checkboxes, and a bar to restore the checked items or everything.
struct SnapshotBrowserView: View {
    @Environment(AppModel.self) private var model
    let snapshot: Snapshot

    /// nil = the snapshot's root folders (its backed-up paths).
    @ViewState private var directory: String?
    @ViewState private var nodes: [SnapshotNode] = []
    @ViewState private var checked = Set<SnapshotNode.ID>()
    @ViewState private var isLoading = false
    @ViewState private var error: String?
    @ViewState private var restoredTo: URL?

    private var roots: [SnapshotNode] {
        snapshot.paths.map {
            var isDir: ObjCBool = true
            let exists = FileManager.default.fileExists(atPath: $0, isDirectory: &isDir)
            return SnapshotNode(name: $0, type: (!exists || isDir.boolValue) ? "dir" : "file", path: $0, size: nil, mtime: nil)
        }
    }

    private var shownNodes: [SnapshotNode] { directory == nil ? roots : nodes }

    var body: some View {
        VStack(spacing: 0) {
            header
            columns
            content
            footer
        }
        .background(Theme.surface)
        .task(id: directory) { await load() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            if directory != nil {
                Button("Back", systemImage: "chevron.left") { goUp() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(LinkButtonStyle(size: 13))
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .padding(.trailing, 4)
            }
            breadcrumbs
            Spacer(minLength: 12)
            if isLoading || model.isRestoring { ProgressView().controlSize(.small) }
            Text("Snapshot \(snapshot.shortID) · \(snapshot.time.formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 20).padding(.vertical, 14)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    /// The path from the backed-up folder down to the open one; each part opens that folder.
    @ViewBuilder private var breadcrumbs: some View {
        if let dir = directory, let root = snapshot.paths.first(where: { dir == $0 || dir.hasPrefix($0 + "/") }) {
            let rest = dir.dropFirst(root.count).split(separator: "/").map(String.init)
            let crumbs: [(name: String, path: String)] = [(URL(fileURLWithPath: root).lastPathComponent, root)]
                + rest.indices.map { (rest[$0], root + "/" + rest[...$0].joined(separator: "/")) }
            ForEach(Array(crumbs.enumerated()), id: \.offset) { index, crumb in
                if index > 0 { Text("›").foregroundStyle(Theme.textFaint) }
                if index == crumbs.count - 1 {
                    Text(crumb.name).fontWeight(.semibold).foregroundStyle(Theme.text).lineLimit(1)
                } else {
                    Button(crumb.name) { directory = crumb.path }.buttonStyle(LinkButtonStyle(size: 13)).lineLimit(1)
                }
            }
        } else {
            Text("Backed-up folders").fontWeight(.semibold).foregroundStyle(Theme.text)
        }
    }

    private var columns: some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 28 + 24 + 10, height: 1)
            Text("Name").frame(maxWidth: .infinity, alignment: .leading)
            Text("Size").frame(width: 90, alignment: .trailing)
            Text("Modified").frame(width: 130, alignment: .leading)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .overlay(alignment: .bottom) { Theme.divider.frame(height: 1) }
    }

    // MARK: Rows

    @ViewBuilder private var content: some View {
        if let error {
            EmptyPage(symbol: "exclamationmark.triangle", title: "Could not list files", text: error)
        } else if !isLoading && shownNodes.isEmpty {
            EmptyPage(symbol: "folder", title: "Empty folder", text: "Nothing was backed up in this folder.")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shownNodes) { node in
                        FileRow(node: node, title: directory == nil ? node.path : node.name,
                                isChecked: checked.contains(node.id)) {
                            toggle(node)
                        } open: {
                            if node.isDirectory { directory = node.path }
                        }
                        .contextMenu {
                            Button("Restore…") { restore(paths: [node.path]) }
                            if node.isDirectory { Button("Open") { directory = node.path } }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let restoredTo {
                Label("Restored to \(restoredTo.lastPathComponent)", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.success)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([restoredTo]) }
                    .buttonStyle(LinkButtonStyle(size: 13))
            } else if !checked.isEmpty {
                Text(selectionSummary).font(.system(size: 13)).foregroundStyle(Theme.textMuted).monospacedDigit()
            } else {
                Text("Check files to restore")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    .help("Double-click a folder to open it")
            }
            Spacer(minLength: 12)
            Button("Restore Everything…") { restore(paths: []) }
                .buttonStyle(PillButtonStyle())
                .disabled(model.isRestoring)
            Button("Restore Selected", systemImage: Theme.restoreSymbol) { restore(paths: Array(checked)) }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(checked.isEmpty || model.isRestoring)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Theme.header)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private var selectionSummary: String {
        let picked = shownNodes.filter { checked.contains($0.id) }
        let files = picked.filter { !$0.isDirectory }.count
        let folders = picked.count - files
        var parts: [String] = []
        if files > 0 { parts.append("\(files) file\(files == 1 ? "" : "s")") }
        if folders > 0 { parts.append("\(folders) folder\(folders == 1 ? "" : "s")") }
        let size = picked.compactMap { $0.isDirectory ? nil : $0.size }.reduce(0, +)
        return parts.joined(separator: ", ") + " selected" + (size > 0 ? " · \(size.bytes)" : "")
    }

    // MARK: Actions

    private func toggle(_ node: SnapshotNode) {
        if checked.contains(node.id) { checked.remove(node.id) } else { checked.insert(node.id) }
        restoredTo = nil
    }

    private func goUp() {
        guard let dir = directory else { return }
        if snapshot.paths.contains(dir) {
            directory = nil
        } else {
            let parent = (dir as NSString).deletingLastPathComponent
            directory = parent.isEmpty ? nil : parent
        }
    }

    private func load() async {
        checked.removeAll()
        error = nil
        guard let dir = directory else { nodes = []; return }
        isLoading = true
        defer { isLoading = false }
        do {
            nodes = try await model.listDirectory(snapshotID: snapshot.id, directory: dir)
        } catch {
            nodes = []
            self.error = error.localizedDescription
        }
    }

    private func restore(paths: [String]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Restore Here"
        panel.message = paths.isEmpty
            ? "Choose where to restore the whole snapshot."
            : "Choose where to restore \(paths.count) item\(paths.count == 1 ? "" : "s")."
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let target = panel.url else { return }
        restoredTo = nil
        Task {
            do {
                try await model.restore(snapshotID: snapshot.id, paths: paths, to: target)
                restoredTo = target
                checked.removeAll()
            } catch {
                model.lastError = error.localizedDescription
            }
        }
    }
}

private struct FileRow: View {
    let node: SnapshotNode
    let title: String
    let isChecked: Bool
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) { CheckBox(isOn: isChecked) }
                .buttonStyle(.plain)
                .frame(width: 28, alignment: .leading)
                .accessibilityLabel(isChecked ? "Unselect \(node.name)" : "Select \(node.name)")
            Group {
                if node.isDirectory {
                    FolderGlyph(size: 20)
                } else {
                    Image(systemName: "doc").font(.system(size: 15)).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 24)
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.text)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(node.isDirectory ? "—" : node.size.map(\.bytes) ?? "—")
                .font(.system(size: 13)).monospacedDigit()
                .foregroundStyle(node.isDirectory ? Theme.textSecondary : Theme.text)
                .frame(width: 90, alignment: .trailing)
            Text(node.modified?.formatted(date: .abbreviated, time: .omitted) ?? "")
                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .frame(width: 130, alignment: .leading)
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(isChecked ? Theme.rowSelected : .clear)
        .overlay(alignment: .bottom) { Theme.divider.frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .onTapGesture(perform: toggle)
    }
}

/// The design's 16 pt checkbox: an outlined square, or teal with a white check.
private struct CheckBox: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(isOn ? Theme.accent : .clear)
            .overlay {
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.onAccent)
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.textFaint, lineWidth: 1.5)
                }
            }
            .frame(width: 16, height: 16)
    }
}

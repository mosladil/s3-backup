import SwiftUI

/// The main window: the design's own sidebar and a page beside it (no system toolbar).
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var navigator = Navigator()

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            Group {
                switch navigator.page {
                case .overview: OverviewView()
                case .sources: SourcesView()
                case .snapshots: SnapshotsView()
                case .history: HistoryView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(edges: .top)
        .environment(navigator)
        .tint(Theme.accent)
        .alert("Something went wrong", isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: 44)  // room for the window's traffic lights
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
            ForEach([SidebarItem.overview, .sources, .snapshots, .history]) { row($0) }
            Spacer(minLength: 12)
            row(.settings)
            RepositoryFooter().padding(.top, 8)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8).padding(.bottom, 14)
        .frame(width: 228)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Theme.sidebarLine.frame(width: 1) }
    }

    private func row(_ item: SidebarItem) -> some View {
        let selected = navigator.page == item
        return Button { navigator.page = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(selected ? Theme.onAccent : item == .settings ? Theme.textSecondary : Theme.accent)
                    .frame(width: 18)
                Text(item.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                Spacer(minLength: 4)
                if item == .sources, !model.sources.isEmpty {
                    Text("\(model.sources.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(selected ? Theme.onAccent : Theme.textSecondary)
                }
            }
            .foregroundStyle(selected ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(item.shortcut, modifiers: .command)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Sidebar footer: where the backups go and whether the repository answers.
private struct RepositoryFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textMuted).lineLimit(1)
                Text(model.repositoryStatus.label).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Theme.header, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.sidebarLine, lineWidth: 1))
        .help(model.s3.isComplete ? model.s3.repository : "No bucket set up yet")
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        guard model.s3.isComplete else { return "No bucket" }
        return "\(model.s3.isR2 ? "R2" : "S3") · \(model.s3.effectiveBucket)"
    }

    private var color: Color {
        switch model.repositoryStatus {
        case .ready: Theme.success
        case .checking, .unknown: Theme.textFaint
        case .notInitialized, .locked: Theme.warning
        case .error: Theme.failure
        }
    }
}

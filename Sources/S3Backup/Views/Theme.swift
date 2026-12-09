import AppKit
import Observation
import SwiftUI

/// Colors, metrics and shared parts from the design canvas ("S3 Backup — návrh vzhledu").
/// Light values are the canvas's exact hexes; dark values keep the same roles and contrast.
enum Theme {
    // Accent: the acorn's teal. `onAccent` is the text on a filled accent.
    static let accent = dynamic(light: 0x0F7F77, dark: 0x2BB3A8)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x0B1F33)
    static let accentSoft = dynamic(light: 0xDDF1EF, dark: 0x173B3A)

    // Status
    static let success = dynamic(light: 0x127A3D, dark: 0x4CC47A)
    static let warning = dynamic(light: 0xB45309, dark: 0xF0A048)
    static let failure = dynamic(light: 0xB42318, dark: 0xFF8A80)

    // Text
    static let text = dynamic(light: 0x0B1F33, dark: 0xE8ECF0)
    static let textMuted = dynamic(light: 0x3B4754, dark: 0xC3CBD3)
    static let textSecondary = dynamic(light: 0x5B6775, dark: 0xA3ADB8)
    static let textFaint = dynamic(light: 0xAEB9C5, dark: 0x5E6873)

    // Surfaces
    static let sidebar = dynamic(light: 0xE8EDF2, dark: 0x1B1F24)
    static let sidebarLine = dynamic(light: 0xD5DCE3, dark: 0x2C3239)
    static let header = dynamic(light: 0xF7F9FB, dark: 0x1A1D22)
    static let canvas = dynamic(light: 0xF3F6F8, dark: 0x15181C)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x1F2329)
    static let line = dynamic(light: 0xE1E6EB, dark: 0x30363E)
    static let divider = dynamic(light: 0xEEF1F4, dark: 0x2A2F36)
    static let control = dynamic(light: 0xD5DCE3, dark: 0x3A414A)
    static let chip = dynamic(light: 0xEEF1F4, dark: 0x2A2F36)
    static let track = dynamic(light: 0xE3E9EE, dark: 0x2C3239)
    static let rowSelected = dynamic(light: 0xF0F8F7, dark: 0x1A3230)

    /// SF Symbols for the two main actions: up into the cloud, down out of it.
    static let backupSymbol = "icloud.and.arrow.up"
    static let restoreSymbol = "icloud.and.arrow.down"

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension RunStatus {
    var color: Color {
        switch self {
        case .running: Theme.accent
        case .succeeded: Theme.success
        case .partial: Theme.warning
        case .failed: Theme.failure
        case .cancelled: Theme.textSecondary
        }
    }

    /// Short label for chips ("With warnings" instead of "Completed with warnings").
    var shortLabel: String { self == .partial ? "With warnings" : label }

    /// Plain glyph for list rows (the design's check, triangle and cross).
    var glyph: String {
        switch self {
        case .running: "arrow.triangle.2.circlepath"
        case .succeeded: "checkmark"
        case .partial: "exclamationmark.triangle"
        case .failed: "xmark"
        case .cancelled: "stop"
        }
    }
}

extension ScheduleInterval {
    var shortLabel: String {
        switch self {
        case .manual: "Manual"
        case .hourly: "Hourly"
        case .every6Hours: "Every 6 h"
        case .daily: "Daily"
        case .weekly: "Weekly"
        }
    }
}

// MARK: Navigation

enum SidebarItem: String, Hashable, CaseIterable, Identifiable {
    case overview, sources, snapshots, history, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .sources: "Sources"
        case .snapshots: "Snapshots"
        case .history: "History"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .sources: "folder"
        case .snapshots: "clock.arrow.circlepath"
        case .history: "list.bullet"
        case .settings: "slider.horizontal.3"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .overview: "1"
        case .sources: "2"
        case .snapshots: "3"
        case .history: "4"
        case .settings: ","
        }
    }
}

/// Which page shows, plus cross-page hand-offs ("Show snapshots" of one folder).
@MainActor
@Observable
final class Navigator {
    var page: SidebarItem = .overview
    var snapshotFilter: BackupSource.ID?

    func showSnapshots(of source: BackupSource.ID?) {
        snapshotFilter = source
        page = .snapshots
    }
}

// MARK: Page frame

/// One page: the 52 pt header bar (title, optional accessory, actions on the right) over the content.
struct PageScaffold<Accessory: View, Actions: View, Content: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                accessory
                Spacer(minLength: 12)
                HStack(spacing: 8) { actions }
            }
            .padding(.leading, 24).padding(.trailing, 20)
            .frame(height: 52)
            .background(Theme.header)
            .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
            .gesture(WindowDragGesture())

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
        }
    }
}

extension PageScaffold where Accessory == EmptyView {
    init(title: String, @ViewBuilder actions: () -> Actions, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, actions: actions, content: content)
    }
}

// MARK: Buttons

/// The design's capsule buttons: 30 pt tall, teal fill (primary) or white with a hairline (secondary).
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .secondary
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind, fullWidth: fullWidth)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let fullWidth: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(PillLabelStyle())
                .font(.system(size: 13, weight: kind == .primary ? .semibold : .medium))
                .foregroundStyle(kind == .primary ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 14)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: 30)
                .background(Capsule().fill(kind == .primary ? Theme.accent : Theme.surface))
                .overlay(Capsule().strokeBorder(kind == .primary ? Color.clear : Theme.control, lineWidth: 1))
                .contentShape(Capsule())
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
        }
    }
}

private struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 12, weight: .semibold))
            configuration.title
        }
    }
}

/// A 30 pt round icon-only button (the design's "−" next to Add).
struct CircleIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CircleBody(configuration: configuration)
    }

    private struct CircleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Theme.surface))
                .overlay(Circle().strokeBorder(Theme.control, lineWidth: 1))
                .contentShape(Circle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
        }
    }
}

/// A text button in the accent color (the design's links).
struct LinkButtonStyle: ButtonStyle {
    var size: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(Theme.accent)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: Parts

extension View {
    /// A clean card from the design: white surface, hairline border, soft corners.
    /// `tint` washes the surface lightly (setup banner). `selected` draws the 2 pt accent ring.
    func card(cornerRadius: CGFloat = 18, tint: Color? = nil, selected: Bool = false) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Theme.surface)
                .overlay {
                    if let tint {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(tint.opacity(0.08))
                    }
                }
                .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(selected ? Theme.accent : (tint?.opacity(0.3) ?? Theme.line), lineWidth: selected ? 2 : 1)
        }
    }

    /// Small uppercase section label (sidebar groups, snapshot days).
    func sectionLabelStyle() -> some View {
        font(.system(size: 11, weight: .semibold)).tracking(0.6).textCase(.uppercase).foregroundStyle(Theme.textSecondary)
    }
}

/// A colored capsule with a glyph, used for run states.
struct StatusChip: View {
    let text: String
    let symbol: String
    let color: Color

    init(_ text: String, symbol: String, color: Color) {
        self.text = text; self.symbol = symbol; self.color = color
    }

    init(status: RunStatus) {
        self.init(status.shortLabel, symbol: status.glyph, color: status.color)
    }

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(color.opacity(0.14), in: .capsule)
    }
}

/// A rounded square with a tinted symbol: the status card's badge.
struct SymbolBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 72
    var animating = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(color)
            .symbolEffect(.pulse, isActive: animating)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: .rect(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The design's thin progress bar: teal fill on a light track.
struct ProgressBar: View {
    let value: Double
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(Theme.accent).frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}

/// The design's two-tone folder: soft teal fill with a teal outline (orange when missing).
struct FolderGlyph: View {
    var missing = false
    var isFile = false
    var size: CGFloat = 30

    var body: some View {
        let color = missing ? Theme.warning : Theme.accent
        ZStack {
            Image(systemName: isFile ? "doc.fill" : "folder.fill")
                .foregroundStyle(color.opacity(0.18))
            Image(systemName: missing ? "questionmark.folder" : isFile ? "doc" : "folder")
                .foregroundStyle(color)
        }
        .font(.system(size: size * 0.8, weight: .regular))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Flat page background behind the cards.
struct PageBackground: View {
    var body: some View { Theme.canvas.ignoresSafeArea() }
}

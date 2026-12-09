import AppKit
import SwiftUI

/// The acorn shown in the menu bar, one template image per state.
/// Drawn from inline SVG so it needs no asset catalog (the app builds without Xcode).
enum MenuBarGlyph {
    case idle, running, warning, failed

    init(currentRun: BackupRun?, lastRun: BackupRun?) {
        if currentRun != nil { self = .running; return }
        switch lastRun?.status {
        case .partial: self = .warning
        case .failed: self = .failed
        default: self = .idle
        }
    }

    private static let cap = #"<path d="M4.5 10.5Q12 2.5 19.5 10.5Z"/><path d="M12 6.4l.8-3.2"/>"#
    private static let nut = #"<path d="M6.5 10.5c0 5.5 2.6 9.6 5.5 11 2.9-1.4 5.5-5.5 5.5-11"/>"#
    private static let dashedNut = #"<path stroke-dasharray="3 2.2" d="M6.5 10.5c0 5.5 2.6 9.6 5.5 11 2.9-1.4 5.5-5.5 5.5-11"/>"#

    private var svgBody: String {
        switch self {
        case .idle: Self.cap + Self.nut
        case .running: Self.cap + Self.dashedNut
        case .warning: Self.cap + Self.nut + #"<circle cx="19" cy="19" r="3.2" fill="black" stroke="none"/>"#
        case .failed: Self.cap + Self.nut + #"<path d="M17 17l4 4M21 17l-4 4" stroke-width="2"/>"#
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .idle: "S3 Backup"
        case .running: "S3 Backup, backing up"
        case .warning: "S3 Backup, last backup had warnings"
        case .failed: "S3 Backup, last backup failed"
        }
    }

    var image: NSImage {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">"#
            + svgBody + "</svg>"
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage(systemSymbolName: "leaf", accessibilityDescription: nil)!
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        image.accessibilityDescription = accessibilityLabel
        return image
    }
}

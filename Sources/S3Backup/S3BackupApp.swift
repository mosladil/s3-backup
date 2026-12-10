import AppKit
import SwiftUI

@main
struct S3BackupApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var model = AppModel()
    @AppStorage(AppPreferences.showInMenuBarKey, store: AppPreferences.defaults) private var showInMenuBar = true

    var body: some Scene {
        Window("S3 Backup", id: AppPreferences.mainWindowID) {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
                .capturesOpenWindow()
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Back Up Now") { model.startBackup() }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(model.isBusy)
            }
        }

        MenuBarExtra(isInserted: $showInMenuBar) {
            MenuBarView()
                .environment(model)
        } label: {
            let glyph = MenuBarGlyph(currentRun: model.currentRun, lastRun: model.lastRun)
            Image(nsImage: glyph.image)
                .accessibilityLabel(glyph.accessibilityLabel)
                .capturesOpenWindow()
        }
        .menuBarExtraStyle(.window)
    }
}

/// App-level preferences kept in UserDefaults (shared by the App, the delegate and Settings).
enum AppPreferences {
    static let mainWindowID = "main"
    static let showInDockKey = "showInDock"
    static let showInMenuBarKey = "showInMenuBar"

    /// Demo mode keeps its preferences in a suite of its own, so the real ones stay untouched.
    nonisolated(unsafe) static let defaults: UserDefaults =
        DemoMode.isEnabled ? UserDefaults(suiteName: "cz.osladil.S3Backup.demo") ?? .standard : .standard

    static var showInDock: Bool {
        let dock = defaults.object(forKey: showInDockKey) as? Bool ?? true
        let menuBar = defaults.object(forKey: showInMenuBarKey) as? Bool ?? true
        return dock || !menuBar  // never hide both icons
    }

    @MainActor static func applyDockPolicy(activate: Bool = true) {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        if activate { NSApp.activate() }
    }

    /// SwiftUI's `openWindow`, captured from a live view so AppKit code (the delegate) can open the main window.
    @MainActor static var openWindow: OpenWindowAction?

    @MainActor static func showMainWindow() {
        if let openWindow {
            openWindow(id: mainWindowID)
        } else if let window = mainWindows.first {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate()
    }

    @MainActor static var mainWindows: [NSWindow] {
        NSApp.windows.filter { $0.identifier?.rawValue.hasPrefix(mainWindowID) == true }
    }
}

private struct CaptureOpenWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear { AppPreferences.openWindow = openWindow }
    }
}

extension View {
    func capturesOpenWindow() -> some View { modifier(CaptureOpenWindow()) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// In demo mode, the app's own UserDefaults as they were at launch (window frames and the like
    /// that AppKit writes there), put back when the app quits.
    private var savedDefaults: [String: Any]?
    private var hadDefaults = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard DemoMode.isEnabled, let id = Bundle.main.bundleIdentifier else { return }
        savedDefaults = UserDefaults.standard.persistentDomain(forName: id)
        hadDefaults = savedDefaults != nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard DemoMode.isEnabled, let id = Bundle.main.bundleIdentifier else { return }
        if hadDefaults, let savedDefaults {
            UserDefaults.standard.setPersistentDomain(savedDefaults, forName: id)
        } else {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let launchedAsLoginItem = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)

        // Setting the policy explicitly is also needed when launched as a bare SwiftPM binary.
        AppPreferences.applyDockPolicy(activate: !launchedAsLoginItem)

        if launchedAsLoginItem {
            // Start quietly in the background: close the main window SwiftUI opened at launch.
            DispatchQueue.main.async {
                AppPreferences.mainWindows.forEach { $0.close() }
            }
        }
    }

    /// Keep running in the menu bar after the window closes, so scheduled backups still happen.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again (Dock, Finder, Spotlight) with no window shows the main window,
    /// also when the Dock icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            AppPreferences.showMainWindow()
            return false
        }
        return true
    }
}

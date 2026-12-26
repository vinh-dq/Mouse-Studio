import SwiftUI

@main
struct MouseStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @StateObject private var keyboardLock = KeyboardLock.shared

    var body: some Scene {
        Window("Mouse Studio", id: "main") {
            RootView()
                .environmentObject(model)
        }
        .defaultSize(width: 880, height: 760)
        .windowToolbarStyle(.unified)

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(model)
        } label: {
            if keyboardLock.isLocked {
                Image(nsImage: MenuBarIcon.locked)
            } else {
                switch model.status {
                case .running: Image(nsImage: MenuBarIcon.active)
                case .off: Image(nsImage: MenuBarIcon.paused)
                case .needsPermission, .failed: Image(nsImage: MenuBarIcon.attention)
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon. The window is opened from the menu bar icon.
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        shrinkWindowOnce()
        #if DEBUG
        if let gif = ProcessInfo.processInfo.environment["MS_GUIDE_GIF"] { UISnapshot.guide(into: gif) }
        if let dir = ProcessInfo.processInfo.environment["MS_SNAPSHOT_DIR"] { UISnapshot.run(into: dir) }
        if FinderDemo.isActive { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { FinderDemo.run() } }
        #endif
    }

    /// macOS restores the size a window had last time, so a smaller default never reaches people who already had
    /// the app. Once per size, the window is set to the new default; after that their own size is respected.
    private func shrinkWindowOnce() {
        let key = "windowSizeApplied.880x760"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard let window = NSApp.windows.first(where: { $0.title == "Mouse Studio" && $0.isVisible }) else { return }
            // Never taller than the screen allows (a small MacBook screen).
            let room = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
            window.setContentSize(NSSize(width: 880, height: min(760, room - 70)))
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    /// Mouse Studio keeps working from the menu bar after its window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.shutdown() }
    }
}

private struct MenuBarContent: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var keyboardLock = KeyboardLock.shared
    @Environment(\.openWindow) private var openWindow

    /// The app in front, other than Mouse Studio itself; the menu doesn't take focus from it.
    private var frontApp: NSRunningApplication? {
        let app = NSWorkspace.shared.frontmostApplication
        return app?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : app
    }

    var body: some View {
        Toggle("Enable Mouse Studio", isOn: Binding(
            get: { model.store.config.isEnabled },
            set: { model.setEnabled($0) }
        ))
        Text(model.statusTitle)
        Divider()
        Toggle("Reverse Scroll Direction", isOn: model.store.binding(\.wheel.reverseVertical))
        Toggle("Smooth Scrolling", isOn: model.store.binding(\.wheel.smooth))
        Toggle("Lock Built-in Keyboard", isOn: Binding(get: { keyboardLock.isLocked }, set: { _ in keyboardLock.toggle() }))
        if let app = frontApp, let id = app.bundleIdentifier {
            Toggle("Leave \(app.localizedName ?? id) Alone", isOn: Binding(
                get: { model.isExcluded(id) },
                set: { excluded in
                    if excluded { model.addExcludedApp(bundleID: id, name: app.localizedName ?? id) } else { model.removeExcludedApp(id) }
                }
            ))
        }
        Divider()
        Button("Open Mouse Studio…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Copy Recent Mouse Events") { model.copyDiagnostics() }
        Divider()
        Button("Quit Mouse Studio") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

import AppKit

/// Locks the Mac's own keyboard so a keyboard resting on top of it, or a cleaning cloth, can't type anything.
/// External keyboards, the mouse and the trackpad keep working. The lock is never saved: every start is unlocked.
@MainActor
final class KeyboardLock: ObservableObject {
    static let shared = KeyboardLock()

    @Published private(set) var isLocked = false
    /// The last attempt failed because macOS has not allowed Input Monitoring yet.
    @Published private(set) var needsInputMonitoring = false
    /// The last attempt failed because the event tap could not be created (Accessibility is missing).
    @Published private(set) var needsAccessibility = false

    /// The shortcut text shown in notices, kept in step with the settings by `AppModel`.
    var shortcutText = KeyboardLockSettings.defaultShortcut.display

    private let blocker = KeyboardBlocker()
    private static let hintKey = "keyboardLock.hintShown"

    private init() {
        blocker.onStopped = { [weak self] in
            Task { @MainActor in
                guard let self, self.isLocked else { return }
                self.unlock()
                LockHUD.shared.show(symbol: "exclamationmark.triangle", title: String(localized: "Keyboard lock was stopped by macOS"), detail: String(localized: "The built-in keyboard works again."), seconds: 4)
            }
        }
        blocker.onExternalKeyboardLost = { [weak self] in
            Task { @MainActor in
                guard let self, self.isLocked else { return }
                LockHUD.shared.show(
                    symbol: "keyboard.badge.ellipsis",
                    title: String(localized: "External keyboard disconnected"),
                    detail: String(localized: "The built-in keyboard is still locked. Unlock it from the menu bar icon, or lock and unlock your Mac."),
                    seconds: 5)
            }
        }
        // Whatever ends the session (lock screen, sleep, switching user) gives the keyboard back, so a password can be typed.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.unlock() }
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.unlock() }
        }
    }

    func toggle() { isLocked ? unlockWithNotice() : lock() }

    func lock() {
        guard !isLocked else { return }
        guard AXIsProcessTrusted() else {
            needsAccessibility = true
            LockHUD.shared.show(symbol: "lock.slash", title: String(localized: "Allow Accessibility access first"), detail: String(localized: "Open the General tab to allow it."), seconds: 4)
            return
        }
        switch blocker.start() {
        case .started:
            isLocked = true
            needsInputMonitoring = false
            needsAccessibility = false
            let firstTime = !UserDefaults.standard.bool(forKey: Self.hintKey)
            UserDefaults.standard.set(true, forKey: Self.hintKey)
            LockHUD.shared.show(
                symbol: "lock.fill",
                title: String(localized: "Built-in keyboard locked"),
                detail: firstTime ? String(localized: "To unlock: the menu bar icon, \(shortcutText) on an external keyboard, or lock and unlock your Mac.") : String(localized: "\(shortcutText) on an external keyboard unlocks it."),
                seconds: firstTime ? 6 : 2.5)
        case .noInputMonitoring:
            needsInputMonitoring = true
            KeyboardBlocker.requestInputMonitoring()
            LockHUD.shared.show(symbol: "lock.slash", title: String(localized: "Allow Input Monitoring first"), detail: String(localized: "It lets Mouse Studio tell the Mac's keyboard from an external one. Then try again."), seconds: 5)
        case .noAccessibility:
            needsAccessibility = true
            LockHUD.shared.show(symbol: "lock.slash", title: String(localized: "Couldn't lock the keyboard"), detail: String(localized: "Check Accessibility access in System Settings."), seconds: 4)
        }
    }

    func unlock() {
        guard isLocked else { return }
        blocker.stop()
        isLocked = false
    }

    /// Unlock, with a short notice. Used by the user's own actions, not by the system events above.
    func unlockWithNotice() {
        guard isLocked else { return }
        unlock()
        LockHUD.shared.show(symbol: "lock.open.fill", title: String(localized: "Built-in keyboard unlocked"))
    }

    func recheckPermissions() {
        needsInputMonitoring = needsInputMonitoring && !KeyboardBlocker.hasInputMonitoring
        needsAccessibility = needsAccessibility && !AXIsProcessTrusted()
    }

    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") { NSWorkspace.shared.open(url) }
    }

    var diagnostics: String { "locked=\(isLocked) \(blocker.summary)" }
}

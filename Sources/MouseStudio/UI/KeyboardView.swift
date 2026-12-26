import SwiftUI

struct KeyboardView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var lock = KeyboardLock.shared
    /// The shortcut was refused because a finder shortcut already uses it.
    @LocalState private var refused = false

    private var store: ConfigStore { model.store }

    private var shortcut: Binding<KeyCombo?> {
        Binding(
            get: { store.config.keyboardLock.shortcut },
            set: { new in
                guard let new else { return }
                let finder = store.config.windowFinder
                if new == finder.shortcut || new == finder.tabShortcut {
                    refused = true
                } else {
                    refused = false
                    store.update { $0.keyboardLock.shortcut = new }
                }
            }
        )
    }

    var body: some View {
        SettingsPage(title: "Keyboard", subtitle: "Switch off the Mac's own keyboard while you use another.") {
            KeyboardLockGuide(shortcut: store.config.keyboardLock.shortcut.display)
            if lock.needsInputMonitoring {
                InputMonitoringBanner(lock: lock)
            }
            if lock.needsAccessibility {
                ShortcutWarning(text: "Mouse Studio needs Accessibility access to lock the keyboard. Open the General tab to allow it.")
            }

            SettingsGroup(footer: "The keyboard of this Mac is switched off. An external keyboard (cable, Bluetooth or wireless), the mouse and the trackpad keep working. The power button and Touch ID are not affected. The lock is never saved: Mouse Studio always starts unlocked.") {
                HStack(spacing: 14) {
                    IconTile(symbol: lock.isLocked ? "lock.fill" : "keyboard", tint: lock.isLocked ? .orange : .secondary, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Lock Built-in Keyboard").font(.system(size: 16, weight: .semibold))
                        Text(lock.isLocked ? "Locked. Keys of this Mac are ignored." : "Unlocked. The keyboard works normally.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Lock Built-in Keyboard", isOn: Binding(get: { lock.isLocked }, set: { _ in lock.toggle() }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .padding(16)
            }

            SettingsGroup(title: "Shortcut") {
                SettingRow(
                    title: "Lock / unlock",
                    detail: "Works from an external keyboard even while locked. Pressing it on the Mac's own keyboard does nothing once locked."
                ) {
                    HStack(spacing: 8) {
                        KeyRecorder(combo: shortcut, compact: true).frame(width: 170)
                        if store.config.keyboardLock.shortcut != KeyboardLockSettings.defaultShortcut {
                            Button { store.update { $0.keyboardLock.shortcut = KeyboardLockSettings.defaultShortcut } } label: {
                                Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Back to the default shortcut")
                        }
                    }
                }
                if refused {
                    ShortcutWarning(text: "That shortcut already opens the window or tab list. Choose another one.")
                }
            }

            SettingsGroup(title: "How to unlock") {
                HowToRow(symbol: "menubar.arrow.up.rectangle", text: "Click the Mouse Studio icon in the menu bar and switch the lock off.")
                SettingsDivider()
                HowToRow(symbol: "keyboard", text: "Press the shortcut above on an external keyboard.")
                SettingsDivider()
                HowToRow(symbol: "lock.display", text: "Lock the Mac and unlock it again (power button, or close the lid). The keyboard works again straight away, so a password can be typed.")
            }
        }
        .onAppear { lock.recheckPermissions() }
    }
}

private struct HowToRow: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

private struct InputMonitoringBanner: View {
    @ObservedObject var lock: KeyboardLock

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("Allow Input Monitoring").font(.headline)
                Text("macOS needs this to tell the Mac's own keyboard from an external one. Mouse Studio never records what you type.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Allow Access…") { KeyboardBlocker.requestInputMonitoring() }.keyboardShortcut(.defaultAction)
                    Button("Open System Settings") { lock.openInputMonitoringSettings() }
                    Button("Check Again") { lock.recheckPermissions() }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.35)))
    }
}

import Foundation

/// Settings of the built-in keyboard lock. Whether it is locked right now is never saved: the app always starts unlocked.
struct KeyboardLockSettings: Codable, Equatable, Sendable {
    /// Switches the lock on and off. It is the way to unlock from an external keyboard, so there is always one.
    static let defaultShortcut = KeyCombo(keyCode: 37, modifiers: [.control, .option, .command], keyLabel: "L")

    var shortcut = KeyboardLockSettings.defaultShortcut

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shortcut = (try? container.decodeIfPresent(KeyCombo.self, forKey: .shortcut)) ?? Self.defaultShortcut
    }
}

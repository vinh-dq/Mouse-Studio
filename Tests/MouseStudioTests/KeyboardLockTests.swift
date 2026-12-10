import CoreGraphics
import Foundation
import Testing
@testable import MouseStudio

@Suite("Keyboard lock decider")
struct KeyboardLockDeciderTests {
    @Test func blocksAKeyThatJustCameFromTheBuiltInKeyboard() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 10.000)
        let blocked1 = d.shouldBlockKey(keyboardType: 91, at: 10.010)
        #expect(blocked1)
    }

    @Test func letsAnExternalKeyboardThrough() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: false, at: 10.000)
        let blocked2 = d.shouldBlockKey(keyboardType: 46, at: 10.010)
        #expect(!blocked2)
    }

    @Test func learnsTheNumberThenNeedsNoHIDReport() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 91, at: 1.01)
        d.noteHID(isBuiltIn: false, at: 2.0)
        _ = d.shouldBlockKey(keyboardType: 46, at: 2.01)
        // Much later, with no fresh report: the learned numbers decide.
        let blocked3 = d.shouldBlockKey(keyboardType: 91, at: 50)
        #expect(blocked3)
        let blocked4 = d.shouldBlockKey(keyboardType: 46, at: 51)
        #expect(!blocked4)
    }

    @Test func anUnknownKeyWithNoReportPasses() {
        var d = KeyboardLockDecider()
        let blocked5 = d.shouldBlockKey(keyboardType: 91, at: 5)
        #expect(!blocked5)
    }

    @Test func aStaleReportIsIgnored() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        let blocked6 = d.shouldBlockKey(keyboardType: 91, at: 2.0)
        #expect(!blocked6)
    }

    @Test func twoKeyboardsWithTheSameNumberFallBackToTheReport() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 40, at: 1.01)
        d.noteHID(isBuiltIn: false, at: 2.0)
        _ = d.shouldBlockKey(keyboardType: 40, at: 2.01)
        d.noteHID(isBuiltIn: false, at: 3.0)
        let blocked7 = d.shouldBlockKey(keyboardType: 40, at: 3.01)
        #expect(!blocked7)
        d.noteHID(isBuiltIn: true, at: 4.0)
        let blocked8 = d.shouldBlockKey(keyboardType: 40, at: 4.01)
        #expect(blocked8)
    }

    @Test func mediaKeysFollowTheReport() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        let blocked9 = d.shouldBlockSystemKey(at: 1.02)
        #expect(blocked9)
        d.noteHID(isBuiltIn: false, at: 2.0)
        let blocked10 = d.shouldBlockSystemKey(at: 2.02)
        #expect(!blocked10)
        let blocked11 = d.shouldBlockSystemKey(at: 9)
        #expect(!blocked11)
    }

    @Test func aModifierReleaseAlwaysPassesButAPressIsBlocked() {
        var d = KeyboardLockDecider()
        let command = CGEventFlags.maskCommand.rawValue
        d.noteHID(isBuiltIn: true, at: 1.0)
        // Release: the event has no ⌘ while the system still thinks it is down.
        let blocked12 = d.shouldBlockModifierChange(keyboardType: 91, newFlags: 0, currentFlags: command, at: 1.01)
        #expect(!blocked12)
        // Press: the event adds ⌘.
        let blocked13 = d.shouldBlockModifierChange(keyboardType: 91, newFlags: command, currentFlags: 0, at: 1.02)
        #expect(blocked13)
    }

    @Test func countsWhatItBlocked() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 91, at: 1.01)
        _ = d.shouldBlockKey(keyboardType: 91, at: 1.02)
        #expect(d.blockedCount == 2)
    }
}

@Suite("Keyboard lock settings")
struct KeyboardLockSettingsTests {
    @Test func oldFilesGetTheDefaultShortcut() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"schemaVersion":2}"#.utf8))
        #expect(config.keyboardLock.shortcut == KeyboardLockSettings.defaultShortcut)
    }

    @Test func aBrokenShortcutFallsBackToTheDefault() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"keyboardLock":{"shortcut":"nonsense"}}"#.utf8))
        #expect(config.keyboardLock.shortcut == KeyboardLockSettings.defaultShortcut)
    }

    @Test func aChosenShortcutSurvivesSaving() throws {
        var config = AppConfig()
        config.keyboardLock.shortcut = KeyCombo(keyCode: 40, modifiers: [.control, .command], keyLabel: "K")
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(AppConfig.self, from: data).keyboardLock.shortcut.keyLabel == "K")
    }
}

@Suite("Keyboard lock: held keys")
struct KeyboardLockRepeatTests {
    @Test func repeatsOfABlockedKeyAreBlockedEvenWithNoReport() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        let first = d.shouldBlockKey(keyboardType: 91, keyCode: 0, at: 1.01)
        // Seconds later the system repeats the held key: no fresh report, and the number may even be different.
        let again = d.shouldBlockKey(keyboardType: 0, keyCode: 0, isRepeat: true, at: 3.0)
        let andAgain = d.shouldBlockKey(keyboardType: 0, keyCode: 0, isRepeat: true, at: 3.03)
        #expect(first)
        #expect(again)
        #expect(andAgain)
    }

    @Test func repeatsOfAKeyThatPassedPass() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: false, at: 1.0)
        let first = d.shouldBlockKey(keyboardType: 46, keyCode: 0, at: 1.01)
        let again = d.shouldBlockKey(keyboardType: 46, keyCode: 0, isRepeat: true, at: 2.0)
        #expect(!first)
        #expect(!again)
    }

    @Test func letGoThenPressedOnTheOtherKeyboardIsJudgedAgain() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 91, keyCode: 0, at: 1.01)
        d.noteKeyUp(keyCode: 0)
        d.noteHID(isBuiltIn: false, at: 5.0)
        let external = d.shouldBlockKey(keyboardType: 46, keyCode: 0, at: 5.01)
        let repeated = d.shouldBlockKey(keyboardType: 46, keyCode: 0, isRepeat: true, at: 5.5)
        #expect(!external)
        #expect(!repeated)
    }

    @Test func heldMediaKeysFollowTheFirstPress() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        let press = d.shouldBlockSystemKey(mediaKey: 3, isDown: true, isRepeat: false, at: 1.02)
        let held = d.shouldBlockSystemKey(mediaKey: 3, isDown: true, isRepeat: true, at: 2.0)
        let release = d.shouldBlockSystemKey(mediaKey: 3, isDown: false, isRepeat: false, at: 2.5)
        let afterRelease = d.shouldBlockSystemKey(mediaKey: 3, isDown: true, isRepeat: true, at: 2.6)
        #expect(press)
        #expect(held)
        #expect(!release)
        #expect(!afterRelease)
    }
}

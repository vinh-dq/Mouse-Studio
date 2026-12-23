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
        d.noteHID(isBuiltIn: true, isDown: false, at: 4.0)
        d.noteKeyUp(keyCode: 0, at: 4.01)
        d.noteHID(isBuiltIn: false, at: 5.0)
        let external = d.shouldBlockKey(keyboardType: 46, keyCode: 0, at: 5.01)
        let repeated = d.shouldBlockKey(keyboardType: 46, keyCode: 0, isRepeat: true, at: 5.5)
        #expect(!external)
        #expect(!repeated)
    }

    @Test func sameKeyTappedOnTheOtherKeyboardDoesNotUnblockTheHeldOne() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: 1.01) // Mac Q held, blocked
        d.noteHID(isBuiltIn: false, at: 2.0)
        let external = d.shouldBlockKey(keyboardType: 46, keyCode: 12, at: 2.01) // external Q pressed
        d.noteHID(isBuiltIn: false, isDown: false, at: 2.1)
        d.noteKeyUp(keyCode: 12, at: 2.11) // external Q released, Mac Q still held
        let repeated = d.shouldBlockKey(keyboardType: 0, keyCode: 12, isRepeat: true, at: 2.5)
        #expect(!external)
        #expect(repeated)
    }

    /// The reported bug: the system flags the external press as a repeat (the key code is already down), and the release
    /// carries no usable keyboard number.
    @Test func externalPressFlaggedAsRepeatIsJudgedByItsReportAndMacRepeatsStayBlocked() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: 1.01)
        _ = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 1.6)
        d.noteHID(isBuiltIn: false, at: 2.0)
        let external = d.shouldBlockKey(keyboardType: 46, keyCode: 12, isRepeat: true, at: 2.01)
        d.noteHID(isBuiltIn: false, isDown: false, at: 2.1)
        d.noteKeyUp(keyCode: 12, at: 2.11)
        let macRepeat = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 2.5)
        let macRepeat2 = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 2.53)
        #expect(!external)
        #expect(macRepeat)
        #expect(macRepeat2)
    }

    @Test func macRepeatsRightAfterAnExternalPressStayBlocked() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: 1.01)
        d.noteHID(isBuiltIn: false, at: 2.0)
        let external = d.shouldBlockKey(keyboardType: 46, keyCode: 12, isRepeat: true, at: 2.01) // flagged repeat, own report
        let macRepeat = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 2.04) // inside the same 0.15 s
        #expect(!external)
        #expect(macRepeat) // the Mac's repeats carry the Mac's keyboard type, so they stay blocked even while the external key is down
        d.noteHID(isBuiltIn: false, isDown: false, at: 2.1)
        d.noteKeyUp(keyCode: 12, at: 2.11)
        let later = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 2.5)
        #expect(later)
    }

    /// Sequence recorded on a real MacBook (built-in type 91) with an external keyboard (type 46): Mac Q held, external Q
    /// tapped (arrives flagged as a repeat), then macOS re-presses the Mac's Q right after the external release.
    @Test func recordedRealSequenceNeverLetsTheMacKeyThrough() {
        var d = KeyboardLockDecider()
        // Earlier the external keyboard typed a key, so its type is known.
        d.noteHID(isBuiltIn: false, at: 10.0)
        _ = d.shouldBlockKey(keyboardType: 46, keyCode: 49, at: 10.001)
        d.noteHID(isBuiltIn: false, isDown: false, at: 10.1)
        d.noteKeyUp(keyCode: 49, at: 10.101)
        // Mac Q held.
        d.noteHID(isBuiltIn: true, at: 12.0)
        var macResults = [d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: 12.006)]
        for t in [12.5, 12.58, 12.66] { macResults.append(d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: t)) }
        // External Q tapped: its report, then the press flagged as a repeat, then Mac repeats 6 ms later.
        d.noteHID(isBuiltIn: false, at: 12.82)
        let external = d.shouldBlockKey(keyboardType: 46, keyCode: 12, isRepeat: true, at: 12.823)
        for t in [12.829, 12.91, 12.99] { macResults.append(d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: t)) }
        d.noteHID(isBuiltIn: false, isDown: false, at: 13.03)
        d.noteKeyUp(keyCode: 12, at: 13.034)
        // macOS re-presses the Mac's key 45 ms after the release, with no report of its own.
        macResults.append(d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: 13.08))
        for t in [13.16, 13.25, 13.33] { macResults.append(d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: t)) }
        // The external key held for a while: its resent reports must not teach 91 as external either.
        d.noteHID(isBuiltIn: false, at: 14.08)
        _ = d.shouldBlockKey(keyboardType: 46, keyCode: 12, isRepeat: true, at: 14.082)
        macResults.append(d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 14.09))
        d.noteHID(isBuiltIn: false, isDown: false, at: 14.2)
        d.noteKeyUp(keyCode: 12, at: 14.203)
        macResults.append(d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: 14.25))
        #expect(!external)
        #expect(macResults.allSatisfy { $0 })
    }

    @Test func oneWrongReportCannotFlipAKeyboardTypeLearnedManyTimes() {
        var d = KeyboardLockDecider()
        for i in 0..<6 {
            let t = Double(i) * 2
            d.noteHID(isBuiltIn: true, at: t)
            _ = d.shouldBlockKey(keyboardType: 91, keyCode: 33, at: t + 0.01)
            d.noteHID(isBuiltIn: true, isDown: false, at: t + 0.1)
            d.noteKeyUp(keyCode: 33, at: t + 0.11)
        }
        // A stray external report lands just before a Mac press.
        d.noteHID(isBuiltIn: false, at: 20.0)
        let wrongly = d.shouldBlockKey(keyboardType: 91, keyCode: 33, at: 20.01)
        // Later Mac presses with no report at all must still be blocked.
        let noReport = d.shouldBlockKey(keyboardType: 91, keyCode: 30, at: 25.0)
        let repeated = d.shouldBlockKey(keyboardType: 91, keyCode: 30, isRepeat: true, at: 25.5)
        #expect(wrongly)
        #expect(noReport)
        #expect(repeated)
    }

    /// Recorded: a Mac repeat and three external presses land in the same millisecond, the repeat first. The external
    /// keyboard's fresh report must not be used to overrule the repeat's own (Mac) keyboard type.
    @Test func macRepeatInTheSameMomentAsExternalPressesStaysBlocked() {
        var d = KeyboardLockDecider()
        for i in 0..<5 { // learn both types
            let t = Double(i) * 2
            d.noteHID(isBuiltIn: true, at: t); _ = d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: t + 0.01)
            d.noteHID(isBuiltIn: false, at: t + 1); _ = d.shouldBlockKey(keyboardType: 46, keyCode: 33, at: t + 1.01)
        }
        d.noteHID(isBuiltIn: false, at: 20.997)
        let macRepeat = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 20.998)
        let external = d.shouldBlockKey(keyboardType: 46, keyCode: 33, at: 20.998)
        let macRepeatLater = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 21.08)
        #expect(macRepeat)
        #expect(!external)
        #expect(macRepeatLater)
    }

    @Test func externalReleaseWithNoReportDoesNotFreeTheMacKey() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockKey(keyboardType: 91, keyCode: 12, at: 1.01)
        d.noteKeyUp(keyCode: 12, at: 2.0) // origin unknown, nothing passed
        let macRepeat = d.shouldBlockKey(keyboardType: 91, keyCode: 12, isRepeat: true, at: 2.5)
        #expect(macRepeat)
    }

    @Test func sameMediaKeyOnTheOtherKeyboardDoesNotUnblockTheHeldOne() {
        var d = KeyboardLockDecider()
        d.noteHID(isBuiltIn: true, at: 1.0)
        _ = d.shouldBlockSystemKey(mediaKey: 3, isDown: true, isRepeat: false, at: 1.02)
        d.noteHID(isBuiltIn: false, at: 2.0)
        let external = d.shouldBlockSystemKey(mediaKey: 3, isDown: true, isRepeat: false, at: 2.02)
        _ = d.shouldBlockSystemKey(mediaKey: 3, isDown: false, isRepeat: false, at: 2.2)
        let repeated = d.shouldBlockSystemKey(mediaKey: 3, isDown: true, isRepeat: true, at: 2.5)
        #expect(!external)
        #expect(repeated)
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

@Suite("Keyboard lock: modifiers held on the Mac's keyboard")
struct KeyboardLockModifierTests {
    private let shift = CGEventFlags.maskShift.rawValue
    private let command = CGEventFlags.maskCommand.rawValue
    private let control = CGEventFlags.maskControl.rawValue
    private let option = CGEventFlags.maskAlternate.rawValue
    private let fn = CGEventFlags.maskSecondaryFn.rawValue
    private let leftShiftBit: UInt64 = 0x0002
    private let rightShiftBit: UInt64 = 0x0004

    @Test func aShiftClickLosesTheShiftHeldOnTheMac() {
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        #expect(d.strippedFlags(shift | leftShiftBit) == 0)
    }

    @Test func everyModifierIsStripped() {
        let held: [(UInt32, UInt32, UInt64)] = [
            (0x07, 0xE0, control), (0x07, 0xE4, control), (0x07, 0xE1, shift), (0x07, 0xE5, shift), (0x07, 0xE2, option),
            (0x07, 0xE6, option), (0x07, 0xE3, command), (0x07, 0xE7, command), (0x00FF, 0x03, fn), (0xFF01, 0x03, fn),
        ]
        for (page, usage, flag) in held {
            var d = KeyboardLockDecider()
            d.noteModifier(page: page, usage: usage, isBuiltIn: true, isDown: true)
            #expect(d.strippedFlags(flag) == 0, "usage \(usage)")
        }
    }

    @Test func theOtherKeyboardsModifiersStay() {
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        d.noteModifier(page: 0x07, usage: 0xE3, isBuiltIn: false, isDown: true)
        #expect(d.strippedFlags(shift | command) == command)
    }

    @Test func shiftHeldOnBothKeyboardsStays() {
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        d.noteModifier(page: 0x07, usage: 0xE5, isBuiltIn: false, isDown: true)
        #expect(d.strippedFlags(shift | leftShiftBit | rightShiftBit) == shift | rightShiftBit)
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: false, isDown: true)
        #expect(d.strippedFlags(shift | leftShiftBit) == shift | leftShiftBit)
    }

    @Test func lettingGoStopsTheStripping() {
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: false)
        #expect(d.strippedFlags(shift) == shift)
    }

    @Test func aNewLockOrAGoneKeyboardForgetsWhatWasHeld() {
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        d.noteModifier(page: 0x07, usage: 0xE5, isBuiltIn: false, isDown: true)
        d.forgetExternalHeld()
        #expect(d.strippedFlags(shift) == 0)
        d.resetHeld()
        #expect(d.strippedFlags(shift) == shift)
    }

    @Test func aPressTheHardwarePlacedOnTheMacIsBlockedEvenWhenTheSystemAlreadyShowsIt() {
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        let blocked = d.shouldBlockModifierChange(keyboardType: 91, keyCode: 56, newFlags: shift, currentFlags: shift, at: 1)
        #expect(blocked)
    }

    @Test func theReleaseStillPasses() {
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: false)
        let blocked = d.shouldBlockModifierChange(keyboardType: 91, keyCode: 56, newFlags: 0, currentFlags: shift, at: 1)
        #expect(!blocked)
    }
}

@Suite("Keyboard lock: the same modifier on both keyboards")
struct KeyboardLockSharedModifierTests {
    @Test func theOtherKeyboardsReleaseGetsThroughWhileTheMacStillHoldsTheKey() {
        let shift = CGEventFlags.maskShift.rawValue
        var d = KeyboardLockDecider()
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: true, isDown: true)
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: false, isDown: true)
        d.noteModifier(page: 0x07, usage: 0xE1, isBuiltIn: false, isDown: false)
        let blocked = d.shouldBlockModifierChange(keyboardType: 46, keyCode: 56, newFlags: shift, currentFlags: shift, at: 1)
        #expect(!blocked)
        #expect(d.strippedFlags(shift) == 0)
    }
}

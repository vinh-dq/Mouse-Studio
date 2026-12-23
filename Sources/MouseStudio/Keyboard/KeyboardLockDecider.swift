import CoreGraphics
import Foundation

/// Decides whether one key event came from the Mac's own keyboard (and so must be swallowed while locked).
///
/// macOS puts a "keyboard type" number on every key event (91 on this author's MacBook, 46 on an external keyboard), but
/// the number differs between Mac models and layouts, so it can't be written into the app. Instead the app learns it:
/// the HID layer says which physical keyboard just sent a key, and the event that follows carries the number.
/// Pure logic with no system calls, so it can be tested.
struct KeyboardLockDecider {
    /// How recent a HID report must be to count as "the key that just arrived".
    static let window: TimeInterval = 0.15

    struct Source: Equatable {
        var isBuiltIn: Bool
        var time: TimeInterval
    }

    /// How many times each keyboard type was matched to a keyboard by a HID report. Counted, not just remembered, so that a
    /// single wrong report can't flip a type that has been right dozens of times.
    private var builtInSeen = [Int64: Int]()
    private var externalSeen = [Int64: Int]()
    var builtInTypes: Set<Int64> { Set(builtInSeen.keys) }
    var externalTypes: Set<Int64> { Set(externalSeen.keys) }

    /// Which keyboard a type belongs to: only when one side clearly dominates; nil when never seen or truly shared.
    private func side(of type: Int64) -> Bool? {
        let b = builtInSeen[type, default: 0], e = externalSeen[type, default: 0]
        if b > 0 && b >= 4 * e { return true }
        if e > 0 && e >= 4 * b { return false }
        return nil
    }
    private(set) var lastSource: Source?
    /// The most recent HID key *release*, to tell which keyboard a key-up event belongs to.
    /// Time of the HID report that a press was already matched to; a flagged repeat can't claim it a second time.
    private var consumedSourceTime: TimeInterval?
    private(set) var lastUpSource: Source?
    private(set) var blockedCount = 0
    /// Keys whose press was swallowed and that are still held. Holding a key makes macOS repeat it, and a repeat carries
    /// no report of which keyboard it came from, so it follows the decision made for the press.
    private var blockedKeys = Set<Int64>()
    /// Keys whose latest press passed (the other keyboard). Tracked apart from `blockedKeys` so that the same key held on
    /// both keyboards at once keeps the Mac's copy blocked: a pass must never erase a block.
    private var passedKeys = Set<Int64>()
    private var blockedMediaKeys = Set<Int>()
    private var passedMediaKeys = Set<Int>()
    /// The last decisions, for the diagnostics report. Never holds which key it was, only what kind of event and the verdict.
    private(set) var recent: [String] = []

    /// One physical modifier key: its HID identity and the bits it puts into an event's flags.
    private struct ModifierKey {
        let id: UInt64
        let keyCode: Int64
        let flag: UInt64
        /// The left/right bit macOS adds next to `flag`; 0 when there is none.
        let sideFlag: UInt64
    }

    /// Caps Lock is not here: it is a state that stays on after the key is let go, so `KeyboardBlocker` restores it instead.
    private static let modifierKeys: [ModifierKey] = {
        func key(_ page: UInt32, _ usage: UInt32, _ keyCode: Int64, _ flag: CGEventFlags, _ sideFlag: UInt64) -> ModifierKey {
            ModifierKey(id: modifierID(page: page, usage: usage), keyCode: keyCode, flag: flag.rawValue, sideFlag: sideFlag)
        }
        return [
            key(0x07, 0xE0, 59, .maskControl, 0x0001), key(0x07, 0xE4, 62, .maskControl, 0x2000),
            key(0x07, 0xE1, 56, .maskShift, 0x0002), key(0x07, 0xE5, 60, .maskShift, 0x0004),
            key(0x07, 0xE2, 58, .maskAlternate, 0x0020), key(0x07, 0xE6, 61, .maskAlternate, 0x0040),
            key(0x07, 0xE3, 55, .maskCommand, 0x0008), key(0x07, 0xE7, 54, .maskCommand, 0x0010),
            // Fn / Globe, which Apple keyboards report on one of its own two pages.
            key(0x00FF, 0x03, 63, .maskSecondaryFn, 0), key(0xFF01, 0x03, 63, .maskSecondaryFn, 0),
        ]
    }()

    private static func modifierID(page: UInt32, usage: UInt32) -> UInt64 { UInt64(page) << 32 | UInt64(usage) }

    static func isModifier(page: UInt32, usage: UInt32) -> Bool {
        let id = modifierID(page: page, usage: usage)
        return modifierKeys.contains { $0.id == id }
    }

    /// Modifier keys that are held right now, as the hardware reports them.
    private var builtInHeld = Set<UInt64>()
    private var externalHeld = Set<UInt64>()
    /// The modifier the Mac's keyboard pressed, while that is still the latest thing any modifier did.
    private var latestBuiltInPress: UInt64?

    mutating func noteModifier(page: UInt32, usage: UInt32, isBuiltIn: Bool, isDown: Bool) {
        guard Self.isModifier(page: page, usage: usage) else { return }
        let id = Self.modifierID(page: page, usage: usage)
        latestBuiltInPress = isBuiltIn && isDown ? id : nil
        switch (isBuiltIn, isDown) {
        case (true, true): builtInHeld.insert(id)
        case (true, false): builtInHeld.remove(id)
        case (false, true): externalHeld.insert(id)
        case (false, false): externalHeld.remove(id)
        }
    }

    /// Forget what is held: a new lock reads the keyboards again.
    mutating func resetHeld() { builtInHeld = []; externalHeld = []; latestBuiltInPress = nil }
    /// A vanished keyboard never reports its releases.
    mutating func forgetExternalHeld() { externalHeld = [] }

    /// The flags an event should carry while locked: without the modifiers that only the Mac's own keyboard is holding.
    /// Blocking the modifier's own event is not enough, because clicks, scrolls and the other keyboard's keys still carry it.
    func strippedFlags(_ flags: UInt64) -> UInt64 {
        guard !builtInHeld.isEmpty else { return flags }
        var result = flags
        for key in Self.modifierKeys where builtInHeld.contains(key.id) && !externalHeld.contains(key.id) {
            result &= ~key.sideFlag
            let heldElsewhere = Self.modifierKeys.contains { $0.flag == key.flag && externalHeld.contains($0.id) }
            if !heldElsewhere { result &= ~key.flag }
        }
        return result
    }

    private mutating func log(_ line: String) {
        recent.append(line)
        if recent.count > 24 { recent.removeFirst(recent.count - 24) }
    }

    mutating func noteHID(isBuiltIn: Bool, isDown: Bool = true, at time: TimeInterval) {
        if isDown {
            lastSource = Source(isBuiltIn: isBuiltIn, time: time)
        } else {
            lastUpSource = Source(isBuiltIn: isBuiltIn, time: time)
            if lastSource?.isBuiltIn == isBuiltIn { lastSource = nil } // that keyboard's key is let go: its report is spent
        }
    }

    /// The most recent HID report, if it is fresh enough to belong to the event being judged.
    private func freshSource(at time: TimeInterval) -> Source? {
        guard let source = lastSource, time - source.time >= 0, time - source.time < Self.window else { return nil }
        return source
    }

    /// True when a key press must be swallowed. When it can't be told, the key passes: being locked out is worse than a stray key.
    mutating func shouldBlockKey(keyboardType: Int64, keyCode: Int64 = -1, isRepeat: Bool = false, at time: TimeInterval) -> Bool {
        // One HID report belongs to one key event: a later event (the Mac's own repeat, or the re-press macOS sends when
        // the other keyboard's key is let go) must not reuse it, or the Mac's keyboard type gets learned as the external one.
        var source = freshSource(at: time)
        if let s = source, s.time == consumedSourceTime { source = nil }
        let known = side(of: keyboardType)
        if isRepeat {
            // Repeats carry the keyboard type of the key being repeated, so a learned type settles them. A report that
            // happens to be fresh is never used to overrule it: with two keyboards typing at once it can belong to another key.
            if let known {
                if known { blockedCount += 1 }
                log("repeat type=\(keyboardType) learned=\(known ? "builtin" : "external") -> \(known ? "block" : "pass")")
                return known
            }
            if source == nil {
                // Type not learned: the newest press owns the repeat.
                let block = !passedKeys.contains(keyCode) && blockedKeys.contains(keyCode)
                if block { blockedCount += 1 }
                log("repeat type=\(keyboardType) -> \(block ? "block" : "pass")")
                return block
            }
        }
        if let source {
            consumedSourceTime = source.time
            if source.isBuiltIn { builtInSeen[keyboardType, default: 0] += 1 } else { externalSeen[keyboardType, default: 0] += 1 }
        }
        let known2 = side(of: keyboardType)
        let block = known2 ?? source?.isBuiltIn ?? false
        if block {
            blockedCount += 1; blockedKeys.insert(keyCode); passedKeys.remove(keyCode)
        } else {
            passedKeys.insert(keyCode) // a block of the same key still held on the Mac stays in `blockedKeys`
        }
        log("\(isRepeat ? "flagged-repeat" : "press") type=\(keyboardType) report=\(source.map { $0.isBuiltIn ? "builtin" : "external" } ?? "none") learned=\(known2.map { $0 ? "builtin" : "external" } ?? "unknown") -> \(block ? "block" : "pass")")
        return block
    }

    /// A key was let go; the next press of it is judged afresh. The release is matched to its keyboard by the HID release
    /// report. Keyboard type is not used: key-up events don't reliably carry the number of the keyboard that sent them.
    /// When it can't be told, the later (passed) press goes first, so a held, blocked key stays blocked.
    mutating func noteKeyUp(keyCode: Int64, at time: TimeInterval = .infinity) {
        let up = lastUpSource.flatMap { time - $0.time >= 0 && time - $0.time < Self.window ? $0 : nil }
        let removed: String
        if let up, up.isBuiltIn {
            blockedKeys.remove(keyCode); removed = "blocked(builtin report)"
        } else if let up, !up.isBuiltIn {
            passedKeys.remove(keyCode); removed = "passed(external report)"
        } else if passedKeys.remove(keyCode) != nil {
            removed = "passed(no report)"
        } else {
            // Unknown origin and nothing passed: leave the block. A stale block is harmless (every new press is judged afresh),
            // while clearing it could let the Mac's still-held key repeat through.
            removed = "nothing"
        }
        log("keyup -> cleared \(removed)")
    }

    /// Media keys (brightness, volume…) carry no keyboard type, so only the HID report can say where they came from.
    mutating func shouldBlockSystemKey(mediaKey: Int = -1, isDown: Bool = true, isRepeat: Bool = false, at time: TimeInterval) -> Bool {
        if !isDown {
            if passedMediaKeys.remove(mediaKey) == nil { blockedMediaKeys.remove(mediaKey) }
            return false
        }
        if isRepeat {
            let block = !passedMediaKeys.contains(mediaKey) && blockedMediaKeys.contains(mediaKey)
            if block { blockedCount += 1 }
            return block
        }
        let block = freshSource(at: time)?.isBuiltIn ?? false
        if block {
            blockedCount += 1; blockedMediaKeys.insert(mediaKey); passedMediaKeys.remove(mediaKey)
        } else {
            passedMediaKeys.insert(mediaKey)
        }
        return block
    }

    /// Modifier keys: a press is swallowed like any key, but a release always passes so that a modifier held down while
    /// the lock was switched on (⌃⌥⌘ of the shortcut) can't stay "stuck" for the apps.
    mutating func shouldBlockModifierChange(keyboardType: Int64, keyCode: Int64 = -1, newFlags: UInt64, currentFlags: UInt64, at time: TimeInterval) -> Bool {
        let mask = Self.modifierMask
        // The hardware just reported this very key going down on the Mac's keyboard: no guessing needed. Only just after the
        // press, because the other keyboard letting go of the same key must get through (the flags are cleaned anyway).
        let pressedHere = Self.modifierKeys.contains {
            $0.keyCode == keyCode && newFlags & $0.flag != 0 && $0.id == latestBuiltInPress && !externalHeld.contains($0.id)
        }
        if pressedHere {
            _ = shouldBlockKey(keyboardType: keyboardType, at: time) // still learn this keyboard's number
            return true
        }
        let isRelease = (newFlags & mask) & ~(currentFlags & mask) == 0
        if isRelease { return false }
        return shouldBlockKey(keyboardType: keyboardType, at: time)
    }

    static let modifierMask: UInt64 = CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
        | CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskCommand.rawValue | CGEventFlags.maskSecondaryFn.rawValue
        | CGEventFlags.maskAlphaShift.rawValue

    var summary: String {
        "built-in types \(builtInTypes.sorted()), external types \(externalTypes.sorted()), blocked \(blockedCount)\n  recent: " + recent.joined(separator: "\n          ")
    }
}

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

    private(set) var builtInTypes = Set<Int64>()
    private(set) var externalTypes = Set<Int64>()
    private(set) var lastSource: Source?
    private(set) var blockedCount = 0
    /// Keys whose press was swallowed and that are still held. Holding a key makes macOS repeat it, and a repeat carries
    /// no report of which keyboard it came from, so it follows the decision made for the press.
    private var blockedKeys = Set<Int64>()
    private var blockedMediaKeys = Set<Int>()
    /// The last decisions, for the diagnostics report. Never holds which key it was, only what kind of event and the verdict.
    private(set) var recent: [String] = []

    private mutating func log(_ line: String) {
        recent.append(line)
        if recent.count > 24 { recent.removeFirst(recent.count - 24) }
    }

    mutating func noteHID(isBuiltIn: Bool, at time: TimeInterval) {
        lastSource = Source(isBuiltIn: isBuiltIn, time: time)
    }

    /// The most recent HID report, if it is fresh enough to belong to the event being judged.
    private func freshSource(at time: TimeInterval) -> Source? {
        guard let source = lastSource, time - source.time >= 0, time - source.time < Self.window else { return nil }
        return source
    }

    /// True when a key press must be swallowed. When it can't be told, the key passes: being locked out is worse than a stray key.
    mutating func shouldBlockKey(keyboardType: Int64, keyCode: Int64 = -1, isRepeat: Bool = false, at time: TimeInterval) -> Bool {
        if isRepeat {
            let block = blockedKeys.contains(keyCode)
            if block { blockedCount += 1 }
            log("repeat type=\(keyboardType) -> \(block ? "block" : "pass")")
            return block
        }
        let source = freshSource(at: time)
        if let source {
            if source.isBuiltIn { builtInTypes.insert(keyboardType) } else { externalTypes.insert(keyboardType) }
        }
        let known: Bool?
        switch (builtInTypes.contains(keyboardType), externalTypes.contains(keyboardType)) {
        case (true, false): known = true
        case (false, true): known = false
        default: known = nil // never seen, or both keyboards use the same number
        }
        let block = known ?? source?.isBuiltIn ?? false
        if block { blockedCount += 1; blockedKeys.insert(keyCode) } else { blockedKeys.remove(keyCode) }
        log("press type=\(keyboardType) report=\(source.map { $0.isBuiltIn ? "builtin" : "external" } ?? "none") learned=\(known.map { $0 ? "builtin" : "external" } ?? "unknown") -> \(block ? "block" : "pass")")
        return block
    }

    /// A key was let go; the next press of it is judged afresh.
    mutating func noteKeyUp(keyCode: Int64) { blockedKeys.remove(keyCode) }

    /// Media keys (brightness, volume…) carry no keyboard type, so only the HID report can say where they came from.
    mutating func shouldBlockSystemKey(mediaKey: Int = -1, isDown: Bool = true, isRepeat: Bool = false, at time: TimeInterval) -> Bool {
        if !isDown {
            blockedMediaKeys.remove(mediaKey)
            return false
        }
        if isRepeat {
            let block = blockedMediaKeys.contains(mediaKey)
            if block { blockedCount += 1 }
            return block
        }
        let block = freshSource(at: time)?.isBuiltIn ?? false
        if block { blockedCount += 1; blockedMediaKeys.insert(mediaKey) } else { blockedMediaKeys.remove(mediaKey) }
        return block
    }

    /// Modifier keys: a press is swallowed like any key, but a release always passes so that a modifier held down while
    /// the lock was switched on (⌃⌥⌘ of the shortcut) can't stay "stuck" for the apps.
    mutating func shouldBlockModifierChange(keyboardType: Int64, newFlags: UInt64, currentFlags: UInt64, at time: TimeInterval) -> Bool {
        let mask = Self.modifierMask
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

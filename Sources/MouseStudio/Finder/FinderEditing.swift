import AppKit

/// Editing the typed text the way a text field does. The search line is drawn by us (the panel has no text field), so
/// the usual keys are followed here. Pure, so it is unit-tested without a keyboard.
enum FinderEditing {
    enum Command: Equatable {
        case selectAll, copy, cut, paste
        case deleteCharacter, deleteWord, clearAll
        /// ⌦: there is nothing after the caret, so it only erases a selection.
        case deleteForward
    }

    /// The modifiers meant for this key. The key being held to keep the list open is not one of them (or every ⌫ would
    /// be ⌥⌫, and typing with ⌘ or ⌃ held would do nothing); the other key of the same kind still counts.
    static func modifiers(_ flags: NSEvent.ModifierFlags, holding key: FinderKey?) -> NSEvent.ModifierFlags {
        var result = flags.intersection(.deviceIndependentFlagsMask)
        guard let key, UInt64(flags.rawValue) & key.familyBits == key.deviceBit else { return result }
        result.remove(NSEvent.ModifierFlags(rawValue: UInt(key.flag)))
        return result
    }

    /// `characters` are the event's characters ignoring modifiers; `modifiers` come from `modifiers(_:holding:)`.
    static func command(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> Command? {
        let command = modifiers.contains(.command)
        switch keyCode {
        case 51: return command ? .clearAll : modifiers.contains(.option) ? .deleteWord : .deleteCharacter
        case 117: return .deleteForward
        default: break
        }
        guard command, modifiers.isDisjoint(with: [.option, .control, .shift]) else { return nil }
        switch characters?.lowercased() {
        case "a": return .selectAll
        case "c": return .copy
        case "x": return .cut
        case "v": return .paste
        default: return nil
        }
    }

    /// What is left after ⌥⌫: the last word goes, with any spaces or punctuation after it.
    static func deletingLastWord(_ text: String) -> String {
        var cut = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .reverse, .substringNotRequired]) { _, range, _, stop in
            cut = range.lowerBound
            stop = true
        }
        return String(text[..<cut])
    }

    /// Clipboard text as one search line.
    static func pasted(_ text: String) -> String {
        let line = text.components(separatedBy: CharacterSet.newlines.union(.controlCharacters))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(line.prefix(100))
    }
}

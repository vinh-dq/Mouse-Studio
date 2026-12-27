import Foundation

/// A desktop being added or removed, as the list shows it: at once, while macOS still has to be asked. It is kept until the
/// list closes, or taken back if macOS did not do it.
struct DesktopEdit: Equatable {
    enum Kind: Equatable {
        /// `known` are the desktops there were: one that isn't among them is the new one.
        case add(display: Int, known: Set<Int>)
        /// The windows go to `target`.
        case remove(SpaceKey, target: SpaceKey)
    }

    /// Below zero, so that it is no desktop's id. A new desktop goes by it until, and also once, it is there: its screen
    /// and its column are the same views all along.
    let id: Int
    let kind: Kind

    /// The desktops as they will be. Also tells which desktop each added one turned out to be; `made` are those known
    /// already.
    static func apply(_ edits: [DesktopEdit], to layout: [[SpaceColumnInfo]], made: [Int: SpaceKey] = [:]) -> (layout: [[SpaceColumnInfo]], real: [Int: SpaceKey]) {
        var result = layout, real = made
        for edit in edits {
            switch edit.kind {
            case .add(let display, let known):
                guard result.indices.contains(display) else { continue }
                if let key = made[edit.id] {
                    // Not there any more: removed again since, so nothing stands for it.
                    // On any display: it can have been taken to another.
                    for place in result.indices {
                        if let index = result[place].firstIndex(where: { $0.key.id == key.id }) { result[place][index].alias = edit.id }
                    }
                } else if let index = result[display].firstIndex(where: { new in
                    !known.contains(new.key.id) && new.alias == nil && !real.values.contains { $0.id == new.key.id }
                }) {
                    result[display][index].alias = edit.id
                    real[edit.id] = result[display][index].key
                } else {
                    let key = SpaceKey(display: result[display].last?.key.display ?? display + 1, id: edit.id)
                    result[display].append(SpaceColumnInfo(key: key, number: 0, isVisible: false))
                }
            case .remove(let key, let target):
                let gone = real[key.id]?.id ?? key.id
                for display in result.indices {
                    let wasVisible = result[display].contains { $0.key.id == gone && $0.isVisible }
                    result[display].removeAll { $0.key.id == gone }
                    // Standing on it, you are taken along with the windows.
                    if wasVisible, let index = result[display].firstIndex(where: { $0.key.id == target.id }) {
                        let now = result[display][index]
                        result[display][index] = SpaceColumnInfo(key: now.key, number: now.number, isVisible: true, alias: now.alias)
                    }
                }
            }
        }
        // Each display's desktops are numbered from left to right, apps that fill the screen left out.
        for display in result.indices {
            var number = 0
            for index in result[display].indices where result[display][index].number != nil {
                number += 1
                let now = result[display][index]
                result[display][index] = SpaceColumnInfo(key: now.key, number: number, isVisible: now.isVisible, alias: now.alias)
            }
        }
        return (result, real)
    }

    /// Where the windows of a removed desktop belong: on the desktop to its left, or for the first one to its right. An app
    /// that fills the screen takes no windows and is passed over.
    static func neighbour(of id: Int, in row: [SpaceColumnInfo]) -> SpaceColumnInfo? {
        guard let place = row.firstIndex(where: { $0.key.id == id }) else { return nil }
        return row[..<place].last { $0.number != nil } ?? row[(place + 1)...].first { $0.number != nil }
    }
}

import AppKit
import CoreGraphics
import Foundation

/// Which desktop (Space) and display a window is on, as a short label such as "Desktop 2" or "Full screen".
/// A desktop (Space) on one display; the id is the one the window server gives it.
struct SpaceKey: Hashable, Sendable {
    let display: Int
    let id: Int
}

/// One desktop in Mission Control's order.
struct SpaceColumnInfo: Sendable {
    let key: SpaceKey
    /// 1, 2, 3… for a desktop; nil for an app that is full screen.
    let number: Int?
    /// The desktop this display is showing now.
    let isVisible: Bool
    /// Stands for this desktop in views, when it was shown before it was there (see `DesktopEdit`).
    var alias: Int?
}

/// A display as the user knows it: its name, and whether it is the Mac's own screen or one plugged in.
struct DisplayInfo: Sendable {
    let name: String
    let isBuiltIn: Bool
    let id: CGDirectDisplayID

    /// The display the pointer is on, which is where the popup opens.
    static var underPointer: CGDirectDisplayID? {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        return (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

enum WindowSpaces {
    /// The displays in the same order as `layout()`. An entry is nil when the screen can't be identified.
    static func displays() -> [DisplayInfo?] {
        guard let connection = SkyLight.mainConnection?(),
              let displays = SkyLight.copyDisplaySpaces?(connection)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        let screens: [(uuid: String, id: CGDirectDisplayID, name: String)] = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            return ((CFUUIDCreateString(nil, uuid) as String).lowercased(), id, screen.localizedName)
        }
        return displays.map { display in
            let identifier = (display["Display Identifier"] as? String)?.lowercased()
            let match = identifier == "main"
                ? screens.first { $0.id == CGMainDisplayID() }
                : screens.first { $0.uuid == identifier }
            return match.map { DisplayInfo(name: $0.name, isBuiltIn: CGDisplayIsBuiltin($0.id) != 0, id: $0.id) }
        }
    }

    /// What is known about where one window is, found in a single pass.
    struct Resolved {
        /// "Desktop 2", "Full screen", "All desktops"; nil when there is one desktop on one display (it would say nothing).
        var label: String?
        /// The desktop it is on; nil when it is on none (minimized) or on all of them.
        var key: SpaceKey?
        /// On no desktop at all, as a minimized window is.
        var isOnNone = false
    }

    /// Where each window is. Empty when macOS doesn't offer the information.
    static func resolve(_ windowIDs: [CGWindowID]) -> [CGWindowID: Resolved] {
        guard !windowIDs.isEmpty,
              let connection = SkyLight.mainConnection?(),
              let spacesForWindows = SkyLight.copySpacesForWindows else { return [:] }
        let layout = layout()
        var byID: [Int: SpaceColumnInfo] = [:]
        for column in layout.flatMap({ $0 }) { byID[column.key.id] = column }
        guard !byID.isEmpty else { return [:] }
        let desktops = byID.values.filter { $0.number != nil }.count
        let labelled = desktops > 1 || layout.count > 1

        var result: [CGWindowID: Resolved] = [:]
        for windowID in windowIDs {
            let ids = spacesForWindows(connection, 7, [Int(windowID)] as CFArray)?.takeRetainedValue() as? [Int] ?? []
            var entry = Resolved()
            if ids.count > 1 {
                entry.label = labelled ? String(localized: "All desktops") : nil
            } else if let column = ids.first.flatMap({ byID[$0] }) {
                entry.key = column.key
                entry.label = labelled ? label(column, displayCount: layout.count) : nil
            } else if ids.isEmpty {
                entry.isOnNone = true
            }
            result[windowID] = entry
        }
        return result
    }

    /// Labels for the given windows (see `Resolved.label`).
    static func labels(for windowIDs: [CGWindowID]) -> [CGWindowID: String] {
        resolve(windowIDs).compactMapValues(\.label)
    }

    private static func label(_ column: SpaceColumnInfo, displayCount: Int) -> String {
        let name = column.number.map { String(localized: "Desktop \($0)") } ?? String(localized: "Full screen")
        return displayCount > 1 ? name + " · " + String(localized: "Display \(column.key.display)") : name
    }

    // MARK: Overview

    /// The desktops of every display, each display's in the order Mission Control shows them. Empty when macOS
    /// doesn't offer the information.
    static func layout() -> [[SpaceColumnInfo]] {
        guard let connection = SkyLight.mainConnection?(),
              let displays = SkyLight.copyDisplaySpaces?(connection)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return displays.enumerated().map { displayIndex, display in
            let current = (display["Current Space"] as? [String: Any]).flatMap { $0["ManagedSpaceID"] as? Int ?? $0["id64"] as? Int }
            var desktop = 0
            return (display["Spaces"] as? [[String: Any]] ?? []).compactMap { space in
                guard let id = space["ManagedSpaceID"] as? Int ?? space["id64"] as? Int else { return nil }
                var number: Int?
                if (space["type"] as? Int ?? 0) == 0 {
                    desktop += 1
                    number = desktop
                }
                return SpaceColumnInfo(key: SpaceKey(display: displayIndex + 1, id: id), number: number, isVisible: id == current)
            }
        }
    }

    /// The desktop each window is on. A window shown on every desktop, or on none, is left out.
    static func spaces(for windowIDs: [CGWindowID]) -> [CGWindowID: SpaceKey] {
        resolve(windowIDs).compactMapValues(\.key)
    }

    /// Makes the desktop this window is on the one its display shows. After this the app lists the window like any
    /// other, so it can be raised without knowing its Accessibility element beforehand. False when the window is on
    /// no desktop or on all of them, or macOS doesn't offer the call.
    static func show(desktopOf windowID: CGWindowID) -> Bool {
        guard let connection = SkyLight.mainConnection?(),
              let spacesForWindows = SkyLight.copySpacesForWindows,
              let setSpace = SkyLight.setCurrentSpace,
              let displays = SkyLight.copyDisplaySpaces?(connection)?.takeRetainedValue() as? [[String: Any]],
              let ids = spacesForWindows(connection, 7, [Int(windowID)] as CFArray)?.takeRetainedValue() as? [Int],
              ids.count == 1, let target = ids.first else { return false }
        for display in displays {
            guard let spaces = display["Spaces"] as? [[String: Any]],
                  spaces.contains(where: { ($0["ManagedSpaceID"] as? Int ?? $0["id64"] as? Int) == target }),
                  let uuid = display["Display Identifier"] as? String else { continue }
            setSpace(connection, uuid as CFString, target)
            return true
        }
        return false
    }

    /// More than one desktop (or display) to show; with one there is nothing to look over.
    static var hasSeveralSpaces: Bool {
        layout().reduce(0) { $0 + $1.count } > 1
    }
}

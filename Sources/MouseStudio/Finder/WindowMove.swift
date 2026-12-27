import CoreGraphics
import Foundation

/// Why a window could not be taken to another desktop.
enum WindowMoveFailure: Error, Equatable {
    case unsupported
    /// "Move left/right a space" is switched off in System Settings.
    case shortcutsOff
    case fullScreen
    case minimizedOrHidden
    case onAllDesktops
    case didNotMove

    var message: String {
        switch self {
        case .unsupported: String(localized: "This version of macOS doesn’t let windows be moved between desktops.")
        case .shortcutsOff: String(localized: "Turn on “Move left a space” and “Move right a space” in System Settings → Keyboard → Keyboard Shortcuts → Mission Control.")
        case .fullScreen: String(localized: "Full screen windows stay where they are.")
        case .minimizedOrHidden: String(localized: "Show a minimized or hidden window before moving it.")
        case .onAllDesktops: String(localized: "This window is already on every desktop.")
        case .didNotMove: String(localized: "The window couldn’t be moved.")
        }
    }
}

/// What moving a window needs from macOS; replaced in tests.
protocol DesktopSystem {
    func layout() -> [[SpaceColumnInfo]]
    /// The ids of the desktops the window is on.
    func spaces(of windowID: CGWindowID) -> [Int]
    var canHold: Bool { get }
    var arrowShortcutsOn: Bool { get }
    /// Has the Dock hold the window, as one being dragged: it then comes along when the desktop changes.
    func hold(_ windowID: CGWindowID)
    func release(_ windowID: CGWindowID)
    /// The "Move left/right a space" shortcut.
    func pressArrow(right: Bool)
    /// A change of desktop without the slide. False when it can't be done. It does not carry a held window.
    func flick(right: Bool) -> Bool
    /// Puts all of an app's windows on a desktop; space 0 ends that, leaving them there.
    func assign(pid: pid_t, space: Int) -> Bool
    /// Desktop shortcuts act on the display under the pointer: brings it there, and returns what puts it back.
    func point(toDisplay index: Int) -> () -> Void
    /// Brings the pointer back to that display if it has strayed since.
    func stay(onDisplay index: Int)
    /// Sets the window down on another display, on the desktop that display is showing.
    func carry(_ item: WindowItem, toDisplay index: Int) -> Bool
    /// Holds a still picture over that display, so that what happens to its desktops isn't seen; returns once it is up.
    func cover(display index: Int)
    func uncover()
    func pause(_ seconds: TimeInterval)
}

/// Takes one window to another desktop. It waits on the window server, so it is run off the main thread.
///
/// An app with only the one window is assigned to the desktop, which shows nothing on screen. Otherwise the window is
/// held by the Dock while the desktop is changed one step at a time (for another display, both are turned to the right
/// desktops and the window is set down there), and then you are brought back where you were. Meanwhile a picture of
/// the screen covers the desktops changing.
struct WindowMover {
    let system: DesktopSystem

    /// `onlyWindow`: the app has no other window, so moving the whole app moves just this one.
    func move(_ item: WindowItem, to target: SpaceKey, onlyWindow: Bool) throws(WindowMoveFailure) {
        guard let windowID = item.windowID else { throw .didNotMove }
        var on = system.spaces(of: windowID)
        if on.count > 1 { throw .onAllDesktops }
        guard var sourceID = on.first else { throw .minimizedOrHidden }
        let layout = system.layout()
        guard var source = place(of: sourceID, in: layout), let goal = place(of: target.id, in: layout) else { throw .didNotMove }
        if source.column.number == nil || goal.column.number == nil { throw .fullScreen }
        if sourceID == target.id { return }

        // Assigning reaches any desktop of any display, shown or not, and nothing moves on screen.
        if onlyWindow, system.assign(pid: item.pid, space: target.id) {
            let moved = arrived(windowID, at: target.id)
            // Ended at once, so windows the app opens later come up where you are.
            _ = system.assign(pid: item.pid, space: 0)
            if moved { return }
            // A busy Mac can be late: go by where the window is now.
            on = system.spaces(of: windowID)
            if on == [target.id] { return }
            guard on.count == 1, let now = place(of: on[0], in: layout) else { throw .didNotMove }
            (sourceID, source) = (on[0], now)
        }

        if source.display == goal.display {
            try hold(windowID, from: sourceID, to: target.id, display: source.display)
        } else {
            try carry(item, windowID, from: sourceID, on: source.display, to: target.id, on: goal.display)
        }
    }

    /// Shows that desktop, and stays there. False when it can't be reached.
    func open(_ target: SpaceKey) -> Bool {
        guard let goal = place(of: target.id, in: system.layout()) else { return false }
        if goal.column.isVisible { return true }
        let putPointerBack = system.point(toDisplay: goal.display)
        defer { putPointerBack() }
        return travel(to: target.id, display: goal.display, settles: false)
    }

    /// The desktop each display is showing.
    func showing() -> [Int?] {
        system.layout().map { $0.first(where: \.isVisible)?.key.id }
    }

    /// Turns any display that shows another desktop than in `before` back to it. Now and then macOS slips a desktop
    /// on by itself a moment after a move, when everything had already looked right.
    func bringBack(_ before: [Int?]) {
        for (display, now) in showing().enumerated() where before.indices.contains(display) {
            guard let origin = before[display], now != origin else { continue }
            let putPointerBack = system.point(toDisplay: display)
            defer { putPointerBack() }
            goBack(to: origin, display: display)
        }
    }

    private func checkHolding() throws(WindowMoveFailure) {
        guard system.canHold else { throw .unsupported }
        guard system.arrowShortcutsOn else { throw .shortcutsOff }
    }

    /// To another display. A window can only be set down on the desktop a display is showing, and only while it is on
    /// screen itself: so each display is first turned to where it is needed, and turned back afterwards.
    private func carry(_ item: WindowItem, _ windowID: CGWindowID, from sourceID: Int, on display: Int,
                       to targetID: Int, on other: Int) throws(WindowMoveFailure) {
        guard let origin = visible(on: display), let otherOrigin = visible(on: other) else { throw .didNotMove }
        let turnsSource = origin != sourceID, turnsOther = otherOrigin != targetID
        if turnsSource || turnsOther, !system.arrowShortcutsOn { throw .shortcutsOff }
        if turnsSource { system.cover(display: display) }
        if turnsOther { system.cover(display: other) }
        var putPointerBack: [() -> Void] = []
        defer {
            putPointerBack.reversed().forEach { $0() }
            system.uncover()
        }
        func turn(_ display: Int, to id: Int) -> Bool {
            putPointerBack.append(system.point(toDisplay: display))
            return travel(to: id, display: display)
        }

        let ready = (!turnsSource || turn(display, to: sourceID)) && (!turnsOther || turn(other, to: targetID))
        var carried = false
        if ready {
            if turnsSource || turnsOther { system.pause(0.15) }
            carried = system.carry(item, toDisplay: other) && arrived(windowID, at: targetID)
        }
        if turnsOther { putPointerBack.append(system.point(toDisplay: other)); goBack(to: otherOrigin, display: other) }
        if turnsSource { putPointerBack.append(system.point(toDisplay: display)); goBack(to: origin, display: display) }
        guard carried else { throw .didNotMove }
    }

    /// Between two desktops of one display, with the Dock holding the window.
    private func hold(_ windowID: CGWindowID, from sourceID: Int, to targetID: Int, display: Int) throws(WindowMoveFailure) {
        try checkHolding()
        guard let origin = visible(on: display) else { throw .didNotMove }
        system.cover(display: display)
        let putPointerBack = system.point(toDisplay: display)
        defer {
            putPointerBack()
            system.uncover()
        }

        var reached = travel(to: sourceID, display: display)
        if reached {
            // The slide away from where you were must be over before the Dock takes the window.
            if origin != sourceID { system.pause(0.15) }
            system.hold(windowID)
            system.pause(0.03)
            reached = carryHeld(to: targetID, display: display)
            // Stopped part of the way: the window goes back rather than being left on a desktop in between.
            if !reached { _ = carryHeld(to: sourceID, display: display) }
            system.release(windowID)
            system.pause(0.05)
        }
        goBack(to: origin, display: display)
        guard reached, arrived(windowID, at: targetID) else { throw .didNotMove }
    }

    private func visible(on display: Int) -> Int? {
        let layout = system.layout()
        return layout.indices.contains(display) ? layout[display].first(where: \.isVisible)?.key.id : nil
    }

    private func place(of id: Int, in layout: [[SpaceColumnInfo]]) -> (display: Int, column: SpaceColumnInfo)? {
        for (display, columns) in layout.enumerated() {
            if let column = columns.first(where: { $0.key.id == id }) { return (display, column) }
        }
        return nil
    }

    /// The next desktop on the way from the one showing to `target`; nil when there (or lost).
    private func nextStep(to target: Int, display: Int) -> (id: Int, right: Bool)? {
        let layout = system.layout()
        guard layout.indices.contains(display),
              let now = layout[display].firstIndex(where: \.isVisible),
              let goal = layout[display].firstIndex(where: { $0.key.id == target }), now != goal else { return nil }
        let right = goal > now
        return (layout[display][now + (right ? 1 : -1)].key.id, right)
    }

    private func isShowing(_ id: Int, display: Int) -> Bool {
        let layout = system.layout()
        return layout.indices.contains(display) && layout[display].first(where: \.isVisible)?.key.id == id
    }

    /// Changes desktop with empty hands, without the slide where possible. `settles`: another change comes straight after.
    private func travel(to target: Int, display: Int, settles: Bool = true) -> Bool {
        var ignored = 0
        // More tries than there are desktops, for a late swipe that steps past.
        for _ in 0..<24 {
            guard let step = nextStep(to: target, display: display) else { break }
            system.stay(onDisplay: display)
            var stepped = system.flick(right: step.right) && wait(0.5, until: { isShowing(step.id, display: display) })
            if !stepped, let again = nextStep(to: target, display: display) {
                system.pressArrow(right: again.right)
                stepped = wait(1.2, until: { isShowing(again.id, display: display) })
            }
            ignored = stepped ? 0 : ignored + 1
            if ignored >= 3 { break }
            if !settles, isShowing(target, display: display) { return true }
            // macOS drops a change asked for while the last one is still being made.
            system.pause(0.05)
        }
        return isShowing(target, display: display)
    }

    /// Brings you back where you were, and looks once more: a change of desktop can still be on its way.
    private func goBack(to origin: Int, display: Int) {
        _ = travel(to: origin, display: display)
        system.pause(0.2)
        if !isShowing(origin, display: display) { _ = travel(to: origin, display: display) }
    }

    /// One shortcut press for each desktop: macOS ignores a press made while the last one is still sliding, so a press
    /// that did nothing is made once more.
    private func carryHeld(to target: Int, display: Int) -> Bool {
        var ignored = 0
        for _ in 0..<24 {
            guard let step = nextStep(to: target, display: display) else { break }
            system.stay(onDisplay: display)
            system.pressArrow(right: step.right)
            if wait(1.2, until: { isShowing(step.id, display: display) }) {
                ignored = 0
            } else {
                ignored += 1
                if ignored >= 2 { return false }
            }
            system.pause(0.03)
        }
        return isShowing(target, display: display)
    }

    private func arrived(_ windowID: CGWindowID, at target: Int) -> Bool {
        wait(0.6) { system.spaces(of: windowID) == [target] }
    }

    private func wait(_ limit: TimeInterval, until done: () -> Bool) -> Bool {
        let tick = 0.01
        for _ in 0..<Int(limit / tick) {
            if done() { return true }
            system.pause(tick)
        }
        return done()
    }
}

import AppKit
import ApplicationServices

/// `DesktopSystem` as this Mac does it, with window-server calls that have no public equivalent.
struct MacDesktopSystem: DesktopSystem {
    /// The displays in the order of `layout()`, read on the main thread before the move (the screens are AppKit's).
    let displays: [CGDirectDisplayID?]

    /// Moving windows was tried on macOS 27 only; on other versions dragging a card is not offered.
    static var isSupported: Bool {
        guard #available(macOS 27, *) else { return false }
        return SkyLight.dragWindow != nil && SkyLight.mainConnection != nil && SkyLight.copySpacesForWindows != nil
    }

    /// The symbolic hotkeys "Move left a space" and "Move right a space".
    private static let leftHotKey: UInt32 = 79
    private static let rightHotKey: UInt32 = 81

    func layout() -> [[SpaceColumnInfo]] { WindowSpaces.layout() }

    func spaces(of windowID: CGWindowID) -> [Int] {
        guard let connection = SkyLight.mainConnection?(), let call = SkyLight.copySpacesForWindows else { return [] }
        return call(connection, 7, [Int(windowID)] as CFArray)?.takeRetainedValue() as? [Int] ?? []
    }

    var canHold: Bool { Self.isSupported }

    var arrowShortcutsOn: Bool {
        guard let enabled = SkyLight.hotKeyEnabled else { return false }
        return enabled(Self.leftHotKey) && enabled(Self.rightHotKey)
    }

    func hold(_ windowID: CGWindowID) { SkyLight.dragWindow?(1, windowID) }
    func release(_ windowID: CGWindowID) { SkyLight.dragWindow?(2, windowID) }

    func pressArrow(right: Bool) {
        var character: UInt16 = 0, keyCode: UInt16 = 0
        var modifiers: UInt32 = 0
        // The keys as the user has them set; Control with the arrow is what macOS starts with.
        if SkyLight.hotKeyValue?(right ? Self.rightHotKey : Self.leftHotKey, &character, &keyCode, &modifiers) != .success {
            keyCode = right ? 124 : 123
            modifiers = UInt32(CGEventFlags.maskControl.rawValue)
        }
        var flags = CGEventFlags(rawValue: UInt64(modifiers))
        if (123...126).contains(keyCode) { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        EventPoster.key(CGKeyCode(keyCode), flags: flags)
        // Without this the modifier counts as still held, and the next click would be a Control-click.
        if let reset = CGEvent(source: nil) {
            reset.type = .flagsChanged
            reset.flags = CGEventSource.flagsState(.hidSystemState).subtracting(flags)
            EventPoster.post(reset)
        }
    }

    func flick(right: Bool) -> Bool { DockSwipeSimulator.shared.flick(toRight: right) }

    func assign(pid: pid_t, space: Int) -> Bool {
        guard let connection = SkyLight.mainConnection?(), let call = SkyLight.assignToSpace else { return false }
        return call(connection, pid, UInt64(space)) == 0
    }

    func point(toDisplay index: Int) -> () -> Void {
        guard displays.indices.contains(index), let display = displays[index] else { return {} }
        let bounds = CGDisplayBounds(display)
        let before = EventPoster.cursorLocation
        guard !bounds.contains(before) else { return {} }
        let parked = CGPoint(x: bounds.midX, y: bounds.midY)
        CGWarpMouseCursorPosition(parked)
        return {
            // Moved by you meanwhile: it stays where you took it.
            let now = EventPoster.cursorLocation
            if hypot(now.x - parked.x, now.y - parked.y) < 3 { CGWarpMouseCursorPosition(before) }
        }
    }

    func stay(onDisplay index: Int) { _ = point(toDisplay: index) }

    func carry(_ item: WindowItem, toDisplay index: Int) -> Bool {
        guard displays.indices.contains(index), let display = displays[index],
              let element = WindowActions.element(of: item) else { return false }
        var position = CGPoint.zero, size = CGSize.zero
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
              AXValueGetValue(value as! AXValue, .cgPoint, &position),
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              AXValueGetValue(value as! AXValue, .cgSize, &size) else { return false }
        var from = CGDirectDisplayID(0)
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2), 1, &from, &count)
        let source = count > 0 ? CGDisplayBounds(from) : CGDisplayBounds(CGMainDisplayID())
        var frame = Self.translate(CGRect(origin: position, size: size), from: source, to: CGDisplayBounds(display))
        if frame.size != size, let new = AXValueCreate(.cgSize, &frame.size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, new)
        }
        guard let new = AXValueCreate(.cgPoint, &frame.origin) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, new) == .success
    }

    /// The same relative place on another display, made to fit on it.
    static func translate(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        let size = CGSize(width: min(window.width, target.width), height: min(window.height, target.height))
        func place(_ offset: CGFloat, _ room: CGFloat, _ newRoom: CGFloat) -> CGFloat {
            room > 0 ? min(1, max(0, offset / room)) * newRoom : newRoom / 2
        }
        return CGRect(
            x: target.minX + place(window.minX - source.minX, source.width - window.width, target.width - size.width),
            y: target.minY + place(window.minY - source.minY, source.height - window.height, target.height - size.height),
            width: size.width, height: size.height
        )
    }

    func cover(display index: Int) {
        guard displays.indices.contains(index), let display = displays[index] else { return }
        let up = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await ScreenCurtain.shared.raise(over: display)
            up.signal()
        }
        // Not for ever: a picture that doesn't come just means the desktops are seen.
        guard up.wait(timeout: .now() + 0.6) == .success else {
            Task { @MainActor in ScreenCurtain.shared.abandon(display) }
            return
        }
        // A frame or two for it to reach the screen before anything moves under it.
        pause(0.05)
    }

    func uncover() {
        Task { @MainActor in ScreenCurtain.shared.lower() }
    }

    func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    /// Whether the whole app may be moved for this one window: it has no other, or the others are on that desktop
    /// already.
    static func canMoveApp(of item: WindowItem, to target: SpaceKey, among items: [WindowItem]) -> Bool {
        guard SkyLight.assignToSpace != nil, let windowID = item.windowID else { return false }
        let bound = UserDefaults(suiteName: "com.apple.spaces")?.dictionary(forKey: "app-bindings") ?? [:]
        let shown = WindowPlace.windows(of: [item.pid]).filter { SkyLight.isOrderedIn($0.windowID) != false }
        return canMoveApp(windowID, pid: item.pid, bundleID: item.bundleID, to: target, listed: items,
                          shown: shown.map { ($0.windowID, $0.space) }, bound: Array(bound.keys))
    }

    /// Not for Finder (the desktop is its too), nor an app the user has assigned to a desktop in the Dock, as moving
    /// it would undo that. `listed` are the windows in the list, `shown` those of the app the window server shows,
    /// each with the desktop it is on.
    static func canMoveApp(_ windowID: CGWindowID, pid: pid_t, bundleID: String?, to target: SpaceKey,
                           listed: [WindowItem], shown: [(CGWindowID, SpaceKey?)], bound: [String]) -> Bool {
        guard let bundleID, bundleID != "com.apple.finder",
              !bound.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) else { return false }
        return !listed.contains { $0.pid == pid && $0.windowID != windowID && $0.spaceKey != target }
            && !shown.contains { $0.0 != windowID && $0.1 != target }
    }
}

import AppKit
import ApplicationServices

/// Adds, removes and reorders desktops.
///
/// macOS lets only Mission Control add and remove them. So it is opened for a moment, behind a picture of the screen
/// (see `ScreenCurtain`), and its own buttons are pressed through Accessibility, the way Hammerspoon's `hs.spaces` does.
/// The order is the window server's, and is changed there without showing anything.
enum DesktopEditor {
    /// Tried on macOS 27 only, where Mission Control belongs to WindowManager.
    static var isSupported: Bool { MacDesktopSystem.isSupported && toggleMissionControl != nil && moveSpace != nil }

    private typealias CoreDockSend = @convention(c) (CFString, Int32) -> Void
    private typealias MoveSpace = @convention(c) (Int32, UInt64, CFString, Int32) -> CGError

    private static let toggleMissionControl = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification")
        .map { unsafeBitCast($0, to: CoreDockSend.self) }
    private static let moveSpace = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        .flatMap { dlsym($0, "SLSMoveManagedSpaceToDisplayIndex") }.map { unsafeBitCast($0, to: MoveSpace.self) }

    // MARK: Order

    /// Puts a desktop at `index` among those of its display, or of another one, counted once it is there. macOS sets its
    /// windows down at the same place on the other display. False when it did not.
    static func move(_ key: SpaceKey, to index: Int, onDisplay other: Int? = nil) -> Bool {
        guard let moveSpace, let connection = SkyLight.mainConnection?(),
              let displays = SkyLight.copyDisplaySpaces?(connection)?.takeRetainedValue() as? [[String: Any]] else { return false }
        let layout = WindowSpaces.layout()
        guard let own = layout.firstIndex(where: { $0.contains { $0.key.id == key.id } }) else { return false }
        let display = other ?? own
        guard displays.indices.contains(display), layout.indices.contains(display),
              (0..<(layout[display].count + (display == own ? 0 : 1))).contains(index), let uuid = displays[display]["Display Identifier"] as? String,
              moveSpace(connection, UInt64(key.id), uuid as CFString, Int32(index)) == .success else { return false }
        let now = WindowSpaces.layout()
        return now.indices.contains(display) && now[display].indices.contains(index) && now[display][index].key.id == key.id
    }

    // MARK: Adding and removing (off the main thread)

    /// Adds a desktop at the end of a display's. `changed` is called as soon as it is there: closing Mission Control takes
    /// longer than that.
    static func add(toDisplay index: Int, id: CGDirectDisplayID?, changed: (SpaceKey) -> Void) -> Bool {
        let before = WindowSpaces.layout()
        guard before.indices.contains(index) else { return false }
        let known = Set(before[index].map(\.key))
        return inMissionControl(display: id) { bar in
            guard let button = find("mc.spaces.add", in: bar) else { return false }
            AXUIElementPerformAction(button, kAXPressAction as CFString)
            var new: SpaceKey?
            _ = wait(1.5) {
                let now = WindowSpaces.layout()
                new = now.indices.contains(index) ? now[index].first { !known.contains($0.key) }?.key : nil
                return new != nil
            }
            if let new { changed(new) }
            return new != nil
        }
    }

    /// Removes a desktop, its windows going to `target`.
    ///
    /// macOS always takes them to the display's first desktop, however far that is. So `target` is made the first while it
    /// happens, which nothing shows, and is put back in its place.
    static func remove(_ key: SpaceKey, target: SpaceKey, display id: CGDirectDisplayID?, changed: () -> Void) -> Bool {
        let row = WindowSpaces.layout().first { $0.contains { $0.key.id == key.id } } ?? []
        let isMoved = row.first { $0.number != nil && $0.key.id != key.id }?.key.id != target.id || row.first?.key.id == key.id
        if isMoved { guard move(target, to: 0) else { return false } }
        var isBack = false
        func putBack() {
            guard isMoved, !isBack else { return }
            let gone = !WindowSpaces.layout().contains { $0.contains { $0.key.id == key.id } }
            let order = gone ? row.filter { $0.key.id != key.id } : row
            if let place = order.firstIndex(where: { $0.key.id == target.id }) { isBack = move(target, to: place) }
        }
        defer { putBack() }
        return inMissionControl(display: id) { bar in
            guard let list = find("mc.spaces.list", in: bar) else { return false }
            let row = WindowSpaces.layout().first { $0.contains { $0.key.id == key.id } } ?? []
            var buttons: [AXUIElement] = []
            // The buttons carry no id, only their place. Unless there is exactly one for each desktop, nothing is pressed:
            // the wrong desktop could go.
            guard let place = row.firstIndex(where: { $0.key.id == key.id }), row.filter({ $0.number != nil }).count > 1,
                  wait(1, { buttons = children(list); return buttons.count == row.count }),
                  actions(buttons[place]).contains("AXRemoveDesktop") else { return false }
            AXUIElementPerformAction(buttons[place], "AXRemoveDesktop" as CFString)
            let done = wait(1.5) { !WindowSpaces.layout().contains { $0.contains { $0.key.id == key.id } } }
            // The order is right again before anyone looks.
            putBack()
            if done { changed() }
            return done
        }
    }

    /// Opens Mission Control, hands over the bar of desktops of that display, and closes it again whatever happened.
    private static func inMissionControl(display: CGDirectDisplayID?, _ act: (AXUIElement) -> Bool) -> Bool {
        guard let toggleMissionControl, AXIsProcessTrusted(), bar(of: display) == nil else { return false }
        toggleMissionControl("com.apple.expose.awake" as CFString, 0)
        var found: AXUIElement?
        let done = wait(2) { found = bar(of: display); return found != nil } && found.map(act) == true
        // Asked for only while it is there: asking once too often would open it again.
        for _ in 0..<2 where bar(of: display) != nil {
            toggleMissionControl("com.apple.expose.awake" as CFString, 0)
            if wait(1.2, { bar(of: display) == nil }) { break }
        }
        return done
    }

    /// The bar with a display's desktops, while Mission Control is open.
    private static func bar(of display: CGDirectDisplayID?) -> AXUIElement? {
        for bundleID in ["com.apple.WindowManager", "com.apple.dock"] {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { continue }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 1)
            let screens = children(root).flatMap { identifier($0) == "mc.display" ? [$0] : children($0).filter { identifier($0) == "mc.display" } }
            let mine = screens.first { (attribute("AXDisplayID", of: $0) as? NSNumber)?.uint32Value == display } ?? (screens.count == 1 ? screens[0] : nil)
            if let mine, let bar = find("mc.spaces", in: mine) { return bar }
        }
        return nil
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] { attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? [] }
    private static func identifier(_ element: AXUIElement) -> String? { attribute(kAXIdentifierAttribute, of: element) as? String }

    private static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        return AXUIElementCopyActionNames(element, &names) == .success ? names as? [String] ?? [] : []
    }

    private static func find(_ id: String, in element: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if identifier(element) == id { return element }
        guard depth < 3 else { return nil }
        for child in children(element) where identifier(child) != "mc.windows" {
            if let found = find(id, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func wait(_ limit: TimeInterval, _ done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(limit)
        while Date() < deadline {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return done()
    }
}

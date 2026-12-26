import AppKit
import ApplicationServices

/// Which windows were used, latest first. The window server's front-to-back order can't say this: it knows nothing about
/// windows on other desktops or minimized ones. Held in memory only.
struct WindowRecency: Equatable {
    private static let limit = 100

    private(set) var order: [CGWindowID] = []
    /// The window in use now; nil when the front app has none.
    var current: CGWindowID?

    mutating func note(_ id: CGWindowID) {
        order.removeAll { $0 == id }
        order.insert(id, at: 0)
        if order.count > Self.limit { order.removeLast(order.count - Self.limit) }
    }

    /// The windows used before the current one, latest first. Windows not seen since launch follow in the list's own order.
    func recent(in items: [WindowItem], count: Int) -> [WindowItem] {
        // Nothing seen yet: the first window of the list is the one you came from.
        guard !order.isEmpty else { return Array(items.dropFirst().prefix(count)) }
        let byID = Dictionary(items.compactMap { item in item.windowID.map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
        let seen = Set(order)
        let used = order.compactMap { byID[$0] }
        let unused = items.filter { item in item.windowID.map { !seen.contains($0) } ?? true }
        return Array((used + unused).filter { current == nil || $0.windowID != current }.prefix(count))
    }
}

/// Follows the focus: every time another window takes it (another app, or another window of the same app), it is noted.
@MainActor
final class WindowFocusTracker {
    private(set) var recency = WindowRecency()
    private var observers: [pid_t: AXObserver] = [:]
    private var tokens: [NSObjectProtocol] = []
    /// Set while a window is being moved, when focus jumps about without you.
    var isPaused = false

    func start() {
        guard tokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        func follow(_ name: NSNotification.Name, _ work: @escaping @MainActor (WindowFocusTracker, pid_t?) -> Void) {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { if let self { work(self, pid) } }
            })
        }
        follow(NSWorkspace.didActivateApplicationNotification) { tracker, _ in tracker.settle() }
        follow(NSWorkspace.activeSpaceDidChangeNotification) { tracker, _ in tracker.settle() }
        follow(NSWorkspace.didLaunchApplicationNotification) { tracker, pid in if let pid { tracker.observe(pid) } }
        follow(NSWorkspace.didTerminateApplicationNotification) { tracker, pid in if let pid { tracker.forget(pid) } }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { observe(app.processIdentifier) }
        refresh()
    }

    func note(_ id: CGWindowID) {
        recency.note(id)
        recency.current = id
    }

    /// Reads which window has the focus now.
    func refresh() {
        guard !isPaused, let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let pid = app.processIdentifier
        // An app launched before Mouse Studio was allowed Accessibility, or too young to be asked then, is picked up here.
        observe(pid)
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID(),
              let id = WindowCatalog.windowID(of: value as! AXUIElement) else {
            recency.current = nil
            return
        }
        note(id)
    }

    /// Now, and once more shortly: an app that has just come forward may not have moved its focus yet.
    private func settle() {
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
    }

    private func observe(_ pid: pid_t) {
        guard observers[pid] == nil, pid != ProcessInfo.processInfo.processIdentifier else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, focusChanged, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        let added = AXObserverAddNotification(observer, element, kAXFocusedWindowChangedNotification as CFString, Unmanaged.passUnretained(self).toOpaque())
        guard added == .success || added == .notificationAlreadyRegistered else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer
    }

    private func forget(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

private func focusChanged(_ observer: AXObserver, _ element: AXUIElement, _ name: CFString, _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let tracker = Unmanaged<WindowFocusTracker>.fromOpaque(refcon).takeUnretainedValue()
    // Delivered on the main run loop. A background app moving its focus is ignored: only the front app is read.
    MainActor.assumeIsolated { tracker.refresh() }
}

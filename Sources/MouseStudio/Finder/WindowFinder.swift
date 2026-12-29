import AppKit
import Combine
import SwiftUI

/// The glass panel. It takes keystrokes without making Mouse Studio the active app, so the window you are on
/// stays as it is until you choose another.
final class FinderPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        // Above the menu bar and Mission Control, which draws over ordinary floating windows.
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        isOpaque = false
        backgroundColor = .clear
        // Set outright, so the see-through window takes every click over its frame: left to itself it lets clicks fall
        // through to the app behind once something (the card preview) is drawn over the sheet.
        ignoresMouseEvents = false
        hasShadow = false
        // One look, always light: the glass, the white tiles and the shadows are drawn for it.
        appearance = NSAppearance(named: .aqua)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    /// ⌘A, ⌘V and the rest must reach the search line, not an Edit menu of the app.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}

/// Find Windows: hold a key (or press a mouse button set to "Find Window"), type part of a title, let go to switch.
@MainActor
final class WindowFinder {
    static let shared = WindowFinder()

    let model = FinderModel()
    private(set) var isShown = false

    private var settings = WindowFinderSettings()
    private var panel: FinderPanel?
    private var pendingShow: DispatchWorkItem?
    private var isHolding = false
    private var openedByHold = false
    /// Off once a card has been dragged: letting go of the held key then leaves the list open.
    private var releaseSwitches = true
    private var isMovingWindow = false
    private let moveQueue = DispatchQueue(label: "com.mousestudio.window-move", qos: .userInteractive)
    /// Changes whenever the list opens or closes, so late results of an earlier opening are dropped.
    private var session = 0
    private var panelTop: CGFloat = 0
    /// Most recently used apps first, from the workspace's activation notices.
    private var appOrder: [pid_t] = []
    private var keyMonitor: Any?
    /// Used only while the mouse engine is stopped, so the hold key still works when Mouse Studio is paused.
    private var fallbackMonitors: [Any] = []
    private var pressedAt = Date.distantPast
    /// The last list of windows, shown at once on the next opening and then refreshed.
    private var cache: (items: [WindowItem], date: Date)?
    private let history = FinderHistoryStore()
    /// What was picked among tabs; kept apart, so a site you often pick doesn't push windows around.
    private let tabHistory = FinderHistoryStore(fileName: "finder-tab-history.json")
    /// The last tabs read from the browsers, shown at once on the next opening and then refreshed.
    private var tabCache: (snapshot: TabSnapshot, date: Date)?
    private var isReadingAhead = false
    /// The pages picked in the tabs list since launch, latest first; the "recent" row of the tabs is made from them.
    var recentTabURLs: [String] = []
    private let focusTracker = WindowFocusTracker()
    private var clickMonitor: Any?
    private var scrollMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private let thumbnailer = WindowThumbnailer()
    private var wallpaperTask: Task<Void, Never>?
    private var desktopChanges: [DesktopChange] = []
    /// The desktops made since the list opened, by the edit each was shown for.
    private var madeDesktops: [Int: SpaceKey] = [:]
    /// What was clicked while desktops were being changed: done as soon as that is over, the last click only.
    private var afterDesktopChanges: (() -> Void)?
    /// The session whose list is dissolving into the desktop it went to.
    private var dissolving = 0

    /// Takes the desktops' wallpapers afresh for the map; until they are in, it shows those of the last time.
    private func loadWallpapers() {
        guard !FinderDemo.isActive, WindowThumbnailer.hasAccess else { return }
        wallpaperTask?.cancel()
        wallpaperTask = Task { [weak self, thumbnailer] in
            let pictures = await thumbnailer.wallpapers(width: DesktopMap.tile.width * DesktopMap.swell)
            guard !Task.isCancelled, !pictures.isEmpty else { return }
            // One that could not be taken this time keeps its last picture.
            self?.model.wallpapers.merge(pictures) { $1 }
        }
    }
    private var prepareTask: Task<Void, Never>?
    private var thumbnailTask: Task<Void, Never>?
    /// Pictures taken since this opening. The ones kept from before are shown meanwhile and taken again.
    private var freshPictures: Set<String> = []
    /// How old a list may be and still be shown at once while it is read again.
    private static let staleLimit: TimeInterval = 600

    private init() {}

    /// Wires the key trigger and starts following which app was used last. Call once at launch.
    func start() {
        let trigger = FinderTrigger.shared
        trigger.onPressed = { [unowned self] in keyPressed() }
        trigger.onReleased = { [unowned self] in keyReleased() }
        trigger.onDisturbed = { [unowned self] in keyDisturbed() }

        if !FinderDemo.isActive { focusTracker.start() }

        let workspace = NSWorkspace.shared
        appOrder = workspace.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier)
        if let front = workspace.frontmostApplication?.processIdentifier { noteActivated(front) }
        workspace.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.noteActivated(app.processIdentifier)
            }
            .store(in: &cancellables)
        FinderHotKey.shared.onPressed = { [unowned self] kind in
            guard AXIsProcessTrusted() else { return }
            switch kind {
            case .windows: windowsShortcutPressed()
            case .tabs: tabsShortcutPressed()
            case .keyboardLock: KeyboardLock.shared.toggle()
            }
        }
        model.onCommit = { [unowned self] index in commit(index: index) }
        model.onCommitItem = { [unowned self] item in commit(item: item) }
        model.onDismiss = { [unowned self] in close() }
        model.onPointDesktop = { [unowned self] column in prepareToOpen(column) }
        model.onOpenDesktop = { [unowned self] column in open(desktop: column) }
        model.onSetMode = { [unowned self] mode in mode == .tabs ? showTabs() : showWindows() }
        model.canMoveWindows = MacDesktopSystem.isSupported
        model.canEditDesktops = DesktopEditor.isSupported || FinderDemo.isActive
        model.onAddDesktop = { [unowned self] display in addDesktop(toDisplay: display) }
        model.onRemoveDesktop = { [unowned self] column in removeDesktop(column) }
        model.onReorderDesktop = { [unowned self] column, display, index in
            guard let shown = column.key, let key = model.realKey(shown), !isMovingWindow, !FinderDemo.isActive else { return }
            if !DesktopEditor.move(key, to: index, onDisplay: display) { model.show(notice: String(localized: "The desktops couldn’t be put in that order.")) }
            cache = nil
            model.desktopsChanged()
            guard display != column.displayIndex else { return }
            // Another desktop may have come up in its place, and taken the keyboard.
            panel?.makeKey()
            refreshList(after: 0.3)
            loadWallpapers()
        }
        // Once a card is picked up, letting go of the key that opened the list must not switch windows.
        model.onDragStart = { [unowned self] in
            releaseSwitches = false
            model.dropReleaseKey()
        }
        model.onMove = { [unowned self] item, target in move(item, to: target) }
        model.onActionsOpened = { [unowned self] in
            releaseSwitches = false
            model.dropReleaseKey()
        }
        model.onCardAction = { [unowned self] action, item in perform(action, on: item) }
        ScreenCurtain.shared.listWindowNumber = { [unowned self] in panel?.windowNumber }
        model.boosterFor = { [unowned self] query in
            guard settings.rememberChoices else { return { _ in 0 } }
            let windows = history.booster(query: query)
            let tabs = tabHistory.booster(query: query)
            return { item in item.tab != nil ? tabs(item) : windows(item) }
        }
        // Build the panel now, so the first opening isn't the slow one.
        DispatchQueue.main.async { [unowned self] in if panel == nil { panel = makePanel() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.warmUp() }
        let missing = SkyLight.missing
        if !missing.isEmpty { FinderLog.shared.note("missing window-server calls: \(missing.joined(separator: ", "))") }
        // `@Published` announces a change just before it is stored; waiting a turn of the run loop reads the new value.
        model.$contentHeight
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.resizePanel() }
            .store(in: &cancellables)
        model.$mode
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.resizePanel() }
            .store(in: &cancellables)
    }

    func apply(_ settings: WindowFinderSettings) {
        self.settings = settings
        FinderTrigger.shared.configure(isEnabled: settings.isEnabled, key: settings.key)
        FinderHotKey.shared.register(settings.shortcut, for: .windows)
        FinderHotKey.shared.register(settings.tabsEnabled ? settings.tabShortcut : nil, for: .tabs)
        if !settings.isEnabled { cancelPending() }
        if !settings.showPreviews { model.dropThumbnails() }
        model.enlargesOnHover = settings.enlargesOnHover
    }

    /// Lays the list out once while it is not on screen. The first layout of the view costs about 0.2 s (later ones
    /// about 0.03 s), which the first opening would otherwise pay. A made-up window stands in, so that no titles are
    /// read before the user opens the list.
    func warmUp() {
        guard !FinderDemo.isActive, !isShown, let panel else { return }
        let started = Date()
        let screen = Self.screenUnderPointer()
        let placeholder = WindowItem(id: "warmup", pid: 0, windowID: nil, appName: "Mouse Studio", bundleID: nil, title: "Mouse Studio",
                                     isMinimized: false, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil,
                                     icon: NSApp.applicationIconImage)
        model.begin(items: [placeholder], releaseKey: nil, showsPictures: false, cardSize: settings.cardSize,
                    availableWidth: screen.visibleFrame.width - 2 * FinderMetrics.inset)
        panel.setFrame(frame(for: model.contentHeight, on: screen), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        model.clear()
        FinderLog.shared.note(String(format: "warmed up in %.0f ms", Date().timeIntervalSince(started) * 1000))
    }

    func forgetHistory() {
        history.forget()
        tabHistory.forget()
    }

    /// Opens the list and keeps it open until a window is chosen or it is cancelled (for a mouse button).
    func toggle() {
        if isShown { close() } else { present(byHold: false) }
    }

    /// The windows shortcut: opens the windows, and pressed again closes. Tabs have their own shortcut (or ⇥ in the list).
    private func windowsShortcutPressed() {
        if isShown { close() } else { present(byHold: false) }
    }

    /// The tabs shortcut: opens the tabs, switches to them from the windows, or closes when already there.
    private func tabsShortcutPressed() {
        guard settings.tabsEnabled else { return }
        if !isShown {
            presentTabs()
        } else if model.mode == .windows {
            showTabs()
        } else {
            close()
        }
    }

    private func noteActivated(_ pid: pid_t) {
        appOrder.removeAll { $0 == pid }
        appOrder.insert(pid, at: 0)
    }

    // MARK: Key trigger

    /// While the mouse engine isn't running (Mouse Studio paused), the hold key is followed through ordinary
    /// system event monitors instead of the engine's event tap.
    func setEventFallback(_ on: Bool) {
        fallbackMonitors.forEach(NSEvent.removeMonitor)
        fallbackMonitors = []
        guard on else { return }
        let keys: (NSEvent) -> Void = { event in
            FinderTrigger.shared.flagsChanged(UInt64(event.modifierFlags.rawValue), suppressed: false)
        }
        let other: (NSEvent) -> Void = { _ in FinderTrigger.shared.otherInput() }
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        fallbackMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: keys),
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { keys($0); return $0 },
            NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: other),
        ].compactMap { $0 }
    }

    private func keyPressed() {
        guard settings.isEnabled, !isShown, AXIsProcessTrusted() else { return }
        isHolding = true
        pressedAt = Date()
        cancelPending()
        // The list and the pictures are prepared during the hold delay, so the panel can appear at once.
        Task { _ = await fetchSnapshot() }
        if settings.showPreviews { prepareTask = Task { await thumbnailer.prepare() } }
        // A key typed while the modifier is held is a shortcut for the app in front, not a search.
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            Task { @MainActor in self?.cancelPending() }
        }
        let work = DispatchWorkItem { [weak self] in self?.holdElapsed() }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.delay, execute: work)
    }

    private func keyDisturbed() {
        if !isShown { cancelPending() }
    }

    private func keyReleased() {
        isHolding = false
        guard isShown, openedByHold else {
            cancelPending()
            return
        }
        guard releaseSwitches else { return }
        if let desktop = model.pointedDesktop, desktop.key != nil, !isMovingWindow { return open(desktop: desktop) }
        // Mid-move there is no switching; letting go of the key still closes the list.
        if model.interacted && !isMovingWindow { commit(index: model.selection) } else { close() }
    }

    private func holdElapsed() {
        pendingShow = nil
        guard isHolding, !typedSincePress(), !anyKeyIsDown() else { return cancelPending() }
        present(byHold: true)
    }

    private func cancelPending() {
        pendingShow?.cancel()
        pendingShow = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if !isShown { session += 1 }
    }

    /// True when a key was pressed since the modifier went down, even one already let go. Asking when the last key
    /// event happened needs no extra permission.
    private func typedSincePress() -> Bool {
        let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        return sinceKey < Date().timeIntervalSince(pressedAt)
    }

    /// A key that was typed and let go inside the hold delay is not seen by the monitor without extra permission,
    /// but one still held is.
    private func anyKeyIsDown() -> Bool {
        let modifiers: Set<CGKeyCode> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        return (0..<128).contains { code in
            let key = CGKeyCode(code)
            return !modifiers.contains(key) && CGEventSource.keyState(.combinedSessionState, key: key)
        }
    }

    // MARK: Showing

    private func present(byHold: Bool) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        guard AXIsProcessTrusted() else { return }
        session += 1
        let current = session
        let started = Date()
        // The last list is shown straight away and then brought up to date; the chosen window follows the fresh order
        // until the user touches anything.
        if let cache, Date().timeIntervalSince(cache.date) < Self.staleLimit {
            show(cache.items, byHold: byHold)
            FinderLog.shared.note(String(format: "opened from cache (%.0f ms), %d windows", Date().timeIntervalSince(started) * 1000, cache.items.count))
            if Date().timeIntervalSince(cache.date) > 0.5 {
                Task { [weak self] in
                    guard let self else { return }
                    let items = await fetchSnapshot()
                    guard isShown, session == current else { return }
                    model.replace(items: items)
                    if model.showsPictures && !FinderDemo.isActive { loadThumbnails() }
                }
            }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let items = await fetchSnapshot()
            guard session == current, !byHold || isHolding else { return }
            show(items, byHold: byHold)
            FinderLog.shared.note(String(format: "opened after listing (%.0f ms), %d windows", Date().timeIntervalSince(started) * 1000, items.count))
        }
    }

    private func fetchSnapshot() async -> [WindowItem] {
        let order = appOrder
        let includeOtherSpaces = WindowThumbnailer.hasAccess
        let started = Date()
        let items = await Task.detached(priority: .userInitiated) {
            WindowCatalog.snapshot(appOrder: order, includeOtherSpaces: includeOtherSpaces)
        }.value
        cache = (items, Date())
        FinderLog.shared.note(String(format: "listed %d windows in %.0f ms", items.count, Date().timeIntervalSince(started) * 1000))
        return items
    }

    func show(_ items: [WindowItem], byHold: Bool, mode: FinderMode = .windows, tabs: [WindowItem] = []) {
        let screen = Self.screenUnderPointer()
        let showsPictures = settings.showPreviews && WindowThumbnailer.hasAccess
        let visible = screen.visibleFrame
        // The panel starts high and may be tall, so many windows are seen at once; beyond that the body scrolls. (The shadow room around it is clear, so it may reach past the screen edge.)
        let chrome = FinderMetrics.searchHeight + FinderMetrics.footerHeight + FinderMetrics.filterHeight
        let budget = max(FinderMetrics.minBody, visible.height * 0.9 - chrome)
        readTabsAhead(mode: mode)
        freshPictures = []
        model.isVisible = false
        model.recentTabURLs = recentTabURLs
        if !FinderDemo.isActive { focusTracker.refresh() } // the window in use as the list opens is left out of "recent"
        model.windowRecency = focusTracker.recency
        model.homeDisplayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
        model.begin(
            items: items,
            releaseKey: byHold ? settings.key.symbol : nil,
            showsPictures: showsPictures,
            mode: mode,
            tabs: tabs,
            tabsEnabled: settings.tabsEnabled,
            cardSize: settings.cardSize,
            bodyBudget: budget,
            availableWidth: visible.width - 2 * FinderMetrics.inset
        )

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panelTop = visible.maxY - visible.height * 0.035
        panel.setFrame(frame(for: model.contentHeight, on: screen), display: false)
        // Opened while it was still leaving for another desktop.
        if panel.ignoresMouseEvents { ScreenCurtain.shared.lower() }
        panel.animations = [:]
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        // Above the desktops rather than on one, so it doesn't slide away when a window is taken to another.
        if model.canMoveWindows { SkyLight.keepAboveDesktops(panel.windowNumber) }
        panel.makeKey()
        isShown = true
        openedByHold = byHold
        releaseSwitches = true
        DispatchQueue.main.async { [model] in model.isVisible = true }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [model] event in
            MainActor.assumeIsolated {
                model.endPreview()
                model.closeActions()
            }
            return event
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        // The list of windows that can be captured is read once for each opening (a key hold has already started it).
        if showsPictures && prepareTask == nil && !FinderDemo.isActive { prepareTask = Task { await thumbnailer.prepare() } }
        if showsPictures && !FinderDemo.isActive { loadThumbnails() }
        loadWallpapers()
    }

    // MARK: Tabs

    /// Opens the list on the tabs. The windows are only fetched if the user goes back to them.
    private func presentTabs() {
        guard AXIsProcessTrusted(), settings.tabsEnabled else { return }
        session += 1
        let current = session
        let fresh = tabCache.flatMap { Date().timeIntervalSince($0.date) < Self.staleLimit ? $0.snapshot : nil }
        let windows = cache?.items ?? []
        show(windows, byHold: false, mode: .tabs, tabs: fresh?.items ?? [])
        if let fresh {
            model.replace(tabs: fresh.items, notices: fresh.notices)
            loadFavicons(for: fresh.items)
        } else {
            model.setLoading(.tabs, true)
        }
        if cache == nil { model.setLoading(.windows, true) }
        refreshTabs(session: current)
        refreshWindowsForTabs(session: current)
    }

    /// From the windows to the tabs, keeping what was typed.
    private func showTabs() {
        guard isShown, settings.tabsEnabled, model.mode == .windows else { return }
        // The key that was held to open the windows has nothing to do with the tabs.
        openedByHold = false
        model.dropReleaseKey()
        if let cached = tabCache?.snapshot {
            model.replace(tabs: cached.items, notices: cached.notices)
            loadFavicons(for: cached.items)
        } else {
            model.setLoading(.tabs, true)
        }
        model.setMode(.tabs)
        if model.showsPictures && !FinderDemo.isActive { loadThumbnails() }
        refreshTabs(session: session)
        refreshWindowsForTabs(session: session)
    }

    /// The windows list says which desktop each browser window is on, which is where its tabs are; it is read in the
    /// background while the tabs are, and the overview follows when it arrives.
    private func refreshWindowsForTabs(session current: Int) {
        Task { [weak self] in
            guard let self else { return }
            let items = await fetchSnapshot()
            guard isShown, session == current else { return }
            model.replace(items: items)
            // The browser windows are known now, so their pictures can be taken for the tabs.
            if model.showsPictures && !FinderDemo.isActive { loadThumbnails() }
        }
    }

    private func switchMode() {
        if model.mode == .windows { showTabs() } else { showWindows() }
    }

    /// From the tabs back to the windows.
    private func showWindows() {
        guard isShown, model.mode == .tabs else { return }
        if let cache { model.replace(items: cache.items) } else { model.setLoading(.windows, true) }
        model.setMode(.windows)
        let current = session
        Task { [weak self] in
            guard let self else { return }
            let items = await fetchSnapshot()
            guard isShown, session == current else { return }
            model.replace(items: items)
            if model.showsPictures && !FinderDemo.isActive { loadThumbnails() }
        }
    }

    /// Closes the chosen tab, takes it off the list at once and reads the tabs again a moment later,
    /// because a page can refuse to close (it asks to confirm) and the list should show what really happened.
    private func closeSelectedTab() {
        guard let item = model.selected, item.tab != nil else { return }
        BrowserTabs.close(item)
        model.removeTab(id: item.id)
        if let cached = tabCache {
            var snapshot = cached.snapshot
            snapshot.items.removeAll { $0.id == item.id }
            tabCache = (snapshot, cached.date)
        }
        refreshTabs(session: session, after: 0.45)
    }

    /// While the windows are on screen, the tabs are read quietly, so pressing Tab finds them ready. Only when the
    /// browsers have been allowed already, and not more often than every ten seconds.
    private func readTabsAhead(mode: FinderMode) {
        guard mode == .windows, settings.tabsEnabled, !isReadingAhead, !FinderDemo.isActive else { return }
        if let tabCache, Date().timeIntervalSince(tabCache.date) < 10 { return }
        isReadingAhead = true
        let order = appOrder
        let started = Date()
        Task { [weak self] in
            let snapshot = await BrowserTabs.snapshot(appOrder: order, ask: false)
            guard let self else { return }
            isReadingAhead = false
            // A newer, fuller read (the user already pressed Tab) is not overwritten.
            if let cache = tabCache, cache.date > started { return }
            tabCache = (snapshot, Date())
        }
    }

    private func refreshTabs(session current: Int, after delay: TimeInterval = 0) {
        Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self else { return }
            let order = appOrder
            let started = Date()
            let snapshot = await BrowserTabs.snapshot(appOrder: order)
            tabCache = (snapshot, Date())
            FinderLog.shared.note(String(format: "listed %d tabs in %.0f ms", snapshot.items.count, Date().timeIntervalSince(started) * 1000))
            guard isShown, session == current else { return }
            model.replace(tabs: snapshot.items, notices: snapshot.notices)
            loadFavicons(for: snapshot.items)
            if model.showsPictures && model.mode == .tabs && !FinderDemo.isActive { loadThumbnails() }
        }
    }

    /// Brings the logos of the tabs' websites: those already kept at once, the rest from the favicon service. Only the
    /// site's name is sent, never one from a private window, and each site is asked about once.
    func loadFavicons(for tabs: [WindowItem]) {
        guard settings.showSiteLogos else { return }
        let hosts = tabs.compactMap { item -> String? in
            guard let tab = item.tab, !tab.isPrivate, !tab.host.isEmpty else { return nil }
            return tab.host
        }
        FaviconStore.shared.load(hosts) { [weak self] host, image in self?.model.setFavicon(image, for: host) }
    }

    private func makePanel() -> FinderPanel {
        let panel = FinderPanel()
        let host = NSHostingView(rootView: FinderView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.keyHandler = { [unowned self] event in handleKey(event) }
        return panel
    }

    private static func screenUnderPointer() -> NSScreen {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func frame(for contentHeight: CGFloat, on screen: NSScreen) -> NSRect {
        let width = model.panelWidth + 2 * FinderMetrics.inset
        let height = contentHeight + 2 * FinderMetrics.inset
        let visible = screen.visibleFrame
        return NSRect(x: visible.midX - width / 2, y: panelTop - height + FinderMetrics.inset, width: width, height: height)
    }

    private func resizePanel() {
        guard isShown, let panel else { return }
        let target = frame(for: model.contentHeight, on: Self.screenUnderPointer())
        guard model.animatesResize else { panel.setFrame(target, display: true); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }
    }

    func close() {
        guard let closing = endShowing() else { return }
        ScreenCurtain.shared.forgetPrepared()
        model.isVisible = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.session == closing else { return }
            self.panel?.orderOut(nil)
            self.model.clear()
        }
    }

    /// The list no longer listens to anything, though it is still there to be seen. Returns its session, to tell
    /// whether it was opened again before it was gone; nil when it was not open.
    private func endShowing() -> Int? {
        cancelPending()
        guard isShown else { return nil }
        isShown = false
        isHolding = false
        session += 1
        let closing = session
        thumbnailTask?.cancel()
        // What could be captured is read again at the next opening: windows come and go in between.
        prepareTask = nil
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        return closing
    }

    private func commit(index: Int) {
        guard model.results.indices.contains(index) else { return close() }
        commit(item: model.results[index])
    }

    /// Takes a window dragged onto another desktop there. The list stays open, so several can be put in order.
    private func move(_ item: WindowItem, to target: SpaceKey) {
        guard !isMovingWindow else { return }
        isMovingWindow = true
        focusTracker.isPaused = true
        model.beginMove(item, to: target)
        if FinderDemo.isActive {
            isMovingWindow = false
            model.endMove(nil)
            return
        }
        let items = model.windowItems
        let started = Date()
        let displays = WindowSpaces.displays().map { $0?.id }
        moveQueue.async { [weak self] in
            let mover = WindowMover(system: MacDesktopSystem(displays: displays))
            let before = mover.showing()
            var failure: WindowMoveFailure?
            do throws(WindowMoveFailure) {
                try mover.move(item, to: target, onlyWindow: MacDesktopSystem.canMoveApp(of: item, to: target, among: items))
            } catch {
                failure = error
            }
            let took = Date().timeIntervalSince(started) * 1000
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                isMovingWindow = false
                // Once the desktops and the front app have settled.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    if let self, !isMovingWindow { focusTracker.isPaused = false }
                }
                FinderLog.shared.note(String(format: "moved window to another desktop: %@ (%.0f ms)", failure.map { "\($0)" } ?? "done", took))
                // The cached list still has the window where it was.
                cache = nil
                // Also for a list closed and opened again meanwhile: it shows the card on its way too.
                model.endMove(failure)
                guard isShown else {
                    Task { _ = await self.fetchSnapshot() }
                    return
                }
                // A change of desktop can take the keyboard from the list.
                panel?.makeKey()
                refreshList(after: 0.1)
                watchDesktops(before, with: displays)
            }
        }
    }

    /// Looks twice more, while the list is still up, that you are on the desktops you were on before a move
    /// (see `WindowMover.bringBack`). With the list closed, a change of desktop is taken to be yours.
    private func watchDesktops(_ before: [Int?], with displays: [CGDirectDisplayID?]) {
        let current = session
        let ended = Date()
        for delay in [0.7, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, isShown, session == current, !isMovingWindow,
                      !Self.hasActed(since: ended) else { return }
                moveQueue.async { WindowMover(system: MacDesktopSystem(displays: displays)).bringBack(before) }
            }
        }
    }

    /// Whether a key, a button, the wheel or a Trackpad gesture was used since `date`.
    private static func hasActed(since date: Date) -> Bool {
        let elapsed = Date().timeIntervalSince(date)
        // 29 and 30 are the Trackpad's gesture events, which have no name of their own.
        let kinds: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            + [29, 30].compactMap { CGEventType(rawValue: $0) }
        return kinds.contains { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < elapsed }
    }

    private func commit(item: WindowItem) {
        if model.isEditingDesktops {
            afterDesktopChanges = { [weak self] in
                guard let self else { return }
                commit(item: model.items.first { $0.id == item.id } ?? item)
            }
            return
        }
        // A window in mid-move: switching now would change desktops under it.
        guard !isMovingWindow else { return }
        if settings.rememberChoices { (item.tab != nil ? tabHistory : history).record(query: model.query, item: item) }
        if let tab = item.tab, !tab.isPrivate, settings.rememberChoices {
            recentTabURLs.removeAll { $0 == tab.url }
            recentTabURLs.insert(tab.url, at: 0)
            if recentTabURLs.count > 12 { recentTabURLs.removeLast() }
        }
        // On another desktop: gone to as a desktop itself is, without macOS's slide.
        if let key = item.spaceKey, !item.isMinimized, !item.isAppHidden, !FinderDemo.isActive, DockSwipeSimulator.shared.isAvailable,
           WindowSpaces.layout().contains(where: { $0.contains { $0.key == key && !$0.isVisible } }) {
            return travel(to: key) { _ in item }
        }
        close()
        Self.bringUp(item, noting: focusTracker)
    }

    private static func bringUp(_ item: WindowItem, noting tracker: WindowFocusTracker) {
        if item.tab != nil { return BrowserTabs.switchTo(item) }
        if let id = item.windowID { tracker.note(id) }
        WindowActions.focus(item)
    }

    /// The pointer came to a desktop in the map, or the choice to a window there: a click may follow, for which the screen's picture has to be ready.
    private func prepareToOpen(_ column: DesktopOverview.Column) {
        guard !FinderDemo.isActive, let key = column.key, !column.isVisible, let display = Self.display(of: key) else { return }
        Task { [weak self] in
            await ScreenCurtain.shared.prepare(for: display)
            // Closed meanwhile without going anywhere: a picture of the whole screen is not kept for nothing.
            if let self, !isShown, panel?.ignoresMouseEvents != true { ScreenCurtain.shared.forgetPrepared() }
        }
    }

    private static func display(of key: SpaceKey) -> CGDirectDisplayID? {
        guard let index = WindowSpaces.layout().firstIndex(where: { $0.contains { $0.key == key } }) else { return nil }
        let displays = WindowSpaces.displays()
        return displays.indices.contains(index) ? displays[index]?.id : nil
    }

    /// Goes to a desktop, an empty one too, and closes the list. The window in front there gets the keyboard.
    private func open(desktop column: DesktopOverview.Column) {
        if model.isEditingDesktops {
            afterDesktopChanges = { [weak self] in
                // By its id: it was perhaps still being made when it was clicked.
                guard let self, let now = model.overview.allColumns.first(where: { $0.id == column.id }) else { return }
                open(desktop: now)
            }
            return
        }
        guard !isMovingWindow, let key = column.key, key.id > 0 else { return }
        // Hidden and minimized windows are on no desktop that shows them.
        let windows = model.windowItems.filter { $0.spaceKey == key && !$0.isMinimized && !$0.isAppHidden }
        guard !FinderDemo.isActive, !column.isVisible else {
            close()
            if !FinderDemo.isActive, let front = WindowActions.front(of: windows) { WindowActions.focus(front) }
            return
        }
        travel(to: key) { WindowActions.front(of: $0 ? windows : []) ?? windows.first }
    }

    /// Goes to a desktop that is out of sight, and brings up the window `pick` names once there (it is told whether the
    /// desktop was reached, and is called off the main thread).
    ///
    /// The desktops on the way would flash by, and macOS holds every animation still while it changes desktop. So the
    /// list stays as it is, over a picture of the screen, until the desktop is there, and then both dissolve into it.
    private func travel(to key: SpaceKey, bringing pick: @escaping @Sendable (Bool) -> WindowItem?) {
        guard let closing = endShowing() else { return }
        panel?.ignoresMouseEvents = true
        let started = Date()
        let displays = WindowSpaces.displays().map { $0?.id }
        let display = Self.display(of: key)
        // Should macOS never get there, the list still goes away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.dissolve(closing) }
        Task { [weak self, moveQueue] in
            if let display { await ScreenCurtain.shared.raise(over: display, usingPrepared: true) }
            moveQueue.async {
                // A frame for the picture to be on screen.
                Thread.sleep(forTimeInterval: 0.02)
                let reached = WindowMover(system: MacDesktopSystem(displays: displays)).open(key)
                let window = pick(reached)
                // In front already, it only lacks the keyboard. Giving it that holds up the screen for a moment, so it
                // comes after the dissolving.
                let isFront = reached && (window.map { item in item.windowID.map { WindowActions.isInFront($0, pid: item.pid) } ?? false } ?? true)
                DispatchQueue.main.async { [weak self] in
                    FinderLog.shared.note(String(format: "opened a desktop: %@ (%.0f ms)", reached ? "done" : "NOT reached", Date().timeIntervalSince(started) * 1000))
                    guard let self else { return }
                    // Opened again on the way: the change of desktop has taken the keyboard from the list.
                    if isShown { panel?.makeKey() }
                    let bring = { [weak self] in
                        guard let self, !isShown, session == closing, let window else { return }
                        Self.bringUp(window, noting: focusTracker)
                    }
                    if isFront { return dissolve(closing, then: bring) }
                    // Raised out of sight, from behind others or from where macOS would not go by itself.
                    bring()
                    awaitFront(window, tries: 12) { [weak self] in self?.dissolve(closing) }
                }
            }
        }
    }

    /// Calls `done` when the window is in front, or has had its time.
    private func awaitFront(_ item: WindowItem?, tries: Int, then done: @escaping @MainActor () -> Void) {
        if tries == 0 || item == nil || item?.windowID.map({ WindowActions.isInFront($0, pid: item?.pid ?? 0) }) == true { return done() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.awaitFront(item, tries: tries - 1, then: done) }
    }

    // MARK: Adding and removing desktops

    private enum DesktopChange {
        case add(edit: Int, display: Int)
        case remove(edit: Int, SpaceKey, target: SpaceKey)
    }

    private func addDesktop(toDisplay display: Int) {
        guard canChangeDesktops, let edit = model.beginAdding(toDisplay: display) else { return }
        change(.add(edit: edit, display: display))
    }

    private func removeDesktop(_ column: DesktopOverview.Column) {
        guard canChangeDesktops, let key = column.key, let edit = model.beginRemoving(key) else { return }
        change(.remove(edit: edit.id, key, target: edit.target))
    }

    private var canChangeDesktops: Bool { isShown && !FinderDemo.isActive && (!isMovingWindow || model.isEditingDesktops) }

    /// The list shows it done at once; here macOS is made to follow, one change after another.
    private func change(_ change: DesktopChange) {
        desktopChanges.append(change)
        guard !model.isEditingDesktops else { return }
        model.isEditingDesktops = true
        isMovingWindow = true
        focusTracker.isPaused = true
        // As it is, macOS would take the list away while Mission Control is open.
        panel?.collectionBehavior.remove(.transient)
        panel?.collectionBehavior.insert(.stationary)
        let screens = NSScreen.screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) } }
        Task { [weak self] in
            // Mission Control holds up the drawing as it opens. The list has its own movement first.
            try? await Task.sleep(for: .milliseconds(260))
            for screen in screens { await ScreenCurtain.shared.raise(over: screen) }
            try? await Task.sleep(for: .milliseconds(20))
            self?.nextDesktopChange()
        }
    }

    private func nextDesktopChange() {
        guard !desktopChanges.isEmpty else { return endDesktopChanges() }
        let change = desktopChanges.removeFirst()
        let started = Date()
        let displays = WindowSpaces.displays()
        func real(_ key: SpaceKey) -> SpaceKey? { key.id < 0 ? madeDesktops[key.id] : key }
        let edit: Int
        let act: @Sendable () -> Bool
        switch change {
        case .add(let id, let display):
            edit = id
            let screen = displays.indices.contains(display) ? displays[display]?.id : nil
            act = {
                DesktopEditor.add(toDisplay: display, id: screen) { key in
                    DispatchQueue.main.async { [weak self] in
                        self?.madeDesktops[id] = key
                        self?.desktopsWereChanged()
                    }
                }
            }
        case .remove(let id, let key, let target):
            edit = id
            guard let key = real(key), let target = real(target) else {
                model.takeBack(edit: id)
                return nextDesktopChange()
            }
            let screen = Self.display(of: key)
            act = {
                DesktopEditor.remove(key, target: target, display: screen) {
                    DispatchQueue.main.async { [weak self] in self?.desktopsWereChanged() }
                }
            }
        }
        moveQueue.async {
            let done = act()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return ScreenCurtain.shared.lower() }
                FinderLog.shared.note(String(format: "desktops edited: %@ (%.0f ms)", done ? "done" : "FAILED", Date().timeIntervalSince(started) * 1000))
                if !done, isShown {
                    model.takeBack(edit: edit)
                    if case .add = change { model.show(notice: String(localized: "The desktop couldn’t be added.")) }
                    else { model.show(notice: String(localized: "The desktop couldn’t be removed.")) }
                }
                nextDesktopChange()
            }
        }
    }

    private func desktopsWereChanged() {
        cache = nil
        if isShown { model.desktopsChanged() }
    }

    private func endDesktopChanges() {
        cache = nil
        if isShown {
            panel?.makeKey()
            refreshList(after: 0)
            loadWallpapers()
        }
        // Mission Control's windows are still flying back to their places.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return ScreenCurtain.shared.lower() }
            // One more was asked for meanwhile: the curtain is still up for it.
            guard desktopChanges.isEmpty else { return nextDesktopChange() }
            ScreenCurtain.shared.dissolve(with: nil, duration: 0.12) {}
            panel?.collectionBehavior.remove(.stationary)
            panel?.collectionBehavior.insert(.transient)
            isMovingWindow = false
            model.isEditingDesktops = false
            focusTracker.isPaused = false
            madeDesktops = isShown ? madeDesktops : [:]
            let next = afterDesktopChanges
            afterDesktopChanges = nil
            guard isShown else { return }
            panel?.makeKey()
            next?()
        }
    }

    private func dissolve(_ closing: Int, then done: @escaping @MainActor () -> Void = {}) {
        guard session == closing, dissolving != closing else { return }
        dissolving = closing
        ScreenCurtain.shared.dissolve(with: panel, duration: 0.16) { [weak self] in
            guard let self, session == closing else { return }
            panel?.orderOut(nil)
            panel?.alphaValue = 1
            panel?.ignoresMouseEvents = false
            model.isVisible = false
            model.clear()
            ScreenCurtain.shared.forgetPrepared()
            done()
        }
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        guard isShown else { return false }
        let flags = FinderEditing.modifiers(event.modifierFlags, holding: openedByHold && isHolding ? settings.key : nil)
        let command = flags.contains(.command)

        // With the actions of a card open, the keys go to them.
        if model.actionPanel != nil {
            switch event.keyCode {
            case 53, 49: model.closeActions(); return true
            case 36, 76: model.choose(model.actionPanel?.focus ?? .go); return true
            case 123: model.moveActionFocus(dx: -1, dy: 0); return true
            case 124: model.moveActionFocus(dx: 1, dy: 0); return true
            case 125: model.moveActionFocus(dx: 0, dy: 1); return true
            case 126: model.moveActionFocus(dx: 0, dy: -1); return true
            default: break
            }
            if command {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "w": model.choose(.close)
                case "m": model.choose(.minimize)
                case "q": model.choose(.quit)
                case "h": model.choose(.hide)
                case "k": model.closeActions()
                default: break
                }
                return true
            }
            // Anything else is typing again.
            model.closeActions()
        }
        // Space opens them too while nothing is typed (a search never starts with one).
        let space = event.keyCode == 49 && flags.isDisjoint(with: [.command, .option, .control]) && model.query.isEmpty
        if space || (command && event.charactersIgnoringModifiers?.lowercased() == "k"), model.mode == .windows {
            if let item = model.selected { model.openActions(for: item, at: model.cardFrame(of: item.id)) }
            return true
        }

        if let edit = FinderEditing.command(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: flags) {
            perform(edit)
            return true
        }

        switch event.keyCode {
        case 53: // esc
            // With a card in the air, Esc puts it back and leaves the list open.
            if model.drag.takeEscape() || (isMovingWindow && !model.isEditingDesktops) { return true }
            close()
            return true
        case 36, 76: // return, enter
            commit(index: model.selection)
            return true
        case 48: // tab: between windows and tabs (one step through the list when tabs are off)
            if settings.tabsEnabled { switchMode() } else { model.move(flags.contains(.shift) ? -1 : 1) }
            return true
        case 123: model.deselect(); model.moveSide(-1); return true
        case 124: model.deselect(); model.moveSide(1); return true
        case 125: model.deselect(); model.moveRow(1); return true
        case 126: model.deselect(); model.moveRow(-1); return true
        case 49: // space
            if command { return true }
            if !model.query.isEmpty { model.type(" ") }
            return true
        default: break
        }

        // ⌥1 to ⌥9: that desktop itself, by its number (the keys in the number row, whatever the layout writes with them).
        // Not ⌘ or ⌃ with them: those are taken by screenshot tools and by macOS.
        if flags.contains(.option), flags.isDisjoint(with: [.command, .control]), let digit = [18, 19, 20, 21, 23, 22, 26, 28, 25].firstIndex(of: Int(event.keyCode)) {
            let number = "\(digit + 1)"
            // Each display counts its own: the one the list is on goes first.
            let columns = model.overview.allColumns.filter { !$0.isFullScreen && $0.key != nil && $0.shortTitle == number }
            if let column = columns.first(where: { $0.displayIndex == model.overview.homeDisplay }) ?? columns.first { open(desktop: column) }
            return true
        }
        if command {
            // In the tabs, ⌘W closes the tab; minimizing, quitting and hiding are for windows.
            guard model.mode == .windows else {
                if event.charactersIgnoringModifiers?.lowercased() == "w" { closeSelectedTab() }
                return true
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w": act(on: model.selected, removing: true, WindowActions.close)
            case "m": act(on: model.selected, removing: true, WindowActions.minimize)
            case "q": act(on: model.selected, removing: true, WindowActions.quit)
            case "h": act(on: model.selected, removing: false, WindowActions.hide)
            default: break
            }
            return true
        }
        if flags.contains(.control) { return true }

        // The letters themselves, not what Option turns them into while the key is held.
        if let text = event.charactersIgnoringModifiers,
           !text.isEmpty,
           text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && !(0xF700...0xF8FF).contains($0.value) && $0.value != 0x7F }) {
            model.type(text)
        }
        return true
    }

    private func perform(_ edit: FinderEditing.Command) {
        let pasteboard = NSPasteboard.general
        switch edit {
        case .selectAll: model.selectAll()
        case .copy, .cut:
            // With nothing selected the clipboard is left alone.
            guard model.isAllSelected else { return }
            pasteboard.clearContents()
            pasteboard.setString(model.query, forType: .string)
            if edit == .cut { model.clearQuery() }
        case .paste:
            let text = FinderEditing.pasted(pasteboard.string(forType: .string) ?? "")
            if !text.isEmpty { model.type(text) }
        case .deleteCharacter: model.backspace()
        case .deleteWord: model.deleteWord()
        case .clearAll: model.clearQuery()
        case .deleteForward: if model.isAllSelected { model.clearQuery() }
        }
    }

    /// Does `action` to the window, then asks for the list again a moment later, because an app can refuse
    /// (a document with unsaved changes) and the list should show what really happened.
    /// What was chosen in a card's panel. The list stays open, except to go to the window.
    private func perform(_ action: CardAction, on item: WindowItem) {
        switch action {
        case .go: commit(item: item)
        case .minimize: act(on: item, removing: false, WindowActions.minimize)
        case .hide: act(on: item, removing: false, WindowActions.hide)
        case .close: act(on: item, removing: true, WindowActions.close)
        case .closeOthers: CardAction.others(of: item, in: model.windowItems).forEach { act(on: $0, removing: true, WindowActions.close) }
        case .quit:
            WindowActions.quit(item)
            ([item] + CardAction.others(of: item, in: model.windowItems)).forEach { model.remove(id: $0.id) }
            refreshList(after: 0.8)
            // An app can take a while to go, and the keyboard goes with it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.takeKeyboard() }
        }
    }

    private func act(on item: WindowItem?, removing: Bool, _ action: (WindowItem) -> Void) {
        guard let item else { return }
        action(item)
        if removing { model.remove(id: item.id) }
        refreshList(after: 0.45)
    }

    /// Closing, hiding or quitting can leave no window with the keyboard; the list, still open, takes it back.
    private func takeKeyboard() {
        if isShown { panel?.makeKey() }
    }

    private func refreshList(after delay: TimeInterval) {
        let current = session
        let order = appOrder
        let includeOtherSpaces = WindowThumbnailer.hasAccess
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isShown, self.session == current else { return }
            Task.detached(priority: .userInitiated) {
                let items = WindowCatalog.snapshot(appOrder: order, includeOtherSpaces: includeOtherSpaces)
                await MainActor.run { [weak self] in
                    guard let self, self.isShown, self.session == current else { return }
                    self.model.replace(items: items)
                    self.takeKeyboard()
                }
            }
        }
    }

    // MARK: Pictures

    private func loadThumbnails() {
        thumbnailTask?.cancel()
        // The chosen one first, then the recent ones (their pictures show when the pointer rests on them), then the rest in
        // the order they appear. In the tabs, the pictures are of the browser windows that hold them.
        let ordered: [WindowItem]
        if model.mode == .tabs {
            let first = ([model.selected] + model.recents.map { Optional($0) }).compactMap { $0.flatMap { model.hostWindow[$0.id] } }
            let windows = model.browserWindowsInViewOrder
            ordered = first.compactMap { id in windows.first { $0.id == id } } + windows
        } else {
            let inView = model.itemsInViewOrder
            let first = ([model.selected?.id] + model.recents.map { Optional($0.id) }).compactMap { $0 }
            ordered = first.compactMap { id in inView.first { $0.id == id } } + inView
        }
        var seen = Set<String>()
        let targets = ordered.filter { seen.insert($0.id).inserted && !freshPictures.contains($0.id) }
            .compactMap { item in item.windowID.map { (item.id, $0) } }
        let thumbnailer = self.thumbnailer
        let preparing = prepareTask
        let width = max(model.cardWidth, CardPreviewLayer.width)
        thumbnailTask = Task { [weak self] in
            if let preparing { await preparing.value } else { await thumbnailer.prepare() }
            var index = 0
            while index < targets.count, !Task.isCancelled {
                let batch = targets[index..<min(index + 4, targets.count)]
                index += 4
                await withTaskGroup(of: (String, NSImage?).self) { group in
                    for (id, windowID) in batch {
                        group.addTask { @MainActor in (id, await thumbnailer.image(of: windowID, width: width)) }
                    }
                    for await (id, image) in group {
                        if let image, !Task.isCancelled {
                            self?.model.setThumbnail(image, for: id)
                            self?.freshPictures.insert(id)
                        }
                    }
                }
            }
        }
    }
}

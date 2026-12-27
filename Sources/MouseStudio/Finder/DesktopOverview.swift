import AppKit

/// A window as the window server knows it: where it is on screen and which desktop it is on.
struct WindowPlace {
    let pid: pid_t
    let windowID: CGWindowID
    let bounds: CGRect
    let space: SpaceKey?
    /// On no desktop at all, as a minimized window is.
    let isOnNone: Bool

    /// The windows of these apps, from every desktop, front to back. No special permission is needed for the bounds.
    static func windows(of pids: Set<pid_t>) -> [WindowPlace] {
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var found: [(pid_t, CGWindowID, CGRect)] = []
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let rect = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let bounds = CGRect(x: rect["X"] ?? 0, y: rect["Y"] ?? 0, width: rect["Width"] ?? 0, height: rect["Height"] ?? 0)
            guard bounds.width >= 120, bounds.height >= 80 else { continue }
            found.append((pid, number, bounds))
        }
        let resolved = WindowSpaces.resolve(found.map { $0.1 })
        return found.map {
            WindowPlace(pid: $0.0, windowID: $0.1, bounds: $0.2, space: resolved[$0.1]?.key, isOnNone: resolved[$0.1]?.isOnNone ?? false)
        }
    }

    func isAt(_ other: CGRect, tolerance: CGFloat) -> Bool {
        abs(bounds.minX - other.minX) <= tolerance && abs(bounds.minY - other.minY) <= tolerance
            && abs(bounds.width - other.width) <= tolerance && abs(bounds.height - other.height) <= tolerance
    }

    /// Tells each browser window's desktop to its tabs. Safari's window id is the window server's own number; for the
    /// others the window is found by where it is on screen (first exactly, then within a few points). A window that
    /// is found but on no desktop is marked so; one that isn't found is left without a place.
    static func assign(to tabs: [WindowItem], places: [WindowPlace]) -> [WindowItem] {
        var used: Set<CGWindowID> = []
        var chosen: [String: WindowPlace?] = [:]
        var result = tabs
        for index in result.indices {
            guard let info = result[index].tab else { continue }
            let pid = result[index].pid
            let group = "\(pid)-\(info.windowID)"
            if chosen[group] == nil {
                var place: WindowPlace?
                if info.family == .safari {
                    place = places.first { $0.pid == pid && Int($0.windowID) == info.windowID }
                }
                if place == nil, let bounds = info.bounds {
                    for tolerance: CGFloat in [2, 8] where place == nil {
                        place = places.first { $0.pid == pid && !used.contains($0.windowID) && $0.isAt(bounds, tolerance: tolerance) }
                    }
                }
                if let place { used.insert(place.windowID) }
                chosen[group] = .some(place)
            }
            if let place = chosen[group] ?? nil {
                result[index].spaceKey = place.space
                result[index].isOnNoDesktop = place.isOnNone
            }
        }
        return result
    }
}

/// The desktops laid out as in Mission Control, each with the apps and windows (or the browser windows and tabs) on it.
/// Shown under the list so a window can be found by where it is, not only by what it is called.
struct DesktopOverview {
    /// The symbol that tells a display's kind: the Mac's own screen, or one plugged in.
    static func symbol(builtIn: Bool?) -> String { builtIn == true ? "laptopcomputer" : "display" }

    struct Group: Identifiable {
        let id: String
        /// Windows: the app. Tabs: the browser window, by its title, which is how it is told apart.
        let title: String
        /// Tabs: "Google Chrome · Window 2".
        let subtitle: String?
        /// Tabs: the name the user gave the window, when it adds something.
        let name: String?
        let items: [WindowItem]
        var icon: NSImage? { items.first?.icon }
    }

    struct Column: Identifiable {
        let id: String
        let title: String
        /// What the map says where the whole title has no room: the number, or the app that fills the screen.
        var shortTitle: String? = nil
        /// Where you are: the desktop of the window you came from.
        let isHere: Bool
        /// Another display's desktop that is on screen now.
        let isShown: Bool
        let groups: [Group]
        /// The display's name ("DELL U2723QE"), or "Display 2"; nil when there is only one display.
        var display: String? = nil
        /// The same, but "Built-in" for the Mac's own screen, whose name is long and says no more.
        var displayLabel: String? { display.map { isBuiltIn == true ? String(localized: "Built-in") : $0 } }
        /// The Mac's own screen (true), one plugged in (false); nil when there is one display or it is unknown.
        var isBuiltIn: Bool? = nil
        /// 0 for the first display, 1 for the next…
        var displayIndex = 0
        /// The desktop this column stands for; nil for "Minimized or hidden" and the like.
        var key: SpaceKey? = nil
        var isFullScreen = false
        /// Its display shows this desktop now.
        var isVisible = false
        /// The first desktop of a display after the first: where one display ends and the next begins.
        var startsDisplay = false
        var count: Int { groups.reduce(0) { $0 + $1.items.count } }
    }

    struct Row: Identifiable {
        let id: Int
        /// The display's name, or "Display 2"; nil when there is only one display.
        let name: String?
        /// The Mac's own screen (true), one plugged in (false); nil when unknown.
        var isBuiltIn: Bool? = nil
        let columns: [Column]
    }

    var rows: [Row] = []
    /// The display the popup is on (0 = the first one listed).
    var homeDisplay = 0
    /// Every desktop, left to right (the displays one after the other).
    var allColumns: [Column] { rows.flatMap(\.columns) }
    /// One list with no desktops to tell apart: no headers.
    var isFlat = false

    /// Worth showing by desktop only when there is more than one desktop to tell apart.
    var isUseful: Bool { rows.reduce(0) { $0 + $1.columns.count } > 1 }

    /// The width of one desktop's column: three fill the panel; more are scrolled to. A single list takes it all.
    func columnWidth(panelWidth: CGFloat) -> CGFloat {
        let m = FinderMetrics.self
        let count = isFlat ? 1 : max(1, min(m.visibleDesktops, allColumns.count))
        return (panelWidth - 2 * m.bodyPadding - CGFloat(count - 1) * m.desktopGap) / CGFloat(count)
    }

    /// Room around the cards inside a column; a single list has none.
    var columnPadding: CGFloat { isFlat ? 0 : FinderMetrics.desktopPadding }

    func cardWidth(panelWidth: CGFloat, perRow: Int) -> CGFloat {
        FinderMetrics.cardWidth(width: columnWidth(panelWidth: panelWidth) - 2 * columnPadding, perRow: perRow)
    }

    // MARK: Building

    /// Everything in one list, for when there is a single desktop.
    static func flat(items: [WindowItem], mode: FinderMode, windows: [WindowItem] = [], displays: [DisplayInfo?] = [], homeDisplayID: CGDirectDisplayID? = nil) -> DesktopOverview {
        let items = mode == .tabs ? attach(tabs: items, to: windows) : items
        let column = Column(id: "all", title: "", isHere: false, isShown: false, groups: groups(items, tabs: mode == .tabs, column: "all"))
        return DesktopOverview(rows: [Row(id: 0, name: nil, columns: [column])], isFlat: true)
    }


    /// `windows` is every window found (to know where you are); `items` is what is listed. Each item says which desktop
    /// it is on (`spaceKey`), or that it is on none or on an unknown one.
    static func build(layout: [[SpaceColumnInfo]], items: [WindowItem], windows: [WindowItem], mode: FinderMode, displays: [DisplayInfo?] = [], homeDisplayID: CGDirectDisplayID? = nil) -> DesktopOverview {
        guard layout.reduce(0, { $0 + $1.count }) > 1 else { return DesktopOverview() }
        let items = mode == .tabs ? attach(tabs: items, to: windows) : items
        // Where you are: the desktop showing on the display the popup is on; else the one the window you came from is on.
        let home = homeDisplayID.flatMap { id in displays.firstIndex { $0?.id == id } }
        let here = home.flatMap { layout[$0].first(where: \.isVisible)?.key }
            ?? windows.first { $0.spaceKey != nil }?.spaceKey ?? layout.compactMap { $0.first(where: \.isVisible)?.key }.first

        var byKey: [SpaceKey: [WindowItem]] = [:]
        var onNone: [WindowItem] = []
        var unknown: [WindowItem] = []
        for item in items {
            if let key = item.spaceKey {
                byKey[key, default: []].append(item)
            } else if item.isOnNoDesktop || (item.isMinimized && mode == .windows) {
                onNone.append(item)
            } else if mode == .tabs {
                unknown.append(item)
            } else if let here {
                // A window shown on every desktop has no place of its own; it is where you are.
                byKey[here, default: []].append(item)
            }
        }

        var rows: [Row] = []
        for (index, spaces) in layout.enumerated() {
            var columns = spaces.map { space -> Column in
                let list = byKey[space.key] ?? []
                let title: String
                if let number = space.number {
                    title = String(localized: "Desktop \(number)")
                } else {
                    title = list.first.map { String(localized: "\($0.appName) (full screen)") } ?? String(localized: "Full screen")
                }
                return Column(
                    id: "\(space.alias ?? space.key.id)", title: title,
                    shortTitle: space.number.map { "\($0)" } ?? list.first?.appName,
                    isHere: space.key == here, isShown: space.isVisible && space.key != here,
                    groups: groups(list, tabs: mode == .tabs, column: "\(space.key.id)"),
                    key: space.key, isFullScreen: space.number == nil, isVisible: space.isVisible
                )
            }
            // Windows with no desktop, and browser windows that could not be placed, come first, where they are seen.
            if index == 0 {
                if !unknown.isEmpty {
                    columns.insert(Column(id: "unknown", title: String(localized: "Unknown desktop"), isHere: false, isShown: false,
                                          groups: groups(unknown, tabs: mode == .tabs, column: "unknown")), at: 0)
                }
                if !onNone.isEmpty {
                    columns.insert(Column(id: "none", title: String(localized: "Minimized or hidden"), shortTitle: String(localized: "Minimized"), isHere: false, isShown: false,
                                          groups: groups(onNone, tabs: mode == .tabs, column: "none")), at: 0)
                }
            }
            let info = index < displays.count ? displays[index] : nil
            let name = layout.count > 1 ? (info?.name ?? String(localized: "Display \(index + 1)")) : nil
            let builtIn = layout.count > 1 ? info?.isBuiltIn : nil
            rows.append(Row(id: index, name: name, isBuiltIn: builtIn, columns: columns.map { column in
                var named = column
                named.display = name
                named.isBuiltIn = builtIn
                named.displayIndex = index
                named.startsDisplay = index > 0 && column.id == columns.first?.id
                return named
            }))
        }
        return DesktopOverview(rows: rows, homeDisplay: home ?? 0)
    }

    private static func groupID(_ item: WindowItem) -> String { "\(item.pid)-\(item.tab?.windowID ?? 0)" }

    private static func groups(_ list: [WindowItem], tabs: Bool, column: String) -> [Group] {
        var order: [String] = []
        var members: [String: [WindowItem]] = [:]
        for item in list {
            let id = tabs ? groupID(item) : item.appName
            if members[id] == nil { order.append(id) }
            members[id, default: []].append(item)
        }
        return order.map { id in
            let items = members[id] ?? []
            guard tabs, let first = items.first, let tab = first.tab else {
                return Group(id: column + "/" + id, title: items[0].appName, subtitle: nil, name: nil, items: items)
            }
            let active = (items.first { $0.tab?.isActive == true } ?? first).title
            let title = first.windowTitle.map { cleaned($0, appName: first.appName) } ?? active
            var subtitle = first.appName
            if tab.windowCount > 1 { subtitle += " · " + String(localized: "Window \(tab.windowNumber)") }
            let name = tab.windowName.isEmpty || title.contains(tab.windowName) ? nil : tab.windowName
            return Group(id: column + "/" + id, title: title, subtitle: subtitle, name: name, items: items)
        }
    }

    /// A browser puts its own name (and the profile) after the page title: "Docs - Google Chrome - Work".
    private static func cleaned(_ title: String, appName: String) -> String {
        // The full name first ("Google Chrome"), then a word of it ("Brave" for "Brave Browser").
        let names = [appName] + appName.split(separator: " ").map(String.init).filter { $0.count >= 4 }
        for name in names {
            for separator in [" - ", " – ", " — "] {
                if let range = title.range(of: separator + name, options: .backwards) {
                    let head = String(title[..<range.lowerBound])
                    if !head.isEmpty { return head }
                }
            }
        }
        return title
    }

    /// Gives each browser window's tabs the window found in the windows list: its desktop, and its title. The window
    /// is the one of that browser whose title holds the title of the tab it shows, so a tab goes where its window is.
    static func attach(tabs: [WindowItem], to windows: [WindowItem]) -> [WindowItem] {
        guard !windows.isEmpty else { return tabs }
        var used: Set<String> = []
        var chosen: [String: WindowItem] = [:]
        // Browser windows found by title where no other window of the browser could be taken for them: only these are
        // given a picture, as a wrong match would show another window's picture.
        var certain: Set<String> = []
        var result = tabs
        for index in result.indices {
            guard let tab = result[index].tab else { continue }
            let group = groupID(result[index])
            if chosen[group] == nil {
                let shown = tabs.first { groupID($0) == group && $0.tab?.isActive == true }?.title ?? result[index].title
                let pid = result[index].pid
                let free = windows.filter { $0.pid == pid && !used.contains($0.id) }
                let match = shown.isEmpty ? nil
                    : free.first { $0.title.hasPrefix(shown) } ?? free.first { $0.title.contains(shown) }
                    ?? (tab.windowName.isEmpty ? nil : free.first { $0.title.contains(tab.windowName) })
                if let match {
                    used.insert(match.id)
                    chosen[group] = match
                    let same = windows.filter { $0.pid == pid }
                    let prefixed = same.filter { !shown.isEmpty && $0.title.hasPrefix(shown) }
                    let containing = same.filter { !shown.isEmpty && $0.title.contains(shown) }
                    if (prefixed.isEmpty ? containing.count : prefixed.count) <= 1 { certain.insert(group) }
                }
            }
            guard let window = chosen[group] else { continue }
            result[index].windowTitle = window.title
            if certain.contains(group) { result[index].hostWindowID = window.id }
            if let key = window.spaceKey {
                result[index].spaceKey = key
                result[index].isOnNoDesktop = false
            } else if (window.isOnNoDesktop || window.isMinimized) && result[index].spaceKey == nil {
                result[index].isOnNoDesktop = true
            }
        }
        return result
    }
}

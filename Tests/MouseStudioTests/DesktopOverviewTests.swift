import Foundation
import Testing
@testable import MouseStudio

private func window(_ id: String, app: String = "Safari", title: String, space: SpaceKey?, pid: pid_t = 1) -> WindowItem {
    WindowItem(
        id: id, pid: pid, windowID: nil, appName: app, bundleID: nil, title: title,
        isMinimized: false, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil,
        place: nil, tab: nil, spaceKey: space
    )
}

private func var_minimized(_ item: WindowItem) -> WindowItem {
    var copy = item
    copy.isMinimized = true
    return copy
}

private let one = SpaceKey(display: 1, id: 10)
private let two = SpaceKey(display: 1, id: 20)
private let full = SpaceKey(display: 1, id: 30)
private let layout = [[
    SpaceColumnInfo(key: one, number: 1, isVisible: false),
    SpaceColumnInfo(key: two, number: 2, isVisible: true),
    SpaceColumnInfo(key: full, number: nil, isVisible: false),
]]

@Suite("Desktop overview")
struct DesktopOverviewTests {
    @Test func desktopsKeepMissionControlOrderAndGroupWindowsByApp() {
        let windows = [
            window("a", app: "Notes", title: "Plan", space: two),
            window("b", title: "Docs", space: one),
            window("c", title: "Mail", space: two),
            window("d", app: "Music", title: "Now Playing", space: full),
        ]
        let overview = DesktopOverview.build(layout: layout, items: windows, windows: windows, mode: .windows)
        let columns = overview.rows[0].columns
        #expect(columns.map(\.count) == [1, 2, 1])
        #expect(columns[1].groups.map(\.title) == ["Notes", "Safari"])
        #expect(columns[1].isHere)               // the front window is on desktop 2
        #expect(!columns[0].isHere)
    }

    @Test func youAreOnTheDisplayThePopupIsOn() {
        let a = SpaceKey(display: 1, id: 10), b = SpaceKey(display: 1, id: 11)
        let c = SpaceKey(display: 2, id: 20), d = SpaceKey(display: 2, id: 21)
        let two = [
            [SpaceColumnInfo(key: a, number: 1, isVisible: true), SpaceColumnInfo(key: b, number: 2, isVisible: false)],
            [SpaceColumnInfo(key: c, number: 1, isVisible: false), SpaceColumnInfo(key: d, number: 2, isVisible: true)],
        ]
        let displays = [DisplayInfo(name: "Mac", isBuiltIn: true, id: 100), DisplayInfo(name: "Dell", isBuiltIn: false, id: 200)]
        // The front window is on display 1, but the popup opens on display 2: you are on display 2's visible desktop.
        let windows = [window("a", title: "Docs", space: a)]
        let onSecond = DesktopOverview.build(layout: two, items: windows, windows: windows, mode: .windows, displays: displays, homeDisplayID: 200)
        #expect(onSecond.homeDisplay == 1)
        #expect(onSecond.allColumns.first(where: \.isHere)?.id == "2-21")
        #expect(onSecond.allColumns.first(where: \.isHere)?.displayIndex == 1)
        let onFirst = DesktopOverview.build(layout: two, items: windows, windows: windows, mode: .windows, displays: displays, homeDisplayID: 100)
        #expect(onFirst.homeDisplay == 0)
        #expect(onFirst.allColumns.first(where: \.isHere)?.id == "1-10")
        // An unknown display falls back to the window you came from.
        let unknown = DesktopOverview.build(layout: two, items: windows, windows: windows, mode: .windows, displays: displays, homeDisplayID: 999)
        #expect(unknown.allColumns.first(where: \.isHere)?.id == "1-10")
        #expect(onSecond.allColumns.filter(\.startsDisplay).map(\.id) == ["2-20"])
    }

    @Test func oneDesktopIsNotWorthShowing() {
        let single = [[SpaceColumnInfo(key: one, number: 1, isVisible: true)]]
        let windows = [window("a", title: "Docs", space: one)]
        #expect(!DesktopOverview.build(layout: single, items: windows, windows: windows, mode: .windows).isUseful)
        #expect(!DesktopOverview.build(layout: [], items: windows, windows: windows, mode: .windows).isUseful)
    }

    @Test func aWindowWithoutAPlaceStaysWhereYouAre() {
        let windows = [window("a", title: "Docs", space: two), window("b", title: "Everywhere", space: nil)]
        let overview = DesktopOverview.build(layout: layout, items: windows, windows: windows, mode: .windows)
        #expect(overview.rows[0].columns[1].count == 2)
    }

    @Test func dimmedWindowsStillCountInTheirDesktop() {
        // The list may hold only the matches; the overview is built from the same items it is given.
        let all = [window("a", title: "Docs", space: one), window("b", title: "Mail", space: two)]
        let overview = DesktopOverview.build(layout: layout, items: all, windows: all, mode: .windows)
        #expect(overview.rows[0].columns.map(\.count) == [1, 1, 0])
    }

    @Test func desktopsStandSideBySideThreeAcrossTheWidth() {
        let windows = [window("a", title: "Docs", space: one)]
        let overview = DesktopOverview.build(layout: layout, items: windows, windows: windows, mode: .windows)
        #expect(overview.allColumns.count == 3)
        let width = overview.columnWidth(panelWidth: 1120)
        // Three columns and the gaps between fill the panel inside its padding.
        #expect(abs(3 * width + 2 * FinderMetrics.desktopGap + 2 * FinderMetrics.bodyPadding - 1120) < 0.01)
        // A fourth desktop does not make the columns narrower: it is scrolled to.
        let four = [layout[0] + [SpaceColumnInfo(key: SpaceKey(display: 1, id: 40), number: 4, isVisible: false)]]
        let wide = DesktopOverview.build(layout: four, items: windows, windows: windows, mode: .windows)
        #expect(wide.columnWidth(panelWidth: 1120) == width)
    }

    @Test func aSingleDesktopIsOneListWithoutHeaders() {
        let windows = [window("a", title: "Docs", space: one), window("b", title: "Mail", space: one)]
        let flat = DesktopOverview.flat(items: windows, mode: .windows)
        #expect(flat.isFlat && !flat.isUseful)
        #expect(flat.rows.count == 1 && flat.rows[0].columns.count == 1 && flat.rows[0].columns[0].count == 2)
    }

    private func tab(_ id: String, win: Int, bounds: CGRect?, pid: pid_t = 1, title: String? = nil, app: String = "Safari") -> WindowItem {
        var item = window(id, app: app, title: title ?? "Tab \(id)", space: nil, pid: pid)
        item.tab = BrowserTab(
            family: .chromium, windowID: win, windowNumber: 1, windowCount: 3, windowName: "", windowTabCount: 1,
            tabIndex: 1, tabKey: id, url: "https://\(id).example/", isActive: true, isPrivate: false, bounds: bounds
        )
        return item
    }

    @Test func browserWindowsAreFoundByWhereTheyAre() {
        let box = CGRect(x: 100, y: 80, width: 900, height: 700)
        let other = CGRect(x: 300, y: 120, width: 800, height: 600)
        let places = [
            WindowPlace(pid: 1, windowID: 7, bounds: box.insetBy(dx: 1, dy: 1), space: two, isOnNone: false),   // a point off
            WindowPlace(pid: 1, windowID: 8, bounds: other, space: nil, isOnNone: true),                       // minimized
        ]
        let tabs = [
            tab("a", win: 1, bounds: box),
            tab("b", win: 2, bounds: other),
            tab("c", win: 3, bounds: CGRect(x: 0, y: 0, width: 500, height: 500)),   // matches nothing
        ]
        let placed = WindowPlace.assign(to: tabs, places: places)
        #expect(placed[0].spaceKey == two)
        #expect(placed[1].spaceKey == nil && placed[1].isOnNoDesktop)
        #expect(placed[2].spaceKey == nil && !placed[2].isOnNoDesktop)

        let columns = DesktopOverview.build(layout: layout, items: placed, windows: [], mode: .tabs).rows[0].columns
        #expect(columns.map(\.title).prefix(2) == [String(localized: "Minimized or hidden"), String(localized: "Unknown desktop")])
        #expect(columns.first { $0.title == String(localized: "Desktop 2") }?.count == 1)
    }

    @Test func tabsGoWhereTheirWindowInTheWindowsListIs() {
        let windows = [
            window("c1", app: "Google Chrome", title: "Jira board - Google Chrome - Work", space: one, pid: 5),
            window("c2", app: "Google Chrome", title: "Staging web - Google Chrome", space: two, pid: 5),
            var_minimized(window("c3", app: "Google Chrome", title: "Old notes - Google Chrome", space: nil, pid: 5)),
        ]
        let tabs = [
            tab("a1", win: 10, bounds: nil, pid: 5, title: "Jira board", app: "Google Chrome"), tab("a2", win: 10, bounds: nil, pid: 5, title: "Sprint 24"),
            tab("b1", win: 11, bounds: nil, pid: 5, title: "Staging web"),
            tab("c1", win: 12, bounds: nil, pid: 5, title: "Old notes"),
        ]
        let attached = DesktopOverview.attach(tabs: tabs, to: windows)
        #expect(attached.map(\.spaceKey) == [one, one, two, nil])
        #expect(attached[0].windowTitle == "Jira board - Google Chrome - Work")
        #expect(attached[3].isOnNoDesktop)
        // Overview: no "unknown" column, and the group is named by its window title without the browser's name.
        let columns = DesktopOverview.build(layout: layout, items: tabs, windows: windows, mode: .tabs).rows[0].columns
        #expect(columns.map(\.title).contains(String(localized: "Unknown desktop")) == false)
        let desk1 = columns.first { $0.title == String(localized: "Desktop 1") }
        #expect(desk1?.groups.first?.title == "Jira board")
    }

    @Test func twoBrowserWindowsShowingTheSameTitleAreMatchedOneToOne() {
        let windows = [
            window("c1", app: "Chrome", title: "Inbox - Google Chrome", space: one, pid: 5),
            window("c2", app: "Chrome", title: "Inbox - Google Chrome", space: two, pid: 5),
        ]
        let tabs = [tab("a", win: 10, bounds: nil, pid: 5, title: "Inbox"), tab("b", win: 11, bounds: nil, pid: 5, title: "Inbox")]
        #expect(DesktopOverview.attach(tabs: tabs, to: windows).map(\.spaceKey) == [one, two])
    }

    @Test func twoWindowsAtTheSameSpotGetTheirOwnPlaces() {
        let box = CGRect(x: 100, y: 80, width: 900, height: 700)
        let places = [
            WindowPlace(pid: 1, windowID: 7, bounds: box, space: one, isOnNone: false),
            WindowPlace(pid: 1, windowID: 8, bounds: box, space: two, isOnNone: false),
        ]
        let placed = WindowPlace.assign(to: [tab("a", win: 1, bounds: box), tab("b", win: 2, bounds: box)], places: places)
        #expect(placed.map(\.spaceKey) == [one, two])
    }

    @Test func aMinimizedWindowIsNotPutWhereYouAre() {
        var minimized = window("m", title: "Docs", space: nil)
        minimized.isMinimized = true
        let here = window("h", title: "Mail", space: two)
        let overview = DesktopOverview.build(layout: layout, items: [here, minimized], windows: [here, minimized], mode: .windows)
        let columns = overview.rows[0].columns
        #expect(columns[0].title == String(localized: "Minimized or hidden"))
        #expect(columns.first { $0.isHere }?.count == 1)
    }
}

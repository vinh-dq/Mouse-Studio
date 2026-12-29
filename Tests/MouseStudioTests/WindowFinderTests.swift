import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import MouseStudio

private struct Entry: WindowSearchable, Equatable {
    var appName: String
    var title: String
}

private let windows = [
    Entry(appName: "Safari", title: "Apple"),
    Entry(appName: "Google Chrome", title: "Báo cáo tháng 11 - Google Sheets"),
    Entry(appName: "Xcode", title: "AppModel.swift"),
    Entry(appName: "Terminal", title: "zsh — 80×24"),
    Entry(appName: "Finder", title: "Cửa sổ Tải xuống"),
]

@Suite("Window search")
struct WindowSearchTests {
    @Test func emptyQueryKeepsEveryWindowInOrder() {
        #expect(WindowSearch.filter(windows, query: "  ") == windows)
    }

    @Test func ignoresCaseAndAccents() {
        #expect(WindowSearch.filter(windows, query: "bao cao").map(\.appName) == ["Google Chrome"])
        #expect(WindowSearch.filter(windows, query: "TAI XUONG").map(\.appName) == ["Finder"])
        #expect(WindowSearch.filter(windows, query: "Tải").map(\.appName) == ["Finder"])
        #expect(WindowSearch.normalize("Đường") == "duong")
    }

    @Test func everyWordMustMatchInAnyOrder() {
        #expect(WindowSearch.filter(windows, query: "sheets chrome").map(\.appName) == ["Google Chrome"])
        #expect(WindowSearch.filter(windows, query: "chrome terminal").isEmpty)
    }

    @Test func startsOfWordsRankAboveMiddlesOfWords() {
        // "app" begins "Apple" (Safari's title) and "AppModel.swift", and is only inside no other title.
        let names = WindowSearch.filter(windows, query: "app").map(\.appName)
        #expect(names == ["Safari", "Xcode"])
    }

    @Test func equalMatchesKeepRecencyOrder() {
        let same = [Entry(appName: "A", title: "note 1"), Entry(appName: "B", title: "note 2")]
        #expect(WindowSearch.filter(same, query: "note").map(\.appName) == ["A", "B"])
    }

    @Test func lettersInOrderStillFindAWindow() {
        #expect(WindowSearch.filter(windows, query: "gsh").map(\.appName) == ["Google Chrome"])
    }
}

@Suite("Finder key")
struct FinderHoldTrackerTests {
    private let rightOption: UInt64 = 0x40 | 0x80000
    private let leftOption: UInt64 = 0x20 | 0x80000

    @Test func rightOptionAlonePressesAndReleases() {
        var tracker = FinderHoldTracker()
        #expect(tracker.flagsChanged(rightOption, key: .rightOption) == .pressed)
        #expect(tracker.flagsChanged(0, key: .rightOption) == .released)
    }

    @Test func theOtherOptionKeyDoesNotCount() {
        var tracker = FinderHoldTracker()
        #expect(tracker.flagsChanged(leftOption, key: .rightOption) == .none)
        #expect(tracker.flagsChanged(0, key: .rightOption) == .none)
    }

    @Test func holdingBothOptionKeysIsNotAPress() {
        var tracker = FinderHoldTracker()
        #expect(tracker.flagsChanged(0x60 | 0x80000, key: .rightOption) == .none)
    }

    @Test func anotherModifierSpoilsTheHold() {
        var tracker = FinderHoldTracker()
        _ = tracker.flagsChanged(rightOption, key: .rightOption)
        let withCommand = rightOption | 0x100000 | 0x8
        #expect(tracker.flagsChanged(withCommand, key: .rightOption) == .disturbed)
        #expect(tracker.flagsChanged(withCommand, key: .rightOption) == .none)
        // Back to the key alone: still the same hold, so it is not a new press.
        #expect(tracker.flagsChanged(rightOption, key: .rightOption) == .none)
        #expect(tracker.flagsChanged(0, key: .rightOption) == .released)
    }

    @Test func aModifierAlreadyDownMeansNoPress() {
        var tracker = FinderHoldTracker()
        let shiftThenOption = rightOption | 0x20000
        #expect(tracker.flagsChanged(shiftThenOption, key: .rightOption) == .none)
    }

    @Test func mouseUseWhileHeldSpoilsOnlyOnce() {
        var tracker = FinderHoldTracker()
        _ = tracker.flagsChanged(rightOption, key: .rightOption)
        #expect(tracker.otherInput() == .disturbed)
        #expect(tracker.otherInput() == .none)
        #expect(tracker.flagsChanged(0, key: .rightOption) == .released)
        #expect(tracker.otherInput() == .none)
    }

    @Test func rightCommandIsRecognisedByItsOwnBits() {
        var tracker = FinderHoldTracker()
        #expect(tracker.flagsChanged(0x10 | 0x100000, key: .rightCommand) == .pressed)
    }
}

@Suite("Finder settings")
struct WindowFinderSettingsTests {
    @Test func olderFilesWithoutTheSettingGetDefaults() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"schemaVersion":2}"#.utf8))
        #expect(config.windowFinder == WindowFinderSettings())
        #expect(config.windowFinder.isEnabled)
    }

    @Test func unknownKeyAndWildDelayFallBackSafely() throws {
        let json = #"{"windowFinder":{"key":"hyper","delay":99,"showPreviews":false}}"#
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8)).sanitized()
        #expect(config.windowFinder.key == .rightOption)
        #expect(config.windowFinder.delay == WindowFinderSettings.delayRange.upperBound)
        #expect(!config.windowFinder.showPreviews)
    }

    @Test func findWindowActionSurvivesSaving() throws {
        let data = try JSONEncoder().encode(Action.findWindow)
        #expect(try JSONDecoder().decode(Action.self, from: data) == .findWindow)
        #expect(Action.findWindow.isAllowed(for: .click))
        #expect(!Action.findWindow.isAllowed(for: .drag))
    }
}

private func window(_ id: String, _ app: String, _ title: String, bundle: String? = nil) -> WindowItem {
    WindowItem(id: id, pid: 1, windowID: nil, appName: app, bundleID: bundle ?? app, title: title, isMinimized: false,
               isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil)
}

@Suite("Finder list")
@MainActor
struct FinderModelTests {
    /// One desktop, so the windows are a single list; `available` is the width the screen leaves.
    private func model(size: FinderCardSize = .large, count: Int = 10, available: CGFloat = 1400) -> FinderModel {
        let model = FinderModel()
        model.spaceLayout = { [] }
        let items = (0..<count).map { window("w\($0)", "App \($0)", "Window \($0)") }
        model.begin(items: items, releaseKey: "⌥", showsPictures: false, cardSize: size, availableWidth: available)
        return model
    }

    @Test func startsOnTheWindowBeforeTheCurrentOne() {
        #expect(model().selection == 1)
        #expect(!model().interacted)
    }

    @Test func typingNarrowsAndSelectsTheBestMatch() {
        let model = model()
        model.type("window 7")
        #expect(model.results.map(\.id) == ["w7"])
        #expect(model.selection == 0)
        #expect(model.interacted)
        model.backspace()
        #expect(model.query == "window ")
    }

    @Test func cardsMoveByRowsAndStayAtTheEnds() {
        let model = model(count: 10)
        model.moveRow(1)
        #expect(model.selection == 5)
        model.moveRow(1)
        #expect(model.selection == 9)
        model.moveRow(1)
        #expect(model.selection == 9)
        model.moveRow(-1)
        #expect(model.selection == 5)
    }

    @Test func theCardSizeSetsHowManyFitInARow() {
        #expect(model(size: .large).columns == 4)
        #expect(model(size: .medium).columns == 5)
        #expect(model(size: .small).columns == 6)
        let small = model(size: .small, count: 14)
        small.moveRow(1)                       // from the second window, one row down
        #expect(small.selection == 7)
    }

    @Test func thePanelShrinksToFitANarrowScreen() {
        #expect(model(available: 1800).panelWidth == FinderMetrics.panelWidth)
        #expect(model(available: 800).panelWidth == 800)
    }

    @Test func leftAndRightMoveOneWindowAtATimeAndWrap() {
        let model = model(count: 3)
        model.move(1)
        #expect(model.selection == 2)
        model.move(1)
        #expect(model.selection == 0)
        model.move(-1)
        #expect(model.selection == 2)
    }

    @Test func upAndDownSkipWindowsTheTextDoesNotList() {
        let model = model(count: 12)   // rows of four: 0-3, 4-7, 8-11
        model.type("window 9")
        #expect(model.results.first?.id == "w9")
        model.moveRow(-1)              // nothing listed above
        #expect(model.selected?.id == "w9")
    }

    /// Three desktops side by side: desktop 1 holds a0-a3, desktop 2 holds b0, desktop 3 holds c0.
    private func desktops() -> FinderModel {
        let keys = [SpaceKey(display: 1, id: 1), SpaceKey(display: 1, id: 2), SpaceKey(display: 1, id: 3)]
        let model = FinderModel()
        model.spaceLayout = { [keys.enumerated().map { SpaceColumnInfo(key: $1, number: $0 + 1, isVisible: $0 == 0) }] }
        func item(_ id: String, _ key: SpaceKey) -> WindowItem {
            var w = window(id, "App", id)
            w.spaceKey = key
            return w
        }
        let items = ["a0", "a1", "a2", "a3"].map { item($0, keys[0]) } + [item("b0", keys[1]), item("c0", keys[2])]
        model.begin(items: items, releaseKey: "⌥", showsPictures: false, cardSize: .medium, availableWidth: 1400)
        return model
    }

    @Test func desktopsSideBySideHoldTwoCardsToARowAtMediumSize() {
        let model = desktops()
        #expect(!model.overview.isFlat)
        #expect(model.columns == 2)
    }

    @Test func rightAndLeftCrossFromOneDesktopToTheNext() {
        let model = desktops()
        model.select("a1")          // end of the first row of desktop 1: a0 a1 / a2 a3
        model.moveSide(1)
        #expect(model.selected?.id == "b0")
        model.moveSide(1)
        #expect(model.selected?.id == "c0")
        model.moveSide(-1)
        #expect(model.selected?.id == "b0")
        model.moveSide(-1)
        #expect(model.selected?.id == "a1")   // back to the end of the nearest row
    }

    @Test func upAndDownStayInsideOneDesktop() {
        let model = desktops()
        model.select("a1")
        model.moveRow(1)
        #expect(model.selected?.id == "a3")
        model.moveRow(1)
        #expect(model.selected?.id == "a3")   // does not leave for another desktop
        model.select("b0")
        model.moveRow(1)
        #expect(model.selected?.id == "b0")
    }

    @Test func closingAWindowKeepsTheSelectionNearby() {
        let model = model(count: 4)
        model.move(1)
        model.remove(id: "w2")
        #expect(model.results.count == 3)
        #expect(model.selection == 2)
    }

    @Test func aFreshListFollowsTheNewOrderUntilTheUserActs() {
        let model = model(count: 3)
        model.replace(items: [window("a", "A", "a"), window("b", "B", "b"), window("c", "C", "c")])
        #expect(model.selected?.id == "b")
        model.move(1)
        model.replace(items: [window("x", "X", "x"), window("c", "C", "c"), window("b", "B", "b")])
        #expect(model.selected?.id == "c")
    }

    @Test func choicesFromHistoryRaiseAWindow() {
        let model = model(count: 3)
        model.boost = { _, item in item.id == "w2" ? 500 : 0 }
        model.type("window")
        #expect(model.results.first?.id == "w2")
    }
}

@Suite("Finder history")
struct FinderHistoryTests {
    private let sheets = FinderHistory.windowKey(bundleID: "chrome", title: "Budget - Google Sheets")
    private let chrome = FinderHistory.appKey(bundleID: "chrome")

    @Test func whatYouPickedForATextComesFirstNextTime() {
        var history = FinderHistory()
        history.record(query: "sh", windowKey: sheets, appKey: chrome)
        history.record(query: "SH", windowKey: sheets, appKey: chrome)
        #expect(history.boost(query: "sh", windowKey: sheets, appKey: chrome) > history.boost(query: "sh", windowKey: "w:other|x", appKey: "a:other"))
    }

    @Test func aRelatedTextCountsLessThanTheSameText() {
        var history = FinderHistory()
        history.record(query: "sh", windowKey: sheets, appKey: chrome)
        let same = history.boost(query: "sh", windowKey: sheets, appKey: chrome)
        let longer = history.boost(query: "she", windowKey: sheets, appKey: chrome)
        #expect(longer > 0 && longer < same)
        #expect(history.boost(query: "zz", windowKey: sheets, appKey: chrome) == 0)
    }

    @Test func nothingIsLearnedFromAnEmptyText() {
        var history = FinderHistory()
        history.record(query: "  ", windowKey: sheets, appKey: chrome)
        #expect(history == FinderHistory())
    }

    @Test func theBoostHasALimitAndTheHistoryStaysSmall() {
        var history = FinderHistory()
        for _ in 0..<50 { history.record(query: "a", windowKey: sheets, appKey: chrome) }
        #expect(history.boost(query: "a", windowKey: sheets, appKey: chrome) == 150)
        for number in 0..<400 { history.record(query: "q\(number)", windowKey: sheets, appKey: chrome) }
        #expect(history.picks.count <= 300)
    }

    @Test func titlesAreMatchedWithoutAccents() {
        #expect(WindowSearch.matchedPositions(in: "Báo cáo tháng", query: "bao thang") == [0, 1, 2, 8, 9, 10, 11, 12])
        #expect(WindowSearch.matchedPositions(in: "Safari", query: "").isEmpty)
    }
}

// MARK: - Browser tabs

private func tab(
    _ id: String, _ title: String, _ url: String, window: Int = 1, windows: Int = 2, index: Int = 1, active: Bool = false,
    priv: Bool = false, name: String = "", browser: String = "Safari"
) -> WindowItem {
    var item = window_(id, browser, title)
    item.tab = BrowserTab(
        family: .chromium, windowID: 100 + window, windowNumber: window, windowCount: windows, windowName: name, windowTabCount: 3,
        tabIndex: index, tabKey: id, url: url, isActive: active, isPrivate: priv
    )
    return item
}

private func window_(_ id: String, _ app: String, _ title: String) -> WindowItem {
    WindowItem(id: id, pid: 1, windowID: nil, appName: app, bundleID: "com.google.Chrome", title: title, isMinimized: false,
               isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil)
}

@Suite("Browser tabs")
struct BrowserTabParsingTests {
    private let us = BrowserTabs.separatorField
    private let rs = BrowserTabs.separatorRecord

    @Test func readsWindowsAndTheirTabsInOrder() {
        let text = ["W\(us)11\(us)2\(us)normal\(us)research",
                    "T\(us)a\(us)First\(us)https://one.example/",
                    "T\(us)b\(us)Second\(us)https://two.example/x",
                    "W\(us)12\(us)1\(us)incognito\(us)",
                    "T\(us)c\(us)Third\(us)about:blank"].joined(separator: rs)
        let windows = BrowserTabs.parse(text)
        #expect(windows.count == 2)
        #expect(windows[0] == ParsedBrowserWindow(id: 11, activeIndex: 2, isPrivate: false, name: "research", tabs: [
            ParsedBrowserTab(key: "a", title: "First", url: "https://one.example/"),
            ParsedBrowserTab(key: "b", title: "Second", url: "https://two.example/x"),
        ]))
        #expect(windows[1].isPrivate)
        #expect(windows[1].tabs.map(\.url) == ["about:blank"])
    }

    @Test func readsAWindowsEdgesWhenTheBrowserGivesThem() {
        let text = ["W\(us)11\(us)1\(us)normal\(us)\(us)174,38,1710,1052",
                    "T\(us)a\(us)First\(us)https://one.example/",
                    "W\(us)12\(us)1\(us)normal\(us)\(us)",
                    "T\(us)b\(us)Second\(us)https://two.example/"].joined(separator: rs)
        let windows = BrowserTabs.parse(text)
        #expect(windows[0].bounds == CGRect(x: 174, y: 38, width: 1536, height: 1014))
        #expect(windows[1].bounds == nil)
    }

    @Test func titlesWithNewlinesAndEmptyAnswersAreSafe() {
        let text = "W\(us)1\(us)1\(us)normal\(us)\(rs)T\(us)k\(us)Two\nlines\(us)https://x.example"
        #expect(BrowserTabs.parse(text)[0].tabs[0].title == "Two\nlines")
        #expect(BrowserTabs.parse("").isEmpty)
        // A tab before any window, and a short record, are ignored rather than crashing.
        #expect(BrowserTabs.parse("T\(us)k\(us)x\(us)y\(rs)W\(us)1").isEmpty)
    }

    @Test func aTabKnowsItsSiteAndAddress() {
        let info = tab("a", "Docs", "https://www.docs.google.com/spreadsheets/d/1/edit").tab!
        #expect(info.host == "docs.google.com")
        #expect(info.address == "www.docs.google.com/spreadsheets/d/1/edit")
        #expect(tab("b", "Blank", "about:blank").tab!.host == "about:blank")
    }

    @Test func browsersAreToldApart() {
        #expect(BrowserFamily.of(bundleID: "com.apple.Safari") == .safari)
        #expect(BrowserFamily.of(bundleID: "com.google.Chrome") == .chromium)
        #expect(BrowserFamily.of(bundleID: "com.microsoft.edgemac") == .chromium)
        #expect(BrowserFamily.of(bundleID: "org.mozilla.firefox") == nil)
        #expect(BrowserFamily.of(bundleID: nil) == nil)
    }

    @Test func scriptsCarryTheWindowTabAndEscapedAddress() {
        let item = tab("77", "Quote", "https://x.example/?q=\"a\"\\b", window: 3, index: 4).tab!
        let script = BrowserTabs.selectScript(family: .chromium, bundleID: "com.google.Chrome", tab: item)
        #expect(script.contains("window id 103"))
        #expect(script.contains("set idx to 4"))
        #expect(script.contains("\"77\""))
        let safari = BrowserTabs.selectScript(family: .safari, bundleID: "com.apple.Safari", tab: item)
        #expect(safari.contains("https://x.example/?q=\\\"a\\\"\\\\b"))
        let closing = BrowserTabs.selectScript(family: .chromium, bundleID: "com.google.Chrome", tab: item, closing: true)
        #expect(closing.contains("if true then") && closing.contains("close tab idx of w"))
        #expect(script.contains("if false then"))
        #expect(BrowserTabs.listScript(family: .safari, bundleID: "com.apple.Safari").contains("current tab"))
    }
}

@Suite("Tab search")
struct TabSearchTests {
    private let items = [
        tab("a", "Sprint backlog", "https://docs.google.com/spreadsheets/d/1"),
        tab("b", "Pull requests", "https://github.com/acme/app/pulls"),
        tab("c", "Google Gemini", "https://gemini.google.com/app"),
    ]

    @Test func theAddressIsSearchedToo() {
        #expect(WindowSearch.filter(items, query: "github").map(\.id) == ["b"])
        #expect(WindowSearch.filter(items, query: "spreadsheets").map(\.id) == ["a"])
    }

    @Test func aTitleMatchRanksAboveAnAddressMatch() {
        // "google" is in the title of c and only in the address of a.
        #expect(WindowSearch.filter(items, query: "google").map(\.id) == ["c", "a"])
    }

    @Test func everyWordMustMatchTitleOrAddress() {
        #expect(WindowSearch.filter(items, query: "sprint docs").map(\.id) == ["a"])
        #expect(WindowSearch.filter(items, query: "sprint github").isEmpty)
    }

    @Test func tabsAreRememberedBySiteNotByTitle() {
        let first = tab("a", "(3) Inbox", "https://mail.example.com/u/0")
        let later = tab("b", "(9) Inbox", "https://mail.example.com/u/0")
        #expect(FinderHistory.key(for: first) == FinderHistory.key(for: later))
        #expect(FinderHistory.key(for: first) != FinderHistory.windowKey(bundleID: "com.google.Chrome", title: "(3) Inbox"))
    }

    @MainActor
    @Test func whatIsPickedInAPrivateWindowIsNotWrittenDown() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MouseStudioTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FinderHistoryStore(directory: directory, fileName: "tabs.json")
        store.record(query: "mail", item: tab("p", "Secret", "https://private.example/", priv: true))
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("tabs.json").path))
        store.record(query: "mail", item: tab("n", "Inbox", "https://mail.example/"))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("tabs.json").path))
        let boost = store.booster(query: "mail")
        #expect(boost(tab("x", "Other title", "https://mail.example/")) > boost(tab("y", "Inbox", "https://other.example/")))
    }
}

@Suite("Finder tabs list")
@MainActor
struct FinderTabsModelTests {
    private func model(query: String = "") -> FinderModel {
        let model = FinderModel()
        model.spaceLayout = { [] }
        let windows = [window("w1", "Safari", "Start"), window("w2", "Xcode", "AppModel")]
        let tabs = [
            tab("a", "Alpha", "https://a.example/", window: 1, index: 1),
            tab("b", "Bravo", "https://b.example/", window: 1, index: 2, active: true),
            tab("c", "Charlie", "https://c.example/", window: 2, index: 1, name: "research"),
        ]
        model.begin(items: windows, releaseKey: "⌥", showsPictures: false, mode: .windows, tabs: tabs)
        if !query.isEmpty { model.type(query) }
        return model
    }

    @Test func switchingKeepsWhatWasTypedAndSearchesTheOtherList() {
        let model = model(query: "a")
        #expect(model.results.allSatisfy { $0.tab == nil })
        model.setMode(.tabs)
        #expect(model.query == "a")
        #expect(model.results.allSatisfy { $0.tab != nil })
        model.setMode(.windows)
        #expect(model.mode == .windows)
        #expect(model.results.allSatisfy { $0.tab == nil })
    }

    @Test func tabsStartOnTheCurrentTab() {
        let model = model()
        model.setMode(.tabs)
        #expect(model.selected?.id == "b")
        #expect(model.panelWidth == FinderMetrics.panelWidth)
    }

    @Test func tabsAreGroupedByBrowserWindowAndStayOnScreenWhileTyping() {
        let model = model()
        model.setMode(.tabs)
        let groups = model.overview.rows[0].columns[0].groups
        #expect(groups.map { $0.items.map(\.id) } == [["a", "b"], ["c"]])
        model.type("alp")
        #expect(model.results.map(\.id) == ["a"])
        #expect(model.selection == 0)
        // What doesn't match is still drawn (faded), so the overview keeps all three tabs.
        #expect(model.overview.rows[0].columns[0].count == 3)
    }

    @Test func tabsThatArriveLaterFillAnEmptyList() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.begin(items: [], releaseKey: nil, showsPictures: false, mode: .tabs)
        model.setLoading(.tabs, true)
        #expect(model.isLoading && model.results.isEmpty)
        model.replace(tabs: [tab("a", "Alpha", "https://a.example/", active: true)], notices: [.needsAccess("Safari")])
        #expect(!model.isLoading)
        #expect(model.results.map(\.id) == ["a"])
        #expect(model.tabNotices == [.needsAccess("Safari")])
    }

    @Test func aClosedTabLeavesTheListAndTheSelectionStaysNearby() {
        let model = model()
        model.setMode(.tabs)
        model.removeTab(id: "b")
        #expect(model.results.map(\.id) == ["a", "c"])
        #expect(model.windowItems.count == 2)
        #expect(model.selected != nil)
        #expect(model.overview.rows[0].columns[0].groups.first?.items.count == 1)
    }

    @Test func listsOfTheOtherKindDoNotDisturbTheOneShown() {
        let model = model()
        model.replace(tabs: [tab("z", "Zulu", "https://z.example/")], notices: [])
        #expect(model.results.allSatisfy { $0.tab == nil })
        model.setMode(.tabs)
        #expect(model.results.map(\.id) == ["z"])
    }
}

@Suite("Tab settings")
struct TabSettingsTests {
    @Test func olderSettingsFilesGetTabSearchSwitchedOn() throws {
        let old = #"{"isEnabled": true, "key": "rightOption", "delay": 0.3}"#
        let settings = try JSONDecoder().decode(WindowFinderSettings.self, from: Data(old.utf8))
        #expect(settings.tabsEnabled)
        #expect(settings.tabShortcut == nil)
        #expect(settings.enlargesOnHover)
    }

    @Test func theTwoShortcutsCannotBeTheSame() {
        let combo = KeyCombo(keyCode: 44, modifiers: .option, keyLabel: "/")
        var settings = WindowFinderSettings()
        settings.shortcut = combo
        settings.tabShortcut = combo
        #expect(settings.clamped().tabShortcut == nil)
        settings.tabShortcut = KeyCombo(keyCode: 17, modifiers: .option, keyLabel: "T")
        #expect(settings.clamped().tabShortcut != nil)
    }

    @Test func settingsRoundTrip() throws {
        var settings = WindowFinderSettings()
        settings.tabsEnabled = false
        settings.enlargesOnHover = false
        settings.tabShortcut = KeyCombo(keyCode: 17, modifiers: [.option, .shift], keyLabel: "T")
        let decoded = try JSONDecoder().decode(WindowFinderSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
    }
}

@Suite("Finder height")
@MainActor
struct FinderHeightTests {
    @Test func windowsAndTabsShareOneHeight() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        func item(_ id: String) -> WindowItem {
            WindowItem(id: id, pid: 1, windowID: nil, appName: "App", bundleID: "App", title: id, isMinimized: false,
                       isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil)
        }
        let few = [item("a"), item("b")]
        model.begin(items: few, releaseKey: "⌥", showsPictures: false, availableWidth: 1500)
        let windows = model.contentHeight
        model.begin(items: (0..<30).map { item("t\($0)") }, releaseKey: "⌥", showsPictures: false, availableWidth: 1500)
        #expect(model.contentHeight == windows)
    }
}

@Suite("Finder filter row")
@MainActor
struct FinderFilterRowTests {
    private func model(mode: FinderMode = .windows, recentURLs: [String] = []) -> FinderModel {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.recentTabURLs = recentURLs
        let windows = [
            window("w1", "Safari", "Start"), window("w2", "Xcode", "AppModel"), window("w3", "Safari", "Docs"),
            window("w4", "Mail", "Inbox"), window("w5", "Xcode", "Tests"), window("w6", "Xcode", "Notes"),
        ]
        let tabs = [
            tab("a", "Zed", "https://zeta.example/one", index: 1),
            tab("b", "Pull requests", "https://github.com/a/pulls", index: 2, active: true),
            tab("c", "Issue", "https://github.com/a/issues/1", index: 3),
            tab("d", "Pull requests", "https://github.com/a/pulls#files", window: 2, index: 1),
            tab("e", "Alpha", "https://alpha.example/", window: 2, index: 2),
            tab("f", "Beta", "https://beta.example/", window: 2, index: 3),
        ]
        model.begin(items: windows, releaseKey: nil, showsPictures: false, mode: mode, tabs: tabs)
        return model
    }

    @Test func windowChipsFollowTheOrderTheAppsWereUsedIn() {
        // Not by how many windows an app has: Xcode has most but was not the one used first.
        #expect(model().chips.map(\.label) == ["Safari", "Xcode", "Mail"])
        #expect(model().chips.map(\.count) == [2, 3, 1])
    }

    @Test func tabChipsPutTheBusiestSitesFirstThenGoByName() {
        #expect(model(mode: .tabs).chips.map(\.key) == ["github.com", "alpha.example", "beta.example", "zeta.example"])
        #expect(model(mode: .tabs).chips.first?.count == 3)
    }

    @Test func aChipListsOnlyItsOwnItemsAndLetsGoWhenChosenAgain() {
        let model = model()
        model.toggleChip("Xcode")
        #expect(model.isFiltering)
        #expect(Set(model.results.map(\.id)) == ["w2", "w5", "w6"])
        #expect(model.selection == 0)
        model.type("tests")
        #expect(model.results.map(\.id) == ["w5"])
        model.toggleChip("Xcode")
        #expect(model.chip == nil)
        #expect(model.results.map(\.id) == ["w5"])
    }

    @Test func aChipIsDroppedWhenTheModeChanges() {
        let model = model()
        model.toggleChip("Xcode")
        model.setMode(.tabs)
        #expect(model.chip == nil)
        #expect(model.results.count == 6)
    }

    @Test func tabsOfTheSamePageAreMarkedAsRepeats() {
        // The address after "#" doesn't make it another page.
        #expect(model(mode: .tabs).duplicates == ["b", "d"])
    }

    @Test func recentWindowsAreTheOnesAfterTheCurrentOne() {
        #expect(model().recents.map(\.id) == ["w2", "w3", "w4", "w5", "w6"])
    }

    @Test func recentTabsAreTheOnesPickedBeforeLatestFirst() {
        let recent = model(mode: .tabs, recentURLs: ["https://alpha.example/", "https://gone.example/", "https://zeta.example/one"]).recents
        #expect(recent.map(\.id) == ["e", "a"])
        #expect(model(mode: .tabs).recents.isEmpty)
    }
}

@Suite("Finder filter row room")
@MainActor
struct FinderFilterRowRoomTests {
    @Test func theRowKeepsItsPlaceWhileTheOtherListLoadsAfterASwitch() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.begin(items: [window("w1", "Safari", "Start"), window("w2", "Xcode", "Docs")], releaseKey: nil, showsPictures: false)
        #expect(model.showsFilterRow)
        let height = model.contentHeight
        // The tabs are not here yet.
        model.setLoading(.tabs, true)
        model.setMode(.tabs)
        #expect(model.items.isEmpty)
        #expect(model.showsFilterRow)
        #expect(model.contentHeight == height)
        model.replace(tabs: [tab("a", "Alpha", "https://a.example/")], notices: [])
        #expect(model.showsFilterRow)
        #expect(model.contentHeight == height)
    }

    @Test func noRowWhenThereIsNothingAtAll() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.begin(items: [], releaseKey: nil, showsPictures: false)
        #expect(!model.showsFilterRow)
    }
}

@Suite("Finder filter row, review fixes")
@MainActor
struct FinderFilterRowFixTests {
    private func windows() -> FinderModel {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.begin(items: [
            window("w1", "Safari", "Start"), window("w2", "Xcode", "AppModel"), window("w3", "Safari", "Docs"),
            window("w4", "Xcode", "Tests"), window("w5", "Xcode", "Notes"),
        ], releaseKey: nil, showsPictures: false)
        return model
    }

    @Test func aChipAloneDoesNotSelectTheWindowYouAreOn() {
        let model = windows()
        model.toggleChip("Safari")
        // w1 is the window you came from; the other Safari window is the one to go to.
        #expect(model.results.map(\.id) == ["w1", "w3"])
        #expect(model.selected?.id == "w3")
    }

    @Test func aChipKeepsTheSelectionWhenItStillHasIt() {
        let model = windows()
        model.select("w5")
        model.toggleChip("Xcode")
        #expect(model.selected?.id == "w5")
        model.toggleChip("Xcode")
        #expect(model.selected?.id == "w5")
    }

    @Test func clearingWithNothingTypedLetsGoOfTheChip() {
        let model = windows()
        model.toggleChip("Xcode")
        model.type("no")
        model.clearQuery()
        #expect(model.query.isEmpty)
        #expect(model.chip == "Xcode")
        model.clearQuery()
        #expect(model.chip == nil)
    }

    @Test func openingAgainStartsWithoutTheSizeAnEarlierSwitchFroze() {
        let model = windows()
        model.setLoading(.tabs, true)
        model.setMode(.tabs)
        #expect(model.showsFilterRow)
        model.begin(items: [], releaseKey: nil, showsPictures: false)
        #expect(!model.showsFilterRow)
        #expect(model.animatesResize)
    }

    @Test func onlyWebPagesGetChipsAndCountAsRepeats() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        let tabs = [
            tab("a", "Blank", "about:blank"), tab("b", "Blank", "about:blank", index: 2),
            tab("c", "Notes", "file:///Users/me/notes.txt", index: 3),
            tab("d", "Site", "https://site.example/", index: 4), tab("e", "Site", "https://site.example", index: 5),
        ]
        model.begin(items: [], releaseKey: nil, showsPictures: false, mode: .tabs, tabs: tabs)
        #expect(model.chips.map(\.key) == ["site.example"])
        // A trailing slash doesn't make another page.
        #expect(model.duplicates == ["d", "e"])
    }

    @Test func theRecentTabsLeaveOutThePageYouAreMostLikelyOn() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.recentTabURLs = ["https://b.example/", "https://a.example/"]
        let tabs = [
            tab("a", "Alpha", "https://a.example/", index: 1),
            tab("b", "Bravo", "https://b.example/", index: 2, active: true),
        ]
        model.begin(items: [], releaseKey: nil, showsPictures: false, mode: .tabs, tabs: tabs)
        #expect(model.recents.map(\.id) == ["a"])
    }
}

@Suite("Browser window for tabs")
struct BrowserWindowForTabsTests {
    private func browserWindow(_ id: String, _ title: String) -> WindowItem { window(id, "Google Chrome", title) }

    @Test func aWindowIsGivenToTabsOnlyWhenNoOtherWindowCouldBeIt() {
        let windows = [browserWindow("w1", "Inbox - Mail"), browserWindow("w2", "Docs - Notes")]
        let alone = tab("t1", "Inbox", "https://m.example/", window: 1, windows: 2, active: true)
        let result = DesktopOverview.attach(tabs: [alone], to: windows)
        #expect(result[0].hostWindowID == "w1")
    }

    @Test func twoWindowsWithTheSameTitleGetNoPicture() {
        let windows = [browserWindow("w1", "New Tab"), browserWindow("w2", "New Tab")]
        let tabs = [
            tab("t1", "New Tab", "https://a.example/", window: 1, windows: 2, active: true),
            tab("t2", "New Tab", "https://b.example/", window: 2, windows: 2, active: true),
        ]
        let result = DesktopOverview.attach(tabs: tabs, to: windows)
        #expect(result.allSatisfy { $0.hostWindowID == nil })
    }
}

@Suite("Recent windows")
struct WindowRecencyTests {
    private func items(_ ids: [CGWindowID]) -> [WindowItem] {
        ids.map {
            WindowItem(id: "w\($0)", pid: 1, windowID: $0, appName: "App", bundleID: "a", title: "\($0)", isMinimized: false,
                       isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil)
        }
    }

    @Test func followsTheOrderOfUseNotTheOrderOfTheList() {
        var recency = WindowRecency()
        for id: CGWindowID in [7, 3, 6, 1] { recency.note(id) }
        recency.current = 1
        #expect(recency.recent(in: items([1, 2, 3, 4, 5, 6, 7]), count: 5).compactMap(\.windowID) == [6, 3, 7, 2, 4])
    }

    @Test func usingAWindowAgainMovesItToTheFrontOnce() {
        var recency = WindowRecency()
        for id: CGWindowID in [1, 2, 1] { recency.note(id) }
        #expect(recency.order == [1, 2])
    }

    @Test func closedWindowsAreSkippedAndWithNoCurrentWindowTheLatestShows() {
        var recency = WindowRecency()
        for id: CGWindowID in [2, 9] { recency.note(id) }
        #expect(recency.recent(in: items([1, 2]), count: 5).compactMap(\.windowID) == [2, 1])
    }

    @Test func beforeAnythingWasSeenTheListsOwnOrderIsUsed() {
        #expect(WindowRecency().recent(in: items([1, 2, 3, 4, 5, 6, 7]), count: 5).compactMap(\.windowID) == [2, 3, 4, 5, 6])
    }
}

@Suite("Finder search editing")
@MainActor
struct FinderEditingTests {
    private let rightOption = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40)
    private let bothOptions = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x60)

    private func model(_ query: String) -> FinderModel {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.begin(items: [], releaseKey: nil, showsPictures: false)
        model.type(query)
        return model
    }

    private func command(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags, holding: FinderKey? = nil) -> FinderEditing.Command? {
        FinderEditing.command(keyCode: code, characters: characters, modifiers: FinderEditing.modifiers(flags, holding: holding))
    }

    @Test func theHeldKeyIsNotAModifier() {
        #expect(command(51, "", rightOption, holding: .rightOption) == .deleteCharacter)
        #expect(command(51, "", bothOptions, holding: .rightOption) == .deleteWord)
        #expect(command(51, "", rightOption) == .deleteWord)
        let rightCommand = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x10)
        #expect(FinderEditing.modifiers(rightCommand, holding: .rightCommand).isEmpty)
        let rightControl = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.control.rawValue | 0x2000)
        #expect(FinderEditing.modifiers(rightControl, holding: .rightControl).isEmpty)
    }

    @Test func editingKeys() {
        #expect(command(0, "a", .command) == .selectAll)
        #expect(command(0, "a", [.command, rightOption], holding: .rightOption) == .selectAll)
        #expect(command(9, "v", .command) == .paste)
        #expect(command(51, "", .command) == .clearAll)
        #expect(command(117, "", []) == .deleteForward)
        #expect(command(13, "w", .command) == nil)
        #expect(command(0, "a", []) == nil)
    }

    @Test func wordsAreErasedFromTheEnd() {
        #expect(FinderEditing.deletingLastWord("bao cao thang") == "bao cao ")
        #expect(FinderEditing.deletingLastWord("bao cao  ") == "bao ")
        #expect(FinderEditing.deletingLastWord("Cửa sổ") == "Cửa ")
        #expect(FinderEditing.deletingLastWord("chrome") == "")
        #expect(FinderEditing.deletingLastWord("...") == "")
    }

    @Test func pasteIsOneLine() {
        #expect(FinderEditing.pasted("  bao cao\r\n\tthang 11\n") == "bao cao thang 11")
        #expect(FinderEditing.pasted("\n") == "")
        #expect(FinderEditing.pasted(String(repeating: "a", count: 500)).count == 100)
    }

    @Test func selectAllThenTypeOrErase() {
        let typed = model("bao cao")
        typed.selectAll()
        #expect(typed.isAllSelected)
        typed.type("x")
        #expect(typed.query == "x")
        #expect(!typed.isAllSelected)
        for erase in [typed.backspace, typed.deleteWord, { typed.type(" ") }] {
            typed.type("two words")
            typed.selectAll()
            erase()
            #expect(typed.query == "")
            #expect(!typed.isAllSelected)
        }
        typed.selectAll()
        #expect(!typed.isAllSelected)
    }

    @Test func switchingListsDropsTheSelection() {
        let typed = model("abc")
        typed.selectAll()
        typed.setMode(.tabs)
        #expect(!typed.isAllSelected)
        #expect(typed.query == "abc")
    }

    @Test func theOtherKeyOfTheSameKindIsNotARelease() {
        var tracker = FinderHoldTracker()
        let right: UInt64 = 0x40 | 0x80000
        #expect(tracker.flagsChanged(right, key: .rightOption) == .pressed)
        #expect(tracker.flagsChanged(0x60 | 0x80000, key: .rightOption) == .disturbed)
        #expect(tracker.flagsChanged(right, key: .rightOption) == .none)
        #expect(tracker.flagsChanged(0, key: .rightOption) == .released)
    }
}

@MainActor
@Suite("Window pictures")
struct WindowPictureTests {
    @Test func picturesStayForTheNextOpening() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        let items = [window("a", "Safari", "Apple"), window("b", "Xcode", "Project")]
        model.begin(items: items, releaseKey: nil, showsPictures: true)
        model.setThumbnail(NSImage(size: NSSize(width: 10, height: 10)), for: "a")
        model.setThumbnail(NSImage(size: NSSize(width: 10, height: 10)), for: "b")
        model.clear()
        // "b" was closed in between: its picture is let go.
        model.begin(items: [items[0]], releaseKey: nil, showsPictures: true)
        #expect(Set(model.thumbnails.keys) == ["a"])
        model.clear()
        model.begin(items: items, releaseKey: nil, showsPictures: false)
        #expect(model.thumbnails.isEmpty)
    }
}

@Suite("Closed windows")
struct ClosedWindowTests {
    @Test func onlyAWindowShownNowhereCountsAsClosed() {
        #expect(WindowCatalog.isClosed(orderedIn: false, isAppHidden: false, inAccessibility: false))
        // On another desktop, hidden with ⌘H, minimized, or macOS can't say: still a window.
        #expect(!WindowCatalog.isClosed(orderedIn: true, isAppHidden: false, inAccessibility: false))
        #expect(!WindowCatalog.isClosed(orderedIn: false, isAppHidden: true, inAccessibility: false))
        #expect(!WindowCatalog.isClosed(orderedIn: false, isAppHidden: false, inAccessibility: true))
        #expect(!WindowCatalog.isClosed(orderedIn: nil, isAppHidden: false, inAccessibility: false))
    }
}

@MainActor
@Suite("Tabs read again")
struct RefreshedTabTests {
    private func tab(_ position: Int, _ url: String) -> WindowItem {
        let info = BrowserTab(family: .safari, windowID: 1, windowNumber: 1, windowCount: 1, windowName: "", windowTabCount: 3,
                              tabIndex: position, tabKey: "\(position)", url: url, isActive: false, isPrivate: false)
        return WindowItem(id: "t:1:1:\(position)", pid: 1, windowID: nil, appName: "Safari", bundleID: "com.apple.Safari", title: url,
                          isMinimized: false, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil, tab: info)
    }

    @Test func theChosenPageStaysChosenWhenSafariTabsMove() {
        let model = FinderModel()
        model.spaceLayout = { [] }
        model.begin(items: [], releaseKey: nil, showsPictures: false, mode: .tabs,
                    tabs: [tab(1, "https://a.example"), tab(2, "https://b.example")])
        model.select("t:1:1:2")
        model.replace(tabs: [tab(1, "https://new.example"), tab(2, "https://a.example"), tab(3, "https://b.example")], notices: [])
        #expect(model.selected?.tab?.url == "https://b.example")
    }
}

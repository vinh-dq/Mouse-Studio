import AppKit

/// Sizes of the finder's panel. The panel is a glass card with room around it for its shadow.
enum FinderMetrics {
    static let inset: CGFloat = 48
    static let panelWidth: CGFloat = 1120
    static let searchHeight: CGFloat = 62
    static let railHeight: CGFloat = 46
    static let infoHeight: CGFloat = 58
    static let hintHeight: CGFloat = 42
    static let noticeHeight: CGFloat = 36
    static let emptyHeight: CGFloat = 170
    static let cornerRadius: CGFloat = 30
    /// The least the scrolling body is ever made, so a list of a few windows doesn't look cramped.
    static let minBody: CGFloat = 250

    static let bodyPadding: CGFloat = 20
    static let cardGap: CGFloat = 12
    static let cardPadding: CGFloat = 7
    /// Two lines of a name and a line for the app.
    static let cardTitleHeight: CGFloat = 52
    static let sectionHeader: CGFloat = 42
    static let displayLabel: CGFloat = 28
    static let sectionGap: CGFloat = 8

    // Tabs: a browser window holds its tabs, three to a row.
    static let tabColumns = 3
    static let tabHeight: CGFloat = 50
    static let tabGap: CGFloat = 6
    static let tabGroupHeader: CGFloat = 32
    static let tabGroupPadding: CGFloat = 8

    static func width(available: CGFloat) -> CGFloat { min(panelWidth, available) }

    static func cardWidth(panelWidth: CGFloat, columns: Int) -> CGFloat {
        (panelWidth - 2 * bodyPadding - CGFloat(columns - 1) * cardGap) / CGFloat(columns)
    }

    /// A picture 16 : 10 with the name under it.
    static func cardHeight(panelWidth: CGFloat, columns: Int) -> CGFloat {
        let inner = cardWidth(panelWidth: panelWidth, columns: columns) - 2 * cardPadding
        return 2 * cardPadding + inner * 0.625 + cardTitleHeight
    }
}

/// What the finder looks through: the open windows, or the tabs of the browsers.
enum FinderMode: Sendable {
    case windows, tabs
}

/// What the finder shows: every window or tab, grouped by desktop, with what was typed, which one is selected.
@MainActor
final class FinderModel: ObservableObject {
    @Published private(set) var windowItems: [WindowItem] = []
    @Published private(set) var tabItems: [WindowItem] = []
    @Published private(set) var mode = FinderMode.windows
    @Published private(set) var loading: Set<FinderMode> = []
    @Published private(set) var tabNotices: [TabNotice] = []
    /// The items the typed text lists, best first. Everything else stays on screen, faded.
    @Published private(set) var results: [WindowItem] = []
    @Published private(set) var query = ""
    @Published private(set) var selection = 0
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    @Published private(set) var contentHeight: CGFloat = FinderMetrics.emptyHeight + FinderMetrics.searchHeight + FinderMetrics.hintHeight
    @Published var isVisible = false
    /// The key to let go of to switch, shown in the hint line; nil when the list was opened by a mouse button.
    @Published private(set) var releaseKey: String?
    /// Whether windows are shown as pictures (previews on, and Screen Recording allowed).
    @Published private(set) var showsPictures = false
    /// Whether browser tabs can be searched; without it the Windows/Tabs switch is not shown.
    @Published private(set) var tabsEnabled = true
    @Published private(set) var cardSize = FinderCardSize.small
    /// Logos of websites by site name, for the tabs.
    @Published private(set) var favicons: [String: NSImage] = [:]
    /// The desktops, each with its apps and windows (or its browser windows and tabs).
    @Published private(set) var overview = DesktopOverview()

    /// The list being searched.
    var items: [WindowItem] { mode == .windows ? windowItems : tabItems }
    var isLoading: Bool { loading.contains(mode) }
    var hasTypedText: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Windows per row.
    var columns: Int { cardSize.columns }

    /// True once the user typed, selected or looked at something. Letting go of the key then switches windows.
    private(set) var interacted = false
    var onCommit: ((Int) -> Void)?
    /// A click on a window or tab, which may be one the typed text has faded (not in `results`).
    var onCommitItem: ((WindowItem) -> Void)?
    /// A click on "Windows" or "Tabs" in the search line.
    var onSetMode: ((FinderMode) -> Void)?
    /// Extra score for windows the user has picked before for what they typed.
    var boost: ((String, WindowItem) -> Int)?
    /// The same, made once for a typed text, so a long list isn't prepared again for every item.
    var boosterFor: ((String) -> (WindowItem) -> Int)?
    /// Where the desktops are; replaced in the demo.
    var spaceLayout: () -> [[SpaceColumnInfo]] = { WindowSpaces.layout() }
    private var folded: [String: FoldedWindow] = [:]
    /// The most height the scrolling body may take on this screen.
    private var bodyBudget: CGFloat = 520
    private var availableWidth: CGFloat = FinderMetrics.panelWidth + 2 * FinderMetrics.inset
    /// The ids of every item as the rows are laid out, top to bottom, for moving with the arrow keys.
    private var rows: [[String]] = []

    var panelWidth: CGFloat { FinderMetrics.width(available: availableWidth) }

    private var openedPointer = NSEvent.mouseLocation
    private var pointerMoved = false

    var selected: WindowItem? { results.indices.contains(selection) ? results[selection] : nil }

    /// Every item in the order they are drawn, to take their pictures in that order.
    var itemsInViewOrder: [WindowItem] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.flatMap { $0 }.compactMap { byID[$0] }
    }

    func begin(
        items: [WindowItem],
        releaseKey: String?,
        showsPictures: Bool,
        mode: FinderMode = .windows,
        tabs: [WindowItem] = [],
        tabsEnabled: Bool = true,
        cardSize: FinderCardSize = .small,
        bodyBudget: CGFloat = 520,
        availableWidth: CGFloat = FinderMetrics.panelWidth + 2 * FinderMetrics.inset
    ) {
        self.tabsEnabled = tabsEnabled
        self.cardSize = cardSize
        self.bodyBudget = bodyBudget
        self.availableWidth = availableWidth
        self.mode = mode
        windowItems = items
        tabItems = tabs
        tabNotices = []
        loading = []
        fold(items + tabs)
        rebuildOverview()
        self.releaseKey = releaseKey
        self.showsPictures = showsPictures
        query = ""
        interacted = false
        thumbnails = [:]
        pointerMoved = false
        openedPointer = NSEvent.mouseLocation
        refilter(keeping: nil)
    }

    func clear() {
        windowItems = []
        tabItems = []
        tabNotices = []
        loading = []
        folded = [:]
        overview = DesktopOverview()
        rows = []
        mode = .windows
        results = []
        thumbnails = [:]
        query = ""
    }

    /// A fresh list (after a window was closed, say): the query and the selected window are kept where possible.
    func replace(items: [WindowItem]) {
        windowItems = items
        fold(items)
        loading.remove(.windows)
        rebuildOverview()
        if mode == .windows {
            // Until the user does something, the list may still be a cached one; the choice follows the fresh order.
            refilter(keeping: interacted ? selected?.id : nil)
        } else {
            updateHeight()
        }
    }

    /// The tabs just read from the browsers (or the ones that couldn't be read, with the reason).
    func replace(tabs: [WindowItem], notices: [TabNotice]) {
        tabItems = tabs
        tabNotices = notices
        fold(tabs)
        loading.remove(.tabs)
        rebuildOverview()
        if mode == .tabs {
            refilter(keeping: interacted ? selected?.id : nil)
        } else {
            updateHeight()
        }
    }

    func dropReleaseKey() {
        releaseKey = nil
    }

    func setLoading(_ mode: FinderMode, _ isLoading: Bool) {
        if isLoading { loading.insert(mode) } else { loading.remove(mode) }
    }

    /// Switches between windows and tabs. What was typed stays.
    func setMode(_ new: FinderMode) {
        guard new != mode else { return }
        mode = new
        interacted = true
        rebuildOverview()
        refilter(keeping: nil)
    }

    func removeTab(id: String) {
        tabItems.removeAll { $0.id == id }
        rebuildOverview()
        refilter(keeping: nil, nearIndex: selection)
    }

    func remove(id: String) {
        windowItems.removeAll { $0.id == id }
        rebuildOverview()
        refilter(keeping: nil, nearIndex: selection)
    }

    // MARK: Typing

    func type(_ text: String) {
        query += text
        interacted = true
        refilter(keeping: nil)
    }

    func backspace() {
        guard !query.isEmpty else { return }
        query.removeLast()
        interacted = true
        refilter(keeping: nil)
    }

    func clearQuery() {
        guard !query.isEmpty else { return }
        query = ""
        refilter(keeping: nil)
    }

    // MARK: Selection

    /// Left and right: the next or previous window in the order they are drawn, skipping the ones the text doesn't list.
    func move(_ step: Int) {
        let order = listedInViewOrder()
        guard !order.isEmpty else { return }
        let current = selected.flatMap { item in order.firstIndex(of: item.id) } ?? 0
        select(order[(current + step % order.count + order.count) % order.count])
    }

    /// Up and down: the nearest listed window in the rows above or below, in the same column if there is one.
    func moveRow(_ direction: Int) {
        guard let id = selected?.id else { return }
        let listed = Set(listedInViewOrder())
        guard let row = rows.firstIndex(where: { $0.contains(id) }), let column = rows[row].firstIndex(of: id) else { return }
        var target = row + direction
        while rows.indices.contains(target) {
            let candidates = rows[target].enumerated().filter { listed.contains($0.element) }
            if let best = candidates.min(by: { abs($0.offset - column) < abs($1.offset - column) }) {
                select(best.element)
                return
            }
            target += direction
        }
    }

    /// The pointer is over a window. Ignored until the pointer really moves, so a list that opens under a resting
    /// pointer doesn't select whatever is there.
    func hover(_ item: WindowItem) {
        if !pointerMoved {
            let now = NSEvent.mouseLocation
            guard hypot(now.x - openedPointer.x, now.y - openedPointer.y) > 3 else { return }
            pointerMoved = true
        }
        guard item.id != selected?.id else { return }
        select(item.id)
    }

    func setFavicon(_ image: NSImage, for host: String) {
        favicons[host] = image
    }

    func setThumbnail(_ image: NSImage, for id: String) {
        thumbnails[id] = image
    }

    // MARK: Private

    private func select(_ id: String) {
        guard let index = results.firstIndex(where: { $0.id == id }) else { return }
        selection = index
        interacted = true
    }

    private func listedInViewOrder() -> [String] {
        let listed = Set(results.map(\.id))
        return rows.flatMap { $0 }.filter { listed.contains($0) }
    }

    private func rebuildOverview() {
        let started = Date()
        let built = DesktopOverview.build(layout: spaceLayout(), items: items, windows: windowItems, mode: mode)
        overview = built.isUseful ? built : DesktopOverview.flat(items: items, mode: mode)
        rows = Self.rows(of: overview, mode: mode, columns: columns)
        let took = Date().timeIntervalSince(started) * 1000
        if took > 8 { FinderLog.shared.note(String(format: "desktop overview built in %.0f ms", took)) }
    }

    /// The rows as they are drawn: windows in cards `columns` to a row for each desktop, tabs three to a row for each
    /// browser window.
    private static func rows(of overview: DesktopOverview, mode: FinderMode, columns: Int) -> [[String]] {
        var result: [[String]] = []
        func add(_ ids: [String], perRow: Int) {
            var index = 0
            while index < ids.count {
                result.append(Array(ids[index..<min(index + perRow, ids.count)]))
                index += perRow
            }
        }
        for row in overview.rows {
            for column in row.columns {
                if mode == .windows {
                    add(column.groups.flatMap { $0.items.map(\.id) }, perRow: columns)
                } else {
                    for group in column.groups { add(group.items.map(\.id), perRow: FinderMetrics.tabColumns) }
                }
            }
        }
        return result
    }

    private func fold(_ list: [WindowItem]) {
        for item in list where folded[item.id] == nil { folded[item.id] = FoldedWindow(item) }
        // Items that are gone are dropped now and then, so the table doesn't grow over a long session.
        if folded.count > 4 * (windowItems.count + tabItems.count) + 64 {
            let live = Set((windowItems + tabItems).map(\.id))
            folded = folded.filter { live.contains($0.key) }
        }
    }

    private func refilter(keeping id: String?, nearIndex: Int? = nil) {
        let typed = query
        let booster = boosterFor?(typed)
        let boost = self.boost
        let table = folded
        results = WindowSearch.filter(
            items,
            query: query,
            folded: { table[$0.id] ?? FoldedWindow($0) },
            boost: { booster?($0) ?? boost?(typed, $0) ?? 0 }
        )
        if let id, let index = results.firstIndex(where: { $0.id == id }) {
            selection = index
        } else if let nearIndex {
            selection = min(nearIndex, max(0, results.count - 1))
        } else {
            selection = defaultSelection()
        }
        updateHeight()
    }

    private func defaultSelection() -> Int {
        guard !hasTypedText else { return 0 }
        if mode == .tabs {
            // Where you are now, so the arrows start from it.
            return results.firstIndex { $0.tab?.isActive == true } ?? 0
        }
        // With nothing typed, the window just left is first, so the one before it is the natural choice.
        return results.count > 1 ? 1 : 0
    }

    /// The panel is as tall as what it holds, up to what the screen allows; beyond that the body scrolls.
    private func updateHeight() {
        var chrome = FinderMetrics.searchHeight + FinderMetrics.hintHeight
        if mode == .tabs, !tabNotices.isEmpty { chrome += FinderMetrics.noticeHeight }
        if items.isEmpty {
            contentHeight = chrome + FinderMetrics.emptyHeight
            return
        }
        if !overview.isFlat { chrome += FinderMetrics.railHeight }
        if !results.isEmpty { chrome += FinderMetrics.infoHeight }
        let needed = overview.neededHeight(mode: mode, panelWidth: panelWidth, columns: columns)
        contentHeight = chrome + max(FinderMetrics.minBody, min(needed, bodyBudget))
    }
}

import AppKit
import SwiftUI

/// Sizes of the finder's panel. The panel is a glass card with room around it for its shadow.
enum FinderMetrics {
    /// The popup's shadow (blur radius and downward offset). The panel has room for all of it, well past where it
    /// fades to nothing, so its edge never cuts the shadow.
    static let shadowRadius: CGFloat = 30
    static let shadowOffset: CGFloat = 16
    static let inset: CGFloat = ceil(shadowRadius * 2.5 + shadowOffset)
    static let panelWidth: CGFloat = 1600
    /// The search pill with its room around it, and the footer pill (the chosen window and the keys) with its.
    static let searchHeight: CGFloat = 82
    static let footerHeight: CGFloat = 36
    /// The row of recent windows and filter chips under the search line.
    static let filterHeight: CGFloat = 60
    static let noticeHeight: CGFloat = 36
    static let emptyHeight: CGFloat = 170
    static let cornerRadius: CGFloat = 38
    /// The least the scrolling body is ever made, so a list of a few windows doesn't look cramped.
    static let minBody: CGFloat = 250
    /// How tall the scrolling body is, on a screen with room; the list is this tall however few windows or tabs it holds.
    static let bodyHeight: CGFloat = 780

    static let bodyPadding: CGFloat = 14
    static let cardGap: CGFloat = 12
    static let cardPadding: CGFloat = 0
    /// Two lines of a name and a line for the app.
    static let cardTitleHeight: CGFloat = 52
    /// With desktops side by side the cards are narrow: smaller type and three lines, so more of a long title shows.
    static let compactTitleHeight: CGFloat = 23
    static let sectionHeader: CGFloat = 42
    static let displayLabel: CGFloat = 28
    static let sectionGap: CGFloat = 8

    // Tabs: a browser window holds its tabs, three to a row.
    static let tabColumns = 3
    static let tabHeight: CGFloat = 54
    static let tabGap: CGFloat = 6
    static let tabGroupHeader: CGFloat = 32
    static let tabGroupPadding: CGFloat = 8

    // Desktops stand side by side, this many in view at once; more are reached by scrolling sideways.
    static let visibleDesktops = 3
    static let desktopGap: CGFloat = 14
    /// Room inside a desktop's column, around its cards.
    static let desktopPadding: CGFloat = 14

    static func width(available: CGFloat) -> CGFloat { min(panelWidth, available) }

    /// `width` is the room for the cards of one desktop.
    static func cardWidth(width: CGFloat, perRow: Int) -> CGFloat {
        (width - CGFloat(perRow - 1) * cardGap) / CGFloat(perRow)
    }

    /// A picture 16 : 10 with the name under it.
    static func cardHeight(width: CGFloat, perRow: Int, compact: Bool = false) -> CGFloat {
        let inner = cardWidth(width: width, perRow: perRow) - 2 * cardPadding
        return 2 * cardPadding + inner * (compact ? 0.5556 : 0.625) + (compact ? compactTitleHeight : cardTitleHeight)
    }
}

/// A choice in the filter row: every window of one app, or every tab of one site.
struct FilterChip: Identifiable {
    let key: String
    let label: String
    let count: Int
    /// The app's icon (windows); a site's logo is looked up by its name.
    let icon: NSImage?
    var id: String { key }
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
    /// False while switching between windows and tabs, so the popup doesn't animate its size on the way.
    @Published private(set) var animatesResize = true
    /// The height the popup had when switching between windows and tabs; kept until it is opened again.
    private var lockedHeight: CGFloat?
    @Published private(set) var loading: Set<FinderMode> = []
    @Published private(set) var tabNotices: [TabNotice] = []
    /// The items the typed text lists, best first. Everything else stays on screen, faded.
    @Published private(set) var results: [WindowItem] = []
    @Published private(set) var query = ""
    /// The whole typed text is selected (⌘A): typing replaces it, ⌫ erases it.
    @Published private(set) var isAllSelected = false
    @Published private(set) var selection = 0
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    /// Each desktop's wallpaper, small, by its space's id. Kept while the popup is closed, so the map opens with them.
    @Published var wallpapers: [Int: NSImage] = [:]
    @Published private(set) var contentHeight: CGFloat = FinderMetrics.emptyHeight + FinderMetrics.searchHeight + FinderMetrics.footerHeight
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
    /// The chosen filter chip (an app or a site); what it doesn't list is faded, as with typed text.
    @Published private(set) var chip: String?
    @Published private(set) var chips: [FilterChip] = []
    /// The windows (or tabs) used last, apart from the one you came from, to go back to.
    @Published private(set) var recents: [WindowItem] = []
    /// Tabs whose page is open in another tab too.
    @Published private(set) var duplicates: Set<String> = []
    /// For each tab, the window it is in (ids as in the windows list), whose picture stands for it.
    private(set) var hostWindow: [String: String] = [:]
    /// Pages picked in the tabs list since Mouse Studio started, latest first (kept in memory only).
    var recentTabURLs: [String] = []
    /// The card being dragged to another desktop.
    let drag = CardDrag()
    /// Whether cards can be dragged between desktops on this Mac.
    var canMoveWindows = false
    /// The window on its way to another desktop.
    @Published private(set) var moving: (id: String, target: SpaceKey)?
    /// Why the last drag did nothing; goes away by itself.
    @Published private(set) var notice: String?
    private var noticeTimer: DispatchWorkItem?
    /// The desktops as they were when a move began: while it runs, other desktops show for a moment.
    private var frozenLayout: [[SpaceColumnInfo]]?
    var onDragStart: (() -> Void)?
    var onMove: ((WindowItem, SpaceKey) -> Void)?
    /// Windows dragged to a desktop, latest first: each stands first there until it is used (or goes elsewhere), so
    /// it is where you look for it. Kept from one opening to the next, in memory only.
    private var placed: [(id: String, key: SpaceKey)] = []
    /// The window just dragged, marked on its card until the list closes.
    @Published private(set) var justMoved: String?
    /// A card has been dragged in this opening: lists read from now on keep the order on screen.
    private var keepsOrder = false
    /// The windows used before this opening, for the "recent" row of the windows.
    var windowRecency = WindowRecency()
    static let recentCount = 5

    /// The list being searched.
    var items: [WindowItem] { mode == .windows ? windowItems : tabItems }
    var isLoading: Bool { loading.contains(mode) }
    var hasTypedText: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Whether the row of recent windows and chips takes its place under the search line. It keeps its place (empty) while the
    /// other list is still loading after a switch, so the popup, which keeps its size then, doesn't shift when the list arrives.
    var showsFilterRow: Bool { !items.isEmpty || lockedHeight != nil }
    /// Typed text or a chip narrows the list; the rest fades.
    var isFiltering: Bool { hasTypedText || chip != nil }
    /// Windows per row.
    /// Cards to a row of one desktop: a single list uses the whole width; with desktops side by side each is narrower.
    var columns: Int { overview.isFlat ? cardSize.columns : cardSize.desktopColumns }
    /// Tabs to a row of one browser window.
    var tabColumns: Int { overview.isFlat ? FinderMetrics.tabColumns : 1 }
    /// The width of a window card, to take its picture at.
    var cardWidth: CGFloat { overview.cardWidth(panelWidth: panelWidth, perRow: columns) }

    /// True once the user typed, selected or looked at something. Letting go of the key then switches windows.
    private(set) var interacted = false
    var onCommit: ((Int) -> Void)?
    /// A click on a window or tab, which may be one the typed text has faded (not in `results`).
    var onCommitItem: ((WindowItem) -> Void)?
    /// A click beside the sheet.
    var onDismiss: (() -> Void)?
    /// Goes to a desktop itself (a click on its screen in the map).
    var onOpenDesktop: ((DesktopOverview.Column) -> Void)?
    /// Desktops can be added, removed and put in another order from the map.
    var canEditDesktops = false
    /// Adds a desktop to a display (0 = the first).
    var onAddDesktop: ((Int) -> Void)?
    var onRemoveDesktop: ((DesktopOverview.Column) -> Void)?
    /// Puts a desktop on a display (0 = the first), at a place among its desktops.
    var onReorderDesktop: ((DesktopOverview.Column, Int, Int) -> Void)?
    /// Desktops added and removed since the list opened, shown as done from the click on.
    private(set) var desktopEdits: [DesktopEdit] = []
    /// The desktops the added ones turned out to be.
    private(set) var realDesktops: [Int: SpaceKey] = [:]
    /// Desktops are being added or removed.
    var isEditingDesktops = false
    /// The desktops for the map: with only one, the cards are not told apart by desktop, but one can still be added.
    private(set) var mapColumns: [DesktopOverview.Column] = []

    /// The desktops are others, or stand in another order; the windows are still those last read.
    func desktopsChanged() { rebuildOverview() }

    /// Shows a new desktop at the end of a display's. Returns the edit's id.
    func beginAdding(toDisplay display: Int) -> Int? {
        let layout = currentLayout()
        guard layout.indices.contains(display) else { return nil }
        let id = -1 - desktopEdits.count
        // What macOS mostly gives a new desktop; its own is read once it is there.
        wallpapers[id] = layout[display].last { $0.number != nil }.flatMap { wallpapers[$0.key.id] }
        begin(DesktopEdit(id: id, kind: .add(display: display, known: Set(spaceLayout().flatMap { $0 }.map(\.key.id)))))
        return id
    }

    /// Shows a desktop gone, with its windows on the one beside it. Returns the edit's id and that desktop.
    func beginRemoving(_ key: SpaceKey) -> (id: Int, target: SpaceKey)? {
        guard let row = currentLayout().first(where: { $0.contains { $0.key == key } }),
              let target = DesktopEdit.neighbour(of: key.id, in: row)?.key else { return nil }
        let id = -1 - desktopEdits.count
        begin(DesktopEdit(id: id, kind: .remove(key, target: target)))
        return (id, target)
    }

    private func begin(_ edit: DesktopEdit) {
        desktopEdits.append(edit)
        withAnimation(.snappy(duration: 0.24)) { rebuildOverview() }
    }

    /// macOS didn't do it: things are shown as they are again.
    func takeBack(edit id: Int) {
        // Ids go by the count: one in the middle is blanked rather than taken out.
        guard let index = desktopEdits.firstIndex(where: { $0.id == id }) else { return }
        desktopEdits[index] = DesktopEdit(id: id, kind: .add(display: -1, known: []))
        withAnimation(.snappy(duration: 0.24)) { rebuildOverview() }
    }

    /// The desktop itself, for one that was shown before it was there; nil while it still isn't.
    func realKey(_ key: SpaceKey) -> SpaceKey? { key.id < 0 ? realDesktops[key.id] : key }

    private func currentLayout() -> [[SpaceColumnInfo]] {
        let (layout, real) = DesktopEdit.apply(desktopEdits, to: frozenLayout ?? spaceLayout(), made: realDesktops)
        for (id, key) in real where realDesktops[id] == nil {
            realDesktops[id] = key
            if wallpapers[key.id] == nil { wallpapers[key.id] = wallpapers[id] }
        }
        return layout
    }
    /// A desktop may be gone to next: the pointer came to its screen in the map, or the choice to a window there.
    var onPointDesktop: ((DesktopOverview.Column) -> Void)?
    /// The desktop whose screen in the map the pointer is on: letting go of the key opens it. Any key that moves the
    /// choice takes over from it.
    var pointedDesktop: DesktopOverview.Column?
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
    /// The ids of every item as drawn: for each desktop (left to right), its rows top to bottom. For the arrow keys.
    private var grid: [[[String]]] = []
    private var rows: [[String]] { grid.flatMap { $0 } }

    var panelWidth: CGFloat { FinderMetrics.width(available: availableWidth) }

    private var openedPointer = NSEvent.mouseLocation
    private var pointerMoved = false

    var selected: WindowItem? { results.indices.contains(selection) ? results[selection] : nil }

    /// Every item in the order they are drawn, to take their pictures in that order.
    var itemsInViewOrder: [WindowItem] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.flatMap { $0 }.compactMap { byID[$0] }
    }

    // MARK: The larger picture

    /// The window shown larger: the one under the pointer. Apart from the selection, which stays when the pointer goes
    /// away, and which the arrow keys move without showing anything larger.
    @Published private(set) var previewID: String?

    /// Off in the settings: pointing only chooses, and nothing is shown larger.
    var enlargesOnHover = true {
        didSet { endPreview() }
    }

    /// With nothing shown larger, the window whose whole title is shown: the one under the pointer.
    @Published private(set) var titleTipID: String?
    /// From the pointer coming onto the card. Short, as the title covers no picture and is there to be checked at a
    /// glance; just enough that sweeping across the cards doesn't flash one after another.
    static let titleTipDelay = Duration.milliseconds(100)
    private var tipTask: Task<Void, Never>?
    /// The window the pointer is on, before and while its title is shown.
    private var restingID: String?

    private func rest(on id: String) {
        // Moving about on the same card neither hides the title nor makes it wait longer.
        guard restingID != id else { return }
        endTitleTip()
        restingID = id
        tipTask = Task { [weak self] in
            try? await Task.sleep(for: Self.titleTipDelay)
            guard let self, !Task.isCancelled, windowItems.contains(where: { $0.id == id }) else { return }
            titleTipID = id
        }
    }

    private func endTitleTip() {
        tipTask?.cancel()
        tipTask = nil
        restingID = nil
        if titleTipID != nil { titleTipID = nil }
    }

    /// An arrow key moved the choice: nothing stays larger, and cards sliding under the pointer where it rests now are
    /// not the pointer choosing them.
    private func keysTookOver() {
        pointedDesktop = nil
        endPreview()
        lastHoverPoint = NSEvent.mouseLocation
    }

    /// Whether the choice was made by pointing: then nothing is scrolled to it, as it is where the pointer is.
    private(set) var selectedByPointer = false

    /// The pointer left a card.
    func unhover(_ id: String) {
        if previewID == id { previewID = nil }
        if restingID == id { endTitleTip() }
    }

    /// The desktops are being scrolled, or something else has the eye.
    func endPreview() {
        if previewID != nil { previewID = nil }
        endTitleTip()
    }

    // MARK: Actions on a card

    /// The panel a right-click opens on a window's card; nil when closed.
    @Published private(set) var actionPanel: CardActionPanelState?
    var onCardAction: ((CardAction, WindowItem) -> Void)?
    var onActionsOpened: (() -> Void)?

    /// Where each card is in the view of the desktops, as last drawn.
    var cardFrames: [String: CGRect] = [:]

    /// The card's place, or the middle of the view when it isn't known (scrolled away, not drawn yet).
    func cardFrame(of id: String) -> CGRect {
        cardFrames[id] ?? CGRect(x: drag.width / 2, y: drag.height / 2, width: 0, height: 0)
    }

    /// Where the pointer was when the bar opened: until it moves, the button it happens to be over is not chosen.
    private var actionPointer: CGPoint?

    func pointerMovedOverActions(_ action: CardAction, at location: CGPoint = NSEvent.mouseLocation) {
        if let start = actionPointer, hypot(location.x - start.x, location.y - start.y) <= 3 { return }
        actionPointer = nil
        pointAtAction(action)
    }

    var actionItem: WindowItem? { actionPanel.flatMap { state in windowItems.first { $0.id == state.itemID } } }

    func openActions(for item: WindowItem, at anchor: CGRect) {
        guard mode == .windows, !drag.isActive, moving == nil else { return }
        onActionsOpened?()
        interacted = true
        select(item.id)
        endPreview()
        actionPointer = NSEvent.mouseLocation
        actionPanel = CardActionPanelState(itemID: item.id, anchor: anchor)
    }

    func closeActions() {
        actionPanel = nil
    }

    /// A tile was clicked, or chosen with the keyboard. One that takes more than this window has to be chosen twice.
    func choose(_ action: CardAction) {
        guard let item = actionItem, action.isAvailable(for: item, among: windowItems) else { return }
        if action.needsConfirming(for: item, among: windowItems), actionPanel?.armed != action {
            actionPanel?.focus = action
            actionPanel?.armed = action
            return
        }
        actionPanel = nil
        onCardAction?(action, item)
    }

    /// The pointer is over a tile: it takes the highlight, and a choice waiting to be confirmed elsewhere is dropped.
    func pointAtAction(_ action: CardAction) {
        guard let state = actionPanel, state.focus != action else { return }
        actionPanel?.focus = action
        if state.armed != action { actionPanel?.armed = nil }
    }

    /// The pointer left a button: nothing stays lit under a pointer that has gone elsewhere (a choice waiting to be
    /// confirmed does).
    func leaveAction(_ action: CardAction) {
        guard let state = actionPanel, state.focus == action, state.armed != action else { return }
        actionPanel?.focus = .go
    }

    /// Left and right along the bar, stepping past the ones that don't apply. With nothing lit yet, the first arrow
    /// lights the button at that end.
    func moveActionFocus(dx: Int, dy: Int) {
        guard dx != 0, let state = actionPanel, let item = actionItem else { return }
        let all = CardAction.tiles
        var index = all.firstIndex(of: state.focus) ?? (dx > 0 ? -1 : all.count)
        repeat {
            index += dx
            guard all.indices.contains(index) else { return }
        } while !all[index].isAvailable(for: item, among: windowItems)
        actionPanel?.focus = all[index]
        actionPanel?.armed = nil
    }

    // MARK: Dragging between desktops

    /// The card was picked up and moved. False when this window can't be dragged (the reason is shown).
    func dragChanged(_ item: WindowItem, to point: CGPoint) {
        endPreview()
        guard !drag.isCancelled else { return }
        if drag.isActive { return drag.move(to: point) }
        closeActions()
        onDragStart?()
        guard moving == nil else {
            show(notice: String(localized: "Still moving the last window. Try again in a moment."))
            drag.begin(item, at: point)
            drag.cancel()
            return
        }
        if let refusal = DropRule.refusal(toDrag: item, in: overview.allColumns) {
            show(notice: refusal.message)
            drag.begin(item, at: point)
            drag.cancel()
            return
        }
        dismissNotice()
        interacted = true
        drag.begin(item, at: point)
    }

    func dragEnded() {
        defer { drag.released() }
        guard let drop = drag.end(), let column = overview.allColumns.first(where: { $0.id == drop.column }) else { return }
        switch DropRule.verdict(for: drop.item, on: column, in: overview.allColumns) {
        case .nothing: break
        case .refuse(let reason): show(notice: reason.message)
        case .accept(let key):
            guard moving == nil else { return }
            onMove?(drop.item, key)
        }
    }

    /// `items` in the order `shown` has them; ones not shown yet come after, in their own order.
    static func ordered(_ items: [WindowItem], like shown: [WindowItem]) -> [WindowItem] {
        let place = Dictionary(shown.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.enumerated().sorted {
            (place[$0.element.id] ?? shown.count + $0.offset) < (place[$1.element.id] ?? shown.count + $1.offset)
        }.map(\.element)
    }

    /// The list with the dragged windows first, each only while it is still on the desktop it was dragged to.
    private func placedFirst(_ items: [WindowItem]) -> [WindowItem] {
        var targets = placed
        if let moving {
            targets.removeAll { $0.id == moving.id }
            targets.insert((moving.id, moving.target), at: 0)
        }
        let first = targets.compactMap { entry in items.first { $0.id == entry.id && $0.spaceKey == entry.key } }
        let ids = Set(first.map(\.id))
        return first + items.filter { !ids.contains($0.id) }
    }

    /// Shows the card on its new desktop at once, before the window is there.
    func beginMove(_ item: WindowItem, to target: SpaceKey) {
        frozenLayout = spaceLayout()
        moving = (item.id, target)
        keepsOrder = true
        justMoved = item.id
        rebuildOverview()
        // The moved card is the chosen one, so the arrows and ↩ carry on from it.
        refilter(keeping: item.id)
    }

    /// The move is over. After a failure the card goes back and the reason is shown.
    func endMove(_ failure: WindowMoveFailure?) {
        guard let move = moving else { return }
        frozenLayout = nil
        moving = nil
        if failure == nil, let index = windowItems.firstIndex(where: { $0.id == move.id }) {
            windowItems[index].spaceKey = move.target
            placed.removeAll { $0.id == move.id }
            placed.insert((move.id, move.target), at: 0)
            if placed.count > 20 { placed.removeLast() }
        } else if failure != nil {
            justMoved = nil
        }
        rebuildOverview()
        refilter(keeping: selected?.id)
        if let failure { show(notice: failure.message) }
    }

    func show(notice text: String) {
        noticeTimer?.cancel()
        notice = text
        let work = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    func dismissNotice() {
        noticeTimer?.cancel()
        notice = nil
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
        // A new opening starts clean: the size a switch froze last time is not carried over.
        lockedHeight = nil
        animatesResize = true
        // A move still under way stays: it ends with `endMove` whether or not the list was closed meanwhile.
        justMoved = moving?.id
        keepsOrder = moving != nil
        // Used since (in front, on a desktop that is showing): its place comes from that again. A window dragged away can
        // still have the keyboard without being seen.
        if let current = windowRecency.current, !placed.isEmpty {
            let showing = Set(spaceLayout().flatMap { $0 }.filter(\.isVisible).map(\.key))
            placed.removeAll { $0.id == "w\(current)" && showing.contains($0.key) }
        }
        drag.reset()
        dismissNotice()
        actionPanel = nil
        self.tabsEnabled = tabsEnabled
        self.cardSize = cardSize
        self.bodyBudget = bodyBudget
        self.availableWidth = availableWidth
        self.mode = mode
        windowItems = items
        tabItems = tabs
        tabNotices = []
        loading = []
        chip = nil
        fold(items + tabs)
        rebuildOverview()
        self.releaseKey = releaseKey
        self.showsPictures = showsPictures
        query = ""
        isAllSelected = false
        interacted = false
        endPreview()
        // Pictures from the last opening are shown until new ones arrive; those of closed windows are let go.
        if !showsPictures {
            thumbnails = [:]
        } else if !items.isEmpty {
            let open = Set(items.map(\.id))
            thumbnails = thumbnails.filter { open.contains($0.key) }
        }
        pointerMoved = false
        openedPointer = NSEvent.mouseLocation
        refilter(keeping: nil)
    }

    func clear() {
        drag.reset()
        pointedDesktop = nil
        desktopEdits = []
        realDesktops = [:]
        dismissNotice()
        actionPanel = nil
        windowItems = []
        tabItems = []
        tabNotices = []
        loading = []
        folded = [:]
        overview = DesktopOverview()
        chip = nil
        chips = []
        recents = []
        duplicates = []
        hostWindow = [:]
        grid = []
        mode = .windows
        animatesResize = true
        lockedHeight = nil
        results = []
        query = ""
        isAllSelected = false
    }

    /// A fresh list (after a window was closed, say): the query and the selected window are kept where possible.
    func replace(items: [WindowItem]) {
        // Visiting desktops to move a window reshuffles what macOS reports; the cards stay where they are.
        windowItems = keepsOrder ? Self.ordered(items, like: windowItems) : items
        fold(items)
        loading.remove(.windows)
        // The window the panel is for has gone.
        if let id = actionPanel?.itemID, !windowItems.contains(where: { $0.id == id }) { actionPanel = nil }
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
        let keep = interacted && mode == .tabs ? selected.map { Self.sameTab($0, in: tabs) } : nil
        tabItems = tabs
        tabNotices = notices
        fold(tabs)
        loading.remove(.tabs)
        rebuildOverview()
        if mode == .tabs {
            refilter(keeping: keep)
        } else {
            updateHeight()
        }
    }

    /// The id the chosen tab has in a newer list. Safari has no tab numbers, only positions, so after tabs have moved
    /// the old id can stand for another page; the address tells which one was meant.
    private static func sameTab(_ old: WindowItem, in tabs: [WindowItem]) -> String {
        guard let tab = old.tab, tab.family == .safari,
              !tabs.contains(where: { $0.id == old.id && $0.tab?.url == tab.url }) else { return old.id }
        let samePage = tabs.filter { $0.tab?.url == tab.url }
        return (samePage.first { $0.tab?.windowID == tab.windowID } ?? samePage.first)?.id ?? old.id
    }

    func dropReleaseKey() {
        releaseKey = nil
    }

    func setLoading(_ mode: FinderMode, _ isLoading: Bool) {
        if isLoading { loading.insert(mode) } else {
            loading.remove(mode)
            // What the load brought in has been laid out by the next turn; from then on resizing animates again.
            if mode == self.mode { DispatchQueue.main.async { [weak self] in self?.animatesResize = true } }
        }
    }

    /// Switches between windows and tabs. What was typed stays.
    func setMode(_ new: FinderMode) {
        guard new != mode else { return }
        actionPanel = nil
        // Switching keeps the popup as it is: no opening or closing while the other list comes in.
        animatesResize = false
        // The popup keeps the size it has: the other list (still loading, no notices, no rail…) must not resize it.
        lockedHeight = items.isEmpty ? nil : contentHeight
        mode = new
        if !loading.contains(new) {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.loading.contains(self.mode) else { return }
                self.animatesResize = true
            }
        }
        interacted = true
        chip = nil
        isAllSelected = false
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
        if isAllSelected {
            isAllSelected = false
            // A space over the selection only erases it: a search never starts with one.
            query = text.allSatisfy(\.isWhitespace) ? "" : text
        } else {
            query += text
        }
        interacted = true
        refilter(keeping: nil)
    }

    func backspace() {
        guard !isAllSelected else { return clearQuery() }
        guard !query.isEmpty else { return }
        query.removeLast()
        interacted = true
        refilter(keeping: nil)
    }

    /// ⌥⌫: erases the last word.
    func deleteWord() {
        guard !isAllSelected else { return clearQuery() }
        guard !query.isEmpty else { return }
        query = FinderEditing.deletingLastWord(query)
        interacted = true
        refilter(keeping: nil)
    }

    /// ⌘A.
    func selectAll() {
        isAllSelected = !query.isEmpty
    }

    func deselect() {
        if isAllSelected { isAllSelected = false }
    }

    /// A click on a chip: only that app's windows (or that site's tabs) stay lit; again to let go.
    func toggleChip(_ key: String) {
        let keep = selected?.id
        chip = chip == key ? nil : key
        isAllSelected = false
        interacted = true
        refilter(keeping: keep)
    }

    /// ⌘⌫: clears the typed text; with nothing typed, lets go of the chosen chip.
    func clearQuery() {
        guard !query.isEmpty else {
            if let chip { toggleChip(chip) }
            return
        }
        query = ""
        isAllSelected = false
        refilter(keeping: nil)
    }

    // MARK: Selection

    /// Left and right: the next or previous window in the order they are drawn, skipping the ones the text doesn't list.
    func move(_ step: Int) {
        keysTookOver()
        let order = listedInViewOrder()
        guard !order.isEmpty else { return }
        let current = selected.flatMap { item in order.firstIndex(of: item.id) } ?? 0
        select(order[(current + step % order.count + order.count) % order.count])
    }

    /// Left and right: along the row, then on into the next desktop (to the row nearest the same height). At the very
    /// end it goes on through the list one window at a time, wrapping round.
    func moveSide(_ step: Int) {
        keysTookOver()
        guard let id = selected?.id else { return }
        let listed = Set(listedInViewOrder())
        guard let place = locate(id) else { return }
        let line = grid[place.desktop][place.row]
        var next = place.column + step
        while line.indices.contains(next) {
            if listed.contains(line[next]) { select(line[next]); return }
            next += step
        }
        var desktop = place.desktop + step
        while grid.indices.contains(desktop) {
            let lines = grid[desktop]
            for row in lines.indices.sorted(by: { abs($0 - place.row) < abs($1 - place.row) }) {
                let candidates = lines[row].filter { listed.contains($0) }
                if let pick = step > 0 ? candidates.first : candidates.last { select(pick); return }
            }
            desktop += step
        }
        move(step)
    }

    /// Up and down: the nearest listed window in the rows above or below, in the same column if there is one. It stays
    /// within its desktop.
    func moveRow(_ direction: Int) {
        keysTookOver()
        guard let id = selected?.id else { return }
        let listed = Set(listedInViewOrder())
        guard let place = locate(id) else { return }
        let lines = grid[place.desktop]
        var target = place.row + direction
        while lines.indices.contains(target) {
            let candidates = lines[target].enumerated().filter { listed.contains($0.element) }
            if let best = candidates.min(by: { abs($0.offset - place.column) < abs($1.offset - place.column) }) {
                select(best.element)
                return
            }
            target += direction
        }
    }

    private func locate(_ id: String) -> (desktop: Int, row: Int, column: Int)? {
        for (desktop, lines) in grid.enumerated() {
            for (row, line) in lines.enumerated() {
                if let column = line.firstIndex(of: id) { return (desktop, row, column) }
            }
        }
        return nil
    }

    /// The pointer is over a window. Ignored until the pointer really moves, so a list that opens under a resting
    /// pointer doesn't select whatever is there.
    func hover(_ item: WindowItem, at now: CGPoint = NSEvent.mouseLocation) {
        guard actionPanel == nil else { return }
        if !pointerMoved {
            guard hypot(now.x - openedPointer.x, now.y - openedPointer.y) > 3 else { return }
            pointerMoved = true
        }
        // Cards sliding under a resting pointer (while the desktops are scrolled) are not the pointer choosing them.
        guard hypot(now.x - lastHoverPoint.x, now.y - lastHoverPoint.y) > 2 else { return }
        lastHoverPoint = now
        if enlargesOnHover {
            if previewID != item.id { previewID = item.id }
        } else if mode == .windows {
            rest(on: item.id)
        }
        guard item.id != selected?.id else { return }
        select(item.id)
        selectedByPointer = true
    }

    private var lastHoverPoint = CGPoint.zero

    func setFavicon(_ image: NSImage, for host: String) {
        favicons[host] = image
    }

    func dropThumbnails() {
        thumbnails = [:]
    }

    func setThumbnail(_ image: NSImage, for id: String) {
        thumbnails[id] = image
    }

    /// The picture of a window; for a tab, the picture of the browser window it is in.
    func picture(for item: WindowItem) -> NSImage? {
        if item.tab != nil { return hostWindow[item.id].flatMap { thumbnails[$0] } }
        return thumbnails[item.id]
    }

    /// The browser windows that hold the tabs, in the order their tabs are drawn: for taking their pictures.
    var browserWindowsInViewOrder: [WindowItem] {
        let byID = Dictionary(windowItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return itemsInViewOrder.compactMap { hostWindow[$0.id] }.filter { seen.insert($0).inserted }.compactMap { byID[$0] }
    }

    // MARK: Private

    func select(_ id: String) {
        guard let index = results.firstIndex(where: { $0.id == id }) else { return }
        selectedByPointer = false
        selection = index
        interacted = true
    }

    private func listedInViewOrder() -> [String] {
        let listed = Set(results.map(\.id))
        return rows.flatMap { $0 }.filter { listed.contains($0) }
    }

    /// The display the popup was opened on; set before `begin`, and kept while it is open (the pointer may move away).
    var homeDisplayID: CGDirectDisplayID?

    private func rebuildOverview() {
        let started = Date()
        var items = self.items
        var windowItems = self.windowItems
        // The window on its way is drawn where it is going, whatever a list read meanwhile says.
        if let moving {
            for index in items.indices where items[index].id == moving.id { items[index].spaceKey = moving.target }
            for index in windowItems.indices where windowItems[index].id == moving.id { windowItems[index].spaceKey = moving.target }
        }
        // A desktop taken to another display is still the same one, with the windows it had.
        let layout = currentLayout()
        let keys = Dictionary(layout.flatMap { $0 }.map { ($0.key.id, $0.key) }, uniquingKeysWith: { first, _ in first })
        for index in items.indices { if let key = items[index].spaceKey, let now = keys[key.id] { items[index].spaceKey = now } }
        for index in windowItems.indices { if let key = windowItems[index].spaceKey, let now = keys[key.id] { windowItems[index].spaceKey = now } }
        // Lists read before a desktop was gone still have its windows there.
        for case .remove(let key, let target) in desktopEdits.map(\.kind) {
            let gone = realKey(key) ?? key, there = realKey(target) ?? target
            for index in items.indices where items[index].spaceKey == gone { items[index].spaceKey = there }
            for index in windowItems.indices where windowItems[index].spaceKey == gone { windowItems[index].spaceKey = there }
        }
        if mode == .windows { items = placedFirst(items) }
        let built = DesktopOverview.build(layout: layout, items: items, windows: windowItems, mode: mode, displays: WindowSpaces.displays(), homeDisplayID: homeDisplayID)
        mapColumns = built.allColumns
        overview = built.isUseful ? built : DesktopOverview.flat(items: items, mode: mode, windows: windowItems)
        hostWindow = [:]
        for column in overview.allColumns {
            for group in column.groups {
                for item in group.items { if let host = item.hostWindowID { hostWindow[item.id] = host } }
            }
        }
        rebuildFilters()
        grid = Self.grid(of: overview, mode: mode, perRow: columns, tabsPerRow: tabColumns)
        let took = Date().timeIntervalSince(started) * 1000
        if took > 8 { FinderLog.shared.note(String(format: "desktop overview built in %.0f ms", took)) }
    }

    /// The chips (an app's windows, a site's tabs), the recent ones, and the tabs that repeat another.
    private func rebuildFilters() {
        var order: [String] = []
        var counts: [String: Int] = [:]
        var first: [String: WindowItem] = [:]
        for item in items {
            let key = Self.chipKey(item)
            guard !key.isEmpty else { continue }
            if counts[key] == nil { order.append(key); first[key] = item }
            counts[key, default: 0] += 1
        }
        // Windows: the apps in the order they were used (the list is already so), the way a task switcher goes. Tabs: the sites
        // with most tabs first (to clear or find them), the others by name, so the order doesn't shuffle from one opening to the next.
        let sorted = mode == .windows ? Array(order.enumerated()) : order.enumerated().sorted {
            counts[$0.element]! != counts[$1.element]!
                ? counts[$0.element]! > counts[$1.element]!
                : $0.element.localizedStandardCompare($1.element) == .orderedAscending
        }.map { $0 }
        chips = sorted
            .map { entry in
                let item = first[entry.element]!
                return FilterChip(key: entry.element, label: mode == .tabs ? entry.element : item.appName, count: counts[entry.element]!, icon: item.icon)
            }
        if let chip, counts[chip] == nil { self.chip = nil }

        if mode == .windows {
            recents = windowRecency.recent(in: windowItems, count: Self.recentCount)
        } else {
            // The page picked last is most likely the one you are on (when it still shows in its window): leave it out, as the
            // windows leave out the one you came from.
            var urls = recentTabURLs
            if let latest = urls.first, tabItems.first(where: { $0.tab?.url == latest })?.tab?.isActive == true { urls.removeFirst() }
            recents = Array(urls.compactMap { url in tabItems.first { $0.tab?.url == url } }.prefix(Self.recentCount))
        }

        var byPage: [String: [String]] = [:]
        for item in tabItems {
            guard let tab = item.tab, Self.isWebPage(tab) else { continue }
            let page = tab.url.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? tab.url
            byPage[page.hasSuffix("/") ? String(page.dropLast()) : page, default: []].append(item.id)
        }
        duplicates = Set(byPage.values.filter { $0.count > 1 }.flatMap { $0 })
    }

    /// What a chip stands for: the site of a tab, the app of a window.
    static func chipKey(_ item: WindowItem) -> String {
        if let tab = item.tab { return isWebPage(tab) ? tab.host : "" }
        return item.bundleID ?? item.appName
    }

    /// A page with a site, not a local file or the browser's own pages (`about:blank`), which have no site to filter by.
    private static func isWebPage(_ tab: BrowserTab) -> Bool {
        guard let url = URL(string: tab.url), let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && url.host != nil
    }

    /// The rows as they are drawn, for each desktop: windows in cards `perRow` to a row, tabs `tabsPerRow` to a row for
    /// each browser window.
    private static func grid(of overview: DesktopOverview, mode: FinderMode, perRow: Int, tabsPerRow: Int) -> [[[String]]] {
        overview.allColumns.map { column in
            var lines: [[String]] = []
            func add(_ ids: [String], perRow: Int) {
                var index = 0
                while index < ids.count {
                    lines.append(Array(ids[index..<min(index + perRow, ids.count)]))
                    index += perRow
                }
            }
            if mode == .windows {
                add(column.groups.flatMap { $0.items.map(\.id) }, perRow: perRow)
            } else {
                for group in column.groups { add(group.items.map(\.id), perRow: tabsPerRow) }
            }
            return lines
        }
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
        previewID = nil
        // The list being refreshed under a resting pointer changes nothing for it.
        if id == nil || id != restingID { endTitleTip() }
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
        if let chip { results = results.filter { Self.chipKey($0) == chip } }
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
        if isFiltering {
            // With only a chip on, not the window you are on: choosing it would switch to where you already are.
            if !hasTypedText, mode == .windows, let current = windowItems.first?.id {
                return results.firstIndex { $0.id != current } ?? 0
            }
            return 0
        }
        if mode == .tabs {
            // Where you are now, so the arrows start from it.
            return results.firstIndex { $0.tab?.isActive == true } ?? 0
        }
        // With nothing typed, the window just left is first, so the one before it is the natural choice.
        return results.count > 1 ? 1 : 0
    }

    /// The panel has one height, or less on a small screen; the body scrolls inside it.
    private func updateHeight() {
        if let lockedHeight { contentHeight = lockedHeight; return }
        var chrome = FinderMetrics.searchHeight + FinderMetrics.footerHeight
        if !items.isEmpty { chrome += FinderMetrics.filterHeight }
        if mode == .tabs, !tabNotices.isEmpty { chrome += FinderMetrics.noticeHeight }
        if items.isEmpty {
            contentHeight = chrome + FinderMetrics.emptyHeight
            return
        }
        // The same body height for windows and tabs (and for any text typed), so switching between them doesn't make the
        // popup jump; what doesn't fit scrolls inside its desktop.
        contentHeight = chrome + max(FinderMetrics.minBody, min(FinderMetrics.bodyHeight, bodyBudget))
    }
}

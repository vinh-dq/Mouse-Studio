import SwiftUI

/// Every desktop as a little screen under the columns, with its own wallpaper and a small dock of the apps on it. Under
/// the pointer a screen swells, as in the Dock, and its own dock opens to show every app. It also brings the desktop into
/// view above; a click goes to it, one on an app's icon to that app there. A dragged window can be dropped on a screen.
/// Desktops are added with the plus at the end, removed with the cross on a swollen screen, and put in another order by
/// dragging their screens.
struct DesktopMap: View {
    @ObservedObject var model: FinderModel
    let columns: [DesktopOverview.Column]
    /// What the typed text lists; nil while nothing is typed.
    let matched: Set<String>?
    let drag: CardDrag
    /// The first of the columns in view.
    let firstInView: Int
    /// The pointer is on this desktop; nil when it has left.
    let peek: (DesktopOverview.Column?) -> Void
    @LocalState private var hovered: Int? = FinderDemo.mapHover
    @LocalState private var isDragging = false
    @LocalState private var reorder: Reorder?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let tile = CGSize(width: 104, height: 67)
    static let gap: CGFloat = 12
    /// The button that adds a desktop, after the last one of each display.
    static let plus: CGFloat = 40
    /// The line between two displays, with the room round it.
    static let divider: CGFloat = 13
    static let padding: CGFloat = 14
    /// The screen under the pointer, and the ones beside it.
    static let swell: CGFloat = 1.5
    static let swellBeside: CGFloat = 1.14
    private static let motion = Animation.spring(duration: 0.17, bounce: 0.1)
    /// A desktop coming or going: a little slower than the swelling, so the eye can follow it.
    private static let arrival = Animation.spring(duration: 0.26, bounce: 0.12)
    /// From the bottom of the tray to its top, at rest.
    static let trayHeight: CGFloat = tile.height + 41

    /// Where each screen starts. A column that begins a display stands a divider further on.
    /// `plus` is the width of the button after each display's desktops, 0 for none.
    static func offsets(startsDisplay: [Bool], width: CGFloat = tile.width, plus: CGFloat = 0) -> [CGFloat] {
        var x: CGFloat = 0
        return startsDisplay.map { starts in
            if starts { x += divider + gap + (plus > 0 ? plus + gap : 0) }
            defer { x += width + gap }
            return x
        }
    }

    /// How wide a screen is at rest: smaller when there are more desktops than would fit, swollen ones included.
    static func tileWidth(startsDisplay: [Bool], available: CGFloat, plus: CGFloat = 0) -> CGFloat {
        guard !startsDisplay.isEmpty else { return tile.width }
        let count = CGFloat(startsDisplay.count), dividers = CGFloat(startsDisplay.filter { $0 }.count)
        let room = available - 2 * padding - (count - 1) * gap - dividers * (divider + gap)
            - (plus > 0 ? (dividers + 1) * (plus + gap) : 0)
        return max(30, min(tile.width, room / (count + swell - 1 + 2 * (swellBeside - 1))))
    }

    /// Where a screen is, from left to right, while the pointer has it swollen and the row has grown both ways.
    static func swollen(_ index: Int, offsets: [CGFloat], width: CGFloat) -> ClosedRange<CGFloat> {
        let beside = width * (swellBeside - 1), before = index > 0 ? beside : 0, after = index < offsets.count - 1 ? beside : 0
        let left = offsets[index] - (width * (swell - 1) + before + after) / 2 + before
        return left...(left + width * swell)
    }

    /// Which screen the pointer is at. It stays with the swollen one for as long as it is on it, out to its very edges.
    /// Otherwise it goes by where the screens stand at rest: by where they are while they move, the choice would flicker.
    static func index(at x: CGFloat, offsets: [CGFloat], width: CGFloat, hovered: Int? = nil, plus: CGFloat = 0, startsDisplay: [Bool] = []) -> Int? {
        guard let first = offsets.first, let last = offsets.last else { return nil }
        if let hovered, offsets.indices.contains(hovered), swollen(hovered, offsets: offsets, width: width).contains(x) { return hovered }
        func isBeforePlus(_ index: Int) -> Bool {
            plus > 0 && (index == offsets.count - 1 || (startsDisplay.indices.contains(index + 1) && startsDisplay[index + 1]))
        }
        // On the way to the plus, and on it, the screen before it stays as it is: shrinking, it would pull the plus away.
        if let hovered, offsets.indices.contains(hovered), isBeforePlus(hovered) {
            let edge = swollen(hovered, offsets: offsets, width: width).upperBound
            if x > edge, x <= edge + gap + plus { return hovered }
        }
        guard x >= first - padding, x <= last + width + padding,
              let nearest = offsets.indices.min(by: { abs(offsets[$0] + width / 2 - x) < abs(offsets[$1] + width / 2 - x) }) else { return nil }
        return isBeforePlus(nearest) && x > offsets[nearest] + width + gap / 2 ? nil : nearest
    }

    /// Its wallpaper; for an app that fills the screen, which has none, the app itself.
    private func picture(of column: DesktopOverview.Column) -> NSImage? {
        if column.isFullScreen, let window = column.groups.first?.items.first { return model.picture(for: window) }
        return column.key.flatMap { model.wallpapers[$0.id] }
    }

    /// What stands in the row, each under a name of its own, so that the plus is the same one whichever screen is last.
    private struct Slot: Identifiable {
        enum Kind { case divider, screen, plus }
        let id: String
        let kind: Kind
        /// The column it belongs to: for a plus, the last of its display.
        let index: Int
    }

    private var slots: [Slot] {
        columns.indices.flatMap { index -> [Slot] in
            let column = columns[index]
            var slots = [Slot(id: column.id, kind: .screen, index: index)]
            if column.startsDisplay { slots.insert(Slot(id: "divider\(column.displayIndex)", kind: .divider, index: index), at: 0) }
            if model.canEditDesktops, index == columns.count - 1 || columns[index + 1].startsDisplay {
                slots.append(Slot(id: "plus\(column.displayIndex)", kind: .plus, index: index))
            }
            return slots
        }
    }

    private func isFirstOfDisplay(_ index: Int) -> Bool { index == 0 || columns[index].startsDisplay }

    private func scale(_ index: Int) -> CGFloat {
        guard let hovered, !isDragging, reorder == nil else { return 1 }
        return index == hovered ? Self.swell : abs(index - hovered) == 1 ? Self.swellBeside : 1
    }

    /// A screen being dragged to another place in the row, on its own display or another.
    struct Reorder: Equatable {
        let from: Int
        var moved: CGFloat
        var to: Destination
    }

    /// Where a dragged screen would be put.
    struct Destination: Equatable {
        let display: Int
        /// Its place among the desktops of that display, once there.
        let place: Int
        /// What stands from here on in the row (see `Slot`) makes room for it.
        let slot: Int
    }

    /// Where the screen of column `from`, dragged this far, would go. `displays` has the display of each column, nil for one
    /// that is no desktop; `slots` the column of each thing in the row, nil for a plus or a divider.
    static func destination(from: Int, moved: CGFloat, width: CGFloat, offsets: [CGFloat], displays: [Int?], slots: [Int?], mayLeave: Bool) -> Destination? {
        guard displays.indices.contains(from), let own = displays[from] else { return nil }
        func columns(of display: Int) -> [Int] { displays.indices.filter { displays[$0] == display } }
        func slot(_ column: Int) -> Int { slots.firstIndex(of: column) ?? 0 }
        let center = offsets[from] + width / 2 + moved
        var target = own
        if mayLeave {
            // From one display's desktops to the next is half-way between them.
            for display in Set(displays.compactMap { $0 }) where display != own {
                let row = columns(of: display)
                guard let first = row.first, let last = row.last, let ownFirst = columns(of: own).first, let ownLast = columns(of: own).last else { continue }
                if display > own, center > (offsets[ownLast] + width + offsets[first]) / 2, display > target || target == own { target = max(target, display) }
                if display < own, center < (offsets[last] + width + offsets[ownFirst]) / 2 { target = min(target, display) }
            }
        }
        let row = columns(of: target)
        guard let first = row.first, let last = row.last else { return nil }
        if target == own {
            let index = min(max(first, from + Int((moved / (width + gap)).rounded())), last)
            return Destination(display: own, place: index - first, slot: index > from ? slot(index) + 1 : slot(index))
        }
        let place = row.filter { offsets[$0] + width / 2 < center }.count
        return Destination(display: target, place: place, slot: place < row.count ? slot(row[place]) : slot(last) + 1)
    }

    /// How far a thing in the row stands from its place while a screen is dragged: the screen with the pointer, what is
    /// between its old place and the new one by one screen.
    static func shift(of slot: Int, dragged: Int, moved: CGFloat, to target: Int, step: CGFloat) -> CGFloat {
        if slot == dragged { return moved }
        if slot > dragged, slot < target { return -step }
        if slot < dragged, slot >= target { return step }
        return 0
    }

    private func dragged(_ index: Int, by moved: CGFloat, width: CGFloat, offsets: [CGFloat], ended: Bool) {
        guard model.canEditDesktops, columns.indices.contains(index), columns[index].key != nil,
              !model.isEditingDesktops, reorder == nil || reorder?.from == index,
              let target = Self.destination(from: index, moved: moved, width: width, offsets: offsets,
                                            displays: columns.map { $0.key == nil ? nil : $0.displayIndex },
                                            slots: slots.map { $0.kind == .screen ? $0.index : nil }, mayLeave: canRemove(columns[index])) else { return }
        guard ended else {
            hovered = nil
            reorder = Reorder(from: index, moved: moved, to: target)
            return
        }
        let row = columns.indices.filter { columns[$0].key != nil && columns[$0].displayIndex == columns[index].displayIndex }
        if target.display != columns[index].displayIndex || row.firstIndex(of: index) != target.place {
            model.onReorderDesktop?(columns[index], target.display, target.place)
        }
        reorder = nil
    }

    /// One that macOS would remove: a desktop, not an app that fills the screen, and not the last of its display.
    private func canRemove(_ column: DesktopOverview.Column) -> Bool {
        model.canEditDesktops && column.key != nil && !column.isFullScreen
            && columns.filter { $0.displayIndex == column.displayIndex && $0.key != nil && !$0.isFullScreen }.count > 1
    }

    var body: some View {
        let starts = columns.map(\.startsDisplay)
        let plus = model.canEditDesktops ? Self.plus : 0
        let width = Self.tileWidth(startsDisplay: starts, available: model.panelWidth - 2 * FinderMetrics.bodyPadding, plus: plus)
        let places = Self.offsets(startsDisplay: starts, width: width, plus: plus)
        let step = width + Self.gap, row = slots, lifted = reorder.flatMap { moving in row.firstIndex { $0.kind == .screen && $0.index == moving.from } }
        let height = width * Self.tile.height / Self.tile.width
        HStack(alignment: .bottom, spacing: Self.gap) {
            ForEach(Array(row.enumerated()), id: \.element.id) { position, slot in
                let index = slot.index, column = columns[index]
                let shift = reorder.flatMap { moving in lifted.map { Self.shift(of: position, dragged: $0, moved: moving.moved, to: moving.to.slot, step: step) } } ?? 0
                switch slot.kind {
                case .divider:
                    Rectangle().fill(FinderStyle.hair.opacity(1.6)).frame(width: 1, height: height)
                        .frame(width: Self.divider).padding(.bottom, 21)
                        .offset(x: shift)
                case .screen:
                    DesktopScreen(
                        column: column, columns: columns, matched: matched, cards: drag, wallpaper: picture(of: column),
                        size: CGSize(width: width, height: height), scale: scale(index), isOpen: hovered == index && !isDragging && reorder == nil,
                        isInView: (firstInView..<firstInView + FinderMetrics.visibleDesktops).contains(index),
                        isLifted: reorder?.from == index,
                        remove: canRemove(column) ? {
                            // The next screen slides in under the pointer: it swells only once the pointer moves.
                            hovered = nil
                            model.onRemoveDesktop?(column)
                        } : nil,
                        caption: reorder == nil && isFirstOfDisplay(index) ? column.displayLabel : nil,
                        drag: { dragged(index, by: $0, width: width, offsets: places, ended: $1) }
                    ) { app in
                        if let app { model.onCommitItem?(app) } else { model.onOpenDesktop?(column) }
                    }
                    .offset(x: shift)
                    .zIndex(reorder?.from == index ? 1 : 0)
                    .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                case .plus:
                    AddDesktopButton(size: CGSize(width: plus, height: height)) {
                        hovered = nil
                        model.onAddDesktop?(column.displayIndex)
                    }
                    .offset(x: shift)
                }
            }
        }
        .padding(.horizontal, Self.padding)
        .padding(.bottom, 8)
        .background(alignment: .bottom) {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            shape.fill(Color.white.opacity(0.78))
                .softShadow(cornerRadius: 24, blur: 12, y: 6, color: FinderStyle.shadow.opacity(0.14))
                .overlay(shape.strokeBorder(Color.white, lineWidth: 1))
                .frame(height: height + Self.trayHeight - Self.tile.height)
        }
        .animation(reduceMotion ? nil : Self.motion, value: hovered)
        .animation(reduceMotion ? nil : Self.motion, value: isDragging)
        .animation(reduceMotion ? nil : Self.motion, value: reorder?.to)
        .animation(reduceMotion ? nil : Self.motion, value: reorder == nil)
        .animation(reduceMotion ? nil : Self.arrival, value: columns.map(\.id))
        .frame(height: Self.trayHeight, alignment: .bottom)
        .frame(maxWidth: .infinity)
        .background(GeometryReader { proxy in
            // The places start where the row does at rest: in the middle of the popup.
            let row = (places.last ?? 0) + width + (plus > 0 ? Self.gap + plus : 0), left = (proxy.size.width - row) / 2
            PointerTracker { point in
                let next = point.flatMap { point -> Int? in
                    // A swollen screen reaches above the tray, and is left only past its own top.
                    let top = hovered == nil ? 0 : -(height * (Self.swell - 1) - 12)
                    guard point.y >= top, point.y <= proxy.size.height else { return nil }
                    return Self.index(at: point.x - left, offsets: places, width: width, hovered: hovered, plus: plus, startsDisplay: starts)
                }
                if next != hovered, reorder == nil { hovered = next }
            }
        })
        .onReceive(drag.$item) { isDragging = $0 != nil }
        .onChange(of: hovered) { _, index in
            model.pointedDesktop = index.flatMap { columns.indices.contains($0) ? columns[$0] : nil }
            if let desktop = model.pointedDesktop { model.onPointDesktop?(desktop) }
        }
        .onChange(of: isDragging ? nil : hovered) { _, index in
            peek(index.flatMap { columns.indices.contains($0) ? columns[$0] : nil })
        }
        .zIndex(3)
    }
}

/// Tells where the pointer is over a view and a little above it, whatever is drawn there; nil when it has left. It takes
/// no clicks.
private struct PointerTracker: NSViewRepresentable {
    let onMove: (CGPoint?) -> Void

    func makeNSView(context: Context) -> TrackerView { TrackerView() }
    func updateNSView(_ view: TrackerView, context: Context) { view.onMove = onMove }

    final class TrackerView: NSView {
        var onMove: ((CGPoint?) -> Void)?
        private var monitor: Any?
        private var wasInside = false
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited]) { [weak self] event in
                self?.moved(event)
                return event
            }
        }

        private func moved(_ event: NSEvent) {
            guard let window else { return }
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.insetBy(dx: 0, dy: -60).contains(point)
            guard inside || wasInside else { return }
            wasInside = inside
            onMove?(inside ? point : nil)
        }

        isolated deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// An app on a desktop, once, with how many windows it has there.
struct DesktopApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    /// The one a click on the icon opens: its first card, or for a browser's tabs the one that is showing.
    let item: WindowItem
    var windows: Int
    /// What is typed lists one of its windows, or nothing is typed.
    var isMatch = true

    /// The apps of a desktop, in the order of its cards. Tabs count as the browser windows they are in.
    /// While searching, those found come first, and stand for the window found.
    static func list(of column: DesktopOverview.Column, matched: Set<String>? = nil) -> [DesktopApp] {
        func isFound(_ item: WindowItem) -> Bool { matched?.contains(item.id) ?? true }
        let items = column.groups.flatMap { group in group.items.first?.tab == nil ? group.items : ((matched == nil ? nil : group.items.first(where: isFound)) ?? group.items.first { $0.tab?.isActive == true } ?? group.items.first).map { [$0] } ?? [] }
        var apps: [DesktopApp] = []
        for item in items {
            let id = item.bundleID ?? item.appName
            if let index = apps.firstIndex(where: { $0.id == id }) {
                apps[index].windows += 1
                if isFound(item), !apps[index].isMatch {
                    let windows = apps[index].windows
                    apps[index] = DesktopApp(id: id, name: item.appName, icon: item.icon, item: item, windows: windows)
                }
            } else {
                apps.append(DesktopApp(id: id, name: item.appName, icon: item.icon, item: item, windows: 1, isMatch: isFound(item)))
            }
        }
        return matched == nil ? apps : apps.filter(\.isMatch) + apps.filter { !$0.isMatch }
    }

    /// How many icons a little dock shows of `count`, and how many to a row. Closed, one row; open, up to three. When not
    /// all fit, the last place says how many more there are.
    static func places(count: Int, isOpen: Bool) -> (shown: Int, perRow: Int) {
        let limit = isOpen ? 18 : 5
        let shown = count > limit ? limit - 1 : count
        let used = min(count, limit)
        let rows = isOpen ? max(1, Int((Double(used) / 6).rounded(.up))) : 1
        return (shown, max(1, Int((Double(used) / Double(rows)).rounded(.up))))
    }
}

/// Rows of icons of one size, each row in the middle. The icons slide to their new places when the rows change.
private struct IconRows: Layout {
    let perRow: Int
    let side: CGFloat
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let count = subviews.count, columns = CGFloat(min(count, perRow)), rows = CGFloat((count + perRow - 1) / perRow)
        return CGSize(width: max(0, columns * (side + gap) - gap), height: max(0, rows * (side + gap) - gap))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, view) in subviews.enumerated() {
            let row = index / perRow, inRow = min(perRow, subviews.count - row * perRow)
            let left = bounds.midX - (CGFloat(inRow) * (side + gap) - gap) / 2
            view.place(at: CGPoint(x: left + CGFloat(index % perRow) * (side + gap), y: bounds.minY + CGFloat(row) * (side + gap)),
                       proposal: ProposedViewSize(width: side, height: side))
        }
    }
}

private struct DesktopScreen: View {
    let column: DesktopOverview.Column
    let columns: [DesktopOverview.Column]
    let matched: Set<String>?
    let cards: CardDrag
    let wallpaper: NSImage?
    let size: CGSize
    let scale: CGFloat
    /// The pointer is on it: its dock shows every app.
    let isOpen: Bool
    let isInView: Bool
    /// Being dragged to another place.
    let isLifted: Bool
    /// Nil for one that can't be removed.
    let remove: (() -> Void)?
    /// The name of its display, on the first of each.
    let caption: String?
    /// How far it was dragged sideways, and whether it was let go.
    let drag: (CGFloat, Bool) -> Void
    /// Goes to the desktop, or to one of its windows.
    let open: (WindowItem?) -> Void
    @LocalState private var pointed: String?
    @LocalState private var isPressed = false
    /// The cross was clicked once on a desktop that has windows.
    @LocalState private var isArmed = false

    var body: some View {
        let apps = DesktopApp.list(of: column, matched: matched)
        let width = size.width * scale, height = size.height * scale
        let radius = size.height * 0.16 * scale
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        VStack(spacing: 7) {
            Color.clear
                .frame(width: width, height: height)
                .overlay { backdrop }
                .overlay(alignment: .bottom) { if !apps.isEmpty { dock(apps) } }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.black.opacity(0.1), lineWidth: 1))
                .overlay {
                    if column.isHere { shape.strokeBorder(FinderStyle.accent, lineWidth: 2.5).padding(-3.5) }
                    // What another display is showing.
                    else if column.isShown { shape.strokeBorder(FinderStyle.accent.opacity(0.45), lineWidth: 1.5).padding(-3) }
                }
                .overlay(alignment: .topLeading) {
                    if isOpen, let remove { cross(hasWindows: !apps.isEmpty, remove).padding(6) }
                }
                .overlay { DropMark(column: column, columns: columns, drag: cards, radius: radius) }
                // A live shadow, not a `SoftShadow`: that one is a picture made for one corner radius, and as the screen
                // changes size it is swapped for another, which left the old one hanging over the name.
                .background {
                    shape.fill(Color.white)
                        .shadow(color: column.isHere ? FinderStyle.accent.opacity(0.4) : FinderStyle.shadow.opacity(0.22),
                                radius: column.isHere ? 7 : 4, y: 3)
                }
            .overlay(alignment: .topLeading) {
                if let caption {
                    HStack(spacing: 4) {
                        Image(systemName: column.isBuiltIn == true ? "laptopcomputer" : "display").font(.system(size: 9, weight: .semibold))
                        Text(caption).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(FinderStyle.sub)
                    .padding(.horizontal, 8)
                    .frame(height: 18)
                    .background(Capsule().fill(Color.white).shadow(color: FinderStyle.shadow.opacity(0.18), radius: 3, y: 1))
                    .fixedSize()
                    // On the edge of the tray.
                    .offset(x: -4, y: -22)
                    .allowsHitTesting(false)
                }
            }
            // The words change at once, in a box of one width that moves with the screen. Animated, the old and the new
            // name would slide over each other.
            ZStack {
                Text(label(apps))
                    .lineLimit(1)
                    .font(.system(size: Self.labelSize, weight: column.isHere ? .bold : .medium))
                    .foregroundStyle(column.isHere ? FinderStyle.accentDeep : isInView || isOpen ? Color.primary.opacity(0.85) : FinderStyle.sub)
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
            }
            .frame(width: size.width * DesktopMap.swell)
            .geometryGroup()
            .frame(width: width, height: 14)
        }
        // While searching: the desktops that hold nothing of what is looked for step back.
        .opacity(matched != nil && !isOpen && !apps.contains(where: \.isMatch) ? 0.4 : 1)
        .contentShape(Rectangle())
        .scaleEffect(isPressed ? 0.95 : isLifted ? 1.08 : 1, anchor: .bottom)
        .onTapGesture {
            // Seen at once, as the desktop itself takes a moment.
            guard column.key != nil else { return }
            isPressed = true
            open(nil)
            // Still here: it could not be gone to just now.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { isPressed = false }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named(CardDrag.space))
                .onChanged { drag($0.translation.width, false) }
                .onEnded { drag($0.translation.width, true) }
        )
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardDrag.space)) } action: { cards.setMapFrame($0, of: column.id) }
        .onDisappear { cards.removeMapFrame(of: column.id) }
        .onChange(of: isOpen) { _, isOpen in if !isOpen { pointed = nil; isPressed = false; isArmed = false } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([column.title, column.display].compactMap { $0 } + apps.map(\.name)).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { open(nil) }
    }

    /// Removes the desktop: at once when it is empty, on a second click when it has windows (which macOS then takes to
    /// another desktop, so nothing is closed).
    private func cross(hasWindows: Bool, _ remove: @escaping () -> Void) -> some View {
        Image(systemName: "xmark")
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(isArmed ? Color.white : Color.black.opacity(0.7))
            .frame(width: 22, height: 22)
            .background(Circle().fill(isArmed ? Color.red : Color.white.opacity(0.94)).shadow(color: .black.opacity(0.25), radius: 3, y: 1))
            .padding(4)
            .contentShape(Rectangle())
            .onTapGesture { if hasWindows, !isArmed { isArmed = true } else { remove() } }
            .padding(-4)
            .help(hasWindows ? "Its windows go to the desktop beside it." : "Remove this desktop")
            .accessibilityLabel(Text("Remove this desktop"))
            .accessibilityAddTraits(.isButton)
    }

    private static let labelSize: CGFloat = 11.5

    /// The desktop's name, or its short form when it is wider than the screen at rest; the app's name while the pointer
    /// is on its icon.
    private func label(_ apps: [DesktopApp]) -> String {
        if isOpen, isArmed { return String(localized: "Click again to remove") }
        if isOpen, let app = apps.first(where: { $0.id == pointed }) {
            return app.windows > 1 ? app.name + " · " + String(localized: "\(app.windows) windows") : app.name
        }
        let name = column.title
        let font = NSFont.systemFont(ofSize: Self.labelSize, weight: column.isHere ? .bold : .medium)
        let fits = (name as NSString).size(withAttributes: [.font: font]).width <= size.width
        return fits ? name : column.shortTitle ?? name
    }

    @ViewBuilder private var backdrop: some View {
        if let wallpaper {
            Image(nsImage: wallpaper).resizable().interpolation(.high).scaledToFill()
        } else {
            // No picture of it (no Screen Recording access, or a full-screen app, which has none).
            LinearGradient(colors: [Color(red: 0.70, green: 0.79, blue: 0.93), Color(red: 0.80, green: 0.78, blue: 0.93)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func dock(_ apps: [DesktopApp]) -> some View {
        let unit = size.width / DesktopMap.tile.width
        let side: CGFloat = isOpen ? 20 * unit : 15 * unit * scale
        let (shown, perRow) = DesktopApp.places(count: apps.count, isOpen: isOpen)
        let shape = RoundedRectangle(cornerRadius: side * 0.45, style: .continuous)
        return IconRows(perRow: perRow, side: side, gap: side * 0.2) {
            ForEach(apps.prefix(shown)) { app in
                Group {
                    if let icon = app.icon { Image(nsImage: icon).resizable().interpolation(.high) }
                    else { Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary) }
                }
                .frame(width: side, height: side)
                .scaleEffect(isOpen && pointed == app.id ? 1.18 : 1)
                .saturation(app.isMatch ? 1 : 0)
                .opacity(app.isMatch ? 1 : 0.35)
                .overlay(alignment: .topTrailing) {
                    if app.windows > 1 {
                        Text("\(app.windows)")
                            .font(.system(size: side * 0.48, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                            .padding(.horizontal, side * 0.12).frame(minWidth: side * 0.62, minHeight: side * 0.62)
                            .background(Capsule().fill(FinderStyle.accent)).fixedSize()
                            .offset(x: side * 0.22, y: -side * 0.22)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { open(app.item) }
                .onHover { if $0 { pointed = app.id } else if pointed == app.id { pointed = nil } }
                // Gone at once when the dock closes: fading, they would hang outside it as it shrinks.
                .transition(.asymmetric(insertion: .scale(scale: 0.4).combined(with: .opacity), removal: .identity))
            }
            if apps.count > shown {
                Text("+\(apps.count - shown)").font(.system(size: side * 0.56, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.65)).fixedSize().frame(width: side, height: side)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .padding(.horizontal, side * 0.32)
        .padding(.vertical, side * 0.27)
        .background(shape.fill(Color.white.opacity(isOpen ? 0.88 : 0.82)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.9), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
        .padding(.bottom, 5 * unit * scale)
    }
}

private struct AddDesktopButton: View {
    let size: CGSize
    let add: () -> Void
    @LocalState private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.height * 0.16, style: .continuous)
        ZStack {
            shape.fill(hovering ? FinderStyle.accentSoft : FinderStyle.shadow.opacity(0.05))
            Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(hovering ? FinderStyle.accent : FinderStyle.sub)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: add)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help("Add a desktop")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Add a desktop"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, add)
        // Level with the screens, whose names are below them.
        .padding(.bottom, 21)
    }
}

/// Whether the dragged window can be dropped on this desktop. Apart, so that only it follows the drag.
private struct DropMark: View {
    let column: DesktopOverview.Column
    let columns: [DesktopOverview.Column]
    @ObservedObject var drag: CardDrag
    let radius: CGFloat

    var body: some View {
        if drag.target == column.id, let item = drag.item {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            switch DropRule.verdict(for: item, on: column, in: columns) {
            case .accept: shape.strokeBorder(FinderStyle.accent, lineWidth: 3).background(shape.fill(FinderStyle.accent.opacity(0.25)))
            case .refuse: shape.strokeBorder(Color.red.opacity(0.8), style: StrokeStyle(lineWidth: 2.5, dash: [5, 4]))
            default: EmptyView()
            }
        }
    }
}

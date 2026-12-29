import SwiftUI

/// What the cards need to know, worked out once for all of them.
private struct CardContext {
    let query: String
    /// Ids the typed text lists; nil while nothing is typed (then nothing is faded).
    let matched: Set<String>?
    let selectedID: String?
    /// Chosen by pointing: then the list stays put.
    let selectedByPointer: Bool
    /// The window you came from, when listing windows.
    let currentID: String?
    let thumbnails: [String: NSImage]
    let favicons: [String: NSImage]
    /// Tabs whose page is open in another tab too.
    let duplicates: Set<String>
    /// The picture of the window a tabs' group is in, when there is one.
    let groupPicture: (DesktopOverview.Group) -> NSImage?
    let showsPictures: Bool
    let hover: (WindowItem) -> Void
    let unhover: (String) -> Void
    let tap: (WindowItem) -> Void
    /// Nil when cards can't be dragged (tabs, one desktop, or a Mac that can't move windows).
    let dragChanged: ((WindowItem, CGPoint) -> Void)?
    let dragEnded: () -> Void
    let movingID: String?
    let justMovedID: String?
    /// Opens the actions of a window's card; `CGRect` is where the card is.
    let showActions: (WindowItem, CGRect) -> Void
    let noteFrame: (String, CGRect) -> Void

    func isDimmed(_ item: WindowItem) -> Bool { matched.map { !$0.contains(item.id) } ?? false }
    func isMatch(_ item: WindowItem) -> Bool { matched?.contains(item.id) ?? false }
}

/// Every window (or tab) at once, desktop below desktop from the top, as cards. What the typed text doesn't list fades,
/// so the whole picture stays in view; the chips above jump to a desktop.
struct UnifiedBody: View {
    @ObservedObject var model: FinderModel
    /// The leftmost desktop in view, when there are more than fit.
    @LocalState private var firstInView = 0
    /// The desktop scrolled to the left edge.
    @LocalState private var scrolled: String?
    /// The desktop the pointer rests on in the map: its column is lit.
    @LocalState private var peeked: String?

    private func desktopID(of id: String?, in desktops: [DesktopOverview.Column]) -> String? {
        desktops.first { column in column.groups.contains { $0.items.contains { $0.id == id } } }?.id
    }

    var body: some View {
        let context = CardContext(
            query: model.query,
            matched: model.isFiltering ? Set(model.results.map(\.id)) : nil,
            selectedID: model.selected?.id,
            selectedByPointer: model.selectedByPointer,
            currentID: model.mode == .windows ? model.windowItems.first?.id : nil,
            thumbnails: model.thumbnails,
            favicons: model.favicons,
            duplicates: model.duplicates,
            groupPicture: { [model] group in group.items.first.flatMap { model.picture(for: $0) } },
            showsPictures: model.showsPictures,
            hover: { [model] in model.hover($0) },
            unhover: { [model] in model.unhover($0) },
            tap: { [model] in model.onCommitItem?($0) },
            dragChanged: model.canMoveWindows && model.mode == .windows && !model.overview.isFlat ? { [model] in model.dragChanged($0, to: $1) } : nil,
            dragEnded: { [model] in model.dragEnded() },
            movingID: model.moving?.id,
            justMovedID: model.mode == .windows ? model.justMoved : nil,
            showActions: { [model] in model.openActions(for: $0, at: $1) },
            noteFrame: { [model] in model.cardFrames[$0] = $1 }
        )
        let desktops = model.overview.allColumns
        let width = model.overview.columnWidth(panelWidth: model.panelWidth)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if model.isFiltering, model.results.isEmpty {
                    NoMatchRow(model: model).padding(.horizontal, FinderMetrics.bodyPadding)
                }
                // The desktops side by side (three fill the width); more are reached by scrolling sideways.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(desktops) { column in
                            DesktopSection(
                                column: column, mode: model.mode, isFlat: model.overview.isFlat,
                                perRow: model.columns, tabsPerRow: model.tabColumns,
                                padding: model.overview.columnPadding, context: context
                            )
                            .frame(width: width)
                            // The space before a column belongs to it, so it can be scrolled to with its margin.
                            .padding(.leading, FinderMetrics.desktopGap)
                            .overlay {
                                RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(FinderStyle.accent.opacity(0.75), lineWidth: 2)
                                    .padding(.leading, FinderMetrics.desktopGap)
                                    .opacity(peeked == column.id ? 1 : 0)
                                    .animation(.easeOut(duration: 0.12), value: peeked)
                                    .allowsHitTesting(false)
                            }
                            .overlay { DropHighlight(drag: model.drag, column: column, columns: desktops).padding(.leading, FinderMetrics.desktopGap) }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardDrag.space)) } action: { frame in
                                model.drag.setFrame(frame, of: column.id)
                            }
                            .onDisappear { model.drag.removeFrame(of: column.id) }
                            .id(column.id)
                        }
                        Color.clear.frame(width: FinderMetrics.desktopGap, height: 1)
                    }
                    .scrollTargetLayout()
                    .frame(maxHeight: .infinity, alignment: .top)
                    // Room under the trays for their shadows, which the sideways scrolling would cut off.
                    .padding(.top, 6)
                    .padding(.bottom, 14)
                }
                .scrollPosition(id: $scrolled, anchor: .leading)
                // Each desktop is a stop, as if magnetic: even a light swipe moves to the next one, a hard one goes
                // several, and it always comes to rest with a desktop at the left edge.
                .scrollTargetBehavior(DesktopSnap(pitch: width + FinderMetrics.desktopGap))
                .overlay(alignment: .leading) {
                    Group { if canStep(-1, desktops) { EdgeHint(direction: -1, hidden: hiddenMatches(-1, desktops, context)) { step(-1, in: desktops) } } }
                        .animation(.easeOut(duration: 0.2), value: canStep(-1, desktops))
                }
                .overlay(alignment: .trailing) {
                    Group { if canStep(1, desktops) { EdgeHint(direction: 1, hidden: hiddenMatches(1, desktops, context)) { step(1, in: desktops) } } }
                        .animation(.easeOut(duration: 0.2), value: canStep(1, desktops))
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.drag.columnsHeight = $0 }
                if model.canEditDesktops ? !model.mapColumns.isEmpty : !model.overview.isFlat && desktops.count > 1 {
                    DesktopMap(model: model, columns: model.mapColumns, matched: context.matched, drag: model.drag, firstInView: firstInView) { column in
                        peeked = column?.id
                        guard let column else { return }
                        model.endPreview()
                        revealColumn(column.id, in: desktops, animated: true)
                    }
                }
                }
                .background(DragDriver(drag: model.drag) { turn($0, in: desktops) })
                .overlay { CardActionLayer(model: model) }
                .overlay { CardPreviewLayer(model: model, drag: model.drag) }
                .overlay { CardTitleTipLayer(model: model, drag: model.drag) }
                .overlay { DragGhost(drag: model.drag, thumbnails: model.thumbnails, showsPictures: model.showsPictures) }
                .coordinateSpace(.named(CardDrag.space))
                .onGeometryChange(for: CGSize.self) { $0.size } action: {
                    model.drag.width = $0.width
                    model.drag.height = $0.height
                }
                .overlay(alignment: .top) {
                    if let notice = model.notice { NoticeBanner(text: notice) { model.dismissNotice() } }
                }
                .animation(.snappy(duration: 0.2), value: model.notice)
                .onChange(of: scrolled) { _, id in
                    // Keeps the edge hints right after a drag or a trackpad swipe moved the desktops.
                    guard let id, let index = desktops.firstIndex(where: { $0.id == id }) else { return }
                    firstInView = min(index, max(0, desktops.count - FinderMetrics.visibleDesktops))
                }
                .onChange(of: context.selectedID) { _, id in
                    if let target = desktopID(of: id, in: desktops), let desktop = desktops.first(where: { $0.id == target }) { model.onPointDesktop?(desktop) }
                    // While a card is in the air the desktops move only as the pointer asks.
                    if !model.drag.isActive, !model.selectedByPointer { reveal(id, in: desktops, animated: true) }
                }
                .onAppear { DispatchQueue.main.async { start(context.selectedID, in: desktops) } }
        }
    }

    /// On opening: the view starts at the desktops of the display the popup is on (whichever display that is), with
    /// the desktop you are on in view; the chosen window is brought in too when it is on that same display.
    private func start(_ id: String?, in desktops: [DesktopOverview.Column]) {
        guard desktops.count > FinderMetrics.visibleDesktops, !model.overview.isFlat else { return }
        let home = model.overview.homeDisplay
        let span = FinderMetrics.visibleDesktops
        // The first desktop of that display; for the first display this is the very start (with the minimized column).
        let first = home == 0 ? 0 : (desktops.firstIndex { $0.displayIndex == home } ?? 0)
        firstInView = min(first, desktops.count - span)
        scrolled = desktops[firstInView].id
        let chosen = desktopID(of: id, in: desktops).flatMap { target in desktops.first { $0.id == target } }
        if let chosen, chosen.displayIndex == home {
            reveal(id, in: desktops, animated: false)
        } else if let here = desktops.first(where: \.isHere) {
            revealColumn(here.id, in: desktops, animated: false)
        }
    }

    private func canStep(_ direction: Int, _ desktops: [DesktopOverview.Column]) -> Bool {
        guard !model.overview.isFlat, desktops.count > FinderMetrics.visibleDesktops else { return false }
        return direction < 0 ? firstInView > 0 : firstInView < desktops.count - FinderMetrics.visibleDesktops
    }

    /// How many listed windows lie in the desktops out of view on that side (nothing is counted while nothing is typed).
    private func hiddenMatches(_ direction: Int, _ desktops: [DesktopOverview.Column], _ context: CardContext) -> Int {
        guard let matched = context.matched else { return 0 }
        let span = FinderMetrics.visibleDesktops
        let range = direction < 0 ? 0..<firstInView : min(desktops.count, firstInView + span)..<desktops.count
        guard range.lowerBound < range.upperBound else { return 0 }
        return desktops[range].reduce(0) { total, column in
            total + column.groups.reduce(0) { sum, group in sum + group.items.filter { matched.contains($0.id) }.count }
        }
    }

    /// Moves one desktop to the left or right.
    private func step(_ direction: Int, in desktops: [DesktopOverview.Column]) {
        model.endPreview()
        guard canStep(direction, desktops) else { return }
        firstInView += direction
        withAnimation(.snappy(duration: 0.2)) { scrolled = desktops[firstInView].id }
    }

    /// Moves one desktop on for a card held at an edge, going by where the desktops really are: a swipe or a snap can
    /// leave the view short of where it was sent, and it must still turn.
    private func turn(_ direction: Int, in desktops: [DesktopOverview.Column]) {
        let last = desktops.count - FinderMetrics.visibleDesktops
        guard !model.overview.isFlat, last > 0 else { return }
        let now = model.drag.leadingIndex(of: desktops.map(\.id)) ?? firstInView
        let next = min(max(0, now + direction), last)
        guard next != now else { return }
        firstInView = next
        let id = desktops[next].id
        // Asking again for what it was last asked to show does nothing, so that is forgotten first.
        if scrolled == id { scrolled = nil }
        DispatchQueue.main.async { withAnimation(.snappy(duration: 0.3)) { scrolled = id } }
    }

    /// Keeps the chosen window's desktop in view: the first desktop in view moves just far enough, so arrowing
    /// past the right edge brings the next desktops in.
    private func reveal(_ id: String?, in desktops: [DesktopOverview.Column], animated: Bool) {
        guard let target = desktopID(of: id, in: desktops) else { return }
        revealColumn(target, in: desktops, animated: animated)
    }

    private func revealColumn(_ target: String, in desktops: [DesktopOverview.Column], animated: Bool) {
        guard desktops.count > FinderMetrics.visibleDesktops, !model.overview.isFlat,
              let index = desktops.firstIndex(where: { $0.id == target }) else { return }
        let span = FinderMetrics.visibleDesktops
        // Already in view: leave the scrolling alone, or choosing a card by pointer would fight the user's swipe.
        guard index < firstInView || index >= firstInView + span else { return }
        if index < firstInView { firstInView = index } else { firstInView = index - span + 1 }
        firstInView = min(max(0, firstInView), desktops.count - span)
        let first = desktops[firstInView].id
        if animated {
            withAnimation(.snappy(duration: 0.16)) { scrolled = first }
        } else {
            scrolled = first
        }
    }
}

/// Where a swipe comes to rest: on a desktop. The way the swipe was going decides, so a light swipe still turns the
/// page, as long as it is more than a few points; with no speed at all (a slow drag, let go) the nearest desktop wins.
struct DesktopSnap: ScrollTargetBehavior {
    /// One desktop's width with the gap before it.
    let pitch: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard pitch > 0 else { return }
        let maxX = max(0, context.contentSize.width - context.containerSize.width)
        let x = target.rect.minX
        let pages = x / pitch
        let slack = 24 / pitch                 // a nudge smaller than this doesn't count
        let speed = context.velocity.dx
        let page: CGFloat
        if speed > 20 { page = ceil(pages - slack) }
        else if speed < -20 { page = floor(pages + slack) }
        else { page = pages.rounded() }
        target.rect.origin.x = min(max(0, page * pitch), maxX)
    }
}

/// A small round chevron at the edge of the desktops when more lie beyond it; no shade over the content.
/// Resting the pointer on it scrolls that way, one desktop at a time; clicking it does one step.
private struct EdgeHint: View {
    let direction: Int
    /// Listed windows that lie beyond this edge, out of view.
    var hidden = 0
    let step: () -> Void
    @LocalState private var hovering = false

    var body: some View {
        Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(hovering ? Color.white : FinderStyle.accent)
            .frame(width: 34, height: 34)
            .softShadow(cornerRadius: 17, blur: 7, y: 4, color: FinderStyle.shadow.opacity(hovering ? 0.34 : 0.26))
            .background(Circle().fill(hovering ? FinderStyle.accent : .white))
            .overlay(alignment: .topTrailing) {
                if hidden > 0 {
                    Text("\(hidden)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(Capsule().fill(FinderStyle.accentDeep))
                        .offset(x: 6, y: -5)
                }
            }
            .scaleEffect(hovering ? 1.12 : 1)
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: step)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .transition(.opacity)
            .task(id: hovering) {
                guard hovering else { return }
                // A short pause so passing by doesn't scroll, then a step every moment the pointer stays.
                try? await Task.sleep(for: .milliseconds(350))
                while !Task.isCancelled {
                    step()
                    try? await Task.sleep(for: .milliseconds(650))
                }
            }
    }
}

/// Why a drag did nothing, over the top of the desktops.
private struct NoticeBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
        .background(Capsule().fill(Color.white.opacity(0.97)))
        .shadow(color: FinderStyle.shadow.opacity(0.28), radius: 12, y: 6)
        .padding(.horizontal, 40)
        .padding(.top, 8)
        .onTapGesture(perform: dismiss)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

private struct NoMatchRow: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.magnifyingglass").foregroundStyle(.secondary)
            Text(model.mode == .tabs ? "No tab matches “\(model.query)”" : "No window matches “\(model.query)”")
                .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
    }
}

/// One desktop, a column of its own: its title, then its windows as cards (or its browser windows holding their tabs).
/// A desktop with more than fits scrolls down.
private struct DesktopSection: View {
    let column: DesktopOverview.Column
    let mode: FinderMode
    let isFlat: Bool
    let perRow: Int
    let tabsPerRow: Int
    let padding: CGFloat
    let context: CardContext

    var body: some View {
        let listed = context.matched.map { matched in column.groups.reduce(0) { $0 + $1.items.filter { matched.contains($0.id) }.count } }
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if !isFlat { header(listed: listed).padding(.horizontal, padding + 2) }
            ScrollViewReader { inner in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        cards
                    }
                    .padding(padding)
                }
                // A card dropped here stands first: the column goes to its top to show it.
                .onChange(of: context.justMovedID) { _, id in
                    guard let id, contains(id) else { return }
                    withAnimation(.snappy(duration: 0.2)) { inner.scrollTo(id, anchor: .top) }
                }
                .onChange(of: context.selectedID) { _, id in
                    guard let id, contains(id), !context.selectedByPointer else { return }
                    withAnimation(.snappy(duration: 0.2)) { inner.scrollTo(id) }
                }
                .onAppear {
                    guard let id = context.selectedID, contains(id) else { return }
                    DispatchQueue.main.async { inner.scrollTo(id, anchor: .center) }
                }
            }
        }
        .background {
            if !isFlat {
                // A white column; the desktop you are on is washed with blue at the top and lit round its edge.
                if column.isHere {
                    shape.fill(LinearGradient(stops: [
                        .init(color: Color(red: 0.886, green: 0.933, blue: 1), location: 0),
                        .init(color: Color(red: 0.953, green: 0.973, blue: 1), location: 0.22),
                        .init(color: .white, location: 0.45),
                    ], startPoint: .top, endPoint: .bottom))
                        .softShadow(cornerRadius: 22, blur: 12, y: 5, color: FinderStyle.accent.opacity(0.24))
                } else {
                    shape.fill(Color.white)
                        .softShadow(cornerRadius: 22, blur: 9, y: 5, color: FinderStyle.soft)
                }
            }
        }
        .clipShape(shape.inset(by: -40))
    }

    private func contains(_ id: String) -> Bool {
        column.groups.contains { $0.items.contains { $0.id == id } }
    }

    @ViewBuilder private var cards: some View {
        if column.groups.isEmpty {
            VStack(spacing: 9) {
                Image(systemName: mode == .tabs ? "globe" : "plus.square.dashed").font(.system(size: 24, weight: .light))
                Text(mode == .tabs ? "No browser window" : (context.dragChanged == nil ? "Empty" : "Drop a window here"))
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Color(red: 0.66, green: 0.675, blue: 0.71))
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FinderStyle.ground.opacity(0.7)))
        } else if mode == .windows {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: FinderMetrics.cardGap, alignment: .top), count: perRow),
                spacing: 15
            ) {
                ForEach(column.groups.flatMap(\.items)) { item in
                    WindowCardView(
                        item: item, query: context.query, image: context.thumbnails[item.id], showsPicture: context.showsPictures,
                        isDimmed: context.isDimmed(item), isSelected: context.selectedID == item.id,
                        isMatch: context.isMatch(item), isCurrent: context.currentID == item.id, compact: !isFlat,
                        isMoving: context.movingID == item.id, isJustMoved: context.justMovedID == item.id, hover: context.hover, unhover: context.unhover, tap: context.tap,
                        dragChanged: context.dragChanged, dragEnded: context.dragEnded
                    )
                    .equatable()
                    .overlay {
                        GeometryReader { proxy in
                            RightClickCatcher { context.showActions(item, proxy.frame(in: .named(CardDrag.space))) }
                                .onChange(of: proxy.frame(in: .named(CardDrag.space)), initial: true) { _, frame in context.noteFrame(item.id, frame) }
                        }
                    }
                    .id(item.id)
                }
            }
            .padding(.bottom, FinderMetrics.sectionGap)
        } else {
            ForEach(column.groups) { group in TabGroupView(group: group, perRow: tabsPerRow, context: context) }
        }
    }

    /// The desktop's name, whether you are on it or which display it is on, and how many it holds.
    private func header(listed: Int?) -> some View {
        HStack(spacing: 8) {
            Text(column.title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(column.isHere ? FinderStyle.accentDeep : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            if column.isHere {
                Tag(text: String(localized: "Here"), emphasized: true)
            } else if column.isShown {
                Tag(text: String(localized: "On screen"), emphasized: false)
            }
            // With more than one display the numbers repeat: each says whose it is.
            if let display = column.displayLabel { Tag(text: display, emphasized: false) }
            Spacer(minLength: 0)
            if let listed, column.count > 0 {
                Text("\(listed) / \(column.count)")
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(listed > 0 ? Color.white : FinderStyle.sub)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(listed > 0 ? FinderStyle.accent : FinderStyle.ground))
                    .lineLimit(1)
            } else {
                Text(countText(listed: listed))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(FinderStyle.sub)
                    .lineLimit(1)
            }
        }
        .frame(height: FinderMetrics.sectionHeader)
    }

    private func countText(listed: Int?) -> String {
        if let listed, column.count > 0 { return "\(listed) / \(column.count)" }
        return mode == .windows ? String(localized: "\(column.count) windows") : String(localized: "\(column.count) tabs")
    }
}

private struct Tag: View {
    let text: String
    let emphasized: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(emphasized ? Color.white : FinderStyle.sub)
            .background(Capsule().fill(emphasized ? FinderStyle.accent : FinderStyle.ground))
    }
}


/// A window: its picture, with the app's icon and the title on one line under it. No box round it; the chosen one has a
/// blue ring round the picture.
private struct WindowCardView: View, Equatable {
    let item: WindowItem
    let query: String
    let image: NSImage?
    let showsPicture: Bool
    let isDimmed: Bool
    let isSelected: Bool
    /// Listed by what was typed, or by the chosen filter.
    let isMatch: Bool
    let isCurrent: Bool
    /// Narrow card: smaller type, more lines for the title.
    let compact: Bool
    /// On its way to this desktop.
    let isMoving: Bool
    /// Dragged here in this opening.
    let isJustMoved: Bool
    let hover: (WindowItem) -> Void
    let unhover: (String) -> Void
    let tap: (WindowItem) -> Void
    let dragChanged: ((WindowItem, CGPoint) -> Void)?
    let dragEnded: () -> Void

    static func == (a: WindowCardView, b: WindowCardView) -> Bool {
        a.item.id == b.item.id && a.item.title == b.item.title && a.query == b.query && a.image === b.image
            && a.isDimmed == b.isDimmed && a.isSelected == b.isSelected && a.isMatch == b.isMatch && a.isCurrent == b.isCurrent && a.compact == b.compact
            && a.isMoving == b.isMoving && a.isJustMoved == b.isJustMoved && (a.dragChanged == nil) == (b.dragChanged == nil) && a.item.spaceKey == b.item.spaceKey
    }

    var body: some View {
        let ring = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            Thumbnail(item: item, image: image, showsPicture: showsPicture, fills: true)
                .aspectRatio(compact ? 1.65 : 1.6, contentMode: .fit)
                .softShadow(cornerRadius: 10, blur: 5, y: 3, color: FinderStyle.shadow.opacity(0.16))
                // The window you came from wears a soft blue halo: no line round it, so it is not taken for the chosen one.
                .background {
                    if isCurrent {
                        ZStack {
                            SoftShadow(cornerRadius: 10, blur: 15, y: 0, color: FinderStyle.accent)
                            SoftShadow(cornerRadius: 10, blur: 10, y: 0, color: FinderStyle.accent.opacity(0.8))
                            SoftShadow(cornerRadius: 10, blur: 5, y: 0, color: FinderStyle.accent.opacity(0.9))
                        }
                    }
                }
                .overlay {
                    if isMoving {
                        ProgressView().controlSize(.small).padding(8).background(Circle().fill(Color.white.opacity(0.92)))
                    }
                    if isJustMoved && !isMoving {
                        Tag(text: String(localized: "Just moved"), emphasized: true)
                            .padding(6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }
                .overlay {
                    if isSelected || isJustMoved {
                        ring.strokeBorder(isJustMoved && !isSelected ? Color(nsColor: .systemGreen) : FinderStyle.accent, lineWidth: 2.5).padding(-2.5)
                    }
                }
            HStack(spacing: 5) {
                AppIconView(icon: item.icon, size: compact ? 15 : 16)
                Text(isDimmed ? AttributedString(item.title) : Highlight.title(item.title, query: query))
                    .font(.system(size: compact ? 11.5 : 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? FinderStyle.accentDeep : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .frame(height: FinderMetrics.compactTitleHeight - 6)
        }
        .contentShape(Rectangle())
        .saturation(isDimmed ? 0.15 : 1)
        .opacity(isDimmed ? 0.3 : 1)
        .onContinuousHover { phase in
            switch phase {
            case .active: if !isDimmed { hover(item) }
            case .ended: unhover(item.id)
            }
        }
        .onTapGesture { tap(item) }
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named(CardDrag.space))
                .onChanged { dragChanged?(item, $0.location) }
                .onEnded { _ in dragEnded() },
            including: dragChanged == nil ? .none : .all
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.subtitle)")
        .accessibilityValue(isCurrent ? Text("Current window") : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One browser window: what it is, a fine line, then its tabs as rows straight on the column.
private struct TabGroupView: View {
    let group: DesktopOverview.Group
    let perRow: Int
    let context: CardContext

    var body: some View {
        let rows = perRow == 1
        VStack(alignment: .leading, spacing: rows ? 0 : FinderMetrics.tabGap) {
            // The window first: its picture, then its title over the browser and how many tabs, as that is what tells one
            // browser window from another.
            HStack(spacing: 11) {
                // The place for the picture is kept before it arrives, so the title doesn't move when it does.
                if context.showsPictures {
                    PictureTile(image: context.groupPicture(group), icon: group.icon, tint: group.items.first.map { AppTint.color(for: $0) } ?? FinderStyle.accent, cornerRadius: 8)
                        .frame(width: 68, height: 43)
                        .shadow(color: FinderStyle.shadow.opacity(0.2), radius: 3, y: 2)
                } else {
                    AppIconView(icon: group.icon, size: 30).frame(width: 36, height: 43)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(group.title).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                        if let name = group.name {
                            Text(name)
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .foregroundStyle(FinderStyle.sub)
                                .background(Capsule().fill(FinderStyle.ground))
                                .lineLimit(1)
                        }
                    }
                    HStack(spacing: 5) {
                        if context.showsPictures { AppIconView(icon: group.icon, size: 14) }
                        Text([group.subtitle, String(localized: "\(group.items.count) tabs")].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
            .overlay(alignment: .bottom) { Rectangle().fill(FinderStyle.hair).frame(height: 1) }
            .padding(.bottom, rows ? 4 : 0)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: perRow),
                spacing: rows ? 0 : 4
            ) {
                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                    let previous = index > 0 ? group.items[index - 1] : nil
                    TabCardView(
                        item: item, query: context.query, favicon: item.tab.flatMap { $0.isPrivate ? nil : context.favicons[$0.host] },
                        isDimmed: context.isDimmed(item), isSelected: context.selectedID == item.id,
                        isMatch: context.isMatch(item), isGrid: !rows, isDuplicate: context.duplicates.contains(item.id),
                        // A fine line between rows, except next to the chosen one, which is lifted off the block.
                        showsSeparator: rows && previous != nil && !context.isMatch(item) && context.selectedID != item.id && context.selectedID != previous?.id,
                        hover: context.hover, tap: context.tap
                    )
                    .equatable()
                    .id(item.id)
                }
            }
        }
    }
}

private struct TabCardView: View, Equatable {
    let item: WindowItem
    let query: String
    /// The website's logo, once it is known; until then the tile shows its letter.
    let favicon: NSImage?
    let isDimmed: Bool
    let isSelected: Bool
    /// Listed by what was typed (or the chosen filter): lifted a little off the block, so it doesn't sink among the faded ones.
    let isMatch: Bool
    /// Several to a row (one desktop only): each is a small tile, as there are no rows to read along.
    let isGrid: Bool
    /// Another tab holds the same page.
    let isDuplicate: Bool
    let showsSeparator: Bool
    let hover: (WindowItem) -> Void
    let tap: (WindowItem) -> Void

    static func == (a: TabCardView, b: TabCardView) -> Bool {
        a.item.id == b.item.id && a.item.title == b.item.title && a.query == b.query && a.favicon === b.favicon
            && a.isDimmed == b.isDimmed && a.isSelected == b.isSelected && a.isMatch == b.isMatch && a.isGrid == b.isGrid && a.isDuplicate == b.isDuplicate
            && a.showsSeparator == b.showsSeparator && a.item.tab?.isActive == b.item.tab?.isActive
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let tab = item.tab
        let host = tab?.host.isEmpty == false ? tab?.host ?? "" : item.appName
        HStack(spacing: 9) {
            SiteTile(host: tab?.host ?? "", size: 18, isPrivate: tab?.isPrivate == true, image: favicon)
                .frame(width: 29, height: 29)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FinderStyle.hair, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text(isDimmed ? AttributedString(item.title) : Highlight.title(item.title, query: query))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                Text(isDimmed ? AttributedString(host) : Highlight.title(host, query: query))
                    .font(.system(size: 10.8))
                    .foregroundStyle(FinderStyle.sub)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isDuplicate {
                Image(systemName: "square.on.square")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(FinderStyle.sub)
                    .frame(width: 22, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(FinderStyle.ground))
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: FinderMetrics.tabHeight)
        .background {
            if isSelected {
                shape.fill(Color.white)
                    .softShadow(cornerRadius: 12, blur: 9, y: 4, color: FinderStyle.accent.opacity(0.30))
            } else if isGrid {
                shape.fill(FinderStyle.ground.opacity(0.7))
            }
        }
        .overlay {
            if isSelected { shape.strokeBorder(FinderStyle.accent, lineWidth: 2) }
        }
        // The tab showing in its window: a thin bar at the edge.
        .overlay(alignment: .leading) {
            if tab?.isActive == true { Capsule().fill(FinderStyle.accent).frame(width: 3).padding(.vertical, 12) }
        }
        .overlay(alignment: .top) {
            if showsSeparator {
                Rectangle().fill(FinderStyle.hair).frame(height: 1).padding(.leading, 48).padding(.trailing, 8)
            }
        }
        .zIndex(isSelected ? 1 : 0)
        .contentShape(shape)
        // What isn't listed recedes: paler and almost grey, so the listed rows are the only ones with colour.
        .saturation(isDimmed ? 0.15 : 1)
        .opacity(isDimmed ? 0.3 : 1)
        .onContinuousHover { phase in
            if case .active = phase, !isDimmed { hover(item) }
        }
        .onTapGesture { tap(item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct AppIconView: View {
    let icon: NSImage?
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The colour an app is known by: the average of its icon, favouring the saturated parts.
@MainActor
enum AppTint {
    private static var cache: [String: Color] = [:]

    static func color(for item: WindowItem) -> Color {
        let key = item.bundleID ?? item.appName
        if let cached = cache[key] { return cached }
        let color = item.icon.flatMap(average) ?? FinderStyle.accent
        cache[key] = color
        return color
    }

    private static func average(_ icon: NSImage) -> Color? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // Asked for at its small size, so the icon's small picture is read, not its largest.
            var rect = CGRect(x: 0, y: 0, width: side, height: side)
            guard let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var red = 0.0, green = 0.0, blue = 0.0, weight = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = Double(pixels[index]) / 255 / alpha, g = Double(pixels[index + 1]) / 255 / alpha, b = Double(pixels[index + 2]) / 255 / alpha
            let saturation = (max(r, g, b) - min(r, g, b))
            let w = alpha * (0.05 + saturation * saturation)
            red += r * w; green += g * w; blue += b * w; weight += w
        }
        guard weight > 0 else { return nil }
        return Color(red: min(1, red / weight), green: min(1, green / weight), blue: min(1, blue / weight))
    }
}

import SwiftUI

/// A colour for each display, so its desktops are told apart at a glance: grey for the Mac's own screen, a hue for each plugged in.
private func displayTint(builtIn: Bool?, index: Int) -> Color {
    if builtIn == true { return Color(nsColor: .systemGray) }
    let hues: [NSColor] = [.systemBlue, .systemPurple, .systemTeal, .systemPink]
    return Color(nsColor: hues[max(0, index - 1) % hues.count])
}

/// What the cards need to know, worked out once for all of them.
private struct CardContext {
    let query: String
    /// Ids the typed text lists; nil while nothing is typed (then nothing is faded).
    let matched: Set<String>?
    let selectedID: String?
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

    private func desktopID(of id: String?, in desktops: [DesktopOverview.Column]) -> String? {
        desktops.first { column in column.groups.contains { $0.items.contains { $0.id == id } } }?.id
    }

    var body: some View {
        let context = CardContext(
            query: model.query,
            matched: model.isFiltering ? Set(model.results.map(\.id)) : nil,
            selectedID: model.selected?.id,
            currentID: model.mode == .windows ? model.windowItems.first?.id : nil,
            thumbnails: model.thumbnails,
            favicons: model.favicons,
            duplicates: model.duplicates,
            groupPicture: { [model] group in group.items.first.flatMap { model.picture(for: $0) } },
            showsPictures: model.showsPictures,
            hover: { [model] in model.hover($0) },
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
        do {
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
                            .overlay(alignment: .leading) {
                                if column.startsDisplay { DisplaySeam(builtIn: column.isBuiltIn, index: column.displayIndex) }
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
                    // (More room only when the page dots sit there.)
                    .padding(.bottom, !model.overview.isFlat && desktops.count > FinderMetrics.visibleDesktops ? 46 : 16)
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
                .overlay(alignment: .bottom) {
                    if !model.overview.isFlat, desktops.count > FinderMetrics.visibleDesktops {
                        PageDots(titles: desktops.dropLast(FinderMetrics.visibleDesktops - 1).map(\.title), current: firstInView) { index in
                            go(to: index, in: desktops)
                        }
                        .padding(.bottom, 9)
                    }
                }
                .background(DragDriver(drag: model.drag) { turn($0, in: desktops) })
                .overlay { CardActionLayer(model: model) }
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
                    // While a card is in the air the desktops move only as the pointer asks.
                    if !model.drag.isActive { reveal(id, in: desktops, animated: true) }
                }
                .onAppear { DispatchQueue.main.async { start(context.selectedID, in: desktops) } }
            }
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
    /// A page dot was clicked: the desktop it stands for comes to the left edge.
    private func go(to index: Int, in desktops: [DesktopOverview.Column]) {
        let target = min(max(0, index), max(0, desktops.count - FinderMetrics.visibleDesktops))
        guard target != firstInView else { return }
        firstInView = target
        withAnimation(.snappy(duration: 0.3)) { scrolled = desktops[target].id }
    }

    private func step(_ direction: Int, in desktops: [DesktopOverview.Column]) {
        guard canStep(direction, desktops) else { return }
        firstInView += direction
        withAnimation(.snappy(duration: 0.3)) { scrolled = desktops[firstInView].id }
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
            withAnimation(.snappy(duration: 0.25)) { scrolled = first }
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

/// In the gap where one display's desktops end and the next display's begin: a white badge of the display and a
/// line that fades out at both ends.
private struct DisplaySeam: View {
    let builtIn: Bool?
    let index: Int

    var body: some View {
        let tint = displayTint(builtIn: builtIn, index: index)
        VStack(spacing: 6) {
            Image(systemName: DesktopOverview.symbol(builtIn: builtIn))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .softShadow(cornerRadius: 11, blur: 5, y: 3, color: FinderStyle.shadow.opacity(0.28))
                .background(Circle().fill(Color.white.opacity(0.95)))
            LinearGradient(colors: [tint.opacity(0), tint.opacity(0.55), tint.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(width: 1)
        }
        .frame(width: FinderMetrics.desktopGap)
        .padding(.top, 14).padding(.bottom, 40)
        .allowsHitTesting(false)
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
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .frame(width: 34, height: 34)
            .softShadow(cornerRadius: 17, blur: 7, y: 4, color: FinderStyle.shadow.opacity(hovering ? 0.34 : 0.26))
            .background(Circle().fill(Color.white.opacity(0.92)))
            .overlay(alignment: .topTrailing) {
                if hidden > 0 {
                    Text("\(hidden)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(Capsule().fill(Color.accentColor))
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

/// Where the three desktops in view stand among all of them.
/// One dot for each place the row of desktops can rest at. Each is a button: it brings that desktop to the left edge.
private struct PageDots: View {
    let titles: [String]
    let current: Int
    let select: (Int) -> Void
    @LocalState private var hovered: Int?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                let isCurrent = index == current
                Capsule()
                    .fill(FinderStyle.shadow.opacity(isCurrent ? 0.6 : (hovered == index ? 0.5 : 0.22)))
                    .frame(width: isCurrent ? 22 : (hovered == index ? 9 : 7), height: hovered == index ? 8 : 7)
                    // A bigger place to hit than the dot itself.
                    .frame(width: isCurrent ? 34 : 24, height: 22)
                    .contentShape(Rectangle())
                    .onHover { inside in hovered = inside ? index : (hovered == index ? nil : hovered) }
                    .onTapGesture { select(index) }
                    .help(title)
                    .accessibilityElement()
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.horizontal, 6)
        .background(Capsule().fill(Color.white.opacity(0.35)))
        .animation(.snappy(duration: 0.2), value: current)
        .animation(.easeOut(duration: 0.12), value: hovered)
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

    private var tint: Color? { column.display == nil ? nil : displayTint(builtIn: column.isBuiltIn, index: column.displayIndex) }

    var body: some View {
        let listed = context.matched.map { matched in column.groups.reduce(0) { $0 + $1.items.filter { matched.contains($0.id) }.count } }
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if !isFlat { header(listed: listed).padding(.horizontal, padding + 2) }
            ScrollViewReader { inner in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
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
                    guard let id, contains(id) else { return }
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
                // A soft glass tray; the desktop you are on has a warm amber wash that fades downwards, with an amber rim.
                if column.isHere {
                    shape.fill(LinearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.5).opacity(0.5), Color(red: 1, green: 0.93, blue: 0.7).opacity(0.2)], startPoint: .top, endPoint: .bottom))
                        .softShadow(cornerRadius: 28, blur: 16, y: 9, color: Color.orange.opacity(0.22))
                } else {
                    shape.fill(LinearGradient(colors: [Color.white.opacity(FinderStyle.surface + 0.1), Color.white.opacity(FinderStyle.surface - 0.06)], startPoint: .top, endPoint: .bottom))
                        .softShadow(cornerRadius: 28, blur: 14, y: 9, color: FinderStyle.shadow.opacity(0.14))
                }
            }
        }
        .overlay {
            if !isFlat {
                if column.isHere {
                    shape.strokeBorder(LinearGradient(colors: [Color(nsColor: .systemYellow).opacity(0.95), Color(nsColor: .systemOrange).opacity(0.45)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                } else {
                    shape.strokeBorder(FinderStyle.rim(), lineWidth: 1)
                }
            }
        }
    }

    private func contains(_ id: String) -> Bool {
        column.groups.contains { $0.items.contains { $0.id == id } }
    }

    @ViewBuilder private var cards: some View {
        if column.groups.isEmpty {
            Text("Empty").font(.system(size: 12)).foregroundStyle(.tertiary).padding(.horizontal, 6).padding(.bottom, 8)
        } else if mode == .windows {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: FinderMetrics.cardGap), count: perRow),
                spacing: FinderMetrics.cardGap
            ) {
                ForEach(column.groups.flatMap(\.items)) { item in
                    WindowCardView(
                        item: item, query: context.query, image: context.thumbnails[item.id], showsPicture: context.showsPictures,
                        isDimmed: context.isDimmed(item), isSelected: context.selectedID == item.id,
                        isMatch: context.isMatch(item), isCurrent: context.currentID == item.id, compact: !isFlat,
                        isMoving: context.movingID == item.id, isJustMoved: context.justMovedID == item.id, hover: context.hover, tap: context.tap,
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

    /// The desktop's name, with a round badge of its display, and how many it holds on the right.
    private func header(listed: Int?) -> some View {
        HStack(spacing: 10) {
            if column.display != nil {
                Image(systemName: DesktopOverview.symbol(builtIn: column.isBuiltIn))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(column.isHere ? Color(red: 0.54, green: 0.40, blue: 0) : (tint ?? .secondary))
                    .frame(width: 30, height: 30)
                    .softShadow(cornerRadius: 15, blur: 5, y: 3, color: column.isHere ? Color.orange.opacity(0.45) : FinderStyle.shadow.opacity(0.22))
                    .background(Circle().fill(column.isHere ? Color(red: 1, green: 0.85, blue: 0.29) : Color.white.opacity(0.9)))
            }
            Text(column.title)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            if column.isShown && !column.isHere {
                Tag(text: String(localized: "On screen"), emphasized: false)
            }
            Spacer(minLength: 0)
            if let listed, column.count > 0 {
                Text("\(listed) / \(column.count)")
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(listed > 0 ? Color.white : Color.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(listed > 0 ? AnyShapeStyle(FinderStyle.ink) : AnyShapeStyle(FinderStyle.shadow.opacity(0.08))))
                    .lineLimit(1)
            } else {
                Text(countText(listed: listed))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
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
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .foregroundStyle(emphasized ? Color(red: 0.25, green: 0.18, blue: 0) : .secondary)
            .background(Capsule().fill(emphasized ? Color(nsColor: .systemYellow) : Color.primary.opacity(0.1)))
    }
}


/// A window: its picture, then its name over up to two lines and the app.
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
    let tap: (WindowItem) -> Void
    let dragChanged: ((WindowItem, CGPoint) -> Void)?
    let dragEnded: () -> Void

    static func == (a: WindowCardView, b: WindowCardView) -> Bool {
        a.item.id == b.item.id && a.item.title == b.item.title && a.query == b.query && a.image === b.image
            && a.isDimmed == b.isDimmed && a.isSelected == b.isSelected && a.isMatch == b.isMatch && a.isCurrent == b.isCurrent && a.compact == b.compact
            && a.isMoving == b.isMoving && a.isJustMoved == b.isJustMoved && (a.dragChanged == nil) == (b.dragChanged == nil) && a.item.spaceKey == b.item.spaceKey
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            Thumbnail(item: item, image: image, showsPicture: showsPicture)
                .aspectRatio(compact ? 1.8 : 1.6, contentMode: .fit)
                .overlay {
                    if isJustMoved && !isMoving {
                        Tag(text: String(localized: "Just moved"), emphasized: true)
                            .padding(6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                    if isMoving {
                        ProgressView().controlSize(.small).padding(8).background(Circle().fill(Color.white.opacity(0.92)))
                    }
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color(nsColor: .systemYellow), lineWidth: 2.5)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(isDimmed ? AttributedString(item.title) : Highlight.title(item.title, query: query))
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .lineLimit(compact ? 1 : 2)
                Text(isDimmed ? AttributedString(item.appName) : Highlight.title(item.appName, query: query))
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: (compact ? FinderMetrics.compactTitleHeight : FinderMetrics.cardTitleHeight) - 4, alignment: .topLeading)
        }
        .padding(FinderMetrics.cardPadding)
        .finderTile(cornerRadius: 22, isSelected: isSelected, isMatch: isMatch)
        .overlay { if isJustMoved { shape.strokeBorder(Color(nsColor: .systemGreen), lineWidth: 2.5) } }
        .contentShape(shape)
        .saturation(isDimmed ? 0.15 : 1)
        .opacity(isDimmed ? 0.3 : 1)
        .onContinuousHover { phase in
            if case .active = phase, !isDimmed { hover(item) }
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
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One browser window: a single soft block, its tabs as plain rows inside it (a row is lifted only when chosen).
private struct TabGroupView: View {
    let group: DesktopOverview.Group
    let perRow: Int
    let context: CardContext

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let rows = perRow == 1
        VStack(alignment: .leading, spacing: rows ? 3 : FinderMetrics.tabGap) {
            // The window first: its picture, then its title over the browser and how many tabs, as that is what tells one
            // browser window from another.
            HStack(spacing: 11) {
                // The place for the picture is kept before it arrives, so the title doesn't move when it does.
                if context.showsPictures {
                    PictureTile(image: context.groupPicture(group), icon: group.icon, tint: group.items.first.map { AppTint.color(for: $0) } ?? .accentColor, cornerRadius: 8)
                        .frame(width: 72, height: 45)
                        .shadow(color: FinderStyle.shadow.opacity(0.2), radius: 3, y: 2)
                } else {
                    AppIconView(icon: group.icon, size: 30).frame(width: 36, height: 45)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(group.title).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                        if let name = group.name {
                            Text(name)
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(FinderStyle.shadow.opacity(0.08)))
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
            .padding(.horizontal, 4)
            .padding(.top, 6)
            .padding(.bottom, 4)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: perRow),
                spacing: rows ? 3 : 4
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
        .padding(.horizontal, FinderMetrics.tabGroupPadding - 2)
        .padding(.top, 2)
        .padding(.bottom, FinderMetrics.tabGroupPadding - 2)
        .background(shape.fill(Color.white.opacity(FinderStyle.surface)))
        .overlay(shape.strokeBorder(Color.white.opacity(FinderStyle.edge), lineWidth: 1))
        .padding(.bottom, FinderMetrics.cardGap)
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
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let tab = item.tab
        let host = tab?.host.isEmpty == false ? tab?.host ?? "" : item.appName
        HStack(spacing: 10) {
            SiteTile(host: tab?.host ?? "", size: 32, isPrivate: tab?.isPrivate == true, image: favicon)
            VStack(alignment: .leading, spacing: 1) {
                Text(isDimmed ? AttributedString(item.title) : Highlight.title(item.title, query: query))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                Text(isDimmed ? AttributedString(host) : Highlight.title(host, query: query))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isDuplicate {
                Image(systemName: "square.on.square")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(FinderStyle.shadow.opacity(0.07)))
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: FinderMetrics.tabHeight)
        .background {
            if isSelected {
                shape.fill(Color.white.opacity(0.96))
                    .softShadow(cornerRadius: 13, blur: 10, y: 6, color: Color.accentColor.opacity(0.30))
            } else if isMatch {
                shape.fill(Color.white.opacity(0.85))
                    .softShadow(cornerRadius: 13, blur: 6, y: 3, color: FinderStyle.shadow.opacity(0.14))
            } else if isGrid {
                shape.fill(Color.white.opacity(0.5))
            }
        }
        .overlay {
            if isSelected {
                shape.strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2)
            } else if isMatch {
                shape.strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 1)
            } else if isGrid {
                shape.strokeBorder(Color.white.opacity(FinderStyle.edge), lineWidth: 1)
            }
        }
        // The tab showing in its window: a thin bar at the edge.
        .overlay(alignment: .leading) {
            if tab?.isActive == true { Capsule().fill(Color.accentColor).frame(width: 3).padding(.vertical, 11) }
        }
        .overlay(alignment: .top) {
            if showsSeparator {
                Rectangle().fill(FinderStyle.shadow.opacity(0.10)).frame(height: 0.5).padding(.leading, 52).padding(.trailing, 10)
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

/// What the chosen window or tab is, in full: always visible, so no popup is needed to read a long name.
struct SelectionInfoBar: View {
    let item: WindowItem
    /// The window's picture (for a tab, its browser window's); shown in place of the icon when pictures are on.
    var picture: NSImage? = nil
    var showsPicture = false
    var favicon: NSImage? = nil

    var body: some View {
        HStack(spacing: 13) {
            if showsPicture {
                PictureTile(image: picture, icon: item.icon, tint: AppTint.color(for: item), cornerRadius: 9)
                    .frame(width: 76, height: 48)
                    .shadow(color: FinderStyle.shadow.opacity(0.22), radius: 3, y: 2)
                    .overlay(alignment: .bottomTrailing) {
                        if let tab = item.tab {
                            SiteTile(host: tab.host, size: 22, isPrivate: tab.isPrivate, image: favicon)
                                .overlay(RoundedRectangle(cornerRadius: 22 * 0.29, style: .continuous).strokeBorder(Color.white, lineWidth: 1.5))
                                .offset(x: 6, y: 6)
                        }
                    }
            } else {
                Group {
                    if let icon = item.icon {
                        Image(nsImage: icon).resizable().interpolation(.high)
                    } else {
                        Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary)
                    }
                }
                .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var detail: String {
        guard let tab = item.tab else { return item.subtitle }
        var parts = [tab.address.isEmpty ? item.appName : tab.address, item.appName]
        if tab.windowCount > 1 { parts.append(String(localized: "Window \(tab.windowNumber)")) }
        if let place = item.place { parts.append(place) }
        return parts.joined(separator: " · ")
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
        let color = item.icon.flatMap(average) ?? .accentColor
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

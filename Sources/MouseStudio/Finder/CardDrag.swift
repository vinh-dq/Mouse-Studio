import SwiftUI

/// A window card being dragged to another desktop. Kept apart from `FinderModel` and watched only by the few views that
/// follow the pointer, so that dragging doesn't redraw the whole map at every step.
@MainActor
final class CardDrag: ObservableObject {
    /// The coordinate space of the desktops, as far as they are in view.
    nonisolated static let space = "desktops"

    @Published private(set) var item: WindowItem?
    @Published private(set) var point = CGPoint.zero
    /// The column under the pointer.
    @Published private(set) var target: String?
    /// -1 or 1 while the pointer is at the left or right edge, where the desktops scroll by themselves.
    @Published private(set) var edge = 0
    /// Where each column is, and how wide the view of them is. Not published: they change while scrolling.
    private var frames: [String: CGRect] = [:]
    /// Where each desktop's tile in the map is.
    /// How far down the columns reach; the map of desktops is below them.
    var columnsHeight: CGFloat = 0
    private var mapFrames: [String: CGRect] = [:]
    var width: CGFloat = 0
    var height: CGFloat = 0
    /// Cancelled (by Esc) with the button still down: the rest of that drag is not listened to.
    private(set) var isCancelled = false
    /// The button is still down on a drag, live or cancelled.
    var isHeld: Bool { isActive || isCancelled }
    /// Esc was seen while dragging; its key press is still on the way and must not also close the list.
    private var escapeOnItsWay = false
    /// When the button came up after that Esc: a key press that was waiting arrives straight after, or not at all.
    private var escapeDeadline: Date?

    static let edgeWidth: CGFloat = 56

    var isActive: Bool { item != nil }

    func begin(_ item: WindowItem, at point: CGPoint) {
        escapeOnItsWay = false
        escapeDeadline = nil
        self.item = item
        move(to: point)
    }

    func move(to point: CGPoint) {
        self.point = point
        retarget()
        // Only beside the columns: over the map below, the desktops stay still.
        let side = width <= 0 || (columnsHeight > 0 && point.y > columnsHeight) ? 0 : (point.x < Self.edgeWidth ? -1 : (point.x > width - Self.edgeWidth ? 1 : 0))
        if side != edge { edge = side }
    }

    func setFrame(_ frame: CGRect, of column: String) {
        frames[column] = frame
        if isActive { retarget() }
    }

    func removeFrame(of column: String) {
        frames[column] = nil
        if isActive { retarget() }
    }

    /// The column actually at the left of the view. What the scroll view was last asked to show can differ from it.
    func leadingIndex(of columns: [String]) -> Int? {
        columns.indices.filter { frames[columns[$0]] != nil }
            .min { abs(frames[columns[$0]]!.minX) < abs(frames[columns[$1]]!.minX) }
    }

    func setMapFrame(_ frame: CGRect, of column: String) {
        mapFrames[column] = frame
    }

    func removeMapFrame(of column: String) {
        mapFrames[column] = nil
    }

    private func retarget() {
        if let tile = mapFrames.first(where: { $0.value.contains(point) })?.key {
            if tile != target { target = tile }
            return
        }
        // Only across counts: a column is as tall as its cards, but its whole strip is where it is dropped.
        let found = frames.first { point.x >= $0.value.minX && point.x < $0.value.maxX && point.y >= $0.value.minY }?.key
        // Let go outside the desktops, on any side, is a change of mind.
        let inView = point.x >= 0 && (width <= 0 || point.x <= width) && (height <= 0 || point.y <= height)
        let new = inView ? found : nil
        if new != target { target = new }
    }

    /// Ends the drag, giving the column it was let go over.
    func end() -> (item: WindowItem, column: String)? {
        defer { reset() }
        guard let item, let target else { return nil }
        return (item, target)
    }

    func cancel() {
        guard isActive else { return }
        reset()
        isCancelled = true
    }

    /// Esc, seen by asking for the key's state: while the button is down, key presses wait until it is let go.
    func escapeHeld() {
        guard isActive else { return }
        cancel()
        escapeOnItsWay = true
    }

    /// An Esc key press arrived. True when it has had its effect on the drag already.
    func takeEscape(now: Date = Date()) -> Bool {
        if isActive { cancel(); return true }
        defer { escapeOnItsWay = false }
        return escapeOnItsWay && now <= (escapeDeadline ?? now)
    }

    /// The button is up: the next drag is a new one.
    func released(now: Date = Date()) {
        if escapeOnItsWay { escapeDeadline = now.addingTimeInterval(0.25) }
        isCancelled = false
    }

    func reset() {
        item = nil
        target = nil
        edge = 0
        isCancelled = false
    }
}

/// Which desktops a dragged window can be dropped on.
enum DropRule {
    enum Verdict: Equatable {
        /// Where it already is, or not a desktop at all: letting go changes nothing.
        case nothing
        case accept(SpaceKey)
        case refuse(WindowMoveFailure)
    }

    static func verdict(for item: WindowItem, on column: DesktopOverview.Column, in columns: [DesktopOverview.Column]) -> Verdict {
        guard let key = column.key, key != item.spaceKey else { return .nothing }
        if column.isFullScreen { return .refuse(.fullScreen) }
        return .accept(key)
    }

    /// Why this window can't be picked up at all; nil when it can.
    static func refusal(toDrag item: WindowItem, in columns: [DesktopOverview.Column]) -> WindowMoveFailure? {
        if item.isMinimized || item.isAppHidden || item.isOnNoDesktop { return .minimizedOrHidden }
        guard let key = item.spaceKey else { return .onAllDesktops }
        if columns.first(where: { $0.key == key })?.isFullScreen == true { return .fullScreen }
        return nil
    }
}

/// The picture of the card, under the pointer while it is dragged.
struct DragGhost: View {
    @ObservedObject var drag: CardDrag
    let thumbnails: [String: NSImage]
    let showsPictures: Bool

    var body: some View {
        if let item = drag.item {
            VStack(alignment: .leading, spacing: 5) {
                Thumbnail(item: item, image: thumbnails[item.id], showsPicture: showsPictures)
                    .aspectRatio(1.8, contentMode: .fit)
                Text(item.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .padding(8)
            .frame(width: 168)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.96)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(FinderStyle.accent.opacity(0.9), lineWidth: 2))
            .shadow(color: FinderStyle.shadow.opacity(0.35), radius: 14, y: 8)
            .rotationEffect(.degrees(-2))
            .position(drag.point)
            .allowsHitTesting(false)
        }
    }
}

/// The ring round the desktop the card is over: blue where it can go, red where it can't.
struct DropHighlight: View {
    @ObservedObject var drag: CardDrag
    let column: DesktopOverview.Column
    let columns: [DesktopOverview.Column]

    var body: some View {
        if drag.target == column.id, let item = drag.item {
            let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
            switch DropRule.verdict(for: item, on: column, in: columns) {
            case .nothing:
                EmptyView()
            case .accept:
                shape.fill(FinderStyle.accent.opacity(0.10))
                    .overlay(shape.strokeBorder(FinderStyle.accent, lineWidth: 3))
                    .allowsHitTesting(false)
            case .refuse:
                shape.fill(Color.red.opacity(0.07))
                    .overlay(shape.strokeBorder(Color.red.opacity(0.7), style: StrokeStyle(lineWidth: 2.5, dash: [7, 5])))
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Turns the desktops while a dragged card rests at an edge, and lets go of a drag whose end never arrived.
struct DragDriver: View {
    @ObservedObject var drag: CardDrag
    let step: (Int) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .task(id: drag.edge) {
                guard drag.edge != 0 else { return }
                try? await Task.sleep(for: .milliseconds(400))
                while !Task.isCancelled, drag.edge != 0 {
                    step(drag.edge)
                    try? await Task.sleep(for: .milliseconds(700))
                }
            }
            .task(id: drag.isHeld) {
                // Watched until the button is up: Esc (see `CardDrag.escapeHeld`), and the button itself, as a card view
                // that goes away mid-drag never says the drag ended.
                var upFor = 0
                while !Task.isCancelled, drag.isHeld {
                    try? await Task.sleep(for: .milliseconds(20))
                    if drag.isActive, CGEventSource.keyState(.combinedSessionState, key: 53) { drag.escapeHeld() }
                    upFor = NSEvent.pressedMouseButtons & 1 == 0 ? upFor + 1 : 0
                    if upFor > 15, !Task.isCancelled {
                        drag.released()
                        drag.reset()
                    }
                }
            }
    }
}

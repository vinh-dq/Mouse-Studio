import SwiftUI

/// Every desktop as a small tile under the columns: what is on it, where you are and which three are in view. A click
/// brings a desktop into view; a dragged window can be dropped on its tile.
struct DesktopMap: View {
    let columns: [DesktopOverview.Column]
    let drag: CardDrag
    /// The first of the columns in view.
    let firstInView: Int
    let select: (Int) -> Void

    static let tile = CGSize(width: 72, height: 46)
    static let gap: CGFloat = 8
    /// The line between two displays, with the room round it.
    static let divider: CGFloat = 13

    /// Where each tile starts. A column that begins a display stands a divider further on.
    static func offsets(startsDisplay: [Bool]) -> [CGFloat] {
        var x: CGFloat = 0
        return startsDisplay.map { starts in
            if starts { x += divider + gap }
            defer { x += tile.width + gap }
            return x
        }
    }

    var body: some View {
        let places = Self.offsets(startsDisplay: columns.map(\.startsDisplay))
        HStack(alignment: .top, spacing: Self.gap) {
            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                if column.startsDisplay {
                    Rectangle().fill(FinderStyle.hair.opacity(1.6)).frame(width: 1, height: Self.tile.height)
                        .frame(width: Self.divider)
                }
                MapTile(column: column, columns: columns, drag: drag) { select(index) }
            }
        }
        .background(alignment: .topLeading) { lens(places) }
        .frame(maxWidth: .infinity)
    }

    /// The grey round the desktops in view.
    @ViewBuilder private func lens(_ places: [CGFloat]) -> some View {
        let last = min(firstInView + FinderMetrics.visibleDesktops, columns.count) - 1
        if columns.count > FinderMetrics.visibleDesktops, places.indices.contains(firstInView), places.indices.contains(last) {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(FinderStyle.shadow.opacity(0.085))
                .frame(width: places[last] - places[firstInView] + Self.tile.width + 10, height: Self.tile.height + 10)
                .offset(x: places[firstInView] - 5, y: -5)
                .animation(.snappy(duration: 0.35), value: firstInView)
        }
    }
}

private struct MapTile: View {
    let column: DesktopOverview.Column
    let columns: [DesktopOverview.Column]
    @ObservedObject var drag: CardDrag
    let select: () -> Void
    @LocalState private var hovering = false

    private var icons: [NSImage] {
        // Windows: one for each window. Tabs: one for each browser window.
        let items = column.groups.first?.items.first?.tab == nil ? column.groups.flatMap(\.items) : column.groups.compactMap(\.items.first)
        return items.compactMap(\.icon)
    }

    private var verdict: DropRule.Verdict? {
        guard drag.target == column.id, let item = drag.item else { return nil }
        return DropRule.verdict(for: item, on: column, in: columns)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let icons = icons
        let shown = icons.count > 6 ? 5 : icons.count
        VStack(spacing: 5) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(17), spacing: 3), count: 3), spacing: 4) {
                ForEach(0..<shown, id: \.self) { index in
                    Image(nsImage: icons[index]).resizable().interpolation(.high).frame(width: 17, height: 17)
                }
                if icons.count > shown {
                    Text("+\(icons.count - shown)").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(column.isHere ? Color.white : FinderStyle.sub)
                }
            }
            .frame(width: DesktopMap.tile.width, height: DesktopMap.tile.height)
            .softShadow(cornerRadius: 14, blur: column.isHere ? 8 : 6, y: 4, color: column.isHere ? FinderStyle.accent.opacity(0.35) : FinderStyle.shadow.opacity(0.09))
            .background(shape.fill(column.isHere ? FinderStyle.accent : Color.white))
            .overlay {
                switch verdict {
                case .accept: shape.strokeBorder(FinderStyle.accent, lineWidth: 3).background(shape.fill(FinderStyle.accent.opacity(0.18)))
                case .refuse: shape.strokeBorder(Color.red.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                default: if hovering { shape.strokeBorder(FinderStyle.accent, lineWidth: 1.5) }
                }
            }
            .offset(y: hovering || verdict != nil ? -2 : 0)
            Text(column.isBuiltIn == false ? (column.startsDisplay ? column.display ?? column.title : column.title) : column.title)
                .font(.system(size: 10.5, weight: column.isHere ? .bold : .regular))
                .foregroundStyle(column.isHere ? FinderStyle.accent : FinderStyle.sub)
                .lineLimit(1)
                .frame(width: DesktopMap.tile.width)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: select)
        .animation(.easeOut(duration: 0.14), value: hovering)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardDrag.space)) } action: { drag.setMapFrame($0, of: column.id) }
        .onDisappear { drag.removeMapFrame(of: column.id) }
        .help(column.display.map { "\(column.title) · \($0)" } ?? column.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(column.title)
        .accessibilityAddTraits(.isButton)
    }
}

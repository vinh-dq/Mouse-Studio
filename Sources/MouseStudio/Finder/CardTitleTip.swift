import SwiftUI

/// The title line of the window under the pointer, opened out to the whole title. The icon and the words already read
/// stay exactly where the card has them and the rest comes out below, so nothing is read twice; it stays as wide as the
/// card, so it hides no other title in the row and never reaches into the desktop beside it. Only when nothing is shown larger (that has the whole title already), and only for a title the card has to cut short.
struct CardTitleTipLayer: View {
    @ObservedObject var model: FinderModel
    @ObservedObject var drag: CardDrag

    private var shown: (item: WindowItem, card: CGRect)? {
        guard model.mode == .windows, !drag.isActive, model.actionPanel == nil, let id = model.titleTipID,
              let item = model.windowItems.first(where: { $0.id == id }), let card = model.cardFrames[id],
              TitleLine(compact: !model.overview.isFlat).cuts(item.title, cardWidth: card.width) else { return nil }
        return (item, card)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let (item, card) = shown {
                    let line = TitleLine(compact: !model.overview.isFlat)
                    let open = line.opened(item.title, over: card, in: proxy.size, desktopsHeight: drag.columnsHeight)
                    OpeningTitle(item: item, query: model.query, line: line, open: open.size)
                        // Placed by layout, not moved by an offset: rounded to the same pixels as the card's own line.
                        .padding(.leading, open.minX)
                        .padding(.top, open.minY)
                        .id(item.id)
                        // It stands exactly over the card's own line, so it needs no fading in.
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.08), value: shown?.item.id)
        }
        .allowsHitTesting(false)
    }
}

/// The measures of a card's title line, as `WindowCardView` draws it, and of the same line opened out.
struct TitleLine {
    /// The smaller type of the cards inside a desktop.
    let compact: Bool

    static let height: CGFloat = FinderMetrics.compactTitleHeight - 6
    /// The white round the line: at its sides, above (up to the ring round the picture) and below.
    static let side: CGFloat = 7
    static let above: CGFloat = 2
    static let below: CGFloat = 5
    static let gap: CGFloat = 5
    /// More than any title needs, except on the smallest cards.
    static let maxLines = 14

    var iconSize: CGFloat { compact ? 15 : 16 }
    var fontSize: CGFloat { compact ? 11.5 : 12.5 }
    /// The chosen card's title is semibold.
    private var font: NSFont { .systemFont(ofSize: fontSize, weight: .semibold) }
    private var beforeText: CGFloat { iconSize + Self.gap }

    private func width(of title: String) -> CGFloat { ceil((title as NSString).size(withAttributes: [.font: font]).width) }

    private func height(of title: String, in width: CGFloat) -> CGFloat {
        ceil((title as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                              options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height)
    }

    /// The words' own part of the card's line: 2 pt at each side, the icon, and a gap before and after them.
    private func room(in cardWidth: CGFloat) -> CGFloat { cardWidth - 4 - beforeText - Self.gap }

    func cuts(_ title: String, cardWidth: CGFloat) -> Bool { width(of: title) > room(in: cardWidth) }

    /// The opened line's box. Its left edge and its first line are the card's own.
    func opened(_ title: String, over card: CGRect, in bounds: CGSize, desktopsHeight: CGFloat) -> CGRect {
        let x = max(card.minX + 2 - Self.side, 4)
        let around = beforeText + 2 * Self.side
        // The words may use the gap after them too, up to the picture's right edge.
        let words = room(in: card.width) + Self.gap
        let line = height(of: title, in: .greatestFiniteMagnitude)
        let size = CGSize(width: words + around, height: Self.above + Self.height - line + min(height(of: title, in: words), CGFloat(Self.maxLines) * line) + Self.below)
        var y = card.maxY - Self.height - Self.above
        // The card's own line is scrolled out of its desktop: there is nothing to stay in line with, so it goes where it
        // can be seen, off the map below.
        if desktopsHeight > 0, card.maxY > desktopsHeight - 12 { y = min(y, desktopsHeight - 14 - size.height) }
        return CGRect(origin: CGPoint(x: x, y: max(4, min(y, bounds.height - size.height - 4))), size: size)
    }
}

private struct OpeningTitle: View {
    let item: WindowItem
    let query: String
    let line: TitleLine
    let open: CGSize
    @LocalState private var isOpen = false
    /// How tall the words really are: SwiftUI breaks lines a little differently from the estimate in `open`.
    @LocalState private var contentHeight: CGFloat = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let height = isOpen ? max(contentHeight + TitleLine.below, TitleLine.above + TitleLine.height + TitleLine.below) : TitleLine.above + TitleLine.height + TitleLine.below
        HStack(alignment: .top, spacing: TitleLine.gap) {
            AppIconView(icon: item.icon, size: line.iconSize)
                .frame(height: TitleLine.height)
            // Laid out as opened from the start: only the box round it grows down, so no word moves.
            Text(Highlight.title(item.title, query: query))
                .font(.system(size: line.fontSize, weight: .semibold))
                .foregroundStyle(FinderStyle.accentDeep)
                .lineLimit(TitleLine.maxLines)
                .frame(width: open.width - 2 * TitleLine.side - line.iconSize - TitleLine.gap, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .alignmentGuide(.top) { $0[.firstTextBaseline] - line.baseline }
        }
        .padding(.leading, TitleLine.side)
        .padding(.top, TitleLine.above)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        .frame(width: open.width, height: height, alignment: .topLeading)
        .clipShape(shape)
        .background(shape.fill(Color.white))
        .softShadow(cornerRadius: 8, blur: 9, y: 4, color: FinderStyle.shadow.opacity(isOpen ? 0.3 : 0))
        .onChange(of: contentHeight) { withAnimation(.easeOut(duration: 0.16)) { isOpen = true } }
    }
}

extension TitleLine {
    /// Where the words stand in the line's height, centred as on the card.
    var baseline: CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let text = ceil(font.ascender - font.descender + font.leading)
        return (Self.height - text) / 2 + font.ascender
    }
}

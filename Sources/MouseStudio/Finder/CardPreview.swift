import SwiftUI

/// The window under the pointer, larger and with its whole title, over its card. It
/// comes after a short rest, stays until the next one is ready (so nothing blinks while the pointer goes along the
/// cards), and lets every click and movement through to what is under it. Cards that are already large have none.
struct CardPreviewLayer: View {
    @ObservedObject var model: FinderModel
    @ObservedObject var drag: CardDrag
    @LocalState private var shownID: String?
    /// Bumped once a scroll set off by the choice has come to rest, so the preview stands over where the card ended up.
    @LocalState private var settled = 0

    static let width: CGFloat = 360
    /// Just enough that sweeping across the cards doesn't flash one after another.
    static let delay = Duration.milliseconds(60)
    /// Less of an enlargement than this only hides the neighbours.
    static let leastGain: CGFloat = 1.3

    static func isWorthShowing(over card: CGRect) -> Bool { width >= card.width * leastGain }

    /// The card to preview now; nil when there is none to (dragging, a panel open).
    private var wanted: String? {
        guard model.mode == .windows, !drag.isActive, model.actionPanel == nil else { return nil }
        return model.previewID
    }

    /// Centred on the card, kept inside the view.
    static func origin(for card: CGRect, size: CGSize, in bounds: CGSize) -> CGPoint {
        func clamp(_ value: CGFloat, _ length: CGFloat, _ room: CGFloat) -> CGFloat {
            min(max(value, 6), max(6, room - length - 6))
        }
        return CGPoint(x: clamp(card.midX - size.width / 2, size.width, bounds.width),
                       y: clamp(card.minY - 14, size.height, bounds.height))
    }

    /// The picture keeps the window's own shape, within reason.
    static func pictureHeight(for image: CGSize?) -> CGFloat {
        let inner = width - 12
        guard let image, image.width > 0 else { return inner * 0.625 }
        return min(max(inner * image.height / image.width, inner * 0.45), inner * 0.75)
    }

    /// Room for the whole title, up to four lines, and the line under it.
    static func captionHeight(for title: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let lines = (title as NSString).boundingRect(
            with: CGSize(width: width - 12 - 12 - 33, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        return min(ceil(lines), 66) + 22
    }

    var body: some View {
        let _ = settled
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear
                if wanted != nil, let id = shownID, let item = model.windowItems.first(where: { $0.id == id }),
                   let card = model.cardFrames[id], Self.isWorthShowing(over: card),
                   card.midX > 0, card.midX < proxy.size.width, card.midY > 0, card.midY < proxy.size.height {
                    let image = model.picture(for: item)
                    let picture = Self.pictureHeight(for: image?.size), caption = Self.captionHeight(for: item.title)
                    let size = CGSize(width: Self.width, height: picture + caption + 20)
                    let origin = Self.origin(for: card, size: size, in: proxy.size)
                    PreviewCard(item: item, image: image, pictureHeight: picture)
                        .frame(width: size.width, height: size.height)
                        .offset(x: origin.x, y: origin.y)
                        .id(id)
                        .transition(.scale(scale: 0.95, anchor: UnitPoint(x: card.midX / max(1, proxy.size.width), y: card.midY / max(1, proxy.size.height))).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.11), value: shownID)
            .animation(.easeOut(duration: 0.07), value: wanted == nil)
        }
        .allowsHitTesting(false)
        .task(id: wanted) {
            guard let wanted else { shownID = nil; return }
            try? await Task.sleep(for: Self.delay)
            if Task.isCancelled { return }
            shownID = wanted
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { settled += 1 }
        }
    }
}

private struct PreviewCard: View {
    let item: WindowItem
    let image: NSImage?
    let pictureHeight: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Thumbnail(item: item, image: image, showsPicture: true, cornerRadius: 12)
                .frame(maxWidth: .infinity)
                .frame(height: pictureHeight)
            HStack(alignment: .top, spacing: 9) {
                AppIconView(icon: item.icon, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    Text(item.subtitle).font(.system(size: 11)).foregroundStyle(FinderStyle.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(6)
        .softShadow(cornerRadius: 18, blur: 24, y: 14, color: FinderStyle.shadow.opacity(0.34))
        .background(shape.fill(Color.white))
    }
}

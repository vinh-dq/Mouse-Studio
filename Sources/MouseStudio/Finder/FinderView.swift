import SwiftUI

/// The look of the finder: milky glass for the sheet, soft white tiles lifted off it by a wide, faint shadow.
enum FinderStyle {
    /// The blue-grey every shadow is tinted with, so they read as one light source.
    static let shadow = Color(red: 0.12, green: 0.16, blue: 0.31)
    /// Three whites only, so the blocks read as one family: the veil over the glass, the surfaces on it (pills, trays),
    /// and the tiles on those.
    static let veil = 0.62
    static let surface = 0.34
    static let tile = 0.52
    static let edge = 0.8

    /// The rim of every surface: bright where the light hits (top), fading to a hint at the bottom, so panels, pills and
    /// tiles look like lit glass instead of flat white cut-outs.
    static func rim(_ strength: Double = 1) -> LinearGradient {
        LinearGradient(colors: [Color.white.opacity(min(1, 0.98 * strength)), Color.white.opacity(0.42 * strength)], startPoint: .top, endPoint: .bottom)
    }

    /// The blue of a chosen or "on" thing: a touch lighter at the top, so it has body instead of a flat fill.
    static var accentFill: LinearGradient {
        LinearGradient(colors: [Color.accentColor.opacity(0.82), Color.accentColor], startPoint: .top, endPoint: .bottom)
    }
}

/// A soft shadow drawn once, as a stretchable picture, and then only moved about. A live blurred `.shadow` is
/// redrawn every frame while its view moves (the desktops sliding sideways), which is what made scrolling drop frames.
/// The inside of the shape is left clear, so a translucent tile is not dirtied by its own shadow.
struct SoftShadow: View {
    let cornerRadius: CGFloat
    let blur: CGFloat
    let y: CGFloat
    let color: Color

    var body: some View {
        let pad = Self.reach(blur: blur, y: y)
        let inset = pad + cornerRadius
        Image(nsImage: ShadowImages.image(cornerRadius: cornerRadius, blur: blur, y: y, color: NSColor(color)))
            .resizable(capInsets: EdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset), resizingMode: .stretch)
            .padding(-pad)
            .allowsHitTesting(false)
    }

    /// How far the shadow reaches beyond the shape.
    static func reach(blur: CGFloat, y: CGFloat) -> CGFloat { ceil(blur * 1.6 + abs(y)) }
}

@MainActor
enum ShadowImages {
    private static var cache: [String: NSImage] = [:]

    static func image(cornerRadius: CGFloat, blur: CGFloat, y: CGFloat, color: NSColor) -> NSImage {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let key = "\(cornerRadius)/\(blur)/\(y)/\(rgb.redComponent),\(rgb.greenComponent),\(rgb.blueComponent),\(rgb.alphaComponent)"
        if let cached = cache[key] { return cached }
        let pad = SoftShadow.reach(blur: blur, y: y)
        let inset = pad + cornerRadius
        let side = 2 * inset + 2
        // A real bitmap, drawn once (a drawing handler would be run again each time the picture is used).
        let scale = max(2, NSScreen.main?.backingScaleFactor ?? 2)
        let pixels = Int(ceil(side * scale))
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return NSImage() }
        context.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let shape = CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad)
        let path = CGPath(roundedRect: shape, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        // Only outside the shape: clip its inside away.
        context.addRect(rect)
        context.addPath(path)
        context.clip(using: .evenOdd)
        // Draw the shape far off to the side, so only its shadow (brought back by the offset) lands in the picture.
        let far: CGFloat = 20_000
        context.setShadow(offset: CGSize(width: far * scale, height: -y * scale), blur: blur * scale, color: rgb.cgColor)
        context.translateBy(x: -far, y: 0)
        context.setFillColor(NSColor.black.cgColor)
        context.addPath(path)
        context.fillPath()
        let image = context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) } ?? NSImage()
        cache[key] = image
        return image
    }
}

extension View {
    /// A soft shadow under the view, as a picture (see `SoftShadow`).
    func softShadow(cornerRadius: CGFloat, blur: CGFloat, y: CGFloat, color: Color) -> some View {
        background { SoftShadow(cornerRadius: cornerRadius, blur: blur, y: y, color: color) }
    }

    /// The sheet of the finder: a blurred material under a white veil, so it is milky and the text stays easy to read over
    /// any picture. (Not `glassEffect`: Liquid Glass keeps the GPU at 60-80% for as long as the popup is open and made
    /// scrolling drop frames; a material costs about a quarter of that.)
    func finderGlass(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(shape.fill(Color.white.opacity(FinderStyle.veil)))
            .background(.thinMaterial, in: shape)
            .overlay(shape.strokeBorder(FinderStyle.rim(0.8), lineWidth: 1))
            // A faint grey line outside, so the edge shows over a white page too.
            .overlay(shape.inset(by: -0.5).strokeBorder(FinderStyle.shadow.opacity(0.10), lineWidth: 0.5))
    }

    /// A floating pill, as the search line and the footer are: milky white, a white edge, a soft shadow.
    func finderPill() -> some View {
        self
            .softShadow(cornerRadius: 28, blur: 12, y: 7, color: FinderStyle.shadow.opacity(0.14))
            .background(Capsule().fill(LinearGradient(colors: [Color.white.opacity(FinderStyle.surface + 0.12), Color.white.opacity(FinderStyle.surface)], startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().strokeBorder(FinderStyle.rim(), lineWidth: 1))
    }

    /// A tile (a window, a tab): white, with a white edge and a soft shadow. Chosen, it is ringed in blue with a
    /// blue glow underneath.
    func finderTile(cornerRadius: CGFloat, isSelected: Bool = false, isMatch: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .softShadow(cornerRadius: cornerRadius, blur: isSelected ? 14 : 9, y: isSelected ? 10 : 7,
                        color: isSelected ? Color.accentColor.opacity(0.38) : FinderStyle.shadow.opacity(0.14))
            .background(shape.fill(isSelected ? Color.accentColor.opacity(0.07) : .clear))
            .background(shape.fill(LinearGradient(colors: [Color.white.opacity(isMatch ? 0.9 : FinderStyle.tile + 0.14), Color.white.opacity(isMatch ? 0.74 : FinderStyle.tile)], startPoint: .top, endPoint: .bottom)))
            .overlay {
                if isSelected {
                    shape.strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2)
                    shape.inset(by: -3).strokeBorder(Color.accentColor.opacity(0.13), lineWidth: 3)
                } else if isMatch {
                    // Listed by what was typed (or the chosen filter): a light blue edge, so the matches stand out.
                    shape.strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1.5)
                } else {
                    shape.strokeBorder(FinderStyle.rim(), lineWidth: 1)
                }
            }
    }
}

struct FinderView: View {
    @ObservedObject var model: FinderModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FinderMetrics.cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            SearchHeader(model: model)
            // Above the body, so a recent window's picture can reach over it.
            if model.showsFilterRow { FilterBar(model: model).zIndex(2) }
            Group {
                if model.items.isEmpty {
                    EmptyState(model: model)
                } else {
                    UnifiedBody(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.mode == .tabs, let notice = model.tabNotices.first(where: { if case .needsAccess = $0 { true } else { false } }) ?? model.tabNotices.first {
                NoticeBar(notice: notice)
            }
            FooterBar(model: model)
        }
        .frame(width: model.panelWidth, height: model.contentHeight)
        .clipShape(shape)
        .finderGlass(cornerRadius: FinderMetrics.cornerRadius)
        .softShadow(cornerRadius: FinderMetrics.cornerRadius, blur: FinderMetrics.shadowRadius, y: FinderMetrics.shadowOffset, color: FinderStyle.shadow.opacity(0.22))
        .softShadow(cornerRadius: FinderMetrics.cornerRadius, blur: 6, y: 2, color: FinderStyle.shadow.opacity(0.08))
        .padding(FinderMetrics.inset)
        .scaleEffect(model.isVisible || reduceMotion ? 1 : 0.96, anchor: .top)
        .opacity(model.isVisible ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.1) : .spring(duration: 0.3, bounce: 0.12), value: model.isVisible)
        .animation(model.animatesResize ? .snappy(duration: 0.2) : nil, value: model.contentHeight)
        .animation(model.animatesResize ? .snappy(duration: 0.2) : nil, value: model.panelWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Search

private struct SearchHeader: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.secondary)
            ZStack(alignment: .leading) {
                if model.query.isEmpty {
                    Text(model.mode == .tabs ? "Type to find a tab" : "Type to find a window")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: 1) {
                    Text(model.query)
                        .font(.system(size: 22))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(model.isAllSelected ? 0.3 : 0)))
                    // As in a text field, no caret while the text is selected.
                    Caret().opacity(model.isAllSelected ? 0 : 1)
                }
            }
            Spacer(minLength: 8)
            if model.tabsEnabled { ModeSwitch(model: model) }
            Text("\(model.results.count)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(minWidth: 32, minHeight: 26)
                .background(Capsule().fill(FinderStyle.shadow.opacity(0.07)))
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: model.results.count)
        }
        .padding(.leading, 22)
        .padding(.trailing, 14)
        .frame(height: 56)
        .finderPill()
        // Typing: a soft blue rim and glow, so the search line reads as the live one.
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(model.query.isEmpty ? 0 : 0.55), lineWidth: 1.5))
        .shadow(color: Color.accentColor.opacity(model.query.isEmpty ? 0 : 0.22), radius: 8)
        .animation(.easeOut(duration: 0.15), value: model.query.isEmpty)
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(height: FinderMetrics.searchHeight)
    }
}

private struct Caret: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.53)) { context in
            let on = reduceMotion || Int(context.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0
            Capsule()
                .fill(Color.accentColor)
                .frame(width: 2, height: 24)
                .opacity(on ? 1 : 0)
        }
    }
}

struct Thumbnail: View {
    let item: WindowItem
    let image: NSImage?
    let showsPicture: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            shape.fill(Color(white: 0.94))
            // No picture (yet): the app's icon on a wash of its colour, so windows of different apps still look apart.
            if image == nil {
                shape.fill(LinearGradient(colors: [AppTint.color(for: item).opacity(0.30), AppTint.color(for: item).opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .padding(5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let icon = item.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 24, height: 24)
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                        .padding(6)
                }
            } else if let icon = item.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 44, height: 44)
                    .opacity(showsPicture ? 0.45 : 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .topTrailing) { badges.padding(5) }
        .overlay(shape.strokeBorder(FinderStyle.shadow.opacity(0.12), lineWidth: 0.5))
        .clipShape(shape)
    }

    @ViewBuilder private var badges: some View {
        HStack(spacing: 4) {
            if item.isMinimized { Badge(symbol: "minus", text: "Minimized") }
            if item.isAppHidden && !item.isMinimized { Badge(symbol: "eye.slash", text: "Hidden") }
        }
    }
}

struct Badge: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold))
            Text(text).font(.system(size: 9.5, weight: .medium))
        }
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct EmptyState: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        VStack(spacing: 8) {
            if model.isLoading && model.items.isEmpty {
                ProgressView().controlSize(.small)
                Text(model.mode == .tabs ? "Reading your tabs…" : "Looking for windows…")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                if model.items.isEmpty {
                    Text(model.mode == .tabs ? "No browser tabs found" : "No windows are open").font(.system(size: 14, weight: .medium))
                    if model.mode == .tabs {
                        Text("Open a tab in Safari, Chrome, Edge, Brave or another Chromium browser.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }
                } else {
                    Text(model.mode == .tabs ? "No tab matches “\(model.query)”" : "No window matches “\(model.query)”").font(.system(size: 14, weight: .medium))
                    Text(model.mode == .tabs ? "Try part of the title or the address." : "Try part of the app name or the title.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var symbol: String {
        if model.items.isEmpty { return model.mode == .tabs ? "square.on.square" : "macwindow" }
        return "text.magnifyingglass"
    }
}

/// The typed letters, drawn stronger inside the title.
enum Highlight {
    static func title(_ title: String, query: String) -> AttributedString {
        var text = AttributedString(title)
        let positions = WindowSearch.matchedPositions(in: title, query: query)
        guard !positions.isEmpty else { return text }
        let indices = Array(text.characters.indices)
        for offset in positions.sorted() where indices.indices.contains(offset) {
            let index = indices[offset]
            let next = text.characters.index(after: index)
            text[index..<next].foregroundColor = .accentColor
            text[index..<next].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}

extension WindowItem {
    /// "Safari · Desktop 2" — the app, and where the window is when that is worth saying.
    var subtitle: String {
        [appName, place].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Hints

/// The chosen window (or tab) in full on the left, the keys on the right: one floating pill.
private struct FooterBar: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        HStack(spacing: 14) {
            if let item = model.selected {
                SelectionInfoBar(
                    item: item, picture: model.picture(for: item), showsPicture: model.showsPictures,
                    favicon: item.tab.flatMap { $0.isPrivate ? nil : model.favicons[$0.host] }
                )
            } else {
                Spacer(minLength: 0)
            }
            HStack(spacing: 14) {
                if model.mode == .windows, let releaseKey = model.releaseKey {
                    Hint(keys: [releaseKey], text: "Release to switch")
                } else {
                    Hint(keys: ["↩"], text: "Switch")
                }
                Hint(keys: ["↑", "↓", "←", "→"], text: "Select")
                Hint(keys: ["⌘W"], text: "Close")
                if model.tabsEnabled { Hint(keys: ["⇥"], text: model.mode == .tabs ? "Windows" : "Tabs") }
                Hint(keys: ["esc"], text: "Cancel")
            }
            .layoutPriority(1)
        }
        .padding(.leading, 18)
        .padding(.trailing, 16)
        .frame(height: 64)
        .finderPill()
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 16)
        .frame(height: FinderMetrics.footerHeight)
    }
}

private struct Hint: View {
    let keys: [String]
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 2) { ForEach(keys, id: \.self) { Keycap(label: $0) } }
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

struct Keycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.8)))
            .shadow(color: FinderStyle.shadow.opacity(0.18), radius: 2.5, y: 1.5)
    }
}


// MARK: - Recent and filter chips

/// A picture of a window (or the browser window holding a tab); with none, the app's icon on a wash of its colour.
struct PictureTile: View {
    let image: NSImage?
    let icon: NSImage?
    var tint: Color = .accentColor
    var cornerRadius: CGFloat = 8

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(Color(white: 0.94))
            if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(2)
            } else {
                shape.fill(LinearGradient(colors: [tint.opacity(0.30), tint.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                if let icon {
                    GeometryReader { proxy in
                        let side = min(proxy.size.width, proxy.size.height) * 0.55
                        Image(nsImage: icon).resizable().interpolation(.high)
                            .frame(width: side, height: side)
                            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    }
                }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(FinderStyle.shadow.opacity(0.12), lineWidth: 0.5))
    }
}

/// The row under the search line: the windows (or tabs) used last, then one chip for each app (or site).
struct FilterBar: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        HStack(spacing: 10) {
            if !model.recents.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                    ForEach(model.recents) { RecentButton(model: model, item: $0) }
                }
                Rectangle().fill(FinderStyle.shadow.opacity(0.12)).frame(width: 1, height: 28)
            }
            // Room above and below for the chips' shadows, which the clipping would cut off.
            ChipRail(height: FinderMetrics.filterHeight) {
                HStack(spacing: 6) {
                    ForEach(model.chips) { ChipButton(model: model, chip: $0) }
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 2)
            }
            .id(model.mode)
        }
        .padding(.horizontal, 26)
        .frame(height: FinderMetrics.filterHeight)
    }
}

/// A row that moves sideways with the mouse wheel (up or down, or a trackpad swipe) or by dragging it, and fades at an edge
/// where more lies beyond. Clicking what is in it still works: only a real drag moves it.
private struct ChipRail<Content: View>: View {
    let content: Content
    let height: CGFloat
    @LocalState private var offset: CGFloat = 0
    @LocalState private var dragStart: CGFloat?
    @LocalState private var contentWidth: CGFloat = 0
    @LocalState private var railWidth: CGFloat = 0

    init(height: CGFloat, @ViewBuilder content: () -> Content) {
        self.height = height
        self.content = content()
    }

    private var maxOffset: CGFloat { max(0, contentWidth - railWidth) }
    private func clamped(_ value: CGFloat) -> CGFloat { min(max(0, value), maxOffset) }

    var body: some View {
        // The rail takes the room that is left and no more (what it holds is an overlay, so its width doesn't count),
        // and what lies past its edge is clipped.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in
                    railWidth = width
                    offset = min(offset, max(0, contentWidth - width))
                }
            })
            .overlay(alignment: .leading) {
                content
                    .fixedSize()
                    .background(GeometryReader { proxy in
                        Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in
                            contentWidth = width
                            offset = min(offset, max(0, width - railWidth))
                        }
                    })
                    .offset(x: -offset)
            }
            .clipped()
            .mask(HStack(spacing: 0) {
                LinearGradient(colors: [offset > 2 ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                Rectangle()
                LinearGradient(colors: [.black, offset < maxOffset - 2 ? .clear : .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
            })
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        if dragStart == nil { dragStart = offset }
                        offset = clamped((dragStart ?? 0) - value.translation.width)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .background(WheelCatcher { delta in offset = clamped(offset - delta) })
    }
}



/// Hears the wheel while the pointer is over it, and takes those events so the popup behind doesn't also move.
private struct WheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: WheelView, context: Context) { view.onScroll = onScroll }

    final class WheelView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
                let delta = abs(dx) > abs(dy) ? dx : dy
                // A wheel's notch is a small number; a trackpad already reports points.
                self.onScroll?(event.hasPreciseScrollingDeltas ? delta : delta * 14)
                return nil
            }
        }

        isolated deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

private struct ChipButton: View {
    @ObservedObject var model: FinderModel
    let chip: FilterChip

    var body: some View {
        let isOn = model.chip == chip.key
        HStack(spacing: 6) {
            Group {
                if model.mode == .tabs {
                    SiteTile(host: chip.key, size: 24, image: model.favicons[chip.key])
                } else if let icon = chip.icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary)
                }
            }
            .frame(width: 24, height: 24)
            Text(chip.label)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: 150)
                .fixedSize()
            Text("\(chip.count)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(isOn ? Color.white.opacity(0.8) : Color.secondary)
        }
        .foregroundStyle(isOn ? Color.white : Color.primary)
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: 36)
        .softShadow(cornerRadius: 18, blur: 6, y: 3, color: isOn ? Color.accentColor.opacity(0.38) : FinderStyle.shadow.opacity(0.10))
        .background(Capsule().fill(isOn ? AnyShapeStyle(FinderStyle.accentFill) : AnyShapeStyle(LinearGradient(colors: [Color.white.opacity(0.7), Color.white.opacity(0.5)], startPoint: .top, endPoint: .bottom))))
        .overlay(Capsule().strokeBorder(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(FinderStyle.rim()), lineWidth: 1))
        .opacity(model.chip != nil && !isOn ? 0.5 : 1)
        .contentShape(Capsule())
        .onTapGesture { model.toggleChip(chip.key) }
        .animation(.easeOut(duration: 0.12), value: isOn)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(chip.label), \(chip.count)")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// A recent window: just its icon, big enough to hit; resting the pointer on it shows its picture at once.
private struct RecentButton: View {
    @ObservedObject var model: FinderModel
    let item: WindowItem
    @LocalState private var hovering = false

    var body: some View {
        Group {
            if let tab = item.tab {
                SiteTile(host: tab.host, size: 40, isPrivate: tab.isPrivate, image: tab.isPrivate ? nil : model.favicons[tab.host])
            } else if let icon = item.icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 40, height: 40)
                    .shadow(color: FinderStyle.shadow.opacity(0.25), radius: 3, y: 2)
            } else {
                Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary).frame(width: 40, height: 40)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.white.opacity(hovering ? 0.85 : 0)))
        .scaleEffect(hovering ? 1.04 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { model.onCommitItem?(item) }
        .overlay(alignment: .topLeading) {
            if hovering {
                RecentPreview(model: model, item: item)
                    .offset(x: -6, y: 56)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(hovering ? 10 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.subtitle)")
        .accessibilityAddTraits(.isButton)
    }
}

private struct RecentPreview: View {
    @ObservedObject var model: FinderModel
    let item: WindowItem

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            PictureTile(image: model.picture(for: item), icon: item.icon, tint: AppTint.color(for: item), cornerRadius: 12)
                .frame(width: 234, height: 146)
            HStack(spacing: 8) {
                AppIconView(icon: item.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
        }
        .padding(8)
        .frame(width: 250)
        // An overlay is offered only the size of what it sits on; the card takes the size it needs.
        .fixedSize()
        .softShadow(cornerRadius: 18, blur: 18, y: 10, color: FinderStyle.shadow.opacity(0.30))
        .background(shape.fill(Color.white.opacity(0.97)))
        .overlay(shape.strokeBorder(Color.white, lineWidth: 1))
    }

    private var detail: String {
        guard let tab = item.tab else { return item.subtitle }
        return [tab.host, item.appName].joined(separator: " · ")
    }
}

// MARK: - Windows or tabs

/// Two small buttons at the right of the search line. The chosen one is a pill that slides across.
private struct ModeSwitch: View {
    @ObservedObject var model: FinderModel
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            segment(.windows, title: "Windows", symbol: "macwindow")
            segment(.tabs, title: "Tabs", symbol: "square.on.square")
        }
        .padding(3)
        .background(Capsule().fill(FinderStyle.shadow.opacity(0.07)))
        .animation(.snappy(duration: 0.22), value: model.mode)
    }

    private func segment(_ mode: FinderMode, title: LocalizedStringKey, symbol: String) -> some View {
        let isSelected = model.mode == mode
        return Button { model.onSetMode?(mode) } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .medium))
                Text(title).font(.system(size: 12, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background {
                if isSelected {
                    Capsule()
                        .fill(Color.white)
                        .shadow(color: FinderStyle.shadow.opacity(0.2), radius: 5, y: 2)
                        .matchedGeometryEffect(id: "pill", in: pill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SiteTile: View {
    let host: String
    let size: CGFloat
    var isPrivate = false
    /// The website's own logo; when there is none the tile shows a letter on the site's colour.
    var image: NSImage? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        let hue = Self.hue(of: host)
        if let image, !isPrivate {
            // Logos are often transparent or dark, so they sit on a light tile, like an app icon.
            ZStack {
                shape.fill(Color.white.opacity(0.95))
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * 0.17)
            }
            .frame(width: size, height: size)
            .overlay(shape.strokeBorder(Color.black.opacity(0.1), lineWidth: 0.5))
        } else {
            ZStack {
                shape.fill(LinearGradient(
                    colors: [Color(hue: hue, saturation: 0.58, brightness: 0.95), Color(hue: (hue + 0.05).truncatingRemainder(dividingBy: 1), saturation: 0.72, brightness: 0.74)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                if isPrivate {
                    Image(systemName: "eye.slash.fill").font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white.opacity(0.95))
                } else {
                    Text(Self.letter(of: host))
                        .font(.system(size: size * 0.48, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                }
            }
            .frame(width: size, height: size)
            .overlay(shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
        }
    }

    /// The name of the site, without "www" or the ending: "docs.google.com" → "google".
    private static func mainLabel(of host: String) -> String {
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return host }
        return parts[parts.count - 2]
    }

    static func letter(of host: String) -> String {
        guard let first = mainLabel(of: host).first(where: { $0.isLetter || $0.isNumber }) else { return "•" }
        return String(first).uppercased()
    }

    /// The same site always gets the same colour, and subdomains of one site match.
    static func hue(of host: String) -> Double {
        var hash: UInt32 = 5381
        for byte in mainLabel(of: host).lowercased().utf8 { hash = hash &* 33 &+ UInt32(byte) }
        return Double(hash % 360) / 360
    }
}

private struct NoticeBar: View {
    let notice: TabNotice

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if case .needsAccess = notice {
                Button("Open Settings") {
                    Automation.openSettings()
                    WindowFinder.shared.close()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: FinderMetrics.noticeHeight)
        .background(Color.orange.opacity(0.08))
    }

    private var message: String {
        switch notice {
        case .needsAccess(let name): String(localized: "Allow Mouse Studio to control \(name) to see its tabs.")
        case .notResponding(let name): String(localized: "\(name) didn't answer, so its tabs are missing.")
        }
    }
}

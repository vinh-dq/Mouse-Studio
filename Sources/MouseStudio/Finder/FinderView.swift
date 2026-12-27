import SwiftUI

/// The look of the finder: white surfaces on a pale ground, lifted by soft shadows, with one blue.
enum FinderStyle {
    /// The sheet the white surfaces stand on: they are told apart by tone and a soft shadow, not by outlines.
    static let ground = Color(red: 0.933, green: 0.941, blue: 0.957)
    /// The one colour of the popup: where you are, what is chosen, what can be pressed.
    static let accent = Color(red: 0.039, green: 0.478, blue: 1)
    static let accentDeep = Color(red: 0.02, green: 0.376, blue: 0.84)
    static let accentSoft = Color(red: 0.91, green: 0.949, blue: 1)
    static let sub = Color(red: 0.51, green: 0.525, blue: 0.56)
    static let hair = Color(red: 0.086, green: 0.125, blue: 0.235).opacity(0.085)
    static let soft = shadow.opacity(0.075)
    /// The blue-grey every shadow is tinted with, so they read as one light source.
    static let shadow = Color(red: 0.12, green: 0.16, blue: 0.31)
    /// The rim of every surface: bright where the light hits (top), fading to a hint at the bottom, so panels, pills and
    /// tiles look like lit glass instead of flat white cut-outs.
    static func rim(_ strength: Double = 1) -> LinearGradient {
        LinearGradient(colors: [Color.white.opacity(min(1, 0.98 * strength)), Color.white.opacity(0.42 * strength)], startPoint: .top, endPoint: .bottom)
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

    /// A white surface on the sheet: a column, a chip, the search line.
    func finderSurface(cornerRadius: CGFloat, fill: Color = .white, shadow: Color = FinderStyle.soft) -> some View {
        self
            .softShadow(cornerRadius: cornerRadius, blur: 9, y: 4, color: shadow)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill))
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
        .background(shape.fill(FinderStyle.ground))
        .overlay(shape.strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
        .softShadow(cornerRadius: FinderMetrics.cornerRadius, blur: FinderMetrics.shadowRadius, y: FinderMetrics.shadowOffset, color: FinderStyle.shadow.opacity(0.22))
        .softShadow(cornerRadius: FinderMetrics.cornerRadius, blur: 6, y: 2, color: FinderStyle.shadow.opacity(0.08))
        .padding(FinderMetrics.inset)
        .scaleEffect(model.isVisible || reduceMotion ? 1 : 0.96, anchor: .top)
        .opacity(model.isVisible ? 1 : 0)
        // Closing is over before the panel is taken away (`WindowFinder.close`), or its last part would be cut off.
        .animation(reduceMotion || !model.isVisible ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.12), value: model.isVisible)
        .animation(model.animatesResize ? .snappy(duration: 0.2) : nil, value: model.contentHeight)
        .animation(model.animatesResize ? .snappy(duration: 0.2) : nil, value: model.panelWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The window takes every click over its whole frame, so those beside the sheet close the popup here.
        .background(OutsideClick { [model] in model.onDismiss?() })
    }
}

/// The see-through room round the sheet: a click there closes the popup.
private struct OutsideClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> ClickView { ClickView() }

    func updateNSView(_ view: ClickView, context: Context) { view.action = action }

    final class ClickView: NSView {
        var action: (() -> Void)?
        override func mouseDown(with event: NSEvent) { action?() }
        override func rightMouseDown(with event: NSEvent) { action?() }
        override func otherMouseDown(with event: NSEvent) { action?() }
    }
}

// MARK: - Search

private struct SearchHeader: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(FinderStyle.sub)
            ZStack(alignment: .leading) {
                if model.query.isEmpty {
                    Text(model.mode == .tabs ? "Type to find a tab" : "Type to find a window")
                        .font(.system(size: 19))
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: 1) {
                    Text(model.query)
                        .font(.system(size: 19))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .background(RoundedRectangle(cornerRadius: 4).fill(FinderStyle.accent.opacity(model.isAllSelected ? 0.3 : 0)))
                    // As in a text field, no caret while the text is selected.
                    Caret().opacity(model.isAllSelected ? 0 : 1)
                }
            }
            Spacer(minLength: 8)
            if model.tabsEnabled { ModeSwitch(model: model) }
            Text("\(model.results.count)")
                .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                .foregroundStyle(FinderStyle.accentDeep)
                .padding(.horizontal, 10)
                .frame(minWidth: 36, minHeight: 30)
                .background(Capsule().fill(FinderStyle.accentSoft))
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: model.results.count)
        }
        .padding(.leading, 22)
        .padding(.trailing, 10)
        .frame(height: 54)
        .finderSurface(cornerRadius: 27)
        // Typing: a blue rim, so the search line reads as the live one.
        .overlay(Capsule().strokeBorder(model.query.isEmpty ? Color(red: 0.894, green: 0.925, blue: 0.973) : FinderStyle.accent.opacity(0.5), lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: model.query.isEmpty)
        .padding(.horizontal, FinderMetrics.bodyPadding)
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
                .fill(FinderStyle.accent)
                .frame(width: 2, height: 22)
                .opacity(on ? 1 : 0)
        }
    }
}

struct Thumbnail: View {
    let item: WindowItem
    let image: NSImage?
    let showsPicture: Bool
    /// Fills its frame (a card: no margin round the picture, the top of a tall window is what shows), or shows all of it.
    var fills = false
    var cornerRadius: CGFloat = 10

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            shape.fill(Color(white: 0.94))
            // No picture (yet): the app's icon on a wash of its colour, so windows of different apps still look apart.
            if image == nil {
                shape.fill(LinearGradient(colors: [AppTint.color(for: item).opacity(0.30), AppTint.color(for: item).opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            if let image {
                if fills {
                    Color.clear.overlay(alignment: .top) { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                } else {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let icon = item.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 40, height: 40)
                    .opacity(showsPicture ? 0.45 : 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .topTrailing) { badges.padding(5) }
        .overlay(shape.strokeBorder(FinderStyle.shadow.opacity(0.08), lineWidth: 0.5))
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
            text[index..<next].foregroundColor = FinderStyle.accent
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

/// The keys, on one quiet line.
private struct FooterBar: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        HStack(spacing: 22) {
            if model.mode == .windows, let releaseKey = model.releaseKey {
                Hint(key: releaseKey, text: "Release to switch")
            } else {
                Hint(key: "↩", text: "Switch")
            }
            if model.mode == .windows {
                Hint(key: model.query.isEmpty ? "space" : "⌘K", text: "Actions")
            } else {
                Hint(key: "⌘W", text: "Close tab")
            }
            if model.tabsEnabled { Hint(key: "⇥", text: model.mode == .tabs ? "Windows" : "Tabs") }
            // Not while the list is held open with a key: that may be ⌥ itself.
            if model.releaseKey == nil, !model.overview.isFlat, model.overview.allColumns.count > 1 { Hint(key: "⌥1–9", text: "Go to desktop") }
            Hint(key: "esc", text: "Close")
            if model.canMoveWindows && model.mode == .windows && !model.overview.isFlat { Hint(key: String(localized: "Drag"), text: "Move") }
        }
        .frame(maxWidth: .infinity)
        .frame(height: FinderMetrics.footerHeight)
    }
}

private struct Hint: View {
    let key: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 7) {
            Text(key)
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 6)
                .frame(minWidth: 28, minHeight: 18)
                .finderSurface(cornerRadius: 7, shadow: FinderStyle.shadow.opacity(0.14))
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(FinderStyle.sub)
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
            .lineLimit(1)
            .fixedSize()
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
    var tint: Color = FinderStyle.accent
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
                HStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FinderStyle.accent)
                        ForEach(model.recents) { RecentButton(model: model, item: $0) }
                }
                Rectangle().fill(FinderStyle.hair.opacity(1.5)).frame(width: 1, height: 24)
            }
            // Room above and below for the chips' shadows, which the clipping would cut off.
            ChipRail(height: FinderMetrics.filterHeight) {
                HStack(spacing: 7) {
                    ForEach(model.chips) { ChipButton(model: model, chip: $0) }
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 2)
            }
            .id(model.mode)
        }
        .padding(.horizontal, FinderMetrics.bodyPadding + 6)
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
                    SiteTile(host: chip.key, size: 20, image: model.favicons[chip.key])
                } else if let icon = chip.icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            Text(chip.label)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: 150)
                .fixedSize()
            Text("\(chip.count)")
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .foregroundStyle(isOn ? Color.white : FinderStyle.accent)
        }
        .foregroundStyle(isOn ? Color.white : Color.primary)
        .padding(.leading, 8)
        .padding(.trailing, 13)
        .frame(height: 34)
        .finderSurface(cornerRadius: 17, fill: isOn ? FinderStyle.accent : .white)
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
                HStack(spacing: 7) {
                    SiteTile(host: tab.host, size: 20, isPrivate: tab.isPrivate, image: tab.isPrivate ? nil : model.favicons[tab.host])
                    Text(item.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).frame(maxWidth: 86).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 7)
                .padding(.trailing, 12)
                .frame(height: 34)
                .finderSurface(cornerRadius: 17)
            } else {
                PictureTile(image: model.picture(for: item), icon: item.icon, tint: AppTint.color(for: item), cornerRadius: 10)
                    .frame(width: 72, height: 44)
                    .padding(2)
                    .finderSurface(cornerRadius: 12)
                    .overlay(alignment: .bottomTrailing) {
                        // With no picture the tile is the icon itself.
                        if model.picture(for: item) != nil {
                            AppIconView(icon: item.icon, size: 24).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).offset(x: 4, y: 4)
                        }
                    }
            }
        }
        .offset(y: hovering ? -2 : 0)
        .animation(.easeOut(duration: 0.14), value: hovering)
        .contentShape(Rectangle())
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
        .background(Capsule().fill(FinderStyle.accentSoft))
        .animation(.snappy(duration: 0.22), value: model.mode)
    }

    private func segment(_ mode: FinderMode, title: LocalizedStringKey, symbol: String) -> some View {
        let isSelected = model.mode == mode
        return Button { model.onSetMode?(mode) } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .medium))
                Text(title).font(.system(size: 12, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.white : FinderStyle.accentDeep)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background {
                if isSelected {
                    Capsule()
                        .fill(FinderStyle.accent)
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
                .foregroundStyle(FinderStyle.accent)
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

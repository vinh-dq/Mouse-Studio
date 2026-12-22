import SwiftUI

/// The look of the finder: milky glass for the sheet, soft white tiles lifted off it by a wide, faint shadow.
enum FinderStyle {
    /// The blue-grey every shadow is tinted with, so they read as one light source.
    static let shadow = Color(red: 0.12, green: 0.16, blue: 0.31)
    /// Three whites only, so the blocks read as one family: the veil over the glass, the surfaces on it (pills, trays),
    /// and the tiles on those.
    static let veil = 0.42
    static let surface = 0.30
    static let tile = 0.52
    static let edge = 0.8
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
            .overlay(shape.strokeBorder(Color.white.opacity(0.55), lineWidth: 0.75))
            // A faint grey line outside, so the edge shows over a white page too.
            .overlay(shape.inset(by: -0.5).strokeBorder(FinderStyle.shadow.opacity(0.10), lineWidth: 0.5))
    }

    /// A floating pill, as the search line and the footer are: milky white, a white edge, a soft shadow.
    func finderPill() -> some View {
        self
            .softShadow(cornerRadius: 28, blur: 12, y: 7, color: FinderStyle.shadow.opacity(0.14))
            .background(Capsule().fill(Color.white.opacity(FinderStyle.surface)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(FinderStyle.edge), lineWidth: 1))
    }

    /// A tile (a window, a tab): white, with a white edge and a soft shadow. Chosen, it is ringed in blue with a
    /// blue glow underneath.
    func finderTile(cornerRadius: CGFloat, isSelected: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .softShadow(cornerRadius: cornerRadius, blur: isSelected ? 14 : 9, y: isSelected ? 10 : 7,
                        color: isSelected ? Color.accentColor.opacity(0.38) : FinderStyle.shadow.opacity(0.14))
            .background(shape.fill(isSelected ? Color.accentColor.opacity(0.07) : .clear))
            .background(shape.fill(Color.white.opacity(FinderStyle.tile)))
            .overlay {
                if isSelected {
                    shape.strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2)
                    shape.inset(by: -3).strokeBorder(Color.accentColor.opacity(0.13), lineWidth: 3)
                } else {
                    shape.strokeBorder(Color.white.opacity(FinderStyle.edge), lineWidth: 1)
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
                    Caret()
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
                SelectionInfoBar(item: item)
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
        .frame(height: 56)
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

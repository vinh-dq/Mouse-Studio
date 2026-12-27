import SwiftUI

// The looping pictures at the top of the settings pages. Each is drawn with made-up content as a pure function of the
// loop position, so a picture can be rested on any moment, and follows the settings under it.

/// Set to hold every guide at one moment (used to draw them into pictures).
private struct GuideFrozenAt: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    var guideFrozenAt: Double? {
        get { self[GuideFrozenAt.self] }
        set { self[GuideFrozenAt.self] = newValue }
    }
}

private let canvas = CGSize(width: 540, height: 184)

/// One thing a guide shows: what happens, said in a line, and how it looks at each moment (0...1).
private struct GuideScene {
    let caption: LocalizedStringKey
    let content: (Double) -> AnyView

    init<V: View>(_ caption: LocalizedStringKey, @ViewBuilder content: @escaping (Double) -> V) {
        self.caption = caption
        self.content = { t in AnyView(ZStack(alignment: .topLeading) { content(t) }) }
    }
}

/// A small stage that plays its scenes one after another on a loop, with a line under it saying what is happening.
private struct Guide: View {
    let scenes: [GuideScene]
    @LocalState private var start = Date()
    /// After a few rounds it rests, so a settings window left open costs nothing. Coming back plays it again.
    @LocalState private var rested = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    /// For pictures: 1.6 is the second scene at 0.6.
    @Environment(\.guideFrozenAt) private var frozenAt
    private let period = 3.2
    private let rounds = 3
    /// The moment a scene rests on; also all that is seen with Reduce Motion on.
    private let still = 0.62

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: frozenAt != nil || reduceMotion || rested || activeState == .inactive)) { timeline in
            let played = frozenAt ?? (reduceMotion || rested ? still : max(0, timeline.date.timeIntervalSince(start)) / period)
            let index = Int(played) % scenes.count
            let t = played - played.rounded(.down)
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) { scenes[index].content(t) }
                    .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
                    // Each scene comes and goes softly; a resting one is fully there.
                    .opacity(frozenAt != nil || reduceMotion || rested ? 1 : ramp(t, 0, 0.06) * (1 - ramp(t, 0.95, 1)))
                    .frame(maxWidth: .infinity)
                    .background(GuideBackdrop())
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(scenes[index].caption).font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if scenes.count > 1 {
                        HStack(spacing: 5) {
                            ForEach(scenes.indices, id: \.self) { dot in
                                Capsule().fill(Color.primary.opacity(dot == index ? 0.55 : 0.18))
                                    .frame(width: dot == index ? 14 : 6, height: 6)
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: start) {
            rested = false
            try? await Task.sleep(for: .seconds(period * Double(scenes.count * rounds)))
            if !Task.isCancelled { rested = true }
        }
        .onChange(of: activeState == .inactive) { _, away in if !away { start = Date() } }
    }
}

private struct GuideBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            dark ? Color(red: 0.16, green: 0.13, blue: 0.33) : Color(red: 0.66, green: 0.61, blue: 0.93)
            RadialGradient(colors: [dark ? Color(red: 0.27, green: 0.21, blue: 0.52) : Color(red: 0.80, green: 0.75, blue: 0.97), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 340)
            RadialGradient(colors: [dark ? Color(red: 0.43, green: 0.21, blue: 0.39) : Color(red: 0.96, green: 0.76, blue: 0.86), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 280)
        }
    }
}

// MARK: - Parts

/// 0 before `from`, 1 after `to`, eased between.
private func ramp(_ t: Double, _ from: Double, _ to: Double) -> Double {
    let x = min(max((t - from) / (to - from), 0), 1)
    return x * x * (3 - 2 * x)
}

/// Visible between two moments, fading at both.
private func shown(_ t: Double, _ from: Double, _ to: Double) -> Double {
    ramp(t, from, from + 0.05) * (1 - ramp(t, to, to + 0.06))
}

private struct MiniWindow: View {
    let title: String
    var width: CGFloat = 220
    var height: CGFloat = 126
    var lines: [CGFloat] = [0.8, 0.55, 0.7, 0.4]
    var scroll: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.primary.opacity(0.16)).frame(width: 6, height: 6) }
                Text(verbatim: title).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            .padding(.horizontal, 8).frame(height: 19)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
            Color.clear.overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, part in
                        Capsule().fill(Color.primary.opacity(0.13)).frame(width: (width - 24) * part, height: 7)
                    }
                }
                .padding(12)
                .offset(y: -scroll)
            }
            .clipped()
        }
        .frame(width: width, height: height)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 5)
    }
}

/// A mouse seen from above; the part in use is lit.
private struct MiniMouse: View {
    enum Part { case none, middle, wheel }
    var lit = Part.none

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 27, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(0.22), radius: 7, y: 5)
            Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1, height: 36)
            Capsule().fill(lit == .none ? Color.primary.opacity(0.22) : Color.accentColor)
                .frame(width: 9, height: 22).padding(.top, 13)
                .shadow(color: Color.accentColor.opacity(lit == .none ? 0 : 0.6), radius: 5)
        }
        .frame(width: 54, height: 84)
    }
}

private struct GuideKey: View {
    let label: String
    var down = false

    var body: some View {
        Text(verbatim: label)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .padding(.horizontal, 9).frame(minWidth: 30, minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(down ? 0.12 : 0.28), radius: 1, y: down ? 0.5 : 2))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: down ? 1.4 : 0))
            .offset(y: down ? 2 : 0)
    }
}

/// The finder's look in small: light glass.
private struct GuidePanel: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(shape.fill(colorScheme == .dark ? Color(white: 0.2).opacity(0.94) : Color(red: 0.96, green: 0.95, blue: 0.99).opacity(0.93))
                .shadow(color: Color(red: 0.2, green: 0.14, blue: 0.43).opacity(0.3), radius: 9, y: 6))
            .overlay(shape.strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.2 : 0.9), lineWidth: 1))
    }
}

// MARK: - Scenes

/// Holding a button and dragging sideways slides to the desktop next door.
private var desktopsScene: GuideScene {
    GuideScene("Hold a button and drag sideways: switch desktops.") { t in
        let move = ramp(t, 0.2, 0.55)
        HStack(spacing: 24) {
            MiniWindow(title: "Desktop 1")
            MiniWindow(title: "Desktop 2", lines: [0.6, 0.85, 0.35, 0.65])
        }
        .offset(x: 70 - 244 * move, y: 28)
        MiniMouse(lit: t > 0.1 && t < 0.7 ? .middle : .none)
            .offset(x: 440 - 90 * move, y: 66)
    }
}

/// Dragging up spreads every window out, as Mission Control does.
private var missionScene: GuideScene {
    GuideScene("Drag up: Mission Control shows every window.") { t in
        let open = ramp(t, 0.22, 0.55)
        let windows: [(name: String, x: CGFloat, y: CGFloat, toX: CGFloat, toY: CGFloat)] = [
            ("Mail", 90, 24, 32, 16), ("Notes", 120, 40, 212, 16), ("Safari", 150, 56, 122, 94),
        ]
        ForEach(windows, id: \.name) { item in
            MiniWindow(title: item.name, width: 220, height: 126)
                .scaleEffect(1 - 0.32 * open, anchor: .topLeading)
                .offset(x: item.x + (item.toX - item.x) * open, y: item.y + (item.toY - item.y) * open)
        }
        MiniMouse(lit: t > 0.12 && t < 0.7 ? .middle : .none)
            .offset(x: 436, y: CGFloat(86 - 50 * open))
    }
}

private let longPage: [CGFloat] = [0.9, 0.7, 0.8, 0.5, 0.95, 0.75, 0.6, 0.85, 0.4, 0.9, 0.55, 0.7, 0.8, 0.65]

/// Holding a button and moving the mouse scrolls like two fingers on a Trackpad.
private func dragScrollScene(reversed: Bool) -> GuideScene {
    GuideScene("Hold a button and move the mouse: scroll like a Trackpad, flick to keep gliding.") { t in
        let drag = ramp(t, 0.16, 0.45)
        let amount = drag * 70 + ramp(t, 0.45, 0.8) * 30
        MiniWindow(title: "Numbers", width: 270, height: 150, lines: longPage, scroll: CGFloat(reversed ? 100 - amount : amount))
            .offset(x: 90, y: 17)
        MiniMouse(lit: t > 0.1 && t < 0.45 ? .middle : .none)
            .offset(x: 412, y: CGFloat(78 - 56 * drag))
    }
}

/// A button held while the wheel turns zooms in.
private var zoomScene: GuideScene {
    GuideScene("Hold a button and turn the wheel: zoom in and out.") { t in
        let zoom = ramp(t, 0.22, 0.4) + ramp(t, 0.48, 0.66)
        MiniWindow(title: "Preview", width: 270, height: 150, lines: [])
            .overlay {
                Image(systemName: "photo.fill").font(.system(size: 34)).foregroundStyle(Color.accentColor.opacity(0.7))
                    .scaleEffect(1 + 0.55 * zoom).padding(.top, 14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .offset(x: 90, y: 17)
        MiniMouse(lit: (t > 0.22 && t < 0.34) || (t > 0.48 && t < 0.6) ? .wheel : .middle)
            .offset(x: 412, y: 50)
    }
}

/// One notch of the wheel: the page glides when smooth scrolling is on, and jumps when it is off.
private func wheelScene(smooth: Bool, reversed: Bool) -> GuideScene {
    let caption: LocalizedStringKey = smooth ? "Each notch of the wheel glides to a stop." : "Each notch of the wheel moves the page at once."
    return GuideScene(caption) { t in
        let notches = [0.14, 0.36, 0.58]
        let part = notches.reduce(0.0) { $0 + (smooth ? ramp(t, $1, $1 + 0.18) : (t > $1 ? 1 : 0)) }
        MiniWindow(title: "Safari", width: 270, height: 150, lines: longPage, scroll: CGFloat(reversed ? 3 - part : part) * 30)
            .offset(x: 90, y: 17)
        MiniMouse(lit: notches.contains { t > $0 && t < $0 + 0.1 } ? .wheel : .none)
            .offset(x: 412, y: 50)
    }
}

// MARK: - Guides

/// What the buttons can do: desktops, Mission Control, scrolling, zoom.
struct ButtonsGuide: View {
    let reversed: Bool
    var body: some View { Guide(scenes: [desktopsScene, missionScene, dragScrollScene(reversed: reversed), zoomScene]) }
}

struct SpacesGuide: View {
    var body: some View { Guide(scenes: [desktopsScene, missionScene]) }
}

struct WheelGuide: View {
    let smooth: Bool
    let reversed: Bool
    var body: some View {
        Guide(scenes: [wheelScene(smooth: smooth, reversed: reversed), zoomScene])
            .id("\(smooth)\(reversed)")
    }
}

struct DragScrollGuide: View {
    let reversed: Bool
    var body: some View { Guide(scenes: [dragScrollScene(reversed: reversed)]).id(reversed) }
}

/// The finder's main jobs: jump to a window, jump to a browser tab, close what is not needed.
struct FinderGuide: View {
    /// The keys of the shortcuts set below; nil when none is set.
    let windowsShortcut: String?
    let tabsShortcut: String?
    let pictures: Bool
    let tabs: Bool
    /// Windows can be dragged between desktops on this Mac.
    var moves = MacDesktopSystem.isSupported
    /// Desktops can be added, removed and reordered on this Mac.
    var edits = DesktopEditor.isSupported

    var body: some View {
        Guide(scenes: [windows, map] + (moves ? [drag] : []) + (edits ? [desktops] : []) + [actions] + (tabs ? [browserTabs] : []))
            .id("\(windowsShortcut ?? "")\(tabsShortcut ?? "")\(pictures)\(tabs)")
    }

    private struct App {
        let name: String
        let symbol: String
        let color: Color
    }

    private static let terminal = App(name: "Terminal", symbol: "terminal.fill", color: Color(white: 0.3))
    private static let safari = App(name: "Safari", symbol: "safari.fill", color: .teal)
    private static let mail = App(name: "Mail", symbol: "envelope.fill", color: .blue)
    private static let notes = App(name: "Notes", symbol: "note.text", color: .orange)
    private static let photos = App(name: "Photos", symbol: "photo.fill", color: .pink)

    /// A card: the app, its desktop (0...2) and its place in that column (two to a row).
    private typealias Placed = (app: App, column: Int, slot: Int)
    private static let cards: [Placed] = [(terminal, 0, 0), (safari, 0, 1), (mail, 1, 0), (notes, 2, 0), (photos, 0, 2)]

    // Where things stand on the stage.
    private static let sheet = CGRect(x: 71, y: 8, width: 398, height: 168)
    private static let columnWidth: CGFloat = 122
    private static let cardSize = CGSize(width: 52, height: 30)

    private static func column(_ index: Int) -> CGRect {
        CGRect(x: sheet.minX + 9 + CGFloat(index) * (columnWidth + 7), y: sheet.minY + 33, width: columnWidth, height: 104)
    }

    private static func card(_ column: Int, _ slot: Int) -> CGPoint {
        let box = self.column(column)
        return CGPoint(x: box.minX + 6 + CGFloat(slot % 2) * (cardSize.width + 6), y: box.minY + 20 + CGFloat(slot / 2) * 41)
    }

    // MARK: Scenes

    private var windows: GuideScene {
        let keys = windowsShortcut ?? "⌥⇥"
        let caption: LocalizedStringKey = windowsShortcut == nil
            ? "Set a shortcut such as ⌥⇥ below: every window, desktop by desktop. Type, then press ↩."
            : "Press \(keys) to see every window, desktop by desktop. Type a few letters, then ↩."
        return GuideScene(caption) { t in
            let count = t < 0.3 ? 0 : min(4, Int((t - 0.3) / 0.06) + 1)
            let typed = String("mail".prefix(count))
            MiniWindow(title: t < 0.72 ? "Terminal" : "Mail", width: 330, height: 140, lines: [0.7, 0.5, 0.8, 0.45, 0.6])
                .offset(x: 105, y: 22)
            Group {
                sheetView(typed: typed, onTabs: false)
                columnsView()
                ForEach(Self.cards.indices, id: \.self) { index in
                    let placed = Self.cards[index]
                    let isMatch = placed.app.name == "Mail"
                    cardView(placed.app, chosen: typed.isEmpty ? placed.app.name == "Safari" : isMatch)
                        .opacity(!typed.isEmpty && !isMatch ? 0.3 : 1)
                        .offset(x: Self.card(placed.column, placed.slot).x, y: Self.card(placed.column, placed.slot).y)
                }
                mapView(Self.tiles())
            }
            .opacity(shown(t, 0.12, 0.68))
            GuideKey(label: keys, down: t > 0.04 && t < 0.16).offset(x: 14, y: 146)
            GuideKey(label: "↩", down: t > 0.62 && t < 0.72).offset(x: 488, y: 146).opacity(shown(t, 0.54, 0.8))
        }
    }

    private var map: GuideScene {
        GuideScene("Point at a desktop in the map to see its apps, and click to go there.") { t in
            let come = ramp(t, 0.16, 0.34), grow = ramp(t, 0.3, 0.38)
            let there = t > 0.68
            MiniWindow(title: there ? "Notes" : "Mail", width: 330, height: 140, lines: there ? [0.5, 0.7, 0.4, 0.6] : [0.7, 0.5, 0.8, 0.45, 0.6])
                .offset(x: 105, y: 22)
            Group {
                sheetView(typed: "", onTabs: false)
                columnsView(target: grow > 0.5 ? 2 : nil)
                ForEach(Self.cards.indices, id: \.self) { index in
                    let placed = Self.cards[index]
                    cardView(placed.app, chosen: placed.app.name == "Mail")
                        .offset(x: Self.card(placed.column, placed.slot).x, y: Self.card(placed.column, placed.slot).y)
                }
                mapView(Self.tiles().enumerated().map { index, tile in
                    var tile = tile
                    if index == 2 { tile.scale = 1 + 0.6 * grow }
                    return tile
                })
                if !there { pointer(at: CGPoint(x: 390 - 82 * come, y: 104 + 54 * come)).scaleEffect(t > 0.6 ? 0.9 : 1) }
            }
            .opacity(shown(t, 0.04, 0.72))
        }
    }

    private var desktops: GuideScene {
        GuideScene("Add a desktop with +, drag one to another place, remove one with ×.") { t in
            let added = ramp(t, 0.24, 0.32), moved = ramp(t, 0.44, 0.6), gone = ramp(t, 0.84, 0.92)
            let step = Self.tile.width + Self.tileGap, held = t > 0.42 && t < 0.62
            // The new one is made last, and dragged to the second place.
            let place = CGPoint(x: Self.sheet.midX + 1.5 * step - 2 * step * moved - 9.5, y: 160)
            let plus = CGPoint(x: Self.sheet.midX + 1.5 * step + 1, y: 160)
            sheetView(typed: "", onTabs: false)
            columnsView()
            ForEach(Self.cards.indices, id: \.self) { index in
                let placed = Self.cards[index]
                cardView(placed.app, chosen: placed.app.name == "Mail")
                    .offset(x: Self.card(placed.column, placed.slot).x, y: Self.card(placed.column, placed.slot).y)
            }
            mapView(Self.tiles().enumerated().map { index, tile in
                var tile = tile
                // Made room for, and closed up again once the new one is gone.
                if index > 0 { tile.shift = step * moved * (1 - gone) }
                return tile
            } + [MapTile(apps: [], look: 3, presence: added * (1 - gone), shift: -2 * step * moved * (1 - gone), scale: held ? 1.12 : 1, hasCross: t > 0.7 && gone == 0)],
                    plusLit: t > 0.16 && t < 0.3)
            let near = ramp(t, 0.06, 0.2), over = ramp(t, 0.32, 0.42), cross = ramp(t, 0.68, 0.78)
            let start = CGPoint(x: 400, y: 100)
            pointer(at: CGPoint(
                x: start.x + (plus.x - start.x) * near + (place.x - plus.x) * over - 14 * cross,
                y: start.y + (plus.y - start.y) * near - 9 * cross
            ))
        }
    }

    private var drag: GuideScene {
        GuideScene("Drag a window onto another desktop: it moves there, and you stay where you are.") { t in
            let move = ramp(t, 0.22, 0.6)
            let from = Self.card(0, 1), to = Self.card(2, 1)
            let at = CGPoint(x: from.x + (to.x - from.x) * move, y: from.y + (to.y - from.y) * move - 14 * sin(move * .pi))
            let held = t > 0.2 && t < 0.64
            sheetView(typed: "", onTabs: false)
            columnsView(target: held && move > 0.6 ? 2 : nil)
            ForEach(Self.cards.indices, id: \.self) { index in
                let placed = Self.cards[index]
                if placed.app.name != "Safari" {
                    cardView(placed.app, chosen: false)
                        .offset(x: Self.card(placed.column, placed.slot).x, y: Self.card(placed.column, placed.slot).y)
                }
            }
            mapView(Self.tiles(t < 0.64 ? Self.apps : [[Self.terminal, Self.photos], [Self.mail], [Self.safari, Self.notes]]))
            cardView(Self.safari, chosen: held)
                .scaleEffect(held ? 1.08 : 1)
                .shadow(color: .black.opacity(held ? 0.28 : 0), radius: 7, y: 5)
                .offset(x: at.x, y: at.y)
            pointer(at: CGPoint(x: at.x + 28, y: at.y + 16))
        }
    }

    private var actions: GuideScene {
        GuideScene("Space or a right-click: minimize, close or quit without leaving the list.") { t in
            let open = t > 0.2 && t < 0.62
            let gone = ramp(t, 0.62, 0.74)
            let target = Self.card(1, 0)
            let go = ramp(t, 0.34, 0.52)
            sheetView(typed: "", onTabs: false)
            columnsView()
            ForEach(Self.cards.indices, id: \.self) { index in
                let placed = Self.cards[index]
                let closing = placed.app.name == "Mail"
                cardView(placed.app, chosen: closing && t < 0.62)
                    .scaleEffect(closing ? 1 - 0.3 * gone : 1)
                    .opacity(closing ? 1 - gone : 1)
                    .offset(x: Self.card(placed.column, placed.slot).x, y: Self.card(placed.column, placed.slot).y)
            }
            mapView(Self.tiles(t < 0.7 ? Self.apps : [Self.apps[0], [], Self.apps[2]]))
            HStack(spacing: 0) {
                barButton("minus", "Minimize", lit: false)
                barButton("xmark", "Close", lit: t > 0.5)
                barButton("power", "Quit app", lit: false, tint: Color(red: 0.89, green: 0.24, blue: 0.22))
            }
            .padding(3)
            .background(Capsule().fill(Color.white).shadow(color: FinderStyle.shadow.opacity(0.28), radius: 7, y: 4))
            .fixedSize()
            .frame(width: 200)
            .scaleEffect(open ? 1 : 0.9)
            .opacity(open ? 1 : 0)
            .offset(x: target.x + Self.cardSize.width / 2 - 100, y: target.y + Self.cardSize.height + 12)
            if t > 0.34 && t < 0.66 {
                pointer(at: CGPoint(x: target.x + 60 - 32 * go, y: target.y + 74 - 20 * go))
            }
            GuideKey(label: "space", down: t > 0.12 && t < 0.22).offset(x: 14, y: 146)
        }
    }

    private var browserTabs: GuideScene {
        let keys = tabsShortcut ?? "⇥"
        let caption: LocalizedStringKey = tabsShortcut == nil
            ? "Press ⇥ in the list for browser tabs: find a page and go straight to it."
            : "Press \(keys) for browser tabs: find a page and go straight to it."
        let pages: [(app: App, column: Int, row: Int)] = [
            (App(name: "Docs", symbol: "doc.text.fill", color: .blue), 0, 0),
            (App(name: "News", symbol: "newspaper.fill", color: .teal), 0, 1),
            (App(name: "GitHub", symbol: "chevron.left.forwardslash.chevron.right", color: Color(white: 0.25)), 1, 0),
            (App(name: "Calendar", symbol: "calendar", color: .red), 2, 0),
        ]
        return GuideScene(caption) { t in
            let count = t < 0.3 ? 0 : min(3, Int((t - 0.3) / 0.07) + 1)
            let typed = String("git".prefix(count))
            MiniWindow(title: t < 0.74 ? "Docs" : "GitHub", width: 330, height: 140, lines: [0.6, 0.8, 0.5, 0.7, 0.4])
                .offset(x: 105, y: 22)
            Group {
                sheetView(typed: typed, onTabs: true)
                columnsView()
                ForEach(pages.indices, id: \.self) { index in
                    let page = pages[index]
                    let isMatch = page.app.name == "GitHub"
                    let box = Self.column(page.column)
                    tabRow(page.app, chosen: typed.isEmpty ? index == 0 : isMatch)
                        .opacity(!typed.isEmpty && !isMatch ? 0.3 : 1)
                        .offset(x: box.minX + 5, y: box.minY + 22 + CGFloat(page.row) * 27)
                }
                mapView(Self.tiles([[Self.safari], [Self.safari], [Self.safari]]))
            }
            .opacity(shown(t, 0.12, 0.7))
            GuideKey(label: keys, down: t > 0.04 && t < 0.16).offset(x: 14, y: 146)
            GuideKey(label: "↩", down: t > 0.64 && t < 0.74).offset(x: 488, y: 146).opacity(shown(t, 0.56, 0.82))
        }
    }

    // MARK: Pieces of the list in small, in its own light colours whatever the window's are

    /// The sheet with its search line and the Windows / Tabs switch.
    private func sheetView(typed: String, onTabs: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack(alignment: .topLeading) {
            shape.fill(FinderStyle.ground).shadow(color: Color(red: 0.2, green: 0.14, blue: 0.43).opacity(0.3), radius: 9, y: 6)
            shape.strokeBorder(Color.white, lineWidth: 1)
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").font(.system(size: 9, weight: .medium)).foregroundStyle(FinderStyle.sub)
                Text(verbatim: typed).font(.system(size: 10.5)).foregroundStyle(Color.black)
                Capsule().fill(FinderStyle.accent).frame(width: 1.5, height: 11)
                Spacer(minLength: 0)
                if tabs {
                    chip("Windows", on: !onTabs)
                    chip("Tabs", on: onTabs)
                }
            }
            .padding(.leading, 9).padding(.trailing, 3)
            .frame(width: Self.sheet.width - 18, height: 20)
            .background(Capsule().fill(Color.white))
            .offset(x: 9, y: 7)
        }
        .frame(width: Self.sheet.width, height: Self.sheet.height, alignment: .topLeading)
        .offset(x: Self.sheet.minX, y: Self.sheet.minY)
    }

    /// Three white columns, one a desktop; the middle one is where you are.
    private func columnsView(target: Int? = nil) -> some View {
        ForEach(0..<3, id: \.self) { index in
            let box = Self.column(index)
            let here = index == 1
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            ZStack(alignment: .topLeading) {
                shape.fill(here ? AnyShapeStyle(LinearGradient(colors: [FinderStyle.accentSoft, .white], startPoint: .top, endPoint: .center)) : AnyShapeStyle(Color.white))
                    .shadow(color: here ? FinderStyle.accent.opacity(0.25) : FinderStyle.shadow.opacity(0.1), radius: 4, y: 2)
                if target == index { shape.fill(FinderStyle.accent.opacity(0.14)); shape.strokeBorder(FinderStyle.accent, lineWidth: 1.5) }
                Text("Desktop \(index + 1)")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(here ? FinderStyle.accentDeep : Color.black.opacity(0.85))
                    .padding(.leading, 7).padding(.top, 5)
            }
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .offset(x: box.minX, y: box.minY)
        }
    }

    private func cardView(_ app: App, chosen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return VStack(alignment: .leading, spacing: 2) {
            ZStack {
                shape.fill(pictures ? app.color.opacity(0.22) : FinderStyle.ground)
                Image(systemName: app.symbol).font(.system(size: 13)).foregroundStyle(app.color)
            }
            .frame(height: Self.cardSize.height - 2)
            .overlay(shape.strokeBorder(FinderStyle.accent, lineWidth: chosen ? 1.5 : 0).padding(-1.5))
            Text(verbatim: app.name).font(.system(size: 7, weight: .medium)).lineLimit(1)
                .foregroundStyle(chosen ? FinderStyle.accentDeep : Color.black.opacity(0.8))
        }
        .frame(width: Self.cardSize.width, alignment: .leading)
    }

    private func tabRow(_ app: App, chosen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return HStack(spacing: 5) {
            Image(systemName: app.symbol).font(.system(size: 8, weight: .semibold)).foregroundStyle(app.color).frame(width: 14)
            Text(verbatim: app.name).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Color.black.opacity(0.85))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .frame(width: Self.columnWidth - 10, height: 23)
        .background(shape.fill(Color.white))
        .overlay(shape.strokeBorder(chosen ? FinderStyle.accent : FinderStyle.hair, lineWidth: chosen ? 1.5 : 1))
    }

    /// A desktop's little screen in the map.
    private struct MapTile {
        var apps: [App]
        /// Which of the made-up wallpapers it has.
        var look: Int
        /// 0 while it isn't there, 1 when it is.
        var presence = 1.0
        var shift: CGFloat = 0
        var scale: CGFloat = 1
        var hasCross = false
    }

    private static let apps: [[App]] = [[terminal, safari, photos], [mail], [notes]]
    private static let tile = CGSize(width: 34, height: 21)
    private static let tileGap: CGFloat = 5
    private static let walls: [[Color]] = [
        [Color(red: 0.42, green: 0.36, blue: 0.86), Color(red: 0.95, green: 0.45, blue: 0.55)],
        [Color(red: 0.16, green: 0.66, blue: 0.72), Color(red: 0.72, green: 0.84, blue: 0.40)],
        [Color(white: 0.13), Color(white: 0.38)],
        [Color(red: 0.98, green: 0.70, blue: 0.42), Color(red: 0.96, green: 0.50, blue: 0.62)],
    ]

    private static func tiles(_ apps: [[App]] = apps) -> [MapTile] {
        apps.indices.map { MapTile(apps: apps[$0], look: $0) }
    }

    /// The map of desktops under the columns: a little screen each, with its wallpaper and a small dock of its apps, and
    /// the button that adds one.
    private func mapView(_ tiles: [MapTile], plusLit: Bool = false) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(tiles.indices, id: \.self) { index in
                let tile = tiles[index]
                let size = CGSize(width: Self.tile.width * tile.scale, height: Self.tile.height * tile.scale)
                let shape = RoundedRectangle(cornerRadius: 4 * tile.scale, style: .continuous)
                shape.fill(LinearGradient(colors: Self.walls[tile.look], startPoint: .bottomLeading, endPoint: .topTrailing))
                    .overlay(alignment: .bottom) {
                        if !tile.apps.isEmpty {
                            HStack(spacing: 1.5 * tile.scale) {
                                ForEach(tile.apps.indices, id: \.self) { app in
                                    Image(systemName: tile.apps[app].symbol).font(.system(size: 5 * tile.scale)).foregroundStyle(tile.apps[app].color)
                                        .frame(width: 6 * tile.scale, height: 6 * tile.scale)
                                }
                            }
                            .padding(1.5 * tile.scale)
                            .background(RoundedRectangle(cornerRadius: 2.5 * tile.scale, style: .continuous).fill(Color.white.opacity(0.88)))
                            .padding(.bottom, 2 * tile.scale)
                        }
                    }
                    .overlay { if index == 1 { shape.strokeBorder(FinderStyle.accent, lineWidth: 1.5).padding(-2) } }
                    .overlay(alignment: .topLeading) {
                        if tile.hasCross {
                            Image(systemName: "xmark").font(.system(size: 4.5, weight: .heavy)).foregroundStyle(Color.black.opacity(0.75))
                                .frame(width: 9, height: 9).background(Circle().fill(Color.white)).offset(x: 1.5, y: 1.5)
                        }
                    }
                    .shadow(color: FinderStyle.shadow.opacity(0.22), radius: 2, y: 1)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(0.6 + 0.4 * tile.presence, anchor: .bottom)
                    .opacity(tile.presence)
                    .frame(width: (size.width + Self.tileGap) * tile.presence, alignment: .leading)
                    .offset(x: tile.shift)
                    .zIndex(tile.shift < 0 ? 1 : 0)
            }
            if edits {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(plusLit ? FinderStyle.accentSoft : FinderStyle.shadow.opacity(0.07))
                    .overlay { Image(systemName: "plus").font(.system(size: 7, weight: .bold)).foregroundStyle(plusLit ? FinderStyle.accent : FinderStyle.sub) }
                    .frame(width: 14, height: Self.tile.height)
            }
        }
        .padding(.horizontal, 5)
        .padding(.bottom, 3.5)
        .background(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.8))
                .shadow(color: FinderStyle.shadow.opacity(0.14), radius: 3, y: 2)
                .frame(height: Self.tile.height + 7)
        }
        .frame(width: Self.sheet.width, height: 40, alignment: .bottom)
        .offset(x: Self.sheet.minX, y: Self.sheet.maxY - 42.5)
    }

    private func barButton(_ symbol: String, _ title: LocalizedStringKey, lit: Bool, tint: Color = FinderStyle.accent) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(lit ? Color.white : tint)
            Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(lit ? Color.white : Color.black.opacity(0.85))
        }
        .padding(.horizontal, 7)
        .frame(height: 19)
        .background(Capsule().fill(lit ? tint : Color.clear))
    }

    private func pointer(at point: CGPoint) -> some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.black)
            .shadow(color: .white, radius: 1)
            .offset(x: point.x, y: point.y)
    }

    private func chip(_ text: LocalizedStringKey, on: Bool) -> some View {
        Text(text).font(.system(size: 8, weight: .bold))
            .foregroundStyle(on ? Color.white : FinderStyle.accentDeep)
            .padding(.horizontal, 7).frame(height: 14)
            .background(Capsule().fill(on ? FinderStyle.accent : FinderStyle.accentSoft))
    }
}

/// Lock the Mac's keyboard with the shortcut; an external one goes on typing and unlocks it.
struct KeyboardLockGuide: View {
    let shortcut: String

    var body: some View {
        Guide(scenes: [
            GuideScene("Press \(shortcut): the Mac's own keyboard stops answering.") { t in
                stage(t, locked: t > 0.28, typed: "", macPressed: t > 0.45 && Int(t * 14) % 2 == 0, externalPressed: false,
                      keyDown: t > 0.16 && t < 0.3)
            },
            GuideScene("An external keyboard still types, and the same shortcut unlocks.") { t in
                stage(t, locked: t < 0.74, typed: String("hello".prefix(max(0, min(5, Int((t - 0.1) / 0.1))))), macPressed: false,
                      externalPressed: t > 0.18 && t < 0.62 && Int(t * 20) % 2 == 0, keyDown: t > 0.66 && t < 0.8)
            },
        ])
        .id(shortcut)
    }

    @ViewBuilder
    private func stage(_ t: Double, locked: Bool, typed: String, macPressed: Bool, externalPressed: Bool, keyDown: Bool) -> some View {
        MiniWindow(title: "Notes", width: 200, height: 70, lines: [])
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: typed).font(.system(size: 17, weight: .medium)).padding(14)
            }
            .offset(x: 170, y: 16)
        keyboard(locked: locked, pressed: macPressed).offset(x: 46, y: 100)
        keyboard(locked: false, pressed: externalPressed).offset(x: 310, y: 100)
        Image(systemName: locked ? "lock.fill" : "lock.open.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(locked ? Color.orange : Color.secondary)
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color(nsColor: .textBackgroundColor)).shadow(color: .black.opacity(0.2), radius: 4, y: 2))
            .offset(x: 118, y: 66)
        GuideKey(label: shortcut, down: keyDown).offset(x: 410, y: 40)
    }
    private func keyboard(locked: Bool, pressed: Bool) -> some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<9, id: \.self) { column in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(pressed && row == 1 && column == 4 ? (locked ? Color.orange : Color.accentColor) : Color.primary.opacity(0.14))
                            .frame(width: 16, height: 14)
                    }
                }
            }
        }
        .padding(8)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 4)
        .opacity(locked ? 0.55 : 1)
    }
}

/// An app on the list is left alone; everywhere else the settings apply.
struct ExcludedAppGuide: View {
    var body: some View {
        Guide(scenes: [
            GuideScene("Everywhere else, your settings apply.") { t in
                apps(safari: ramp(t, 0.18, 0.55), game: 0, onGame: false, wheel: t > 0.18 && t < 0.34)
            },
            GuideScene("In a listed app the mouse behaves as macOS defines it.") { t in
                apps(safari: 1, game: t > 0.35 ? 1 : 0, onGame: true, wheel: t > 0.35 && t < 0.45)
            },
        ])
    }

    @ViewBuilder
    private func apps(safari: Double, game: Double, onGame: Bool, wheel: Bool) -> some View {
        MiniWindow(title: "Safari", width: 220, height: 140, lines: longPage, scroll: CGFloat(safari) * 56)
            .offset(x: 34, y: 22)
        MiniWindow(title: "Game", width: 220, height: 140, lines: longPage, scroll: CGFloat(game) * 56)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "hand.raised.fill").font(.system(size: 12)).foregroundStyle(.orange).padding(.horizontal, 10).padding(.top, 3)
            }
            .offset(x: 286, y: 22)
        MiniMouse(lit: wheel ? .wheel : .none)
            .scaleEffect(0.7)
            .offset(x: onGame ? 440 : 188, y: 100)
    }
}

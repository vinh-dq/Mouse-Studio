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

    var body: some View {
        Guide(scenes: tabs ? [windows, browserTabs, close] : [windows, close])
            .id("\(windowsShortcut ?? "")\(tabsShortcut ?? "")\(pictures)\(tabs)")
    }

    private static let apps: [(name: String, symbol: String, color: Color)] = [
        ("Terminal", "terminal", .gray), ("Mail", "envelope.fill", .blue), ("Notes", "note.text", .orange), ("Safari", "safari", .teal),
    ]
    private static let pages: [(name: String, symbol: String, color: Color)] = [
        ("Docs", "doc.text.fill", .blue), ("GitHub", "chevron.left.forwardslash.chevron.right", .gray), ("Calendar", "calendar", .red), ("News", "newspaper.fill", .teal),
    ]

    private var windows: GuideScene {
        let keys = windowsShortcut ?? "⌥⇥"
        let caption: LocalizedStringKey = windowsShortcut == nil
            ? "Set a shortcut such as ⌥⇥ below: it opens every window. Type, then press ↩."
            : "Press \(keys) to see every window. Type a few letters, then ↩."
        return GuideScene(caption) { t in
            jump(t, key: keys, items: Self.apps, word: "mail", pick: 1, before: "Terminal", after: "Mail", onTabs: false)
        }
    }

    private var browserTabs: GuideScene {
        let keys = tabsShortcut ?? "⇥"
        let caption: LocalizedStringKey = tabsShortcut == nil
            ? "Press ⇥ in the list for browser tabs: find a page and go straight to it."
            : "Press \(keys) for browser tabs: find a page and go straight to it."
        return GuideScene(caption) { t in
            jump(t, key: keys, items: Self.pages, word: "git", pick: 1, before: "Docs", after: "GitHub", onTabs: true)
        }
    }

    private var close: GuideScene {
        GuideScene("In the list, ⌘W closes what you no longer need.") { t in
            let gone = ramp(t, 0.45, 0.62)
            panel {
                HStack(spacing: 9) {
                    ForEach(0..<Self.apps.count, id: \.self) { index in
                        card(Self.apps[index], picked: index == 2 && t < 0.5 || index == 3 && t >= 0.62)
                            .opacity(index == 2 ? 1 - gone : 1)
                            .frame(width: index == 2 ? 74 * (1 - gone) : 74)
                    }
                }
            }
            .offset(y: 46)
            GuideKey(label: "⌘W", down: t > 0.38 && t < 0.52).offset(x: 22, y: 140)
        }
    }

    /// Shortcut, the list opens, letters are typed, ↩, and the chosen one is in front.
    @ViewBuilder
    private func jump(_ t: Double, key: String, items: [(name: String, symbol: String, color: Color)], word: String, pick: Int,
                      before: String, after: String, onTabs: Bool) -> some View {
        let count = t < 0.3 ? 0 : min(word.count, Int((t - 0.3) / 0.06) + 1)
        let typed = String(word.prefix(count))
        MiniWindow(title: t < 0.72 ? before : after, width: 330, height: 140, lines: [0.7, 0.5, 0.8, 0.45, 0.6])
            .offset(x: 105, y: 22)
        panel {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass").font(.system(size: 9)).foregroundStyle(.secondary)
                        Text(verbatim: typed).font(.system(size: 11))
                        Capsule().fill(Color.accentColor).frame(width: 1.5, height: 12)
                    }
                    .padding(.horizontal, 8).frame(width: 130, height: 22, alignment: .leading)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    chip("Windows", on: !onTabs)
                    if tabs { chip("Tabs", on: onTabs) }
                }
                HStack(spacing: 9) {
                    ForEach(0..<items.count, id: \.self) { index in
                        card(items[index], picked: index == (typed.isEmpty ? 0 : pick))
                            .opacity(!typed.isEmpty && index != pick ? 0.35 : 1)
                    }
                }
            }
        }
        .offset(y: 30)
        .opacity(shown(t, 0.14, 0.68))
        GuideKey(label: key, down: t > 0.06 && t < 0.18).offset(x: 22, y: 140)
        GuideKey(label: "↩", down: t > 0.62 && t < 0.72).offset(x: 480, y: 140).opacity(shown(t, 0.54, 0.8))
    }

    private func panel<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        content()
            .padding(11)
            .modifier(GuidePanel())
            .fixedSize()
            .frame(width: canvas.width)
    }

    private func card(_ item: (name: String, symbol: String, color: Color), picked: Bool) -> some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(item.color.opacity(pictures ? 0.28 : 0.08))
                Image(systemName: item.symbol).font(.system(size: 17)).foregroundStyle(item.color)
            }
            .frame(height: 42)
            Text(verbatim: item.name).font(.system(size: 9, weight: .medium)).lineLimit(1)
        }
        .padding(5)
        .frame(width: 74)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.accentColor, lineWidth: picked ? 1.6 : 0).padding(-2.5))
    }

    private func chip(_ text: LocalizedStringKey, on: Bool) -> some View {
        Text(text).font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : Color.primary)
            .padding(.horizontal, 9).frame(height: 20)
            .background(Capsule().fill(on ? Color.primary.opacity(0.72) : Color.primary.opacity(0.07)))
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

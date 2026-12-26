import AppKit
import SwiftUI

/// What can be done to a window from its card, in the order of the panel's tiles (three to a row).
enum CardAction: CaseIterable {
    case go, minimize, hide, close, closeOthers, quit

    /// The same app's other windows in the list, which "Close others" closes.
    static func others(of item: WindowItem, in items: [WindowItem]) -> [WindowItem] {
        items.filter { $0.pid == item.pid && $0.id != item.id }
    }

    func isAvailable(for item: WindowItem, among items: [WindowItem]) -> Bool {
        switch self {
        case .go, .close, .quit: true
        case .minimize: !item.isMinimized
        case .hide: !item.isAppHidden
        case .closeOthers: !Self.others(of: item, in: items).isEmpty
        }
    }

    /// Whether it asks to be chosen twice, as it takes more than the one window with it.
    func needsConfirming(for item: WindowItem, among items: [WindowItem]) -> Bool {
        switch self {
        case .closeOthers: true
        case .quit: !Self.others(of: item, in: items).isEmpty
        default: false
        }
    }

    var symbol: String {
        switch self {
        case .go: "arrow.up.forward"
        case .minimize: "minus"
        case .hide: "eye.slash"
        case .close: "xmark"
        case .closeOthers: "square.stack.3d.up.slash"
        case .quit: "power"
        }
    }

    var tint: Color {
        switch self {
        case .go: Color(nsColor: .systemBlue)
        case .minimize: Color(nsColor: .systemYellow)
        case .hide: Color(nsColor: .systemIndigo)
        case .close: Color(nsColor: .systemOrange)
        case .closeOthers: Color(nsColor: .systemPink)
        case .quit: Color(nsColor: .systemRed)
        }
    }

    var title: String {
        switch self {
        case .go: String(localized: "Go to")
        case .minimize: String(localized: "Minimize")
        case .hide: String(localized: "Hide app")
        case .close: String(localized: "Close window")
        case .closeOthers: String(localized: "Close others")
        case .quit: String(localized: "Quit app")
        }
    }

    var shortcut: String? {
        switch self {
        case .go: "↩"
        case .minimize: "⌘M"
        case .hide: "⌘H"
        case .close: "⌘W"
        case .closeOthers: nil
        case .quit: "⌘Q"
        }
    }
}

/// The open panel: the window it is for, where that window's card is, and which tile the keyboard is on.
struct CardActionPanelState: Equatable {
    var itemID: String
    var anchor: CGRect
    var focus = CardAction.go
    /// Chosen once, waiting to be chosen again.
    var armed: CardAction?

    static let size = CGSize(width: 234, height: 150)

    /// Over the card, kept inside the view.
    static func position(for anchor: CGRect, in bounds: CGSize) -> CGPoint {
        func clamp(_ value: CGFloat, _ half: CGFloat, _ length: CGFloat) -> CGFloat {
            length <= 2 * half + 12 ? length / 2 : min(max(value, half + 6), length - half - 6)
        }
        return CGPoint(x: clamp(anchor.midX, size.width / 2, bounds.width), y: clamp(anchor.midY, size.height / 2, bounds.height))
    }
}

/// The panel that opens on a right-click: the window at the top, its actions as coloured tiles below.
struct CardActionPanel: View {
    let item: WindowItem
    let items: [WindowItem]
    let state: CardActionPanelState
    let choose: (CardAction) -> Void
    /// The pointer and the arrow keys move the one highlight, so ↩ always does what is lit.
    let point: (CardAction) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                AppIconView(icon: item.icon, size: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    Text(item.subtitle).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(CardAction.allCases, id: \.self) { action in
                    ActionTile(
                        action: action, isEnabled: action.isAvailable(for: item, among: items),
                        isFocused: state.focus == action, isArmed: state.armed == action,
                        count: action == .closeOthers ? CardAction.others(of: item, in: items).count : 0,
                        point: { point(action) }, choose: { choose(action) }
                    )
                }
            }
        }
        .padding(9)
        .frame(width: CardActionPanelState.size.width, height: CardActionPanelState.size.height)
        .background(shape.fill(Color.white.opacity(0.9)))
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(FinderStyle.rim(), lineWidth: 1))
        .shadow(color: FinderStyle.shadow.opacity(0.28), radius: 16, y: 8)
        // A click on the panel itself is not a click beside it.
        .contentShape(shape)
        .onTapGesture {}
    }
}

private struct ActionTile: View {
    let action: CardAction
    let isEnabled: Bool
    let isFocused: Bool
    let isArmed: Bool
    let count: Int
    let point: () -> Void
    let choose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let lit = isEnabled && (isFocused || isArmed)
        VStack(spacing: 3) {
            Image(systemName: isArmed ? "checkmark" : action.symbol)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(lit ? Color.white : action.tint)
                .frame(width: 26, height: 26)
                .background(Circle().fill(lit ? action.tint : action.tint.opacity(0.14)))
                .overlay(alignment: .topTrailing) {
                    if count > 0 && !isArmed {
                        Text("\(count)").font(.system(size: 9, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                            .padding(.horizontal, 4).frame(minWidth: 15, minHeight: 15)
                            .background(Capsule().fill(action.tint)).offset(x: 5, y: -3)
                    }
                }
            Text(isArmed ? String(localized: "Click again") : action.title)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .help(action.shortcut ?? "")
        .background(shape.fill(lit ? action.tint.opacity(0.13) : Color.primary.opacity(0.035)))
        .overlay(shape.strokeBorder(lit ? action.tint.opacity(0.5) : Color.clear, lineWidth: 1.5))
        .scaleEffect(lit ? 1.04 : 1)
        .opacity(isEnabled ? 1 : 0.32)
        .contentShape(shape)
        .onContinuousHover { phase in if case .active = phase, isEnabled, !isFocused { point() } }
        .onTapGesture { if isEnabled { choose() } }
        .animation(.snappy(duration: 0.14), value: lit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isArmed ? String(localized: "Click again") : action.title)
        .accessibilityAddTraits(.isButton)
    }
}

/// The panel over the desktops, with the rest faded; a click beside it puts it away.
struct CardActionLayer: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let state = model.actionPanel, let item = model.windowItems.first(where: { $0.id == state.itemID }) {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color(red: 0.1, green: 0.12, blue: 0.2).opacity(0.13))
                        .padding(.horizontal, FinderMetrics.bodyPadding - 4)
                        .contentShape(Rectangle())
                        .onTapGesture { model.closeActions() }
                        .transition(.opacity)
                    CardActionPanel(item: item, items: model.windowItems, state: state,
                                    choose: { model.choose($0) }, point: { model.pointAtAction($0) })
                        .position(CardActionPanelState.position(for: state.anchor, in: proxy.size))
                        .transition(.scale(scale: 0.86).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.24, bounce: 0.28), value: model.actionPanel?.itemID)
        }
        .allowsHitTesting(model.actionPanel != nil)
    }
}

/// Hears a right-click (or a Control-click) on what it covers, and nothing else: every other click goes through.
struct RightClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.action = action
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        var action: (() -> Void)?

        private static func isAsking(_ event: NSEvent?) -> Bool {
            guard let event else { return false }
            return event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            Self.isAsking(NSApp.currentEvent) ? super.hitTest(point) : nil
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func rightMouseDown(with event: NSEvent) { action?() }
        override func mouseDown(with event: NSEvent) { if Self.isAsking(event) { action?() } }
    }
}

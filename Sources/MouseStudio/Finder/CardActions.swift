import AppKit
import SwiftUI

/// What can be done to a window from its card.
enum CardAction: CaseIterable {
    case go, minimize, hide, close, closeOthers, quit

    /// The ones on the bar, left to right. Going to the window has no button: a click on the card (or ↩) does that.
    static let tiles: [CardAction] = [.minimize, .hide, .close, .closeOthers, .quit]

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
        case .closeOthers, .quit: Color(red: 0.89, green: 0.24, blue: 0.22)
        default: FinderStyle.accent
        }
    }

    var title: String {
        switch self {
        case .go: String(localized: "Go to")
        case .minimize: String(localized: "Minimize")
        case .hide: String(localized: "Hide")
        case .close: String(localized: "Close")
        case .closeOthers: String(localized: "Close others")
        case .quit: String(localized: "Quit app")
        }
    }

    /// What a second click will do, in full.
    func confirmation(others count: Int) -> String {
        switch self {
        case .closeOthers: String(localized: "Click again: close \(count)")
        default: String(localized: "Quit the app?")
        }
    }

    /// The whole of what it does, for a resting pointer.
    var help: String {
        let name = switch self {
        case .go: String(localized: "Go to")
        case .minimize: String(localized: "Minimize")
        case .hide: String(localized: "Hide app")
        case .close: String(localized: "Close window")
        case .closeOthers: String(localized: "Close others")
        case .quit: String(localized: "Quit app")
        }
        return shortcut.map { "\(name)  \($0)" } ?? name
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

/// The open bar: the window it is for, where that window's card is, and which button is lit. With none lit (`go`, which
/// has no button) ↩ goes to the window.
struct CardActionPanelState: Equatable {
    var itemID: String
    var anchor: CGRect
    var focus = CardAction.go
    /// Chosen once, waiting to be chosen again.
    var armed: CardAction?

    /// About how much room the bar takes, to keep it inside the view.
    static let size = CGSize(width: 440, height: 34)

    /// Just under the card, or over it when there is no room below: never on the card itself, where the pointer that
    /// asked for the bar is resting and the next click or ↩ would hit a button unread. Kept inside the view.
    static func position(for anchor: CGRect, in bounds: CGSize) -> CGPoint {
        func clamp(_ value: CGFloat, _ half: CGFloat, _ length: CGFloat) -> CGFloat {
            length <= 2 * half + 12 ? length / 2 : min(max(value, half + 6), length - half - 6)
        }
        let below = anchor.maxY + 6 + size.height / 2
        let y = below + size.height / 2 <= bounds.height ? below : anchor.minY - 6 - size.height / 2
        return CGPoint(x: clamp(anchor.midX, size.width / 2, bounds.width), y: clamp(y, size.height / 2, bounds.height))
    }
}

/// The bar that opens on a right-click, over the card: one row of actions.
struct CardActionPanel: View {
    let item: WindowItem
    let items: [WindowItem]
    let state: CardActionPanelState
    let choose: (CardAction) -> Void
    /// The pointer and the arrow keys move the one highlight, so ↩ always does what is lit.
    let point: (CardAction) -> Void
    let leave: (CardAction) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(CardAction.tiles, id: \.self) { action in
                ActionTile(
                    action: action, isEnabled: action.isAvailable(for: item, among: items),
                    isFocused: state.focus == action, isArmed: state.armed == action,
                    count: action == .closeOthers ? CardAction.others(of: item, in: items).count : 0,
                    app: item.appName,
                    point: { point(action) }, leave: { leave(action) }, choose: { choose(action) }
                )
            }
        }
        .padding(4)
        .softShadow(cornerRadius: 17, blur: 12, y: 6, color: FinderStyle.shadow.opacity(0.3))
        .background(Capsule().fill(Color.white))
        .fixedSize()
        // A click on the bar itself is not a click beside it.
        .contentShape(Capsule())
        .onTapGesture {}
    }
}

private struct ActionTile: View {
    let action: CardAction
    let isEnabled: Bool
    let isFocused: Bool
    let isArmed: Bool
    let count: Int
    let app: String
    let point: () -> Void
    let leave: () -> Void
    let choose: () -> Void

    var body: some View {
        let lit = isEnabled && (isFocused || isArmed)
        HStack(spacing: 4) {
            Image(systemName: isArmed ? "checkmark" : action.symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(lit ? Color.white : action.tint)
                .frame(width: 12)
            Text(isArmed ? action.confirmation(others: count) : action.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(lit ? Color.white : (action.tint == FinderStyle.accent ? Color.primary : action.tint))
                .lineLimit(1)
            if count > 0 && !isArmed {
                Text("\(count)").font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(lit ? Color.white : action.tint)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Capsule().fill(lit ? action.tint : Color.clear))
        .opacity(isEnabled ? 1 : 0.32)
        .contentShape(Capsule())
        .help(action == .closeOthers ? String(localized: "Close the other \(count) windows of \(app)") : action.help)
        .onContinuousHover { phase in
            switch phase {
            case .active: if isEnabled, !isFocused { point() }
            case .ended: leave()
            }
        }
        .onTapGesture { if isEnabled { choose() } }
        .animation(.easeOut(duration: 0.12), value: lit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isArmed ? action.confirmation(others: count) : action.title)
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
                    Rectangle()
                        .fill(Color(red: 0.1, green: 0.12, blue: 0.2).opacity(0.11))
                        .contentShape(Rectangle())
                        .onTapGesture { model.closeActions() }
                        .transition(.opacity)
                    CardActionPanel(item: item, items: model.windowItems, state: state,
                                    choose: { model.choose($0) }, point: { model.pointerMovedOverActions($0) }, leave: { model.leaveAction($0) })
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

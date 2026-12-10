import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case general, buttons, scrolling, windows, keyboard, apps, devices, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .buttons: String(localized: "Buttons")
        case .scrolling: String(localized: "Scrolling")
        case .windows: String(localized: "Windows")
        case .keyboard: String(localized: "Keyboard")
        case .apps: String(localized: "Apps")
        case .devices: String(localized: "Devices")
        case .about: String(localized: "About")
        }
    }

    /// The colour of the tab's tile in the sidebar, as in System Settings.
    var tint: Color {
        switch self {
        case .general: .gray
        case .buttons: .blue
        case .scrolling: .teal
        case .windows: .indigo
        case .keyboard: .orange
        case .apps: .pink
        case .devices: .green
        case .about: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .buttons: "computermouse"
        case .scrolling: "arrow.up.and.down.and.arrow.left.and.right"
        case .windows: "macwindow.on.rectangle"
        case .keyboard: "keyboard"
        case .apps: "square.dashed.inset.filled"
        case .devices: "computermouse.fill"
        case .about: "info.circle"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    /// The last tab is remembered between launches.
    @AppStorage("selectedTab") private var selectedTab = AppTab.buttons.rawValue
    @Namespace private var selectionSpace

    private var tab: AppTab { AppTab(rawValue: selectedTab) ?? .buttons }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Sidebar(selection: Binding(get: { tab }, set: { selectedTab = $0.rawValue }))
                .frame(width: 208)
                .padding(.leading, 10)
                .padding(.bottom, 10)

            VStack(spacing: 0) {
                Group {
                    switch tab {
                    case .general: GeneralView()
                    case .buttons: ButtonsView()
                    case .scrolling: ScrollingView()
                    case .windows: WindowsView()
                    case .keyboard: KeyboardView()
                    case .apps: AppsView()
                    case .devices: DevicesView()
                    case .about: AboutView()
                    }
                }
                if let issue = model.issue {
                    IssueBar(message: issue) { model.issue = nil }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 840, minHeight: 540)
        .background { WindowBackdrop() }
        .navigationTitle(tab.title)
    }
}

/// A quiet, neutral backdrop (a hint lighter at the top) so the glass and the cards float on it, with no colour cast.
private struct WindowBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(nsColor: .windowBackgroundColor), Color(nsColor: .underPageBackgroundColor).opacity(0.55)],
                startPoint: .top, endPoint: .bottom)
            // A faint cool-blue light from the upper left, only blue, so the glass has something soft to catch.
            RadialGradient(colors: [Color.accentColor.opacity(0.06), .clear], center: .topLeading, startRadius: 0, endRadius: 480)
        }
        .ignoresSafeArea()
    }
}

/// A floating panel of Liquid Glass (a blurred material before macOS 26) holding the list of tabs.
private struct Sidebar: View {
    @Binding var selection: AppTab
    @Namespace private var highlight

    var body: some View {
        VStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in
                SidebarRow(tab: tab, isSelected: selection == tab, highlight: highlight) {
                    withAnimation(.smooth(duration: 0.28)) { selection = tab }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(GlassPanel(cornerRadius: 30))
    }
}

private struct SidebarRow: View {
    let tab: AppTab
    let isSelected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @LocalState private var isHovering = false

    private static let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconTile(symbol: tab.symbol, tint: tab.tint, size: 24)
                Text(tab.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background {
                if isSelected {
                    SelectionPill(shape: Self.shape)
                        .matchedGeometryEffect(id: "selection", in: highlight)
                } else if isHovering {
                    Self.shape.fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The active item: a small button that looks like glass (light at the top, light blue below, a bright edge) with a soft blue
/// glow under it. It is drawn with plain shapes: a second glass layer inside the glass panel is avoided on purpose.
private struct SelectionPill: View {
    let shape: RoundedRectangle

    var body: some View {
        ZStack {
            shape.fill(Color.accentColor.opacity(0.20))
                .blur(radius: 8)
                .offset(y: 4)
                .padding(.horizontal, 6)
            shape.fill(LinearGradient(
                colors: [Color.white.opacity(0.94), Color.accentColor.opacity(0.09)],
                startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(
                LinearGradient(colors: [Color.white, Color.accentColor.opacity(0.18)], startPoint: .top, endPoint: .bottom),
                lineWidth: 0.9)
        }
    }
}

private struct GlassPanel: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            // The glass is only the layer behind, so the coloured icons in front stay as they are.
            content.background { Color.clear.glassEffect(.regular, in: shape) }
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
        }
    }
}

private struct IssueBar: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            Button("Dismiss", action: dismiss)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

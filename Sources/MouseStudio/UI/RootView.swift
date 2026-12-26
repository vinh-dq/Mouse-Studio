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

    private var tab: AppTab { AppTab(rawValue: selectedTab) ?? .buttons }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Sidebar(selection: Binding(get: { tab }, set: { selectedTab = $0.rawValue }))
                .frame(width: 196)
                .background { Color.primary.opacity(0.045).ignoresSafeArea() }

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

/// A quiet off-white (or dark) sheet the white cards sit on.
private struct WindowBackdrop: View {
    var body: some View {
        Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
    }
}

/// The list of pages, in groups.
private struct Sidebar: View {
    @Binding var selection: AppTab

    private static let groups: [(title: LocalizedStringKey?, tabs: [AppTab])] = [
        (nil, [.general]),
        ("Mouse", [.buttons, .scrolling, .apps, .devices]),
        ("Windows and keys", [.windows, .keyboard]),
        ("Other", [.about]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { _, group in
                if let title = group.title {
                    Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.leading, 10).padding(.top, 14).padding(.bottom, 4)
                }
                ForEach(group.tabs) { tab in
                    SidebarRow(tab: tab, isSelected: selection == tab) { selection = tab }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct SidebarRow: View {
    let tab: AppTab
    let isSelected: Bool
    let action: () -> Void
    @LocalState private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 20)
                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background {
                if isSelected {
                    shape.fill(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.95))
                        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                } else if isHovering {
                    shape.fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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

import SwiftUI

/// What the cards need to know, worked out once for all of them.
private struct CardContext {
    let query: String
    /// Ids the typed text lists; nil while nothing is typed (then nothing is faded).
    let matched: Set<String>?
    let selectedID: String?
    /// The window you came from, when listing windows.
    let currentID: String?
    let thumbnails: [String: NSImage]
    let favicons: [String: NSImage]
    let showsPictures: Bool
    let hover: (WindowItem) -> Void
    let tap: (WindowItem) -> Void

    func isDimmed(_ item: WindowItem) -> Bool { matched.map { !$0.contains(item.id) } ?? false }
}

/// Every window (or tab) at once, desktop below desktop from the top, as cards. What the typed text doesn't list fades,
/// so the whole picture stays in view; the chips above jump to a desktop.
struct UnifiedBody: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        let context = CardContext(
            query: model.query,
            matched: model.hasTypedText ? Set(model.results.map(\.id)) : nil,
            selectedID: model.selected?.id,
            currentID: model.mode == .windows ? model.windowItems.first?.id : nil,
            thumbnails: model.thumbnails,
            favicons: model.favicons,
            showsPictures: model.showsPictures,
            hover: { [model] in model.hover($0) },
            tap: { [model] in model.onCommitItem?($0) }
        )
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !model.overview.isFlat {
                    DesktopRail(
                        overview: model.overview,
                        selectedID: context.selectedID,
                        select: { id in withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .top) } }
                    )
                    Divider().opacity(0.2)
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.hasTypedText, model.results.isEmpty { NoMatchRow(model: model) }
                        ForEach(model.overview.rows) { row in
                            if let name = row.name {
                                Label(name, systemImage: "display")
                                    .font(.system(size: 11, weight: .bold))
                                    .textCase(.uppercase)
                                    .foregroundStyle(.secondary)
                                    .frame(height: FinderMetrics.displayLabel, alignment: .bottom)
                                    .padding(.horizontal, 2)
                            }
                            ForEach(row.columns) { column in
                                DesktopSection(
                                    column: column, mode: model.mode, isFlat: model.overview.isFlat,
                                    columns: model.columns, context: context
                                )
                            }
                        }
                    }
                    .padding(.horizontal, FinderMetrics.bodyPadding)
                    .padding(.bottom, 14)
                }
                .onChange(of: context.selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id) }
                }
                .onAppear {
                    guard let id = context.selectedID else { return }
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }
}

private struct NoMatchRow: View {
    @ObservedObject var model: FinderModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.magnifyingglass").foregroundStyle(.secondary)
            Text(model.mode == .tabs ? "No tab matches “\(model.query)”" : "No window matches “\(model.query)”")
                .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
    }
}

/// The mini map: a chip for each desktop, with the colours of the apps on it and how many windows it holds.
private struct DesktopRail: View {
    let overview: DesktopOverview
    let selectedID: String?
    let select: (String) -> Void

    var body: some View {
        let current = overview.rows.flatMap(\.columns).first { column in column.groups.contains { $0.items.contains { $0.id == selectedID } } }?.id
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(overview.rows) { row in
                    if let name = row.name {
                        Text(name).font(.system(size: 10.5, weight: .bold)).textCase(.uppercase).foregroundStyle(.secondary).padding(.leading, 6)
                    }
                    ForEach(row.columns) { column in
                        Chip(column: column, isCurrent: column.id == current) { select(column.id) }
                    }
                }
            }
            .padding(.horizontal, FinderMetrics.bodyPadding)
        }
        .frame(height: FinderMetrics.railHeight)
    }
}

private struct Chip: View {
    let column: DesktopOverview.Column
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                Text(column.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                HStack(spacing: -3) {
                    ForEach(Array(column.groups.prefix(4).enumerated()), id: \.offset) { _, group in
                        Circle().fill(AppTint.color(for: group.items[0])).frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    }
                }
                Text("\(column.count)").font(.system(size: 11)).foregroundStyle(.secondary)
                if column.isHere { Circle().fill(Color(nsColor: .systemYellow)).frame(width: 7, height: 7) }
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(shape.fill(isCurrent ? Color.primary.opacity(0.10) : Color.primary.opacity(0.05)))
            .overlay(shape.strokeBorder(isCurrent ? Color.accentColor : .clear, lineWidth: 1.5))
            .opacity(column.count == 0 ? 0.5 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

/// One desktop: its title, then its windows as cards (or its browser windows holding their tabs).
private struct DesktopSection: View {
    let column: DesktopOverview.Column
    let mode: FinderMode
    let isFlat: Bool
    let columns: Int
    let context: CardContext

    var body: some View {
        let listed = context.matched.map { matched in column.groups.reduce(0) { $0 + $1.items.filter { matched.contains($0.id) }.count } }
        // With text typed, a desktop with nothing listed shrinks to its title.
        let collapsed = listed == 0 && column.count > 0
        VStack(alignment: .leading, spacing: 8) {
            if !isFlat { header(listed: listed).id(column.id) }
            if !collapsed {
                if column.groups.isEmpty {
                    Text("Empty").font(.system(size: 12)).foregroundStyle(.tertiary).padding(.horizontal, 6).padding(.bottom, 8)
                } else if mode == .windows {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: FinderMetrics.cardGap), count: columns),
                        spacing: FinderMetrics.cardGap
                    ) {
                        ForEach(column.groups.flatMap(\.items)) { item in
                            WindowCardView(
                                item: item, query: context.query, image: context.thumbnails[item.id], showsPicture: context.showsPictures,
                                isDimmed: context.isDimmed(item), isSelected: context.selectedID == item.id,
                                isCurrent: context.currentID == item.id, hover: context.hover, tap: context.tap
                            )
                            .equatable()
                            .id(item.id)
                        }
                    }
                    .padding(.bottom, FinderMetrics.sectionGap)
                } else {
                    ForEach(column.groups) { group in TabGroupView(group: group, context: context) }
                }
            }
        }
        .opacity(collapsed ? 0.5 : 1)
    }

    private func header(listed: Int?) -> some View {
        HStack(spacing: 10) {
            Text(column.title).font(.system(size: 15, weight: .bold))
            if column.isHere {
                Tag(text: String(localized: "You are here"), emphasized: true)
            } else if column.isShown {
                Tag(text: String(localized: "On screen"), emphasized: false)
            }
            Text(mode == .windows ? String(localized: "\(column.count) windows") : String(localized: "\(column.count) tabs"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if let listed, column.count > 0 {
                Text("· " + String(localized: "\(listed) match")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
        }
        .frame(height: FinderMetrics.sectionHeader, alignment: .bottom)
        .padding(.bottom, 6)
    }
}

private struct Tag: View {
    let text: String
    let emphasized: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .foregroundStyle(emphasized ? Color(red: 0.25, green: 0.18, blue: 0) : .secondary)
            .background(Capsule().fill(emphasized ? Color(nsColor: .systemYellow) : Color.primary.opacity(0.1)))
    }
}


/// A window: its picture, then its name over up to two lines and the app.
private struct WindowCardView: View, Equatable {
    let item: WindowItem
    let query: String
    let image: NSImage?
    let showsPicture: Bool
    let isDimmed: Bool
    let isSelected: Bool
    let isCurrent: Bool
    let hover: (WindowItem) -> Void
    let tap: (WindowItem) -> Void

    static func == (a: WindowCardView, b: WindowCardView) -> Bool {
        a.item.id == b.item.id && a.item.title == b.item.title && a.query == b.query && a.image === b.image
            && a.isDimmed == b.isDimmed && a.isSelected == b.isSelected && a.isCurrent == b.isCurrent
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            Thumbnail(item: item, image: image, showsPicture: showsPicture)
                .aspectRatio(1.6, contentMode: .fit)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .systemYellow), lineWidth: 2.5)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(isDimmed ? AttributedString(item.title) : Highlight.title(item.title, query: query))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                Text(item.appName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: FinderMetrics.cardTitleHeight - 4, alignment: .topLeading)
        }
        .padding(FinderMetrics.cardPadding)
        .background(shape.fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
        .overlay(shape.strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 2.5 : 0.5))
        .contentShape(shape)
        .opacity(isDimmed ? 0.22 : 1)
        .onContinuousHover { phase in
            if case .active = phase, !isDimmed { hover(item) }
        }
        .onTapGesture { tap(item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One browser window: its tabs as small cards, three to a row.
private struct TabGroupView: View {
    let group: DesktopOverview.Group
    let context: CardContext

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let tint = AppTint.color(for: group.items[0])
        VStack(alignment: .leading, spacing: FinderMetrics.tabGap) {
            // The window by its title first, as that is what tells one browser window from another.
            HStack(spacing: 8) {
                AppIconView(icon: group.icon)
                Text(group.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                if let name = group.name {
                    Text(name)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tint.opacity(0.22)))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text([group.subtitle, String(localized: "\(group.items.count) tabs")].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .frame(height: FinderMetrics.tabGroupHeader - 6)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: FinderMetrics.tabGap), count: FinderMetrics.tabColumns),
                spacing: FinderMetrics.tabGap
            ) {
                ForEach(group.items) { item in
                    TabCardView(
                        item: item, query: context.query, favicon: item.tab.flatMap { $0.isPrivate ? nil : context.favicons[$0.host] },
                        isDimmed: context.isDimmed(item), isSelected: context.selectedID == item.id,
                        hover: context.hover, tap: context.tap
                    )
                    .equatable()
                    .id(item.id)
                }
            }
        }
        .padding(FinderMetrics.tabGroupPadding)
        .background(shape.fill(tint.opacity(0.08)))
        .overlay(shape.strokeBorder(tint.opacity(0.4), lineWidth: 1))
        .padding(.bottom, FinderMetrics.cardGap)
    }
}

private struct TabCardView: View, Equatable {
    let item: WindowItem
    let query: String
    /// The website's logo, once it is known; until then the tile shows its letter.
    let favicon: NSImage?
    let isDimmed: Bool
    let isSelected: Bool
    let hover: (WindowItem) -> Void
    let tap: (WindowItem) -> Void

    static func == (a: TabCardView, b: TabCardView) -> Bool {
        a.item.id == b.item.id && a.item.title == b.item.title && a.query == b.query && a.favicon === b.favicon
            && a.isDimmed == b.isDimmed && a.isSelected == b.isSelected
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let tab = item.tab
        HStack(spacing: 10) {
            SiteTile(host: tab?.host ?? "", size: 32, isPrivate: tab?.isPrivate == true, image: favicon)
            VStack(alignment: .leading, spacing: 1) {
                Text(isDimmed ? AttributedString(item.title) : Highlight.title(item.title, query: query))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                Text(tab?.host.isEmpty == false ? tab?.host ?? "" : item.appName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if tab?.isActive == true { Circle().fill(Color.accentColor).frame(width: 7, height: 7) }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: FinderMetrics.tabHeight)
        .background(shape.fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
        .overlay(shape.strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 2.5 : 0.5))
        .contentShape(shape)
        .opacity(isDimmed ? 0.22 : 1)
        .onContinuousHover { phase in
            if case .active = phase, !isDimmed { hover(item) }
        }
        .onTapGesture { tap(item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What the chosen window or tab is, in full: always visible, so no popup is needed to read a long name.
struct SelectionInfoBar: View {
    let item: WindowItem

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let icon = item.icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, FinderMetrics.bodyPadding + 2)
        .frame(height: FinderMetrics.infoHeight)
    }

    private var detail: String {
        guard let tab = item.tab else { return item.subtitle }
        var parts = [tab.address.isEmpty ? item.appName : tab.address, item.appName]
        if tab.windowCount > 1 { parts.append(String(localized: "Window \(tab.windowNumber)")) }
        if let place = item.place { parts.append(place) }
        return parts.joined(separator: " · ")
    }
}

struct AppIconView: View {
    let icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: 16, height: 16)
    }
}

/// The colour an app is known by: the average of its icon, favouring the saturated parts.
@MainActor
enum AppTint {
    private static var cache: [String: Color] = [:]

    static func color(for item: WindowItem) -> Color {
        let key = item.bundleID ?? item.appName
        if let cached = cache[key] { return cached }
        let color = item.icon.flatMap(average) ?? .accentColor
        cache[key] = color
        return color
    }

    private static func average(_ icon: NSImage) -> Color? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // Asked for at its small size, so the icon's small picture is read, not its largest.
            var rect = CGRect(x: 0, y: 0, width: side, height: side)
            guard let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var red = 0.0, green = 0.0, blue = 0.0, weight = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = Double(pixels[index]) / 255 / alpha, g = Double(pixels[index + 1]) / 255 / alpha, b = Double(pixels[index + 2]) / 255 / alpha
            let saturation = (max(r, g, b) - min(r, g, b))
            let w = alpha * (0.05 + saturation * saturation)
            red += r * w; green += g * w; blue += b * w; weight += w
        }
        guard weight > 0 else { return nil }
        return Color(red: min(1, red / weight), green: min(1, green / weight), blue: min(1, blue / weight))
    }
}

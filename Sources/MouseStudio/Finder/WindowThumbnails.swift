import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Pictures of windows, taken only while the list is open. Needs the Screen Recording permission.
@MainActor
final class WindowThumbnailer {
    static var hasAccess: Bool { FinderDemo.isActive || CGPreflightScreenCaptureAccess() }

    static func requestAccess() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private var windows: [CGWindowID: SCWindow] = [:]

    /// Learns which windows can be captured. Call once when the list opens.
    func prepare() async {
        guard Self.hasAccess,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
        windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Each desktop's wallpaper, `width` points wide, by its space's id. macOS keeps a window with the wallpaper on every
    /// desktop, those out of sight included. A desktop whose window isn't found is left out.
    func wallpapers(width: CGFloat) async -> [Int: NSImage] {
        guard Self.hasAccess, let connection = SkyLight.mainConnection?(), let spacesOf = SkyLight.copySpacesForWindows,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var spaces: [CGWindowID: Int] = [:]
        for info in list {
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  Self.isWallpaper(name: info[kCGWindowName as String] as? String, layer: info[kCGWindowLayer as String] as? Int),
                  let on = spacesOf(connection, 7, [Int(id)] as CFArray)?.takeRetainedValue() as? [Int], on.count == 1 else { continue }
            spaces[id] = on[0]
        }
        guard !spaces.isEmpty,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return [:] }
        var result: [Int: NSImage] = [:]
        for window in content.windows {
            guard let space = spaces[window.windowID], !Task.isCancelled else { continue }
            if let image = await picture(of: window, width: width) { result[space] = image }
        }
        return result
    }

    /// The window that shows a desktop's wallpaper, going by its name and its place under everything else.
    nonisolated static func isWallpaper(name: String?, layer: Int?) -> Bool {
        guard let name, let layer, layer < -2_000_000_000 else { return false }
        return name.hasPrefix("Wallpaper") || name.hasPrefix("Desktop Picture")
    }

    /// A picture of the window no wider than `width` points (twice that many pixels), or nil when it can't be captured.
    func image(of windowID: CGWindowID, width: CGFloat) async -> NSImage? {
        guard let window = windows[windowID] else { return nil }
        return await picture(of: window, width: width)
    }

    private func picture(of window: SCWindow, width: CGFloat) async -> NSImage? {
        guard window.frame.width > 1, window.frame.height > 1 else { return nil }
        let scale = min(1, width * 2 / window.frame.width)
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(window.frame.width * scale))
        configuration.height = max(1, Int(window.frame.height * scale))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: window)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
    }
}

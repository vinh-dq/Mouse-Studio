import AppKit
import ScreenCaptureKit

/// A still picture of the screen, held over it while a window is taken to another desktop, so that the desktops
/// changing underneath are not seen. It lies under the Find Windows list and over everything else.
/// Needs Screen Recording; without it nothing is covered and the desktops are seen to slide.
@MainActor
final class ScreenCurtain {
    static let shared = ScreenCurtain()

    /// However a move ends, the screen is given back after this long.
    private static let longest: TimeInterval = 6
    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    private var timeout: DispatchWorkItem?
    /// The picture each display is waiting for. One no longer listed here is not wanted any more, and must not be put
    /// up: it would show the desktops mid-change, over a screen that may never be uncovered.
    private var wanted: [CGDirectDisplayID: Int] = [:]
    private var ticket = 0

    /// The window number of the list, which is not to be in the picture.
    var listWindowNumber: () -> Int? = { nil }

    func raise(over display: CGDirectDisplayID) async {
        guard windows[display] == nil, WindowThumbnailer.hasAccess else { return }
        let started = Date()
        ticket += 1
        let mine = ticket
        wanted[display] = mine
        guard let screen = NSScreen.screens.first(where: { Self.id(of: $0) == display }),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let target = content.displays.first(where: { $0.displayID == display }) else { return }
        let list = listWindowNumber()
        let filter = SCContentFilter(display: target, excludingWindows: content.windows.filter { Int($0.windowID) == list })
        let configuration = SCStreamConfiguration()
        configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
        configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
        configuration.showsCursor = false
        guard let picture = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
              wanted[display] == mine, windows[display] == nil else { return }

        let window = CurtainWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.contents = picture
        window.contentView = view
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        SkyLight.keepAboveDesktops(window.windowNumber)
        windows[display] = window
        CATransaction.flush()
        FinderLog.shared.note(String(format: "screen covered in %.0f ms", Date().timeIntervalSince(started) * 1000))

        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.lower() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longest, execute: work)
    }

    /// The wait for this display's picture is over.
    func abandon(_ display: CGDirectDisplayID) {
        wanted[display] = nil
        windows.removeValue(forKey: display)?.orderOut(nil)
    }

    func lower() {
        wanted = [:]
        timeout?.cancel()
        timeout = nil
        windows.values.forEach { $0.orderOut(nil) }
        windows = [:]
    }

    private static func id(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

private final class CurtainWindow: NSPanel {
    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        // Just under the list.
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) - 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        isOpaque = true
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Over the menu bar too.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

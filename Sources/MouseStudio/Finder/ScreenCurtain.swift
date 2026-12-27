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

    /// A picture taken ahead, so that the curtain can go up at once.
    private var prepared: (display: CGDirectDisplayID, picture: CGImage, date: Date)?
    private var isPreparing = false

    /// Takes the picture for a curtain that may be wanted in a moment.
    func prepare(for display: CGDirectDisplayID) async {
        if let prepared, prepared.display == display, Date().timeIntervalSince(prepared.date) < 1 { return }
        guard !isPreparing, windows.isEmpty, WindowThumbnailer.hasAccess else { return }
        isPreparing = true
        defer { isPreparing = false }
        if let picture = await picture(of: display) { prepared = (display, picture, Date()) }
    }

    func forgetPrepared() { prepared = nil }

    /// What the display shows, without the list.
    private func picture(of display: CGDirectDisplayID) async -> CGImage? {
        guard let screen = NSScreen.screens.first(where: { Self.id(of: $0) == display }),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let target = content.displays.first(where: { $0.displayID == display }) else { return nil }
        let list = listWindowNumber()
        let filter = SCContentFilter(display: target, excludingWindows: content.windows.filter { Int($0.windowID) == list })
        let configuration = SCStreamConfiguration()
        configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
        configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
        configuration.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// `usingPrepared`: a picture taken ahead will do, if it is no older than a few seconds.
    func raise(over display: CGDirectDisplayID, usingPrepared: Bool = false) async {
        guard windows[display] == nil, WindowThumbnailer.hasAccess else { return }
        let started = Date()
        ticket += 1
        let mine = ticket
        wanted[display] = mine
        guard let screen = NSScreen.screens.first(where: { Self.id(of: $0) == display }) else { return }
        var ready: CGImage?
        if usingPrepared, let prepared, prepared.display == display, Date().timeIntervalSince(prepared.date) < 4 { ready = prepared.picture }
        if ready == nil { ready = await picture(of: display) }
        guard let picture = ready, wanted[display] == mine, windows[display] == nil else { return }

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

    /// Lets what is behind show through little by little, along with the list, `panel`, and then takes the curtain away.
    func dissolve(with panel: NSWindow?, duration: TimeInterval, then done: @escaping @MainActor () -> Void) {
        let curtains = Array(windows.values)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            curtains.forEach { $0.animator().alphaValue = 0 }
            panel?.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                // Only these: another may have gone up since.
                for curtain in curtains {
                    curtain.orderOut(nil)
                    self.windows = self.windows.filter { $0.value !== curtain }
                }
                done()
            }
        }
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
        // Not marked opaque, though its picture is: macOS would leave out what is behind, and it would dissolve into black.
        isOpaque = false
        backgroundColor = .clear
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

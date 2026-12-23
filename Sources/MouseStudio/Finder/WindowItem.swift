import AppKit
import ApplicationServices

/// One window in the list. The Accessibility element is how it is raised, closed or minimized.
struct WindowItem: Identifiable, WindowSearchable, @unchecked Sendable {
    let id: String
    let pid: pid_t
    let windowID: CGWindowID?
    let appName: String
    let bundleID: String?
    let title: String
    var isMinimized: Bool
    /// On another desktop (Space). Found only with Screen Recording access, and brought up by activating its app.
    let isOnOtherSpace: Bool
    let isAppHidden: Bool
    let element: AXUIElement?
    /// The window's real size, to tell a true picture from a scaled or tilted one (Stage Manager's side strip).
    let size: CGSize?
    let icon: NSImage?
    /// Where it is, such as "Desktop 2"; nil when there is only one desktop.
    var place: String?
    /// Set for a browser tab, which is listed like a window but is found and selected by the browser.
    var tab: BrowserTab?
    /// The desktop it is on, when the window server says (see `WindowSpaces.spaces`).
    var spaceKey: SpaceKey?
    /// Found by the window server but on no desktop: a minimized window, for one.
    var isOnNoDesktop = false
    /// For a tab: the title of the window it is in, as the windows list shows it, once that window is found.
    var windowTitle: String?
    /// For a tab: the id of that window in the windows list, whose picture stands for the tab's window.
    var hostWindowID: String?
}

extension WindowItem {
    /// The address of a tab, searched like the title.
    var detail: String { tab?.address ?? "" }
}

import CoreGraphics
import Darwin

/// Window-server calls that have no public equivalent. They are looked up at run time, so if a macOS update removes
/// one, that part quietly falls back (or is skipped) instead of the app failing to start. Each fallback is noted in
/// `FinderLog`, which "Copy Recent Mouse Events" includes.
enum SkyLight {
    typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> CGError
    typealias PostEvent = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError
    typealias MainConnection = @convention(c) () -> Int32
    typealias CopyDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    typealias SetCurrentSpace = @convention(c) (Int32, CFString, Int) -> Void
    typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    typealias WindowIsOrderedIn = @convention(c) (Int32, UInt32, UnsafeMutablePointer<Bool>) -> CGError

    /// Assigns a running app to a desktop (its windows go there); desktop 0 ends the assignment.
    typealias AssignToSpace = @convention(c) (Int32, pid_t, UInt64) -> Int32
    /// Asks the Dock to hold a window as it holds one being dragged (1), or to let go of it (2).
    typealias DragWindow = @convention(c) (Int32, UInt32) -> Void
    typealias HotKeyValue = @convention(c) (UInt32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> CGError
    typealias HotKeyEnabled = @convention(c) (UInt32) -> Bool

    typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> Int
    typealias SpaceSetLevel = @convention(c) (Int32, Int, Int32) -> Int32
    typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    typealias SpaceAddWindows = @convention(c) (Int32, Int, CFArray, Int32) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        handle.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    static let setFront = symbol("_SLPSSetFrontProcessWithOptions", as: SetFront.self)
    static let postEvent = symbol("SLPSPostEventRecordTo", as: PostEvent.self)
    static let mainConnection = symbol("CGSMainConnectionID", as: MainConnection.self)
    static let copyDisplaySpaces = symbol("CGSCopyManagedDisplaySpaces", as: CopyDisplaySpaces.self)
    static let setCurrentSpace = symbol("CGSManagedDisplaySetCurrentSpace", as: SetCurrentSpace.self)
    static let copySpacesForWindows = symbol("CGSCopySpacesForWindows", as: CopySpacesForWindows.self)
    static let windowIsOrderedIn = symbol("SLSWindowIsOrderedIn", as: WindowIsOrderedIn.self)

    static let assignToSpace = symbol("SLSProcessAssignToSpace", as: AssignToSpace.self)
    static let hotKeyValue = symbol("SLSGetSymbolicHotKeyValue", as: HotKeyValue.self)
    static let hotKeyEnabled = symbol("SLSIsSymbolicHotKeyEnabled", as: HotKeyEnabled.self)
    /// In HIServices, not SkyLight: looked up among everything the app has loaded.
    static let dragWindow = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendDragWindowMessage")
        .map { unsafeBitCast($0, to: DragWindow.self) }

    /// A space of this app's own, drawn over every desktop and left alone when they change; nil when macOS
    /// doesn't offer the calls.
    private static let overlaySpace: Int? = {
        guard let connection = mainConnection?(),
              let create = symbol("SLSSpaceCreate", as: SpaceCreate.self),
              let setLevel = symbol("SLSSpaceSetAbsoluteLevel", as: SpaceSetLevel.self),
              let show = symbol("SLSShowSpaces", as: ShowSpaces.self) else { return nil }
        let space = create(connection, 1, nil)
        guard space != 0 else { return nil }
        _ = setLevel(connection, space, 100)
        _ = show(connection, [space] as CFArray)
        return space
    }()

    /// Puts one of this app's windows there.
    static func keepAboveDesktops(_ windowNumber: Int) {
        guard windowNumber > 0, let connection = mainConnection?(), let space = overlaySpace,
              let add = symbol("SLSSpaceAddWindowsAndRemoveFromSpaces", as: SpaceAddWindows.self) else { return }
        _ = add(connection, space, [windowNumber] as CFArray, 7)
    }

    /// Whether the window server still shows this window on a desktop, this one or another. Closing a window often
    /// only takes it out (the app keeps it for later), and then this is false; it is also false for a window that no
    /// longer exists, a minimized one and one of a hidden app. Nil when macOS doesn't offer the call.
    static func isOrderedIn(_ windowID: CGWindowID) -> Bool? {
        guard let connection = mainConnection?(), let call = windowIsOrderedIn else { return nil }
        var shown = false
        return call(connection, windowID, &shown) == .success && shown
    }

    /// Names of the calls that are missing on this Mac.
    static var missing: [String] {
        var names: [String] = []
        if setFront == nil { names.append("SLPSSetFrontProcessWithOptions") }
        if postEvent == nil { names.append("SLPSPostEventRecordTo") }
        if mainConnection == nil { names.append("CGSMainConnectionID") }
        if copyDisplaySpaces == nil { names.append("CGSCopyManagedDisplaySpaces") }
        if setCurrentSpace == nil { names.append("CGSManagedDisplaySetCurrentSpace") }
        if copySpacesForWindows == nil { names.append("CGSCopySpacesForWindows") }
        if windowIsOrderedIn == nil { names.append("SLSWindowIsOrderedIn") }
        return names
    }
}

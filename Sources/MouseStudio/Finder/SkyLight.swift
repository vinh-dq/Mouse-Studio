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

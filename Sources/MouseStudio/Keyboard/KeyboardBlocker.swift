import AppKit
import CoreGraphics
import Foundation
import IOKit.hid
import IOKit.hidsystem

/// While running, swallows key presses from the Mac's own keyboard. Everything lives on one thread: the event tap and the
/// HID listener share a run loop, so the two callbacks never run at the same time and need no locks.
/// Nothing is recorded about what was typed: a press is judged and dropped, only a counter remembers it.
final class KeyboardBlocker {
    /// Called on the blocker's thread when macOS switched the tap off for good (the user intervened).
    var onStopped: (@Sendable () -> Void)?
    /// Called on the blocker's thread when a keyboard that had typed vanished (unplugged, or its battery or sleep timer ended).
    var onExternalKeyboardLost: (@Sendable () -> Void)?

    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private let finished = DispatchSemaphore(value: 0)

    fileprivate var port: CFMachPort?
    fileprivate var pointerPort: CFMachPort?
    fileprivate let capsLock = CapsLockKeeper()
    fileprivate var decider = KeyboardLockDecider()
    private var manager: IOHIDManager?
    /// External devices that really sent key presses. A mouse that lists a keyboard interface never gets in here.
    fileprivate var typedExternal = Set<UnsafeMutableRawPointer>()
    fileprivate let startTime = ProcessInfo.processInfo.systemUptime

    var isRunning: Bool { thread != nil }

    enum StartResult { case started, noInputMonitoring, noAccessibility }

    private static let mask: CGEventMask = {
        var m: CGEventMask = 0
        for type in [CGEventType.keyDown, .keyUp, .flagsChanged] { m |= 1 << CGEventMask(type.rawValue) }
        m |= 1 << 14 // system-defined: media keys, brightness, volume
        return m
    }()

    /// Mouse events carry whatever modifiers are held, the Mac's own keyboard included, so they need cleaning too.
    private static let pointerMask: CGEventMask = {
        let types: [CGEventType] = [
            .mouseMoved, .scrollWheel,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
        ]
        return types.reduce(0) { $0 | (1 << CGEventMask($1.rawValue)) }
    }()

    static var hasInputMonitoring: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    @discardableResult
    static func requestInputMonitoring() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    func start() -> StartResult {
        guard thread == nil else { return .started }
        guard Self.hasInputMonitoring else { return .noInputMonitoring }
        let ready = DispatchSemaphore(value: 0)
        var result = StartResult.noAccessibility

        let worker = Thread { [unowned self] in
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: Self.mask, callback: keyboardBlockerCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else { ready.signal(); return }
            // At the HID level, so the clicks are cleaned before any other tap (our own mouse engine included) reads them.
            guard let pointerPort = CGEvent.tapCreate(
                tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: Self.pointerMask, callback: keyboardPointerCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                CFMachPortInvalidate(port)
                ready.signal()
                return
            }

            let loop: CFRunLoop = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            CFRunLoopAddSource(loop, source, .commonModes)
            let pointerSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, pointerPort, 0)
            CFRunLoopAddSource(loop, pointerSource, .commonModes)

            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatching(manager, [
                kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
            ] as CFDictionary)
            let me = Unmanaged.passUnretained(self).toOpaque()
            IOHIDManagerRegisterInputValueCallback(manager, keyboardValueCallback, me)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, keyboardRemovedCallback, me)
            IOHIDManagerScheduleWithRunLoop(manager, loop, CFRunLoopMode.commonModes.rawValue)
            guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
                CFRunLoopRemoveSource(loop, source, .commonModes)
                CFRunLoopRemoveSource(loop, pointerSource, .commonModes)
                CFMachPortInvalidate(port)
                CFMachPortInvalidate(pointerPort)
                result = .noInputMonitoring
                ready.signal()
                return
            }

            self.port = port
            self.pointerPort = pointerPort
            self.runLoop = loop
            self.manager = manager
            self.decider.resetHeld()
            self.readHeldModifiers(manager)
            self.capsLock.remember()
            CGEvent.tapEnable(tap: port, enable: true)
            CGEvent.tapEnable(tap: pointerPort, enable: true)
            result = .started
            ready.signal()

            CFRunLoopRun()

            self.capsLock.finish()

            CGEvent.tapEnable(tap: port, enable: false)
            CGEvent.tapEnable(tap: pointerPort, enable: false)
            IOHIDManagerUnscheduleFromRunLoop(manager, loop, CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            CFRunLoopRemoveSource(loop, source, .commonModes)
            CFRunLoopRemoveSource(loop, pointerSource, .commonModes)
            CFMachPortInvalidate(port)
            CFMachPortInvalidate(pointerPort)
            self.port = nil
            self.pointerPort = nil
            self.manager = nil
            self.finished.signal()
        }
        worker.name = "MouseStudio.keyboardLock"
        worker.qualityOfService = .userInteractive
        worker.start()
        ready.wait()

        guard result == .started else { return result }
        thread = worker
        return .started
    }

    func stop() {
        guard thread != nil, let loop = runLoop else { return }
        CFRunLoopStop(loop)
        finished.wait()
        thread = nil
        runLoop = nil
    }

    /// A key already held when the lock goes on (a cloth resting on Shift) sends no report until it is let go, so ask.
    private func readHeldModifiers(_ manager: IOHIDManager) {
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return }
        let pointer = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        for device in devices {
            let builtIn = isBuiltIn(device)
            let elements = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] ?? []
            for element in elements {
                let page = IOHIDElementGetUsagePage(element), usage = IOHIDElementGetUsage(element)
                guard KeyboardLockDecider.isModifier(page: page, usage: usage),
                      IOHIDDeviceGetValue(device, element, pointer) == kIOReturnSuccess,
                      IOHIDValueGetIntegerValue(pointer.pointee.takeUnretainedValue()) != 0 else { continue }
                decider.noteModifier(page: page, usage: usage, isBuiltIn: builtIn, isDown: true)
            }
        }
    }

    fileprivate func stripModifiers(_ event: CGEvent) {
        let flags = event.flags.rawValue
        let clean = decider.strippedFlags(flags)
        if clean != flags { event.flags = CGEventFlags(rawValue: clean) }
    }

    /// For the diagnostics report. Read after `stop()` or while locked; a stale value is fine for that.
    var summary: String { decider.summary }

    fileprivate func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    fileprivate func handleStopped() { onStopped?() }
    fileprivate func handleLost() { onExternalKeyboardLost?() }
}

private func keyboardBlockerCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let blocker = Unmanaged<KeyboardBlocker>.fromOpaque(refcon).takeUnretainedValue()

    switch type {
    case .tapDisabledByTimeout:
        if let port = blocker.port { CGEvent.tapEnable(tap: port, enable: true) }
        return Unmanaged.passUnretained(event)
    case .tapDisabledByUserInput:
        blocker.handleStopped()
        return Unmanaged.passUnretained(event)
    default:
        break
    }

    // What Mouse Studio itself sends (a shortcut mapped to a mouse button) is not typing: neither judged nor cleaned.
    if event.getIntegerValueField(.eventSourceUserData) == EventPoster.marker { return Unmanaged.passUnretained(event) }

    // Whatever passes below must not carry a modifier that only the Mac's keyboard is holding.
    let time = blocker.now()
    let block: Bool
    if type == .keyUp {
        blocker.decider.noteKeyUp(keyCode: event.getIntegerValueField(.keyboardEventKeycode), at: time)
        blocker.stripModifiers(event)
        return Unmanaged.passUnretained(event)
    } else if type.rawValue == 14 {
        // Only the media keys (brightness, volume, play…) are system events to judge; others, such as power, pass.
        guard let system = NSEvent(cgEvent: event), system.subtype.rawValue == 8 else {
            blocker.stripModifiers(event)
            return Unmanaged.passUnretained(event)
        }
        let key = (system.data1 & 0xFFFF0000) >> 16
        let flags = system.data1 & 0x0000FFFF
        block = blocker.decider.shouldBlockSystemKey(mediaKey: key, isDown: ((flags & 0xFF00) >> 8) == 0xA, isRepeat: flags & 0x1 != 0, at: time)
    } else if type == .flagsChanged {
        let current = CGEventSource.flagsState(.combinedSessionState).rawValue
        block = blocker.decider.shouldBlockModifierChange(
            keyboardType: event.getIntegerValueField(.keyboardEventKeyboardType),
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            newFlags: event.flags.rawValue, currentFlags: current, at: time)
    } else {
        block = blocker.decider.shouldBlockKey(
            keyboardType: event.getIntegerValueField(.keyboardEventKeyboardType),
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            at: time)
    }
    guard !block else { return nil }
    blocker.stripModifiers(event)
    return Unmanaged.passUnretained(event)
}

private func keyboardPointerCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let blocker = Unmanaged<KeyboardBlocker>.fromOpaque(refcon).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout:
        if let port = blocker.pointerPort { CGEvent.tapEnable(tap: port, enable: true) }
    case .tapDisabledByUserInput:
        blocker.handleStopped()
    default:
        // Mouse Studio's own clicks and scrolls carry exactly the modifiers their rule asked for.
        if event.getIntegerValueField(.eventSourceUserData) != EventPoster.marker { blocker.stripModifiers(event) }
    }
    return Unmanaged.passUnretained(event)
}

private func isBuiltIn(_ device: IOHIDDevice) -> Bool {
    (IOHIDDeviceGetProperty(device, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
}

private func keyboardValueCallback(_ context: UnsafeMutableRawPointer?, _ result: IOReturn, _ sender: UnsafeMutableRawPointer?, _ value: IOHIDValue) {
    guard let context else { return }
    let blocker = Unmanaged<KeyboardBlocker>.fromOpaque(context).takeUnretainedValue()
    let element = IOHIDValueGetElement(value)
    let page = IOHIDElementGetUsagePage(element)
    let usage = IOHIDElementGetUsage(element)
    let isModifier = KeyboardLockDecider.isModifier(page: page, usage: usage) // includes Fn, on Apple's own pages
    guard page == UInt32(kHIDPage_KeyboardOrKeypad) || page == UInt32(kHIDPage_Consumer) || isModifier else { return }
    let device = IOHIDElementGetDevice(element)
    let builtIn = isBuiltIn(device)
    // Keyboards also send a summary element (usage 0xFFFFFFFF) whose value is non-zero even when a key is let go. Only the
    // per-key elements say whether a key went down; counting the summary made a release look like a new press.
    let isKeyElement = page == UInt32(kHIDPage_Consumer) || isModifier
        || (page == UInt32(kHIDPage_KeyboardOrKeypad) && usage >= 4 && usage <= 231)
    guard isKeyElement else { return }
    let isDown = IOHIDValueGetIntegerValue(value) != 0
    blocker.decider.noteModifier(page: page, usage: usage, isBuiltIn: builtIn, isDown: isDown)
    if page == UInt32(kHIDPage_KeyboardOrKeypad), usage == UInt32(kHIDUsage_KeyboardCapsLock) {
        if builtIn { blocker.capsLock.restore() } else if isDown { blocker.capsLock.rememberSoon() }
    }
    guard isDown else {
        blocker.decider.noteHID(isBuiltIn: builtIn, isDown: false, at: blocker.now())
        return
    }
    blocker.decider.noteHID(isBuiltIn: builtIn, at: blocker.now())
    if !builtIn, page == UInt32(kHIDPage_KeyboardOrKeypad) {
        blocker.typedExternal.insert(Unmanaged.passUnretained(device).toOpaque())
    }
}

private func keyboardRemovedCallback(_ context: UnsafeMutableRawPointer?, _ result: IOReturn, _ sender: UnsafeMutableRawPointer?, _ device: IOHIDDevice) {
    guard let context else { return }
    let blocker = Unmanaged<KeyboardBlocker>.fromOpaque(context).takeUnretainedValue()
    let key = Unmanaged.passUnretained(device).toOpaque()
    if !isBuiltIn(device) { blocker.decider.forgetExternalHeld() }
    if blocker.typedExternal.remove(key) != nil { blocker.handleLost() }
}

/// Caps Lock switches on in the hardware layer, below anything an event tap can swallow. So the lock remembers how it was
/// and puts it back after the Mac's own key; the other keyboard's Caps Lock still changes it. Used on the blocker's thread only.
final class CapsLockKeeper {
    private var wanted = false
    private var restorePending = false

    func remember() { wanted = Self.withSystem { connection in
        var on = false
        IOHIDGetModifierLockState(connection, Int32(kIOHIDCapsLockState), &on)
        return on
    } ?? false }

    /// macOS applies the key a moment after reporting it (and the Mac's own Caps Lock only after a short hold), so look later.
    func rememberSoon() { after(0.3) { $0.remember() } }

    func restore() {
        restorePending = true
        for delay in [0.05, 0.3, 0.8] {
            after(delay) { keeper in
                keeper.apply()
                if delay == 0.8 { keeper.restorePending = false }
            }
        }
    }

    /// Unlocking stops the run loop and with it the timers, so put Caps Lock back right away.
    func finish() {
        if restorePending { apply() }
        restorePending = false
    }

    private func apply() {
        _ = Self.withSystem { IOHIDSetModifierLockState($0, Int32(kIOHIDCapsLockState), wanted) }
    }

    private func after(_ delay: TimeInterval, _ work: @escaping (CapsLockKeeper) -> Void) {
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { _ in work(self) }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
    }

    private static func withSystem<T>(_ work: (io_connect_t) -> T) -> T? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(connection) }
        return work(connection)
    }
}

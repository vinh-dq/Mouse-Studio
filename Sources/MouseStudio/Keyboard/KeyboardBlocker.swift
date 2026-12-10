import AppKit
import CoreGraphics
import Foundation
import IOKit.hid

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

            let loop: CFRunLoop = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            CFRunLoopAddSource(loop, source, .commonModes)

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
                CFMachPortInvalidate(port)
                result = .noInputMonitoring
                ready.signal()
                return
            }

            self.port = port
            self.runLoop = loop
            self.manager = manager
            CGEvent.tapEnable(tap: port, enable: true)
            result = .started
            ready.signal()

            CFRunLoopRun()

            CGEvent.tapEnable(tap: port, enable: false)
            IOHIDManagerUnscheduleFromRunLoop(manager, loop, CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            CFRunLoopRemoveSource(loop, source, .commonModes)
            CFMachPortInvalidate(port)
            self.port = nil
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

    let time = blocker.now()
    let block: Bool
    if type == .keyUp {
        blocker.decider.noteKeyUp(keyCode: event.getIntegerValueField(.keyboardEventKeycode), at: time)
        return Unmanaged.passUnretained(event)
    } else if type.rawValue == 14 {
        // Only the media keys (brightness, volume, play…) are system events to judge; others, such as power, pass.
        guard let system = NSEvent(cgEvent: event), system.subtype.rawValue == 8 else { return Unmanaged.passUnretained(event) }
        let key = (system.data1 & 0xFFFF0000) >> 16
        let flags = system.data1 & 0x0000FFFF
        block = blocker.decider.shouldBlockSystemKey(mediaKey: key, isDown: ((flags & 0xFF00) >> 8) == 0xA, isRepeat: flags & 0x1 != 0, at: time)
    } else if type == .flagsChanged {
        let current = CGEventSource.flagsState(.combinedSessionState).rawValue
        block = blocker.decider.shouldBlockModifierChange(
            keyboardType: event.getIntegerValueField(.keyboardEventKeyboardType),
            newFlags: event.flags.rawValue, currentFlags: current, at: time)
    } else {
        block = blocker.decider.shouldBlockKey(
            keyboardType: event.getIntegerValueField(.keyboardEventKeyboardType),
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            at: time)
    }
    return block ? nil : Unmanaged.passUnretained(event)
}

private func keyboardValueCallback(_ context: UnsafeMutableRawPointer?, _ result: IOReturn, _ sender: UnsafeMutableRawPointer?, _ value: IOHIDValue) {
    guard let context else { return }
    let blocker = Unmanaged<KeyboardBlocker>.fromOpaque(context).takeUnretainedValue()
    let element = IOHIDValueGetElement(value)
    let page = IOHIDElementGetUsagePage(element)
    guard page == UInt32(kHIDPage_KeyboardOrKeypad) || page == UInt32(kHIDPage_Consumer) else { return }
    let device = IOHIDElementGetDevice(element)
    let builtIn = (IOHIDDeviceGetProperty(device, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
    let usage = IOHIDElementGetUsage(element)
    // Keyboards also send a summary element (usage 0xFFFFFFFF) whose value is non-zero even when a key is let go. Only the
    // per-key elements say whether a key went down; counting the summary made a release look like a new press.
    let isKeyElement = page == UInt32(kHIDPage_Consumer) || (usage >= 4 && usage <= 231)
    guard isKeyElement else { return }
    guard IOHIDValueGetIntegerValue(value) != 0 else {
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
    if blocker.typedExternal.remove(key) != nil { blocker.handleLost() }
}

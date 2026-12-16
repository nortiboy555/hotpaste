import Cocoa

/// System-wide hotkeys via a CGEvent tap. Unlike Carbon RegisterEventHotKey it can match the
/// fn (Globe) key. It needs the Accessibility permission, which inserting text requires anyway.
/// Matching key presses are swallowed, so the focused app never sees them.
///
/// The tap runs on its own thread: a filtering tap holds up every key press in the system until
/// it returns, so it must never wait for the main thread (which may be busy, e.g. copying a
/// large clipboard). Actions are dispatched to the main queue.
final class HotkeyCenter {
    private struct Combo: Hashable {
        let code: UInt16
        let modifiers: Modifiers
    }

    private static let fnImplicitCodes = Set(HotkeyParser.keyNames.values.filter(\.fnImplicit).map(\.code))

    private let lock = NSLock()
    private var actions: [Combo: () -> Void] = [:] // guarded by lock
    private var tap: CFMachPort?                    // guarded by lock
    private var runLoopSource: CFRunLoopSource?     // guarded by lock
    /// Touched only on the tap thread. Key-ups of swallowed presses are swallowed too,
    /// so apps never get an unpaired key-up.
    private var swallowedKeyUps: Set<UInt16> = []
    private let tapRunLoop: CFRunLoop

    init() {
        var runLoop: CFRunLoop?
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            runLoop = CFRunLoopGetCurrent()
            // A run loop without sources returns at once; this timer never fires and keeps it alive.
            let keepAlive = CFRunLoopTimerCreateWithHandler(nil, .greatestFiniteMagnitude, 0, 0, 0) { _ in }
            CFRunLoopAddTimer(runLoop, keepAlive, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "HotPaste hotkeys"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        tapRunLoop = runLoop!
    }

    deinit {
        stop()
        CFRunLoopStop(tapRunLoop)
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
    }

    func setBindings(_ bindings: [(hotkey: Hotkey, action: () -> Void)]) {
        var map: [Combo: () -> Void] = [:]
        for binding in bindings {
            map[Combo(code: binding.hotkey.key.code, modifiers: binding.hotkey.modifiers)] = binding.action
        }
        lock.lock()
        actions = map
        lock.unlock()
    }

    /// Creates the tap, or re-enables it. Returns false while Accessibility is not granted.
    @discardableResult
    func start() -> Bool {
        lock.lock()
        let existing = tap
        lock.unlock()
        if let existing {
            CGEvent.tapEnable(tap: existing, enable: true)
            if CGEvent.tapIsEnabled(tap: existing) { return true }
            stop() // permission was revoked and granted again: the old tap is dead
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            Unmanaged<HotkeyCenter>.fromOpaque(context!).takeUnretainedValue().handle(type, event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        lock.lock()
        tap = port
        runLoopSource = source
        lock.unlock()
        CFRunLoopAddSource(tapRunLoop, source, .commonModes)
        CFRunLoopWakeUp(tapRunLoop)
        return true
    }

    private func stop() {
        lock.lock()
        let oldTap = tap, oldSource = runLoopSource
        tap = nil
        runLoopSource = nil
        lock.unlock()
        if let oldSource { CFRunLoopRemoveSource(tapRunLoop, oldSource, .commonModes) }
        if let oldTap { CFMachPortInvalidate(oldTap) }
    }

    /// Called for every key press in the system: keep it to a dictionary lookup.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            swallowedKeyUps.removeAll() // their key-ups may have gone by while the tap was off
            lock.lock()
            let current = tap
            lock.unlock()
            if let current { CGEvent.tapEnable(tap: current, enable: true) }
            return pass
        case .keyDown, .keyUp:
            break
        default:
            return pass
        }
        // Our own Cmd+V and typed characters must never trigger a snippet.
        if event.getIntegerValueField(.eventSourceUserData) == Paster.eventMarker { return pass }

        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp {
            return swallowedKeyUps.remove(code) == nil ? pass : nil
        }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        // Holding the key after releasing fn must not leak "1111" to the app.
        if isRepeat && swallowedKeyUps.contains(code) { return nil }

        let modifiers = Modifiers(eventFlags: event.flags.rawValue, fnImplicitKey: Self.fnImplicitCodes.contains(code))
        lock.lock()
        let action = actions[Combo(code: code, modifiers: modifiers)]
        lock.unlock()
        guard let action else {
            if !isRepeat { swallowedKeyUps.remove(code) }
            return pass
        }
        swallowedKeyUps.insert(code)
        DispatchQueue.main.async(execute: action)
        return nil
    }
}

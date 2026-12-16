import AppKit
import CoreGraphics

/// Catches the brightness keys (built-in keyboard, Magic Keyboard) before macOS does.
final class KeyTap {
    /// Return true if Dusk should handle the key (otherwise macOS gets it).
    var shouldHandle: () -> Bool = { false }
    var onPress: (_ up: Bool, _ fine: Bool) -> Void = { _, _ in }

    private var tap: CFMachPort?
    private var lastKind = 0
    private var lastTime: TimeInterval = 0

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1 << 14) | CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            return Unmanaged<KeyTap>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: callback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }

        var up = false, isDown = false, kind = 0
        if type.rawValue == 14 { // NX_SYSDEFINED media keys
            guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return pass }
            let code = (ns.data1 & 0xFFFF_0000) >> 16
            guard code == 2 || code == 3 else { return pass } // NX_KEYTYPE_BRIGHTNESS_UP / DOWN
            up = code == 2
            isDown = ((ns.data1 & 0xFF00) >> 8) == 0x0A
            kind = 1
        } else if type == .keyDown || type == .keyUp {
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            guard kc == 144 || kc == 145 else { return pass } // Apple Silicon brightness keycodes
            up = kc == 144
            isDown = type == .keyDown
            kind = 2
        } else {
            return pass
        }

        guard shouldHandle() else { return pass }
        if isDown {
            let now = ProcessInfo.processInfo.systemUptime
            // Some keyboards send both event kinds for one press; act on the first only.
            if kind != lastKind && now - lastTime < 0.08 { return nil }
            lastKind = kind; lastTime = now
            let flags = event.flags
            onPress(up, flags.contains(.maskShift) && flags.contains(.maskAlternate))
        }
        return nil
    }
}

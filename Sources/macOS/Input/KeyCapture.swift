import AppKit
import ApplicationServices

/// Fängt Tastatureingaben ab, bevor macOS sie verarbeitet.
///
/// - Mit Bedienungshilfen-Freigabe: CGEventTap auf Session-Ebene → auch Cmd+Tab, Cmd+Space,
///   Cmd+Q usw. landen beim Zielrechner. (Einige Kürzel behält macOS trotzdem, z. B. Secure Input
///   in Passwortfeldern oder ggf. Mission-Control-Gesten.)
/// - Ohne Freigabe: lokaler NSEvent-Monitor als Fallback → normale Tasten und Menü-Kürzel
///   funktionieren, Systemkürzel wie Cmd+Tab nicht.
///
/// Freigabe-Hotkey: ⌃⌥⎋ (Ctrl+Option+Escape) beendet das Abfangen.
final class KeyCapture {
    enum Event {
        case key(code: UInt16, down: Bool)
        case flags(code: UInt16, rawFlags: UInt64)
    }

    var onEvent: ((Event) -> Void)?
    var onReleaseHotkey: (() -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var localMonitor: Any?

    var isRunning: Bool { tap != nil || localMonitor != nil }
    var usesEventTap: Bool { tap != nil }

    static func hasAccessibilityPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    // MARK: Event-Tap

    func startEventTap() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyCaptureTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        return true
    }

    // MARK: Fallback ohne Bedienungshilfen

    func startLocalMonitor() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .keyDown, .keyUp:
                if event.type == .keyDown, self.isReleaseHotkey(code: event.keyCode, flags: UInt64(event.modifierFlags.rawValue)) {
                    self.onReleaseHotkey?()
                    return nil
                }
                if !event.isARepeat {
                    self.onEvent?(.key(code: event.keyCode, down: event.type == .keyDown))
                }
            case .flagsChanged:
                self.onEvent?(.flags(code: event.keyCode, rawFlags: UInt64(event.modifierFlags.rawValue)))
            default:
                return event
            }
            return nil   // Ereignis schlucken
        }
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
    }

    deinit { stop() }

    // MARK: Intern

    private func isReleaseHotkey(code: UInt16, flags: UInt64) -> Bool {
        let ctrl = CGEventFlags.maskControl.rawValue
        let alt = CGEventFlags.maskAlternate.rawValue
        return code == 0x35 && flags & ctrl != 0 && flags & alt != 0
    }

    fileprivate func handleTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        default:
            break
        }

        // Sicherheitsnetz: nur abfangen, solange unsere App vorne ist.
        guard NSApp.isActive else { return Unmanaged.passUnretained(event) }

        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        switch type {
        case .keyDown, .keyUp:
            if type == .keyDown, isReleaseHotkey(code: code, flags: event.flags.rawValue) {
                onReleaseHotkey?()
                return nil
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                onEvent?(.key(code: code, down: type == .keyDown))
            }
            return nil
        case .flagsChanged:
            onEvent?(.flags(code: code, rawFlags: event.flags.rawValue))
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }
}

/// C-Callback für CGEvent.tapCreate. Läuft auf dem Main-Runloop.
private func keyCaptureTapCallback(proxy: CGEventTapProxy,
                                   type: CGEventType,
                                   event: CGEvent,
                                   refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let capture = Unmanaged<KeyCapture>.fromOpaque(refcon).takeUnretainedValue()
    return capture.handleTap(type: type, event: event)
}

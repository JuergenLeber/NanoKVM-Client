import Foundation

/// macOS-Virtual-Keycodes (kVK_*, positionsbasiert) → USB-HID-Usage-IDs (Page 0x07).
/// Positionsbasiert heißt: welches Zeichen herauskommt, bestimmt das Layout des Zielrechners.
enum MacKeymap {
    static let table: [UInt16: UInt8] = [
        // Buchstaben
        0x00: 0x04, // A
        0x0B: 0x05, // B
        0x08: 0x06, // C
        0x02: 0x07, // D
        0x0E: 0x08, // E
        0x03: 0x09, // F
        0x05: 0x0A, // G
        0x04: 0x0B, // H
        0x22: 0x0C, // I
        0x26: 0x0D, // J
        0x28: 0x0E, // K
        0x25: 0x0F, // L
        0x2E: 0x10, // M
        0x2D: 0x11, // N
        0x1F: 0x12, // O
        0x23: 0x13, // P
        0x0C: 0x14, // Q
        0x0F: 0x15, // R
        0x01: 0x16, // S
        0x11: 0x17, // T
        0x20: 0x18, // U
        0x09: 0x19, // V
        0x0D: 0x1A, // W
        0x07: 0x1B, // X
        0x10: 0x1C, // Y (US-Position, deutsch: Z)
        0x06: 0x1D, // Z (US-Position, deutsch: Y)
        // Ziffernreihe
        0x12: 0x1E, 0x13: 0x1F, 0x14: 0x20, 0x15: 0x21, 0x17: 0x22,
        0x16: 0x23, 0x1A: 0x24, 0x1C: 0x25, 0x19: 0x26, 0x1D: 0x27,
        // Steuer- und Satzzeichen
        0x24: 0x28, // Return
        0x35: 0x29, // Escape
        0x33: 0x2A, // Backspace
        0x30: 0x2B, // Tab
        0x31: 0x2C, // Space
        0x1B: 0x2D, // Minus  (de: ß)
        0x18: 0x2E, // Equal  (de: ´)
        0x21: 0x2F, // [      (de: ü)
        0x1E: 0x30, // ]      (de: +)
        0x2A: 0x31, // \      (ISO: #') – Windows/Linux behandeln 0x31 und 0x32 gleich
        0x29: 0x33, // ;      (de: ö)
        0x27: 0x34, // '      (de: ä)
        0x32: 0x35, // `      (siehe ISO-Tausch in MacKeyTranslator)
        0x2B: 0x36, // ,
        0x2F: 0x37, // .
        0x2C: 0x38, // /      (de: -)
        0x0A: 0x64, // ISO-Taste (siehe ISO-Tausch)
        0x39: 0x39, // Caps Lock (wird separat über flagsChanged behandelt)
        // F-Tasten
        0x7A: 0x3A, 0x78: 0x3B, 0x63: 0x3C, 0x76: 0x3D, 0x60: 0x3E, 0x61: 0x3F,
        0x62: 0x40, 0x64: 0x41, 0x65: 0x42, 0x6D: 0x43, 0x67: 0x44, 0x6F: 0x45,
        0x69: 0x68, 0x6B: 0x69, 0x71: 0x6A, 0x6A: 0x6B, 0x40: 0x6C, 0x4F: 0x6D,
        0x50: 0x6E, 0x5A: 0x6F,
        // Navigation
        0x72: 0x49, // Help → Insert
        0x73: 0x4A, // Home
        0x74: 0x4B, // Page Up
        0x75: 0x4C, // Forward Delete
        0x77: 0x4D, // End
        0x79: 0x4E, // Page Down
        0x7C: 0x4F, // Right
        0x7B: 0x50, // Left
        0x7D: 0x51, // Down
        0x7E: 0x52, // Up
        0x6E: 0x65, // Kontextmenü / Application
        // Ziffernblock
        0x47: 0x53, // Clear → Num Lock
        0x4B: 0x54, 0x43: 0x55, 0x4E: 0x56, 0x45: 0x57, 0x4C: 0x58,
        0x53: 0x59, 0x54: 0x5A, 0x55: 0x5B, 0x56: 0x5C, 0x57: 0x5D,
        0x58: 0x5E, 0x59: 0x5F, 0x5B: 0x60, 0x5C: 0x61, 0x52: 0x62,
        0x41: 0x63, 0x51: 0x67,
        // JIS
        0x5D: 0x89, 0x5E: 0x87, 0x5F: 0x85, 0x66: 0x91, 0x68: 0x90
    ]

    /// Modifier: Keycode → (HID-Bit, geräteabhängige NX-Maske in CGEventFlags/NSEvent.ModifierFlags.rawValue)
    static let modifiers: [UInt16: (bit: UInt8, deviceMask: UInt64)] = [
        0x3B: (HIDModifier.leftCtrl, 0x0000_0001),   // NX_DEVICELCTLKEYMASK
        0x38: (HIDModifier.leftShift, 0x0000_0002),  // NX_DEVICELSHIFTKEYMASK
        0x3C: (HIDModifier.rightShift, 0x0000_0004), // NX_DEVICERSHIFTKEYMASK
        0x37: (HIDModifier.leftGUI, 0x0000_0008),    // NX_DEVICELCMDKEYMASK
        0x36: (HIDModifier.rightGUI, 0x0000_0010),   // NX_DEVICERCMDKEYMASK
        0x3A: (HIDModifier.leftAlt, 0x0000_0020),    // NX_DEVICELALTKEYMASK
        0x3D: (HIDModifier.rightAlt, 0x0000_0040),   // NX_DEVICERALTKEYMASK
        0x3E: (HIDModifier.rightCtrl, 0x0000_2000)   // NX_DEVICERCTLKEYMASK
    ]

    static let capsLockKeyCode: UInt16 = 0x39
}

/// Übersetzt Mac-Tastenereignisse in Aufrufe am RemoteController.
struct MacKeyTranslator {
    /// UserDefaults-Schlüssel, Menü „Tastatur → ^ und < tauschen“.
    static let swapISOKeysDefaultsKey = "swapISOKeys"

    /// Je nach Tastaturtyp (lokal) und dem Typ, den der Zielrechner der NanoKVM-Tastatur zuordnet,
    /// kommen „^“ (links der 1) und „<“ (neben linkem Shift) vertauscht an. Standard: kein Tausch
    /// (wie das Web-UI); bei Bedarf im Menü umschalten. Wird live gelesen.
    var swapISOKeys: Bool { UserDefaults.standard.bool(forKey: Self.swapISOKeysDefaultsKey) }

    func hidUsage(for keyCode: UInt16) -> UInt8? {
        if swapISOKeys {
            if keyCode == 0x0A { return 0x35 }
            if keyCode == 0x32 { return 0x64 }
        }
        return MacKeymap.table[keyCode]
    }

    func handle(_ event: KeyCapture.Event, remote: RemoteController) {
        switch event {
        case .key(let code, let down):
            if let usage = hidUsage(for: code) { remote.key(usage, down: down) }
        case .flags(let code, let rawFlags):
            if let modifier = MacKeymap.modifiers[code] {
                remote.modifier(modifier.bit, down: rawFlags & modifier.deviceMask != 0)
            } else if code == MacKeymap.capsLockKeyCode {
                remote.tap(HIDUsage.capsLock)
            }
            // fn (0x3F) wird ignoriert
        }
    }
}

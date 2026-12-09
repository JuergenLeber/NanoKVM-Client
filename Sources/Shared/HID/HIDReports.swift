import Foundation

/// HID-Modifier-Bits (Byte 0 des Tastatur-Reports).
enum HIDModifier {
    static let leftCtrl: UInt8   = 0x01
    static let leftShift: UInt8  = 0x02
    static let leftAlt: UInt8    = 0x04
    static let leftGUI: UInt8    = 0x08   // Win / Cmd
    static let rightCtrl: UInt8  = 0x10
    static let rightShift: UInt8 = 0x20
    static let rightAlt: UInt8   = 0x40   // AltGr
    static let rightGUI: UInt8   = 0x80
}

/// 8-Byte-Boot-Keyboard-Report: [Modifier, 0x00, Key1 … Key6] – wie web/src/lib/keyboard.ts.
struct KeyboardReport {
    private(set) var modifiers: UInt8 = 0
    private var keys: [UInt8] = []

    var bytes: [UInt8] {
        var report: [UInt8] = [modifiers, 0x00]
        report += keys.prefix(6)
        report += [UInt8](repeating: 0, count: 8 - report.count)
        return report
    }

    /// true, wenn sich der Report geändert hat und gesendet werden muss.
    mutating func key(_ usage: UInt8, down: Bool) -> Bool {
        if down {
            guard !keys.contains(usage), keys.count < 6 else { return false }
            keys.append(usage)
        } else {
            guard let index = keys.firstIndex(of: usage) else { return false }
            keys.remove(at: index)
        }
        return true
    }

    mutating func modifier(_ bit: UInt8, down: Bool) -> Bool {
        let old = modifiers
        if down { modifiers |= bit } else { modifiers &= ~bit }
        return old != modifiers
    }

    mutating func reset() {
        modifiers = 0
        keys.removeAll()
    }
}

/// 6-Byte-Absolut-Maus-Report: [Buttons, X lo, X hi, Y lo, Y hi, Wheel] – wie web/src/lib/mouse.ts.
/// Koordinaten 0x0001…0x7FFF, (1,1) oben links.
struct AbsoluteMouseReport {
    enum Button: UInt8 {
        case left = 0x01
        case right = 0x02
        case middle = 0x04
        case back = 0x08
        case forward = 0x10
    }

    private(set) var buttons: UInt8 = 0
    private(set) var x: UInt16 = 1
    private(set) var y: UInt16 = 1

    /// nx/ny normiert 0…1 relativ zum sichtbaren Bild.
    mutating func move(nx: Double, ny: Double) {
        x = Self.scale(nx)
        y = Self.scale(ny)
    }

    mutating func button(_ button: Button, down: Bool) {
        if down { buttons |= button.rawValue } else { buttons &= ~button.rawValue }
    }

    mutating func reset() { buttons = 0 }

    /// wheel: positiv = hoch, negativ = runter (HID-Konvention, wie das Web-UI).
    func bytes(wheel: Int8 = 0) -> [UInt8] {
        [buttons,
         UInt8(x & 0xFF), UInt8(x >> 8),
         UInt8(y & 0xFF), UInt8(y >> 8),
         UInt8(bitPattern: wheel)]
    }

    private static func scale(_ value: Double) -> UInt16 {
        let clamped = min(max(value, 0), 1)
        return UInt16(min(0x7FFF, Int(clamped * 0x7FFE) + 1))
    }
}

/// Wichtige HID-Usage-IDs für Kürzel aus der Toolbar.
enum HIDUsage {
    static let delete: UInt8 = 0x4C      // Entf (Forward Delete)
    static let tab: UInt8 = 0x2B
    static let escape: UInt8 = 0x29
    static let capsLock: UInt8 = 0x39
    static let backspace: UInt8 = 0x2A
    static let f1: UInt8 = 0x3A          // F1…F12 = 0x3A…0x45
    static let printScreen: UInt8 = 0x46
    static let f4: UInt8 = 0x3D
    static let space: UInt8 = 0x2C
    static let insert: UInt8 = 0x49
    static let home: UInt8 = 0x4A
    static let pageUp: UInt8 = 0x4B
    static let end: UInt8 = 0x4D
    static let pageDown: UInt8 = 0x4E
    static let right: UInt8 = 0x4F
    static let left: UInt8 = 0x50
    static let down: UInt8 = 0x51
    static let up: UInt8 = 0x52
    static let letterD: UInt8 = 0x07
    static let letterQ: UInt8 = 0x14
    static let letterC: UInt8 = 0x06
    static let letterV: UInt8 = 0x19
    static let digit4: UInt8 = 0x21
}

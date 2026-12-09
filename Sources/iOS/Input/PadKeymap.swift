import UIKit

/// Hardware-Tastatur am iPad → RemoteController.
///
/// `UIKey.keyCode` ist bereits die USB-HID-Usage (Page 0x07), eine Tabelle wie auf dem Mac ist
/// nicht nötig. Modifier kommen als eigene Tasten 0xE0…0xE7 in derselben Reihenfolge wie die
/// Bits im Report (LCtrl, LShift, LAlt, LGUI, RCtrl, RShift, RAlt, RGUI).
enum PadKeymap {
    /// Gleicher Schlüssel wie auf dem Mac (MacKeyTranslator) – „^ und < tauschen“.
    static let swapISOKeysDefaultsKey = "swapISOKeys"
    /// Layout des Zielrechners für die Bildschirmtastatur ("de", "en", "fr").
    static let typingLanguageDefaultsKey = "typingLanguage"

    /// true, wenn die Taste weitergeleitet wurde; false → an UIKit durchreichen.
    static func handle(_ key: UIKey, down: Bool, remote: RemoteController, swapISOKeys: Bool) -> Bool {
        let usage = key.keyCode.rawValue
        switch usage {
        case 0xE0...0xE7:
            remote.modifier(1 << UInt8(usage - 0xE0), down: down)
        case 0x04...0xA4:
            var hid = UInt8(usage)
            if swapISOKeys {
                if hid == 0x64 { hid = 0x35 } else if hid == 0x35 { hid = 0x64 }
            }
            remote.key(hid, down: down)
        default:
            return false
        }
        return true
    }
}

import UIKit

/// Hardware keyboard on iPhone/iPad → RemoteController.
///
/// `UIKey.keyCode` already is the USB HID usage (page 0x07), so no table like on the Mac is
/// needed. Modifiers arrive as separate keys 0xE0…0xE7 in the same order as the bits in the
/// report (LCtrl, LShift, LAlt, LGUI, RCtrl, RShift, RAlt, RGUI).
enum PadKeymap {
    /// Same key as on the Mac (MacKeyTranslator) – "Swap ^ and <".
    static let swapISOKeysDefaultsKey = "swapISOKeys"

    /// true if the key was forwarded; false → pass it on to UIKit.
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

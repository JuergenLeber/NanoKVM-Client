import Foundation

/// Keyboard layout of the target for `/api/hid/paste`. The server maps characters → HID
/// (server/service/hid/paste.go) and **silently skips unknown characters** – fatal for
/// passwords, so we check beforehand.
enum TypingLanguage: String, CaseIterable, Identifiable {
    case de, en, fr

    static let defaultsKey = "typingLanguage"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .de: return String(localized: "German")
        case .en: return String(localized: "English (US)")
        case .fr: return String(localized: "French")
        }
    }

    /// In addition to printable ASCII, tab and newline (as of paste.go in the fork).
    private var extraCharacters: Set<Unicode.Scalar> {
        switch self {
        case .de: return Set("§°²³´ÄÖÜßäöü€".unicodeScalars)
        case .en: return []
        case .fr: return Set("£§¨°µàçèéù€".unicodeScalars)
        }
    }

    /// Dead keys of the layout: the target may combine them with the next character
    /// (e.g. ^ + a = â). Not forbidden, but worth a warning for passwords.
    private var deadKeys: Set<Unicode.Scalar> {
        switch self {
        case .de: return Set("^`´".unicodeScalars)
        case .en: return []
        case .fr: return Set("^¨".unicodeScalars)
        }
    }

    func isSupported(_ scalar: Unicode.Scalar) -> Bool {
        (0x20...0x7E).contains(scalar.value) || scalar == "\n" || scalar == "\t"
            || extraCharacters.contains(scalar)
    }

    /// Characters the server cannot type – each only once, in order.
    func unsupportedCharacters(in text: String) -> [Unicode.Scalar] {
        var seen = Set<Unicode.Scalar>()
        return text.unicodeScalars.filter { !isSupported($0) && seen.insert($0).inserted }
    }

    func containsDeadKeys(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: deadKeys.contains)
    }
}

import Foundation

/// Tastaturlayout des Zielrechners für `/api/hid/paste`. Der Server übersetzt Zeichen → HID
/// (server/service/hid/paste.go) und **überspringt unbekannte Zeichen stillschweigend** – für
/// Passwörter fatal, deshalb wird hier vorher geprüft.
enum TypingLanguage: String, CaseIterable, Identifiable {
    case de, en, fr

    static let defaultsKey = "typingLanguage"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .de: return "Deutsch"
        case .en: return "Englisch (US)"
        case .fr: return "Französisch"
        }
    }

    /// Zusätzlich zu druckbarem ASCII, Tab und Zeilenumbruch (Stand paste.go im Fork).
    private var extraCharacters: Set<Unicode.Scalar> {
        switch self {
        case .de: return Set("§°²³´ÄÖÜßäöü€".unicodeScalars)
        case .en: return []
        case .fr: return Set("£§¨°µàçèéù€".unicodeScalars)
        }
    }

    /// Tottasten des Layouts: Der Zielrechner verbindet sie evtl. mit dem nächsten Zeichen
    /// (z. B. ^ + a = â). Nicht verboten, aber bei Passwörtern eine Warnung wert.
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

    /// Zeichen, die der Server nicht tippen kann – jedes nur einmal, in Reihenfolge.
    func unsupportedCharacters(in text: String) -> [Unicode.Scalar] {
        var seen = Set<Unicode.Scalar>()
        return text.unicodeScalars.filter { !isSupported($0) && seen.insert($0).inserted }
    }

    func containsDeadKeys(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: deadKeys.contains)
    }
}

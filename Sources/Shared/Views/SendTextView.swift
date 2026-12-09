import SwiftUI

/// Text oder Passwort am Zielrechner tippen lassen (über `/api/hid/paste`).
///
/// Für Passwörter verdeckt eingeben (auf iPhone/iPad mit Autofill aus „Passwörter“), prüfen,
/// ob jedes Zeichen im gewählten Layout tippbar ist, dann senden. Der Text wird nirgends
/// gespeichert und beim Schließen verworfen.
struct SendTextView: View {
    let remote: RemoteController

    @Environment(\.dismiss) private var dismiss
    @AppStorage(TypingLanguage.defaultsKey) private var language = TypingLanguage.de
    @AppStorage("sendTextPressEnter") private var pressEnter = false
    @State private var text = ""
    @State private var reveal = false

    /// Server-Grenze 1024 Zeichen, etwas Luft für das Enter.
    private let maxLength = 1000

    private var unsupported: [Unicode.Scalar] { language.unsupportedCharacters(in: text) }

    private var canSend: Bool {
        !text.isEmpty && unsupported.isEmpty && text.unicodeScalars.count <= maxLength
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Group {
                        if reveal {
                            TextField("Text oder Passwort", text: $text)
                        } else {
                            SecureField("Text oder Passwort", text: $text)
                        }
                    }
                    #if os(iOS)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit { if canSend { send() } }

                    Toggle("Anzeigen", isOn: $reveal)
                } footer: {
                    problems
                }

                Section {
                    Picker("Layout Zielrechner", selection: $language) {
                        ForEach(TypingLanguage.allCases) { language in
                            Text(language.title).tag(language)
                        }
                    }
                    Toggle("Danach Enter drücken", isOn: $pressEnter)
                } footer: {
                    Text("Wird Zeichen für Zeichen auf der Tastatur des Zielrechners getippt "
                         + "(ca. 30 ms pro Zeichen). Das Layout muss zu dem am Zielrechner passen.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Text senden")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Senden", action: send)
                        .disabled(!canSend)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
        .onDisappear { text = "" }
    }

    @ViewBuilder
    private var problems: some View {
        if !unsupported.isEmpty {
            // Verdeckt nur die Anzahl nennen, damit kein Teil des Passworts sichtbar wird.
            Label(reveal
                  ? "Nicht tippbar in \(language.title): \(unsupported.map { "„\(Character($0))“" }.joined(separator: " "))"
                  : "\(unsupported.count) Zeichen sind in \(language.title) nicht tippbar – „Anzeigen“ zeigt welche.",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else if text.unicodeScalars.count > maxLength {
            Label("Höchstens \(maxLength) Zeichen auf einmal.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else if language.containsDeadKeys(text) {
            Label("Enthält Tottasten (z. B. ^ oder ´) – am Zielrechner können sie sich mit dem "
                  + "nächsten Zeichen verbinden.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func send() {
        guard canSend else { return }
        remote.type(pressEnter ? text + "\n" : text, language: language.rawValue)
        text = ""
        dismiss()
    }
}

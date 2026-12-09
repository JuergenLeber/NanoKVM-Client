import SwiftUI

/// Has the target type text or a password (via `/api/hid/paste`).
///
/// Enter passwords hidden (on iPhone/iPad with AutoFill from Passwords), check that every
/// character can be typed in the chosen layout, then send. The text is never stored and is
/// discarded when the dialog closes.
struct SendTextView: View {
    let remote: RemoteController

    @Environment(\.dismiss) private var dismiss
    @AppStorage(TypingLanguage.defaultsKey) private var language = TypingLanguage.de
    @AppStorage("sendTextPressEnter") private var pressEnter = false
    @State private var text = ""
    @State private var reveal = false

    /// Server limit is 1024 characters; leave some room for the Enter.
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
                            TextField("Text or password", text: $text)
                        } else {
                            SecureField("Text or password", text: $text)
                        }
                    }
                    #if os(iOS)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit { if canSend { send() } }

                    Toggle("Show", isOn: $reveal)
                } footer: {
                    problems
                }

                Section {
                    Picker("Target keyboard layout", selection: $language) {
                        ForEach(TypingLanguage.allCases) { language in
                            Text(language.title).tag(language)
                        }
                    }
                    Toggle("Press Enter afterwards", isOn: $pressEnter)
                } footer: {
                    Text("Typed character by character on the target's keyboard (about 30 ms per character). The layout must match the one set on the target.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Send Text")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: send)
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
            // While hidden, only show the count so no part of the password becomes visible.
            Label(reveal
                  ? String(localized: "Cannot be typed in \(language.title): \(unsupported.map { "“\(Character($0))”" }.joined(separator: " "))")
                  : String(localized: "\(unsupported.count) characters cannot be typed in \(language.title) – “Show” reveals which."),
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else if text.unicodeScalars.count > maxLength {
            Label("At most \(maxLength) characters at a time.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else if language.containsDeadKeys(text) {
            Label("Contains dead keys (e.g. ^ or ´) – the target may combine them with the next character.",
                  systemImage: "exclamationmark.triangle")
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

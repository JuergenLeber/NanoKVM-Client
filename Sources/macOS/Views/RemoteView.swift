import SwiftUI

struct RemoteView: View {
    let remote: RemoteController
    var onDisconnect: () -> Void

    @State private var keyboardCapture: KeyboardCaptureController
    @State private var showsSendText = false

    init(remote: RemoteController, onDisconnect: @escaping () -> Void) {
        self.remote = remote
        self.onDisconnect = onDisconnect
        _keyboardCapture = State(initialValue: KeyboardCaptureController(remote: remote))
    }

    var body: some View {
        RemoteScreenView(remote: remote) { keyboardCapture.start() }
            .overlay(alignment: .top) { statusBanner }
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        keyboardCapture.toggle()
                    } label: {
                        Label(keyboardCapture.isCapturing ? String(localized: "Release Keyboard") : String(localized: "Capture Keyboard"),
                              systemImage: keyboardCapture.isCapturing ? "keyboard.fill" : "keyboard")
                    }
                    .help("Clicking into the picture captures the keyboard, ⌃⌥⎋ releases it")

                    Button {
                        // Otherwise the keystrokes would go to the target instead of the dialog.
                        keyboardCapture.stop()
                        showsSendText = true
                    } label: {
                        Label("Send Text/Password", systemImage: "key.horizontal")
                    }
                    .help("Have the target type text or a password")

                    Button {
                        remote.sendCombo(modifiers: HIDModifier.leftCtrl | HIDModifier.leftAlt, key: HIDUsage.delete)
                    } label: {
                        Label("Ctrl+Alt+Del", systemImage: "command.square")
                    }

                    Button(role: .destructive) {
                        keyboardCapture.stop()
                        remote.disconnect()
                        onDisconnect()
                    } label: {
                        Label("Disconnect", systemImage: "xmark.circle")
                    }
                }
            }
            .sheet(isPresented: $showsSendText) {
                SendTextView(remote: remote)
            }
            .onDisappear {
                keyboardCapture.stop()
                remote.disconnect()
            }
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch remote.state {
        case .connecting:
            banner(String(localized: "Connecting …"))
        case .failed(let message):
            banner(message)
        case .connected:
            if keyboardCapture.isCapturing {
                banner(keyboardCapture.usesEventTap
                       ? String(localized: "Keyboard captured – ⌃⌥⎋ to release")
                       : String(localized: "Keyboard captured without system shortcuts – allow Accessibility for ⌘⇥ etc."))
            }
        }
    }

    private func banner(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.top, 8)
            .allowsHitTesting(false)
    }
}

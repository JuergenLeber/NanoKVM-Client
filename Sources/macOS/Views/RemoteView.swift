import SwiftUI

struct RemoteView: View {
    let remote: RemoteController
    var onDisconnect: () -> Void

    @State private var keyboardCapture: KeyboardCaptureController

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
                        Label(keyboardCapture.isCapturing ? "Tastatur freigeben" : "Tastatur abfangen",
                              systemImage: keyboardCapture.isCapturing ? "keyboard.fill" : "keyboard")
                    }
                    .help("Ins Bild klicken fängt die Tastatur ab, ⌃⌥⎋ gibt sie frei")

                    Button {
                        remote.sendCombo(modifiers: HIDModifier.leftCtrl | HIDModifier.leftAlt, key: HIDUsage.delete)
                    } label: {
                        Label("Strg+Alt+Entf", systemImage: "command.square")
                    }

                    Button(role: .destructive) {
                        keyboardCapture.stop()
                        remote.disconnect()
                        onDisconnect()
                    } label: {
                        Label("Trennen", systemImage: "xmark.circle")
                    }
                }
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
            banner("Verbinde …")
        case .failed(let message):
            banner(message)
        case .connected:
            if keyboardCapture.isCapturing {
                banner(keyboardCapture.usesEventTap
                       ? "Tastatur wird abgefangen – ⌃⌥⎋ zum Freigeben"
                       : "Tastatur abgefangen ohne Systemkürzel – Bedienungshilfen erlauben für ⌘⇥ & Co.")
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

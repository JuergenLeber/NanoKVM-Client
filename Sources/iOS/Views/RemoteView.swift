import SwiftUI

struct RemoteView: View {
    let remote: RemoteController
    var onDisconnect: () -> Void

    @State private var showsSoftwareKeyboard = false
    @AppStorage(PadKeymap.typingLanguageDefaultsKey) private var typingLanguage = "de"
    @AppStorage(PadKeymap.swapISOKeysDefaultsKey) private var swapISOKeys = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RemoteScreenView(remote: remote,
                         showsSoftwareKeyboard: $showsSoftwareKeyboard,
                         typingLanguage: typingLanguage,
                         swapISOKeys: swapISOKeys)
            .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
            .background(.black)
            .overlay(alignment: .top) { statusBanner }
            .persistentSystemOverlays(.hidden)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showsSoftwareKeyboard.toggle()
                    } label: {
                        Label(showsSoftwareKeyboard ? "Tastatur ausblenden" : "Tastatur einblenden",
                              systemImage: showsSoftwareKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
                    }

                    specialKeysMenu
                    settingsMenu

                    Button(role: .destructive) {
                        remote.disconnect()
                        onDisconnect()
                    } label: {
                        Label("Trennen", systemImage: "xmark.circle")
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                // App im Hintergrund → keyUp kommt nie an, also alles loslassen.
                if phase != .active { remote.releaseAll() }
            }
            .onDisappear { remote.disconnect() }
    }

    /// Tasten, die es auf der Bildschirmtastatur nicht gibt oder die iPadOS selbst behält.
    private var specialKeysMenu: some View {
        Menu {
            Button("Strg+Alt+Entf") {
                remote.sendCombo(modifiers: HIDModifier.leftCtrl | HIDModifier.leftAlt, key: HIDUsage.delete)
            }
            Button("Esc") { remote.tap(HIDUsage.escape) }
            Button("Tab") { remote.tap(HIDUsage.tab) }
            Button("Windows / ⌘") { remote.tapModifier(HIDModifier.leftGUI) }
            Button("Alt+Tab") { remote.sendCombo(modifiers: HIDModifier.leftAlt, key: HIDUsage.tab) }
            Button("Alt+F4") { remote.sendCombo(modifiers: HIDModifier.leftAlt, key: HIDUsage.f4) }
            Button("Druck") { remote.tap(HIDUsage.printScreen) }
            Menu("F-Tasten") {
                ForEach(0..<12, id: \.self) { index in
                    Button("F\(index + 1)") { remote.tap(HIDUsage.f1 + UInt8(index)) }
                }
            }
        } label: {
            Label("Sondertasten", systemImage: "command")
        }
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Layout Zielrechner (Bildschirmtastatur)", selection: $typingLanguage) {
                Text("Deutsch").tag("de")
                Text("Englisch (US)").tag("en")
                Text("Französisch").tag("fr")
            }
            .pickerStyle(.menu)
            Toggle("^ und < tauschen", isOn: $swapISOKeys)
        } label: {
            Label("Einstellungen", systemImage: "gearshape")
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
            EmptyView()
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

import SwiftUI

struct RemoteView: View {
    let remote: RemoteController
    var onDisconnect: () -> Void

    @State private var showsSoftwareKeyboard = false
    @AppStorage("showsKeyBar") private var showsKeyBar = true
    @AppStorage(TargetOS.defaultsKey) private var targetOS = TargetOS.windows
    @AppStorage(TypingLanguage.defaultsKey) private var typingLanguage = TypingLanguage.de
    @State private var showsSendText = false
    @State private var screenFocusRequest = 0
    @State private var zoomScale: CGFloat = 1
    @State private var zoomResetRequest = 0
    @AppStorage(PadKeymap.swapISOKeysDefaultsKey) private var swapISOKeys = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            RemoteScreenView(remote: remote,
                             showsSoftwareKeyboard: $showsSoftwareKeyboard,
                             typingLanguage: typingLanguage.rawValue,
                             swapISOKeys: swapISOKeys,
                             focusRequest: screenFocusRequest,
                             zoomResetRequest: zoomResetRequest,
                             onZoomChange: { zoomScale = $0 })
                .ignoresSafeArea(.container, edges: showsKeyBar ? .horizontal : [.horizontal, .bottom])
                .overlay(alignment: .bottomTrailing) { zoomBadge }
            // Sitzt über der Bildschirmtastatur, wenn die eingeblendet ist.
            if showsKeyBar {
                KeyBarView(remote: remote, targetOS: $targetOS) { showsSendText = true }
            }
        }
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

                Button {
                    showsKeyBar.toggle()
                } label: {
                    Label(showsKeyBar ? "Tastenleiste ausblenden" : "Tastenleiste einblenden",
                          systemImage: showsKeyBar ? "rectangle.bottomthird.inset.filled" : "rectangle")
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
        .sheet(isPresented: $showsSendText, onDismiss: { screenFocusRequest += 1 }) {
            SendTextView(remote: remote)
        }
        .onChange(of: scenePhase) { _, phase in
            // App im Hintergrund → keyUp kommt nie an, also alles loslassen.
            if phase != .active { remote.releaseAll() }
        }
        .onDisappear { remote.disconnect() }
    }

    /// Seltener gebrauchte Tasten, die nicht in der Tastenleiste sind.
    private var specialKeysMenu: some View {
        Menu {
            Button("Text/Passwort senden …", systemImage: "key.horizontal") { showsSendText = true }
            Menu("F-Tasten") {
                ForEach(0..<12, id: \.self) { index in
                    Button("F\(index + 1)") { remote.tap(HIDUsage.f1 + UInt8(index)) }
                }
            }
            Button("Druck") { remote.tap(HIDUsage.printScreen) }
            Button("Einfg") { remote.tap(HIDUsage.insert) }
            Button("Entf") { remote.tap(HIDUsage.delete) }
            Button("Pos1") { remote.tap(HIDUsage.home) }
            Button("Ende") { remote.tap(HIDUsage.end) }
            Button("Bild ↑") { remote.tap(HIDUsage.pageUp) }
            Button("Bild ↓") { remote.tap(HIDUsage.pageDown) }
            Button("Feststelltaste") { remote.tap(HIDUsage.capsLock) }
        } label: {
            Label("Weitere Tasten", systemImage: "command")
        }
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Zielsystem (Tastenleiste)", selection: $targetOS) {
                ForEach(TargetOS.allCases) { os in
                    Text(os.title).tag(os)
                }
            }
            .pickerStyle(.menu)
            Picker("Layout Zielrechner (Bildschirmtastatur)", selection: $typingLanguage) {
                ForEach(TypingLanguage.allCases) { language in
                    Text(language.title).tag(language)
                }
            }
            .pickerStyle(.menu)
            Toggle("^ und < tauschen", isOn: $swapISOKeys)
        } label: {
            Label("Einstellungen", systemImage: "gearshape")
        }
    }

    /// Nur sichtbar, wenn gezoomt: Faktor anzeigen, Tippen passt wieder ein.
    @ViewBuilder
    private var zoomBadge: some View {
        if zoomScale > 1.01 {
            Button {
                zoomResetRequest += 1
            } label: {
                Label("\(Double(zoomScale).formatted(.number.precision(.fractionLength(1))))× · Einpassen",
                      systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(10)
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

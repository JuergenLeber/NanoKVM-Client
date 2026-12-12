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
    @AppStorage(VideoCodec.defaultsKey) private var videoCodec = VideoCodec.h264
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
            // Sits above the on-screen keyboard when that is shown.
            if showsKeyBar {
                KeyBarView(remote: remote, targetOS: $targetOS) { showsSendText = true }
            }
        }
        .background(.black)
        .overlay(alignment: .top) { statusBanner }
        .persistentSystemOverlays(.hidden)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                MouseJigglerMenu(remote: remote)
                DeviceMenu(remote: remote)

                Button {
                    showsSoftwareKeyboard.toggle()
                } label: {
                    Label(showsSoftwareKeyboard ? String(localized: "Hide Keyboard") : String(localized: "Show Keyboard"),
                          systemImage: showsSoftwareKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
                }

                Button {
                    showsKeyBar.toggle()
                } label: {
                    Label(showsKeyBar ? String(localized: "Hide Key Bar") : String(localized: "Show Key Bar"),
                          systemImage: showsKeyBar ? "rectangle.bottomthird.inset.filled" : "rectangle")
                }

                specialKeysMenu
                settingsMenu

                Button(role: .destructive) {
                    remote.disconnect()
                    onDisconnect()
                } label: {
                    Label("Disconnect", systemImage: "xmark.circle")
                }
            }
        }
        .sheet(isPresented: $showsSendText, onDismiss: { screenFocusRequest += 1 }) {
            SendTextView(remote: remote)
        }
        .onChange(of: videoCodec) { _, codec in remote.setVideoCodec(codec) }
        .onChange(of: scenePhase) { _, phase in
            // App in the background → keyUp never arrives, so release everything.
            if phase != .active { remote.releaseAll() }
            // The system usually drops the connections in the background; don't wait for the backoff.
            if phase == .active { remote.reconnectNow() }
        }
        .onDisappear { remote.disconnect() }
    }

    /// Less frequently used keys that are not on the key bar.
    private var specialKeysMenu: some View {
        Menu {
            Button("Send Text/Password …", systemImage: "key.horizontal") { showsSendText = true }
            Menu("Function Keys") {
                ForEach(0..<12, id: \.self) { index in
                    Button("F\(index + 1)") { remote.tap(HIDUsage.f1 + UInt8(index)) }
                }
            }
            Button("Print Screen") { remote.tap(HIDUsage.printScreen) }
            Button("Insert") { remote.tap(HIDUsage.insert) }
            Button("Delete") { remote.tap(HIDUsage.delete) }
            Button("Home") { remote.tap(HIDUsage.home) }
            Button("End") { remote.tap(HIDUsage.end) }
            Button("Page Up") { remote.tap(HIDUsage.pageUp) }
            Button("Page Down") { remote.tap(HIDUsage.pageDown) }
            Button("Caps Lock") { remote.tap(HIDUsage.capsLock) }
        } label: {
            Label("More Keys", systemImage: "command")
        }
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Target system (key bar)", selection: $targetOS) {
                ForEach(TargetOS.allCases) { os in
                    Text(os.title).tag(os)
                }
            }
            .pickerStyle(.menu)
            Picker("Target keyboard layout (on-screen keyboard)", selection: $typingLanguage) {
                ForEach(TypingLanguage.allCases) { language in
                    Text(language.title).tag(language)
                }
            }
            .pickerStyle(.menu)
            Toggle("Swap ^ and <", isOn: $swapISOKeys)
            Picker("Video", selection: $videoCodec) {
                ForEach(VideoCodec.allCases) { codec in
                    Text(codec.title).tag(codec)
                }
            }
            .pickerStyle(.menu)
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
    }

    /// Only visible while zoomed: shows the factor, tapping fits the picture again.
    @ViewBuilder
    private var zoomBadge: some View {
        if zoomScale > 1.01 {
            Button {
                zoomResetRequest += 1
            } label: {
                Label("\(Double(zoomScale).formatted(.number.precision(.fractionLength(1))))× · Fit",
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
            banner(String(localized: "Connecting …"))
        case .reconnecting(let attempt):
            banner(attempt > 1
                   ? String(localized: "Connection lost – reconnecting (attempt \(attempt)) …")
                   : String(localized: "Connection lost – reconnecting …"))
        case .failed(let message):
            banner(message)
        case .connected:
            if let notice = remote.notice { banner(notice) }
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

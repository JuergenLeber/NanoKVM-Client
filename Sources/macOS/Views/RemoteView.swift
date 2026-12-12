import SwiftUI

struct RemoteView: View {
    let remote: RemoteController
    var onDisconnect: () -> Void

    @State private var keyboardCapture: KeyboardCaptureController
    @State private var showsSendText = false
    @State private var zoom = MacZoomController()
    @AppStorage(VideoCodec.defaultsKey) private var videoCodec = VideoCodec.h264

    init(remote: RemoteController, onDisconnect: @escaping () -> Void) {
        self.remote = remote
        self.onDisconnect = onDisconnect
        _keyboardCapture = State(initialValue: KeyboardCaptureController(remote: remote))
    }

    var body: some View {
        RemoteScreenView(remote: remote, zoom: zoom) { keyboardCapture.start() }
            .overlay(alignment: .top) { statusBanner }
            .overlay(alignment: .bottomTrailing) { zoomBadge }
            .focusedSceneValue(\.zoomController, zoom)
            .toolbar {
                ToolbarItemGroup {
                    MouseJigglerMenu(remote: remote)
                    DeviceMenu(remote: remote) { keyboardCapture.stop() }

                    ControlGroup {
                        Button { zoom.zoomOut() } label: {
                            Label("Zoom Out", systemImage: "minus.magnifyingglass")
                        }
                        .disabled(zoom.scale <= 1)
                        Button { zoom.zoomIn() } label: {
                            Label("Zoom In", systemImage: "plus.magnifyingglass")
                        }
                    }
                    .help("Zoom: pinch on the trackpad or ⌘+ / ⌘− / ⌘0")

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
            .onChange(of: videoCodec) { _, codec in remote.setVideoCodec(codec) }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                // After sleep the connections are gone; don't wait for the backoff.
                remote.reconnectNow()
            }
            .onDisappear {
                keyboardCapture.stop()
                remote.disconnect()
            }
    }

    /// Only visible while zoomed: shows the factor, clicking fits the picture again.
    @ViewBuilder
    private var zoomBadge: some View {
        if zoom.scale > 1.01 {
            Button {
                zoom.fit()
            } label: {
                Label("\(Double(zoom.scale).formatted(.number.precision(.fractionLength(1))))× · Fit",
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
            if let notice = remote.notice {
                banner(notice)
            } else if keyboardCapture.isCapturing {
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

import SwiftUI

@main
struct NanoKVMApp: App {
    var body: some Scene {
        WindowGroup("NanoKVM") {
            ContentView()
                .frame(minWidth: 640, minHeight: 400)
        }
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            KeyboardCommands()
            ZoomCommands()
            VideoCommands()
        }
    }
}

struct KeyboardCommands: Commands {
    @AppStorage(MacKeyTranslator.swapISOKeysDefaultsKey) private var swapISOKeys = false

    var body: some Commands {
        CommandMenu("Keyboard") {
            Toggle("Swap ^ and <", isOn: $swapISOKeys)
        }
    }
}

/// View menu: video transport. Applies to open windows too (see RemoteView).
struct VideoCommands: Commands {
    @AppStorage(VideoCodec.defaultsKey) private var videoCodec = VideoCodec.h264

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Picker("Video", selection: $videoCodec) {
                ForEach(VideoCodec.allCases) { codec in
                    Text(codec.title).tag(codec)
                }
            }
            Divider()
        }
    }
}

struct ContentView: View {
    @State private var remote: RemoteController?

    var body: some View {
        if let remote {
            RemoteView(remote: remote) { self.remote = nil }
                .navigationTitle(remote.session.config.host)
        } else {
            ConnectView { config, password in
                let controller = RemoteController(config: config)
                remote = controller
                Task { await controller.connect(password: password) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

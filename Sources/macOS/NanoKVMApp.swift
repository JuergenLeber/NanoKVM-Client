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

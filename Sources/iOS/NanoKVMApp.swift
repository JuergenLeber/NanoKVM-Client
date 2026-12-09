import SwiftUI

@main
struct NanoKVMApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var remote: RemoteController?

    var body: some View {
        NavigationStack {
            if let remote {
                RemoteView(remote: remote) { self.remote = nil }
                    .navigationTitle(remote.session.config.host)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                ConnectView { config, password in
                    let controller = RemoteController(config: config)
                    remote = controller
                    Task { await controller.connect(password: password) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("NanoKVM")
            }
        }
    }
}

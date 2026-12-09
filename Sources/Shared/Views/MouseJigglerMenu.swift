import SwiftUI

/// Toolbar menu for the NanoKVM's mouse jiggler: off, relative or absolute.
/// Only shown if the server offers it; the icon shows whether it is active.
struct MouseJigglerMenu: View {
    let remote: RemoteController

    var body: some View {
        if let mode = remote.mouseJiggler {
            Menu {
                Picker(selection: Binding(
                    get: { mode },
                    set: { newMode in Task { await remote.setMouseJiggler(newMode) } }
                )) {
                    ForEach(RemoteController.MouseJigglerMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                } label: {
                    Text("Mouse Jiggler – keeps the target awake")
                }
                .pickerStyle(.inline)
            } label: {
                Label(mode == .off
                      ? String(localized: "Mouse Jiggler: Off")
                      : String(localized: "Mouse Jiggler: \(mode.title)"),
                      systemImage: mode == .off ? "cursorarrow" : "cursorarrow.motionlines")
            }
            .disabled(remote.isUpdatingMouseJiggler)
            .help("Mouse jiggler: moves the mouse regularly so the target does not go to sleep")
        }
    }
}

import SwiftUI

/// Toolbar menu for actions on the target's hardware: reconnect USB and – if the NanoKVM has the
/// ATX connection – power and reset buttons. The icon turns green while the target's power LED is on.
/// Every action asks for confirmation first, since all of them interrupt the target.
struct DeviceMenu: View {
    let remote: RemoteController
    /// Called before the confirmation appears (macOS: release the keyboard, or the dialog gets no keys).
    var willConfirm: () -> Void = {}

    @State private var pendingAction: RemoteController.DeviceAction?

    var body: some View {
        Menu {
            if let powered = remote.isTargetPowered {
                // Only the LED reading: without the ATX cable it is always "off", so it does not
                // prove that the target is off.
                Section(powered ? String(localized: "Power LED: on") : String(localized: "Power LED: off (or ATX not connected)")) {
                    item(.powerShort)
                    item(.powerLong)
                    item(.reset)
                }
            }
            Section {
                item(.reconnectUSB)
            }
        } label: {
            Label(statusTitle, systemImage: "power")
                .foregroundStyle(remote.isTargetPowered == true ? AnyShapeStyle(.green) : AnyShapeStyle(.primary))
        }
        .disabled(remote.isPerformingDeviceAction)
        .help("Reconnect USB, power and reset buttons of the target")
        .confirmationDialog(pendingAction?.title ?? "",
                            isPresented: Binding(get: { pendingAction != nil },
                                                 set: { if !$0 { pendingAction = nil } }),
                            titleVisibility: .visible,
                            presenting: pendingAction) { action in
            Button(action.title, role: action.isDestructive ? .destructive : nil) {
                Task { await remote.perform(action) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.explanation)
        }
    }

    private var statusTitle: String {
        switch remote.isTargetPowered {
        case true?: return String(localized: "Power and USB – Power LED on")
        case false?: return String(localized: "Power and USB – Power LED off")
        case nil: return String(localized: "Power and USB")
        }
    }

    private func item(_ action: RemoteController.DeviceAction) -> some View {
        Button(role: action.isDestructive ? .destructive : nil) {
            willConfirm()
            pendingAction = action
        } label: {
            Label(action.title, systemImage: action.systemImage)
        }
    }
}

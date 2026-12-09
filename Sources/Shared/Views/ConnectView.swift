import SwiftUI

/// Connection dialog. Host/user in UserDefaults, password in the Keychain.
struct ConnectView: View {
    var onConnect: (DeviceConfig, String) -> Void

    @AppStorage("host") private var host = ""
    @AppStorage("username") private var username = "admin"
    @AppStorage("useHTTPS") private var useHTTPS = false
    @AppStorage("allowSelfSigned") private var allowSelfSigned = true
    @State private var password = ""
    @State private var savePassword = true

    var body: some View {
        Form {
            Section("NanoKVM") {
                TextField("Address (IP or hostname)", text: $host)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                Toggle("HTTPS", isOn: $useHTTPS)
                if useHTTPS {
                    Toggle("Allow self-signed certificate", isOn: $allowSelfSigned)
                }
            }
            Section("Login") {
                TextField("User", text: $username)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                SecureField("Password", text: $password)
                Toggle("Save password in Keychain", isOn: $savePassword)
            }
            Button("Connect", action: connect)
                .keyboardShortcut(.defaultAction)
                .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .formStyle(.grouped)
        .frame(maxWidth: 460)
        .padding()
        .onAppear {
            if password.isEmpty, let saved = Keychain.password(for: keychainAccount) { password = saved }
        }
    }

    private var keychainAccount: String { "\(username)@\(host)" }

    private func connect() {
        let config = DeviceConfig(
            host: host.trimmingCharacters(in: .whitespaces),
            useHTTPS: useHTTPS,
            allowSelfSigned: allowSelfSigned,
            username: username
        )
        if savePassword { Keychain.save(password: password, for: keychainAccount) }
        onConnect(config, password)
    }
}

import Foundation

struct DeviceConfig: Codable, Hashable {
    var host: String            // e.g. "192.168.1.50" or "nanokvm.local"
    var useHTTPS: Bool = false
    var allowSelfSigned: Bool = true
    var username: String = "admin"

    var baseURL: URL? { URL(string: "\(useHTTPS ? "https" : "http")://\(host)") }
}

enum NanoKVMError: LocalizedError {
    case invalidHost
    case login(String)
    case notLoggedIn
    case request(String)
    /// The endpoint does not exist on this NanoKVM (older firmware).
    case notSupported

    var errorDescription: String? {
        switch self {
        case .invalidHost: return String(localized: "Invalid address")
        case .login(let msg): return String(localized: "Login failed: \(msg)")
        case .notLoggedIn: return String(localized: "Not logged in")
        case .request(let msg): return String(localized: "Request failed: \(msg)")
        case .notSupported: return String(localized: "Not supported by this NanoKVM")
        }
    }
}

/// Response format of the NanoKVM server: {"code":0,"msg":"success","data":{…}}
struct APIResponse<T: Decodable>: Decodable {
    let code: Int
    let msg: String
    let data: T?
}

/// Login state and the shared URLSession for REST, video and WebSocket.
/// The JWT goes into the `nano-kvm-token` cookie (that is what middleware/jwt.go checks).
final class NanoKVMSession: NSObject, URLSessionDelegate {
    let config: DeviceConfig
    private(set) var token: String?

    private(set) lazy var urlSession = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

    init(config: DeviceConfig) {
        self.config = config
    }

    func login(password: String) async throws {
        guard let base = config.baseURL else { throw NanoKVMError.invalidHost }

        struct LoginBody: Encodable { let username: String; let password: String }
        struct LoginData: Decodable { let token: String }

        var request = URLRequest(url: base.appending(path: "api/auth/login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            LoginBody(username: config.username, password: try NanoKVMCrypto.encryptPassword(password))
        )

        let (data, _) = try await urlSession.data(for: request)
        let response = try JSONDecoder().decode(APIResponse<LoginData>.self, from: data)
        guard response.code == 0, let token = response.data?.token else {
            throw NanoKVMError.login(response.msg)
        }
        self.token = token   // "disabled" if authentication is turned off on the device
    }

    /// Request with the token cookie. `websocket: true` switches the scheme to ws/wss.
    func authorizedRequest(path: String, websocket: Bool = false) throws -> URLRequest {
        guard let base = config.baseURL else { throw NanoKVMError.invalidHost }
        guard let token else { throw NanoKVMError.notLoggedIn }

        var url = base.appending(path: path)
        if websocket, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = config.useHTTPS ? "wss" : "ws"
            url = components.url ?? url
        }
        var request = URLRequest(url: url)
        request.setValue("nano-kvm-token=\(token)", forHTTPHeaderField: "Cookie")
        return request
    }

    /// Has the target type text (`POST /api/hid/paste`, server/service/hid/paste.go).
    /// The server maps characters → HID according to `language` ("en", "de", "fr") and types at
    /// 30 ms per character; the response arrives once everything is typed. At most 1024 characters.
    func paste(_ text: String, language: String) async throws {
        struct PasteBody: Encodable { let content: String; let langue: String }
        let _: Empty? = try await call("api/hid/paste", method: "POST",
                                       json: PasteBody(content: text, langue: language))
    }

    // MARK: Mouse jiggler (server/service/vm/mouse_jiggler.go)

    struct MouseJigglerState: Decodable {
        let enabled: Bool
        let mode: String   // "relative" or "absolute"
    }

    /// Throws `.notSupported` on firmware without a mouse jiggler.
    func mouseJiggler() async throws -> MouseJigglerState {
        guard let state: MouseJigglerState = try await call("api/vm/mouse-jiggler") else {
            throw NanoKVMError.notSupported
        }
        return state
    }

    func setMouseJiggler(enabled: Bool, mode: String) async throws {
        struct Body: Encodable { let enabled: Bool; let mode: String }
        // The server registers this route with a trailing slash; posting to it directly
        // avoids gin's redirect.
        let _: Empty? = try await call("api/vm/mouse-jiggler/", method: "POST",
                                       json: Body(enabled: enabled, mode: mode))
    }

    // MARK: USB and ATX (server/service/hid/status.go, server/service/vm/gpio.go)

    /// Unplugs and replugs the NanoKVM's USB gadget (keyboard, mouse, virtual drive): the server
    /// rebinds the USB controller and reopens the HID devices. Answers after 1–3 seconds.
    func resetUSB() async throws {
        let _: Empty? = try await call("api/hid/reset", method: "POST")
    }

    enum ATXButton: String {
        case power, reset
    }

    /// Presses a button on the target's mainboard header for `milliseconds`
    /// (web UI: 800 ms for a short press, 12 s to force power off).
    func pressATX(_ button: ATXButton, milliseconds: Int) async throws {
        struct Body: Encodable { let type: String; let duration: Int }
        let _: Empty? = try await call("api/vm/gpio", method: "POST",
                                       json: Body(type: button.rawValue, duration: milliseconds))
    }

    struct ATXState: Decodable {
        /// Power LED of the target is on.
        let pwr: Bool
        /// HDD LED (only on the first hardware revision, otherwise always false).
        let hdd: Bool
    }

    /// Throws on hardware without ATX connection (the server cannot read the LED GPIO).
    func atxState() async throws -> ATXState {
        guard let state: ATXState = try await call("api/vm/gpio") else { throw NanoKVMError.notSupported }
        return state
    }

    // MARK: REST helper

    private struct Empty: Decodable {}

    /// Authorized request returning the `data` of `{code, msg, data}`. A 404 or a non-JSON
    /// answer means the server does not have this endpoint → `.notSupported`.
    private func call<T: Decodable>(_ path: String, method: String = "GET", json: Encodable? = nil) async throws -> T? {
        var request = try authorizedRequest(path: path)
        request.httpMethod = method
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(json)
        }
        let (data, response) = try await urlSession.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 { throw NanoKVMError.notSupported }
        guard let decoded = try? JSONDecoder().decode(APIResponse<T>.self, from: data) else {
            throw NanoKVMError.notSupported
        }
        guard decoded.code == 0 else { throw NanoKVMError.request(decoded.msg) }
        return decoded.data
    }

    /// URLSession retains its delegate strongly – call this on disconnect, or the session stays in memory.
    func invalidate() {
        urlSession.invalidateAndCancel()
        token = nil
    }

    // MARK: URLSessionDelegate – accept the NanoKVM's self-signed certificate

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if config.allowSelfSigned,
           space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           space.host == config.host,
           let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

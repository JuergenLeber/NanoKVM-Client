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

    var errorDescription: String? {
        switch self {
        case .invalidHost: return String(localized: "Invalid address")
        case .login(let msg): return String(localized: "Login failed: \(msg)")
        case .notLoggedIn: return String(localized: "Not logged in")
        case .request(let msg): return String(localized: "Request failed: \(msg)")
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
        struct Empty: Decodable {}

        var request = try authorizedRequest(path: "api/hid/paste")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(PasteBody(content: text, langue: language))

        let (data, _) = try await urlSession.data(for: request)
        let response = try JSONDecoder().decode(APIResponse<Empty>.self, from: data)
        guard response.code == 0 else { throw NanoKVMError.request(response.msg) }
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

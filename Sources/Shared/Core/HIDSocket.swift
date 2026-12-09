import Foundation

/// WebSocket `/api/ws` für Tastatur und Maus.
///
/// Binärnachrichten, erstes Byte = Typ (server/service/ws/client.go):
///   0 = Heartbeat              → [0]
///   1 = Tastatur-Report        → [1] + 8 Byte HID-Boot-Report
///   2 = Maus-Report            → [2] + 6 Byte (absolut) oder 4 Byte (relativ)
/// Der Server schickt JSON-Textnachrichten zurück (z. B. Capture-Status), die wir hier nur mitlesen.
final class HIDSocket {
    enum MessageType: UInt8 {
        case heartbeat = 0
        case keyboard = 1
        case mouse = 2
    }

    var onDisconnect: ((Error?) -> Void)?
    var onTextMessage: ((String) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var heartbeatTask: Task<Void, Never>?

    func connect(session: NanoKVMSession) throws {
        disconnect()
        let request = try session.authorizedRequest(path: "api/ws", websocket: true)
        let task = session.urlSession.webSocketTask(with: request)
        self.task = task
        task.resume()
        receiveLoop(task)

        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.send(.heartbeat, payload: [])
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func disconnect() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func sendKeyboard(_ report: [UInt8]) { send(.keyboard, payload: report) }
    func sendMouse(_ report: [UInt8]) { send(.mouse, payload: report) }

    private func send(_ type: MessageType, payload: [UInt8]) {
        guard let task else { return }
        task.send(.data(Data([type.rawValue] + payload))) { error in
            if let error { print("[HIDSocket] send error: \(error)") }
        }
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, self.task === task else { return }
            switch result {
            case .success(.string(let text)):
                self.onTextMessage?(text)
                self.receiveLoop(task)
            case .success:
                self.receiveLoop(task)
            case .failure(let error):
                self.onDisconnect?(error)
            }
        }
    }
}

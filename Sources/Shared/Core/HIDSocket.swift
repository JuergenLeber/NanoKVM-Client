import Foundation

/// WebSocket `/api/ws` for keyboard and mouse.
///
/// Binary messages, first byte = type (server/service/ws/client.go):
///   0 = heartbeat              → [0]
///   1 = keyboard report        → [1] + 8-byte HID boot report
///   2 = mouse report           → [2] + 6 bytes (absolute) or 4 bytes (relative)
/// The server sends JSON text messages back (e.g. capture status); we only listen to them.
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
                self?.ping(task)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func disconnect() {
        pongPending = false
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

    /// A connection that died without closing (Wi-Fi gone, device rebooted) only shows up
    /// when something has to come back – the pong. No pong until the next heartbeat = dead.
    private var pongPending = false

    private func ping(_ task: URLSessionWebSocketTask) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.task === task else { return }
            if self.pongPending {
                self.fail(task, URLError(.timedOut))
                return
            }
            self.pongPending = true
            task.sendPing { [weak self] error in
                DispatchQueue.main.async {
                    guard let self, self.task === task else { return }
                    if let error { self.fail(task, error) } else { self.pongPending = false }
                }
            }
        }
    }

    /// Reports the end of `task` once and stops using it. Main thread only.
    private func fail(_ task: URLSessionWebSocketTask, _ error: Error) {
        guard self.task === task else { return }
        disconnect()
        onDisconnect?(error)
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
                DispatchQueue.main.async { self.fail(task, error) }
            }
        }
    }
}

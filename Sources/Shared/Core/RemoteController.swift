import CoreGraphics
import Foundation
import Observation

/// Bündelt eine Verbindung: Login, Video, HID. Plattformunabhängig –
/// die Plattformschicht (macOS/iOS) übersetzt nur Eingaben und zeigt Bilder an.
@Observable
final class RemoteController {
    enum State: Equatable {
        case connecting
        case connected
        case failed(String)
    }

    private(set) var state: State = .connecting
    private(set) var videoSize: CGSize = .zero

    /// Direkt an die Bild-View, ohne SwiftUI-Neuberechnung pro Frame.
    @ObservationIgnored var onFrame: ((CGImage) -> Void)?

    let session: NanoKVMSession
    private let hid = HIDSocket()
    private let video = MJPEGStream()
    @ObservationIgnored private var keyboard = KeyboardReport()
    @ObservationIgnored private var mouse = AbsoluteMouseReport()

    init(config: DeviceConfig) {
        session = NanoKVMSession(config: config)
    }

    @MainActor
    func connect(password: String) async {
        state = .connecting
        do {
            try await session.login(password: password)

            hid.onDisconnect = { [weak self] error in
                DispatchQueue.main.async { self?.state = .failed("HID getrennt: \(error?.localizedDescription ?? "-")") }
            }
            try hid.connect(session: session)

            video.onFrame = { [weak self] image in
                guard let self else { return }
                let size = CGSize(width: image.width, height: image.height)
                if size != self.videoSize { self.videoSize = size }
                self.onFrame?(image)
            }
            video.onEnd = { [weak self] error in
                // TODO: automatischer Reconnect mit Backoff
                if let error { self?.state = .failed("Video beendet: \(error.localizedDescription)") }
            }
            try video.start(session: session)

            state = .connected
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func disconnect() {
        releaseAll()
        video.stop()
        hid.disconnect()
        session.invalidate()
    }

    // MARK: Tastatur

    func key(_ usage: UInt8, down: Bool) {
        if keyboard.key(usage, down: down) { hid.sendKeyboard(keyboard.bytes) }
    }

    func modifier(_ bit: UInt8, down: Bool) {
        if keyboard.modifier(bit, down: down) { hid.sendKeyboard(keyboard.bytes) }
    }

    /// Einmal drücken und loslassen (z. B. Caps Lock).
    func tap(_ usage: UInt8) {
        key(usage, down: true)
        key(usage, down: false)
    }

    /// Kombination senden, z. B. Ctrl+Alt+Entf.
    func sendCombo(modifiers: UInt8, key usage: UInt8) {
        var report = KeyboardReport()
        _ = report.modifier(modifiers, down: true)
        hid.sendKeyboard(report.bytes)
        _ = report.key(usage, down: true)
        hid.sendKeyboard(report.bytes)
        report.reset()
        hid.sendKeyboard(report.bytes)
    }

    func releaseAll() {
        keyboard.reset()
        hid.sendKeyboard(keyboard.bytes)
        mouse.reset()
        hid.sendMouse(mouse.bytes())
    }

    // MARK: Maus (absolut)

    func mouseMove(nx: Double, ny: Double) {
        mouse.move(nx: nx, ny: ny)
        hid.sendMouse(mouse.bytes())
    }

    func mouseButton(_ button: AbsoluteMouseReport.Button, down: Bool) {
        mouse.button(button, down: down)
        hid.sendMouse(mouse.bytes())
    }

    /// steps > 0 = hoch, < 0 = runter
    func scroll(steps: Int) {
        guard steps != 0 else { return }
        let step: Int8 = steps > 0 ? 1 : -1
        for _ in 0..<min(abs(steps), 10) {
            hid.sendMouse(mouse.bytes(wheel: step))
        }
    }
}

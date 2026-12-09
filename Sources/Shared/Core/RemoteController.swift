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
        typingQueue.removeAll()
        releaseAll()
        video.stop()
        hid.disconnect()
        session.invalidate()
    }

    // MARK: Tastatur

    func key(_ usage: UInt8, down: Bool) {
        guard keyboard.key(usage, down: down) else { return }
        sendKeyboardState()
        if !down { consumeOneShotLatches() }
    }

    func modifier(_ bit: UInt8, down: Bool) {
        if keyboard.modifier(bit, down: down) { sendKeyboardState() }
    }

    /// Aktueller Zustand = echte Tasten + eingerastete Modifier + Modifier einer laufenden Kombination.
    private func sendKeyboardState() {
        var bytes = keyboard.bytes
        bytes[0] |= latchMask | comboModifiers
        hid.sendKeyboard(bytes)
    }

    /// Einmal drücken und loslassen (z. B. Caps Lock).
    func tap(_ usage: UInt8) {
        key(usage, down: true)
        key(usage, down: false)
    }

    /// Kombination senden, z. B. Ctrl+Alt+Entf.
    func sendCombo(modifiers: UInt8, key usage: UInt8) {
        heldComboRelease?.cancel()
        comboModifiers = modifiers
        sendKeyboardState()
        tap(usage)
        comboModifiers = 0
        sendKeyboardState()
    }

    /// Wie `sendCombo`, aber die Modifier bleiben noch `holdFor` gedrückt. Erneutes Antippen
    /// innerhalb der Zeit schickt nur die Taste nochmal – so lässt sich mit Alt+Tab bzw. ⌘⇥
    /// durch die Fenster schalten; losgelassen wird erst danach (= Auswahl übernehmen).
    @MainActor
    func holdCombo(modifiers: UInt8, key usage: UInt8, holdFor duration: Duration = .seconds(1)) {
        heldComboRelease?.cancel()
        if comboModifiers != modifiers {
            comboModifiers = modifiers
            sendKeyboardState()
        }
        tap(usage)
        heldComboRelease = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard let self, !Task.isCancelled else { return }
            self.comboModifiers = 0
            self.sendKeyboardState()
        }
    }

    @ObservationIgnored private var comboModifiers: UInt8 = 0
    @ObservationIgnored private var heldComboRelease: Task<Void, Never>?

    // MARK: Eingerastete Modifier (Tastenleiste)

    enum ModifierLatch {
        /// Gilt für die nächste Taste bzw. den nächsten Klick.
        case once
        /// Bleibt gedrückt, bis er wieder gelöst wird.
        case locked
    }

    /// HID-Modifier-Bit → Zustand. Wird beobachtet, damit die Tastenleiste ihn anzeigt.
    private(set) var latches: [UInt8: ModifierLatch] = [:]

    private var latchMask: UInt8 { latches.keys.reduce(0, |) }

    /// Aus → einmal → fest → aus.
    func cycleLatch(_ bit: UInt8) {
        switch latches[bit] {
        case nil: latches[bit] = .once
        case .once: latches[bit] = .locked
        case .locked: latches[bit] = nil
        }
        sendKeyboardState()
    }

    private func consumeOneShotLatches() {
        let before = latches.count
        latches = latches.filter { $0.value == .locked }
        if latches.count != before { sendKeyboardState() }
    }

    /// Modifier allein drücken und loslassen (z. B. Windows-Taste).
    func tapModifier(_ bit: UInt8) {
        modifier(bit, down: true)
        modifier(bit, down: false)
    }

    // MARK: Text tippen (Bildschirmtastatur)

    private enum TypingItem {
        case text(String, language: String)
        case key(UInt8)
    }

    @ObservationIgnored private var typingQueue: [TypingItem] = []
    @ObservationIgnored private var isTyping = false

    /// Text über `/api/hid/paste` tippen. Reihenfolge bleibt erhalten, auch gemischt mit `typeKey`;
    /// Zeichen, die während einer laufenden Anfrage kommen, werden zu einer Anfrage zusammengefasst.
    @MainActor
    func type(_ text: String, language: String) {
        if case .text(let pending, let pendingLanguage)? = typingQueue.last,
           pendingLanguage == language, pending.count + text.count <= 1000 {
            typingQueue[typingQueue.count - 1] = .text(pending + text, language: language)
        } else {
            typingQueue.append(.text(text, language: language))
        }
        drainTypingQueue()
    }

    /// Einzelne Taste in derselben Warteschlange wie `type` (z. B. Backspace).
    @MainActor
    func typeKey(_ usage: UInt8) {
        typingQueue.append(.key(usage))
        drainTypingQueue()
    }

    @MainActor
    private func drainTypingQueue() {
        guard !isTyping, !typingQueue.isEmpty else { return }
        isTyping = true
        let item = typingQueue.removeFirst()
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch item {
            case .text(let text, let language):
                do { try await self.session.paste(text, language: language) }
                catch { print("[RemoteController] paste error: \(error)") }
            case .key(let usage):
                self.tap(usage)
            }
            self.isTyping = false
            self.drainTypingQueue()
        }
    }

    func releaseAll() {
        heldComboRelease?.cancel()
        comboModifiers = 0
        if !latches.isEmpty { latches = [:] }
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
        if !down { consumeOneShotLatches() }   // z. B. Strg+Klick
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

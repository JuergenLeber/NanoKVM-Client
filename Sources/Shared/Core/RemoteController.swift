import CoreGraphics
import Foundation
import Observation

/// Bundles one connection: login, video, HID. Platform-independent –
/// the platform layer (macOS/iOS) only translates input and displays frames.
@Observable
final class RemoteController {
    enum State: Equatable {
        case connecting
        case connected
        case failed(String)
    }

    private(set) var state: State = .connecting
    private(set) var videoSize: CGSize = .zero

    /// Goes straight to the image view, without a SwiftUI update per frame.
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
                DispatchQueue.main.async { self?.state = .failed(String(localized: "HID disconnected: \(error?.localizedDescription ?? "-")")) }
            }
            try hid.connect(session: session)

            video.onFrame = { [weak self] image in
                guard let self else { return }
                let size = CGSize(width: image.width, height: image.height)
                if size != self.videoSize { self.videoSize = size }
                self.onFrame?(image)
            }
            video.onEnd = { [weak self] error in
                // TODO: automatic reconnect with backoff
                if let error { self?.state = .failed(String(localized: "Video ended: \(error.localizedDescription)")) }
            }
            try video.start(session: session)

            state = .connected
            await loadMouseJiggler()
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

    // MARK: Mouse jiggler (only on firmware that offers it)

    enum MouseJigglerMode: String, CaseIterable, Identifiable {
        case off, relative, absolute

        var id: String { rawValue }

        var title: String {
            switch self {
            case .off: return String(localized: "Off")
            case .relative: return String(localized: "Relative")
            case .absolute: return String(localized: "Absolute")
            }
        }
    }

    /// nil = this NanoKVM has no mouse jiggler → the UI hides the control.
    private(set) var mouseJiggler: MouseJigglerMode?
    private(set) var isUpdatingMouseJiggler = false

    @MainActor
    func loadMouseJiggler() async {
        do {
            let state = try await session.mouseJiggler()
            mouseJiggler = state.enabled ? (MouseJigglerMode(rawValue: state.mode) ?? .relative) : .off
        } catch {
            mouseJiggler = nil
        }
    }

    @MainActor
    func setMouseJiggler(_ mode: MouseJigglerMode) async {
        guard mode != mouseJiggler, !isUpdatingMouseJiggler else { return }
        isUpdatingMouseJiggler = true
        defer { isUpdatingMouseJiggler = false }
        let previous = mouseJiggler
        mouseJiggler = mode   // show the choice right away
        do {
            // The server keeps the last mode; "off" is enabled = false.
            try await session.setMouseJiggler(enabled: mode != .off,
                                              mode: mode == .off ? MouseJigglerMode.relative.rawValue : mode.rawValue)
        } catch {
            print("[RemoteController] mouse jiggler error: \(error)")
            mouseJiggler = previous
            await loadMouseJiggler()   // show what the server really has
        }
    }

    // MARK: Keyboard

    func key(_ usage: UInt8, down: Bool) {
        guard keyboard.key(usage, down: down) else { return }
        sendKeyboardState()
        if !down { consumeOneShotLatches() }
    }

    func modifier(_ bit: UInt8, down: Bool) {
        if keyboard.modifier(bit, down: down) { sendKeyboardState() }
    }

    /// Current state = physical keys + latched modifiers + modifiers of a running combo.
    private func sendKeyboardState() {
        var bytes = keyboard.bytes
        bytes[0] |= latchMask | comboModifiers
        hid.sendKeyboard(bytes)
    }

    /// Press and release once (e.g. Caps Lock).
    func tap(_ usage: UInt8) {
        key(usage, down: true)
        key(usage, down: false)
    }

    /// Sends a combo, e.g. Ctrl+Alt+Del.
    func sendCombo(modifiers: UInt8, key usage: UInt8) {
        heldComboRelease?.cancel()
        comboModifiers = modifiers
        sendKeyboardState()
        tap(usage)
        comboModifiers = 0
        sendKeyboardState()
    }

    /// Like `sendCombo`, but the modifiers stay pressed for `holdFor`. Tapping again within that
    /// time only sends the key again – this way Alt+Tab or ⌘⇥ cycles through windows; the
    /// modifiers are released afterwards (= accept the selection).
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

    // MARK: Latched modifiers (key bar)

    enum ModifierLatch {
        /// Applies to the next key or the next click.
        case once
        /// Stays pressed until released again.
        case locked
    }

    /// HID modifier bit → state. Observed so the key bar can show it.
    private(set) var latches: [UInt8: ModifierLatch] = [:]

    private var latchMask: UInt8 { latches.keys.reduce(0, |) }

    /// Off → once → locked → off.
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

    /// Press and release a modifier on its own (e.g. the Windows key).
    func tapModifier(_ bit: UInt8) {
        modifier(bit, down: true)
        modifier(bit, down: false)
    }

    // MARK: Typing text (on-screen keyboard)

    private enum TypingItem {
        case text(String, language: String)
        case key(UInt8)
    }

    @ObservationIgnored private var typingQueue: [TypingItem] = []
    @ObservationIgnored private var isTyping = false

    /// Types text via `/api/hid/paste`. Order is preserved, also when mixed with `typeKey`;
    /// characters arriving while a request is running are merged into one request.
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

    /// A single key in the same queue as `type` (e.g. Backspace).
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

    // MARK: Mouse (absolute)

    func mouseMove(nx: Double, ny: Double) {
        mouse.move(nx: nx, ny: ny)
        hid.sendMouse(mouse.bytes())
    }

    func mouseButton(_ button: AbsoluteMouseReport.Button, down: Bool) {
        mouse.button(button, down: down)
        hid.sendMouse(mouse.bytes())
        if !down { consumeOneShotLatches() }   // e.g. Ctrl+click
    }

    /// steps > 0 = up, < 0 = down
    func scroll(steps: Int) {
        guard steps != 0 else { return }
        let step: Int8 = steps > 0 ? 1 : -1
        for _ in 0..<min(abs(steps), 10) {
            hid.sendMouse(mouse.bytes(wheel: step))
        }
    }
}

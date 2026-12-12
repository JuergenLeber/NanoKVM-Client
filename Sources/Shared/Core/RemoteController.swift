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
        /// The connection dropped; a new attempt starts after a growing delay.
        case reconnecting(attempt: Int)
        case failed(String)
    }

    private(set) var state: State = .connecting
    private(set) var videoSize: CGSize = .zero

    /// Goes straight to the image view, without a SwiftUI update per frame.
    @ObservationIgnored var onFrame: ((CGImage) -> Void)?

    let session: NanoKVMSession
    private let hid = HIDSocket()
    @ObservationIgnored private var video: VideoStream
    /// The codec actually in use; can differ from the setting after a fallback to MJPEG.
    private(set) var videoCodec: VideoCodec
    /// H.264 has shown a picture on this connection – only then is an end a lost connection
    /// and not a sign that this NanoKVM cannot do H.264.
    @ObservationIgnored private var hasH264Frame = false
    @ObservationIgnored private var keyboard = KeyboardReport()
    @ObservationIgnored private var mouse = AbsoluteMouseReport()

    /// Kept in memory only, so a dropped connection can log in again (the token may have expired).
    @ObservationIgnored private var password: String?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var isClosed = false

    init(config: DeviceConfig, videoCodec: VideoCodec = .current) {
        session = NanoKVMSession(config: config)
        self.videoCodec = videoCodec
        video = Self.makeVideoStream(videoCodec)
    }

    private static func makeVideoStream(_ codec: VideoCodec) -> VideoStream {
        switch codec {
        case .h264: return H264Stream()
        case .mjpeg: return MJPEGStream()
        }
    }

    /// Switches the video transport of the running connection.
    @MainActor
    func setVideoCodec(_ codec: VideoCodec) {
        guard codec != videoCodec else { return }
        video.stop()
        videoCodec = codec
        video = Self.makeVideoStream(codec)
        guard state == .connected else { return }   // a reconnect picks it up
        do { try startVideo() } catch { connectionLost(error) }
    }

    @MainActor
    func connect(password: String) async {
        self.password = password
        state = .connecting
        do {
            try await openStreams(password: password)
            state = .connected
            startATXPolling()
            await loadMouseJiggler()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func disconnect() {
        isClosed = true
        atxPollTask?.cancel()
        noticeTask?.cancel()
        reconnectTask?.cancel()
        reconnectTask = nil
        password = nil
        typingQueue.removeAll()
        releaseAll()
        video.stop()
        hid.disconnect()
        session.invalidate()
    }

    /// Skips the remaining wait of a pending reconnect (e.g. when the app comes back to the foreground).
    @MainActor
    func reconnectNow() {
        // Only while waiting; an attempt that is already running is left alone.
        guard case .reconnecting = state, reconnectTask != nil else { return }
        startReconnect(after: .zero)
    }

    /// Login, HID WebSocket and video stream. Failures of the running streams lead to `connectionLost`.
    @MainActor
    private func openStreams(password: String) async throws {
        try await session.login(password: password)

        hid.onDisconnect = { [weak self] error in
            DispatchQueue.main.async { self?.connectionLost(error) }
        }
        try hid.connect(session: session)
        try startVideo()
    }

    @MainActor
    private func startVideo() throws {
        hasH264Frame = false
        video.onFrame = { [weak self] image in
            guard let self else { return }
            let size = CGSize(width: image.width, height: image.height)
            if size != self.videoSize { self.videoSize = size }
            self.onFrame?(image)
            if self.videoCodec == .h264 { self.hasH264Frame = true }
            if self.reconnectAttempt > 0 { self.reconnected() }
        }
        video.onEnd = { [weak self] error in
            guard let self else { return }
            if self.videoCodec == .h264, !self.hasH264Frame, self.state == .connected {
                // No picture at all: older firmware or no H.264 encoder – MJPEG works everywhere.
                print("[RemoteController] H.264 failed (\(error?.localizedDescription ?? "closed")), using MJPEG")
                self.setVideoCodec(.mjpeg)
                return
            }
            // Also without an error: the server closed the stream, so it is gone either way.
            self.connectionLost(error)
        }
        try video.start(session: session)

        if videoCodec == .h264 {
            // Open but no decodable picture (the first keyframe is due within a few seconds).
            let stream = video
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let self, self.video === stream, !self.hasH264Frame, self.state == .connected else { return }
                print("[RemoteController] no H.264 picture, using MJPEG")
                self.setVideoCodec(.mjpeg)
            }
        }
    }

    /// Delays between attempts: 1, 2, 4, 8, 16, then every 30 seconds.
    private static func reconnectDelay(forAttempt attempt: Int) -> Duration {
        .seconds(min(30, 1 << min(attempt - 1, 5)))
    }

    @MainActor
    private func connectionLost(_ error: Error?) {
        guard !isClosed, reconnectTask == nil else { return }
        // Only an established connection is restored; a failed first login stays an error.
        switch state {
        case .connected, .reconnecting: break
        case .connecting, .failed: return
        }
        print("[RemoteController] connection lost: \(error?.localizedDescription ?? "closed")")
        // Nothing reaches the target until we are back – forget pressed keys and buttons.
        heldComboRelease?.cancel()
        comboModifiers = 0
        keyboard.reset()
        mouse.reset()
        video.stop()
        hid.disconnect()
        reconnectAttempt += 1
        state = .reconnecting(attempt: reconnectAttempt)
        startReconnect(after: Self.reconnectDelay(forAttempt: reconnectAttempt))
    }

    @MainActor
    private func startReconnect(after delay: Duration) {
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, !self.isClosed, let password = self.password else { return }
            self.reconnectTask = nil
            do {
                try await self.openStreams(password: password)
                // Stays `.reconnecting` until the first frame arrives, see `reconnected()`.
            } catch NanoKVMError.login(let message) {
                // Wrong password now (changed on the device) – retrying would not help.
                self.state = .failed(NanoKVMError.login(message).localizedDescription)
            } catch {
                self.connectionLost(error)
            }
        }
    }

    @MainActor
    private func reconnected() {
        reconnectAttempt = 0
        state = .connected
        // Release anything the target may still consider pressed from before the drop.
        hid.sendKeyboard(keyboard.bytes)
        hid.sendMouse(mouse.bytes())
        startATXPolling()
        Task { await loadMouseJiggler() }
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

    // MARK: Device actions: USB reconnect and ATX buttons

    /// Power LED of the target; nil = the NanoKVM cannot read it → the UI hides the ATX buttons.
    /// Without the ATX cable the LED simply reads as off.
    private(set) var isTargetPowered: Bool?
    /// A device action is running – the menu is disabled meanwhile.
    private(set) var isPerformingDeviceAction = false
    /// Short status text after a device action, shown in the banner for a few seconds.
    private(set) var notice: String?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var atxPollTask: Task<Void, Never>?

    enum DeviceAction: Identifiable {
        case reconnectUSB, powerShort, powerLong, reset

        var id: Self { self }

        var title: String {
            switch self {
            case .reconnectUSB: return String(localized: "Reconnect USB")
            case .powerShort: return String(localized: "Power Button")
            case .powerLong: return String(localized: "Force Power Off")
            case .reset: return String(localized: "Reset Button")
            }
        }

        var explanation: String {
            switch self {
            case .reconnectUSB:
                return String(localized: "Unplugs and replugs keyboard, mouse and virtual drive on the target – helps when the target ejected the USB device or ignores input.")
            case .powerShort:
                return String(localized: "Presses the target's power button briefly – switches it on, or asks the operating system to shut down.")
            case .powerLong:
                return String(localized: "Holds the target's power button for 12 seconds – switches it off hard, unsaved data is lost.")
            case .reset:
                return String(localized: "Presses the target's reset button – restarts it immediately, unsaved data is lost.")
            }
        }

        var systemImage: String {
            switch self {
            case .reconnectUSB: return "cable.connector"
            case .powerShort: return "power"
            case .powerLong: return "power.circle.fill"
            case .reset: return "arrow.counterclockwise"
            }
        }

        /// Everything except the USB reconnect affects a running operating system.
        var isDestructive: Bool { self == .powerLong || self == .reset }
    }

    @MainActor
    func perform(_ action: DeviceAction) async {
        guard !isPerformingDeviceAction else { return }
        isPerformingDeviceAction = true
        defer { isPerformingDeviceAction = false }
        showNotice(String(localized: "\(action.title) …"), for: nil)
        do {
            switch action {
            case .reconnectUSB:
                releaseAll()
                try await session.resetUSB()
                // The new USB device starts without pressed keys; keep our state in line.
                releaseAll()
            case .powerShort:
                try await session.pressATX(.power, milliseconds: 800)
            case .powerLong:
                try await session.pressATX(.power, milliseconds: 12_000)
            case .reset:
                try await session.pressATX(.reset, milliseconds: 800)
            }
            showNotice(String(localized: "\(action.title): done"))
            await loadATXState()
        } catch {
            showNotice(String(localized: "\(action.title) failed: \(error.localizedDescription)"), for: .seconds(6))
        }
    }

    @MainActor
    private func showNotice(_ text: String, for duration: Duration? = .seconds(3)) {
        noticeTask?.cancel()
        notice = text
        guard let duration else { return }
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    @MainActor
    private func loadATXState() async {
        do {
            let state = try await session.atxState()
            if isTargetPowered != state.pwr { isTargetPowered = state.pwr }
        } catch {
            isTargetPowered = nil
        }
    }

    /// Keeps the power LED current like the web UI does (every 5 seconds).
    @MainActor
    private func startATXPolling() {
        atxPollTask?.cancel()
        atxPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.state == .connected else { return }
                await self.loadATXState()
                try? await Task.sleep(for: .seconds(5))
            }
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

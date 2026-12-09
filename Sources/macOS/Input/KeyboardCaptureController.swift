import AppKit
import Observation

/// Schaltet das Abfangen der Tastatur ein/aus und verbindet KeyCapture → Translator → RemoteController.
/// Beendet das Abfangen automatisch, wenn die App in den Hintergrund geht.
@Observable
final class KeyboardCaptureController {
    private(set) var isCapturing = false
    private(set) var usesEventTap = false

    private let capture = KeyCapture()
    private let translator = MacKeyTranslator()
    @ObservationIgnored private weak var remote: RemoteController?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(remote: RemoteController) {
        self.remote = remote

        capture.onEvent = { [weak self] event in
            guard let self, let remote = self.remote else { return }
            self.translator.handle(event, remote: remote)
        }
        capture.onReleaseHotkey = { [weak self] in self?.stop() }

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.stop() })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        capture.stop()
    }

    func start() {
        guard !isCapturing else { return }
        if KeyCapture.hasAccessibilityPermission(prompt: true), capture.startEventTap() {
            usesEventTap = true
        } else {
            capture.startLocalMonitor()
            usesEventTap = false
        }
        isCapturing = true
    }

    func stop() {
        guard isCapturing else { return }
        capture.stop()
        remote?.releaseAll()   // keine hängenden Tasten am Zielrechner
        isCapturing = false
    }

    func toggle() { isCapturing ? stop() : start() }
}

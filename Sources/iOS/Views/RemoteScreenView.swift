import SwiftUI
import UIKit

/// Zeigt das Video (Aspect-Fit) und leitet Eingaben weiter.
///
/// Finger (absolute Maus):
///   - Tippen = Linksklick an der Stelle
///   - Ziehen = Mauszeiger folgt dem Finger
///   - Halten, dann ziehen = Ziehen mit gedrückter linker Taste
///   - Zwei Finger tippen = Rechtsklick, zwei Finger ziehen = Scrollen
///   - Zwei Finger spreizen/zusammenziehen = Zoom (1…5×); danach verschiebt Ziehen mit zwei
///     Fingern den Ausschnitt. Ob eine Zwei-Finger-Geste zoomt oder scrollt, entscheidet sich
///     am Anfang: erst Abstand ändern = Zoom, erst gemeinsam bewegen = Scrollen.
///   - Gezoomt: Kommt Finger oder Zeiger an den Rand, wandert der Ausschnitt mit.
/// Trackpad/Maus: Zeiger, Links-/Rechts-/Mittelklick und Scrollen direkt; der lokale Zeiger
/// wird über dem Bild ausgeblendet, man sieht den des Zielrechners.
/// Hardware-Tastatur: alle Tasten, die iPadOS an die App gibt (nicht ⌘⇥, ⌘Leertaste, Globus …).
/// Bildschirmtastatur: Text über `/api/hid/paste`, Löschtaste als Backspace.
final class RemoteScreenUIView: UIView, UIKeyInput, UIPointerInteractionDelegate, UIGestureRecognizerDelegate {
    weak var remote: RemoteController?
    var typingLanguage = "de"
    var swapISOKeys = false
    /// Meldet, wenn der Nutzer die Bildschirmtastatur selbst ausblendet.
    var onSoftwareKeyboardDismissed: (() -> Void)?
    /// Meldet den Zoomfaktor (1 = eingepasst).
    var onZoomChange: ((CGFloat) -> Void)?

    var showsSoftwareKeyboard: Bool {
        get { softwareKeyboardVisible }
        set {
            guard newValue != softwareKeyboardVisible else { return }
            softwareKeyboardVisible = newValue
            if isFirstResponder { reloadInputViews() } else { becomeFirstResponder() }
        }
    }
    private var softwareKeyboardVisible = false

    private var imageSize: CGSize = .zero
    private let videoLayer = CALayer()
    /// Lage des Bildes in View-Koordinaten; bei Zoom 1 = eingepasst (Aspect-Fit).
    private var videoFrame: CGRect = .zero
    private var lastLayoutBounds: CGRect = .zero
    private(set) var zoomScale: CGFloat = 1
    private let maxZoom: CGFloat = 5

    private enum TwoFingerMode { case undecided, zoom, scroll }
    private var twoFingerMode = TwoFingerMode.undecided
    private weak var pinch: UIPinchGestureRecognizer?
    private weak var twoFingerPan: UIPanGestureRecognizer?
    private weak var twoFingerTap: UITapGestureRecognizer?

    private var autoPanPoint: CGPoint?
    private var displayLink: CADisplayLink?
    private var pointerButtons: UIEvent.ButtonMask = []
    private var scrollAccumulator: CGFloat = 0
    private let scrollThreshold: CGFloat = 16
    /// Leere inputView: Ohne sie zeigt iPadOS die Bildschirmtastatur, sobald die View
    /// First Responder ist. Hardware-Tasten kommen trotzdem über pressesBegan an.
    private let emptyInputView = UIView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        videoLayer.contentsGravity = .resizeAspect
        videoLayer.magnificationFilter = .linear
        layer.addSublayer(videoLayer)
        isMultipleTouchEnabled = true
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        setUpGestures()
        addInteraction(UIPointerInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func display(_ image: CGImage) {
        let size = CGSize(width: image.width, height: image.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if size != imageSize {
            imageSize = size
            relayoutVideo()
        }
        videoLayer.contents = image
        CATransaction.commit()
    }

    /// Rechteck, in dem das Bild bei Aspect-Fit (Zoom 1) liegt.
    private var fitRect: CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func sendPosition(_ point: CGPoint) {
        let rect = videoFrame
        guard rect.width > 0, rect.height > 0 else { return }
        remote?.mouseMove(nx: (point.x - rect.minX) / rect.width,
                          ny: (point.y - rect.minY) / rect.height)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopAutoPan() }   // CADisplayLink hält die View sonst fest
        if window != nil { DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() } }
    }

    // MARK: Zoom

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastLayoutBounds { relayoutVideo() }
    }

    /// Nach Drehen, Tastatur ein/aus oder neuer Auflösung: Zoom behalten, der Bildpunkt in der
    /// Mitte bleibt in der Mitte.
    private func relayoutVideo() {
        let fit = fitRect
        defer { lastLayoutBounds = bounds }
        guard fit.width > 0, fit.height > 0 else { return }
        var anchor = CGPoint(x: 0.5, y: 0.5)
        if videoFrame.width > 0, videoFrame.height > 0, lastLayoutBounds.width > 0 {
            anchor = CGPoint(x: (lastLayoutBounds.midX - videoFrame.minX) / videoFrame.width,
                             y: (lastLayoutBounds.midY - videoFrame.minY) / videoFrame.height)
        }
        let size = CGSize(width: fit.width * zoomScale, height: fit.height * zoomScale)
        setVideoFrame(CGRect(x: bounds.midX - anchor.x * size.width,
                             y: bounds.midY - anchor.y * size.height,
                             width: size.width, height: size.height))
    }

    /// Hält das Bild im sichtbaren Bereich; kleiner als die View → zentriert.
    private func clamped(_ frame: CGRect) -> CGRect {
        var frame = frame
        if frame.width <= bounds.width {
            frame.origin.x = bounds.midX - frame.width / 2
        } else {
            frame.origin.x = min(bounds.minX, max(bounds.maxX - frame.width, frame.origin.x))
        }
        if frame.height <= bounds.height {
            frame.origin.y = bounds.midY - frame.height / 2
        } else {
            frame.origin.y = min(bounds.minY, max(bounds.maxY - frame.height, frame.origin.y))
        }
        return frame
    }

    private func setVideoFrame(_ frame: CGRect, animated: Bool = false) {
        videoFrame = clamped(frame)
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.25)
        } else {
            CATransaction.setDisableActions(true)
        }
        videoLayer.frame = videoFrame
        CATransaction.commit()
    }

    private func zoom(by factor: CGFloat, around point: CGPoint) {
        let fit = fitRect
        guard fit.width > 0 else { return }
        let newScale = min(maxZoom, max(1, zoomScale * factor))
        let effective = newScale / zoomScale
        guard effective != 1 else { return }
        zoomScale = newScale
        setVideoFrame(CGRect(x: point.x + (videoFrame.minX - point.x) * effective,
                             y: point.y + (videoFrame.minY - point.y) * effective,
                             width: fit.width * newScale, height: fit.height * newScale))
        onZoomChange?(zoomScale)
    }

    private func pan(by translation: CGPoint) {
        setVideoFrame(videoFrame.offsetBy(dx: translation.x, dy: translation.y))
    }

    func resetZoom(animated: Bool = true) {
        zoomScale = 1
        setVideoFrame(fitRect, animated: animated)
        onZoomChange?(1)
    }

    // MARK: Ausschnitt folgt Finger/Zeiger am Rand

    private let autoPanMargin: CGFloat = 48
    private let autoPanMaxSpeed: CGFloat = 900   // Punkte pro Sekunde ganz am Rand

    private func setAutoPanPoint(_ point: CGPoint?) {
        autoPanPoint = point
        if let point, zoomScale > 1, autoPanVelocity(at: point) != .zero, displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(autoPanTick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    private func autoPanVelocity(at point: CGPoint) -> CGPoint {
        func axis(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            if value < low + autoPanMargin { return (low + autoPanMargin - value) / autoPanMargin * autoPanMaxSpeed }
            if value > high - autoPanMargin { return -(value - (high - autoPanMargin)) / autoPanMargin * autoPanMaxSpeed }
            return 0
        }
        return CGPoint(x: axis(point.x, bounds.minX, bounds.maxX), y: axis(point.y, bounds.minY, bounds.maxY))
    }

    @objc private func autoPanTick(_ link: CADisplayLink) {
        guard let point = autoPanPoint, zoomScale > 1 else { return stopAutoPan() }
        let velocity = autoPanVelocity(at: point)
        let dt = CGFloat(link.targetTimestamp - link.timestamp)
        let before = videoFrame
        pan(by: CGPoint(x: velocity.x * dt, y: velocity.y * dt))
        guard videoFrame != before else { return stopAutoPan() }   // Rand erreicht
        sendPosition(point)   // unter dem ruhenden Finger liegt jetzt ein anderer Bildpunkt
    }

    private func stopAutoPan() {
        displayLink?.invalidate()
        displayLink = nil
    }

    // MARK: Gesten (Finger, Stift, Trackpad-Scrollen, Hover)

    private func setUpGestures() {
        let direct = [UITouch.TouchType.direct, .pencil].map { NSNumber(value: $0.rawValue) }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.allowedTouchTypes = direct

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.allowedTouchTypes = direct

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress))
        longPress.minimumPressDuration = 0.35
        longPress.allowedTouchTypes = direct

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
        pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = direct
        pan.require(toFail: longPress)

        let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.allowedTouchTypes = direct
        twoFingerPan.delegate = self

        // Finger und Trackpad-Pinch
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch))
        pinch.allowedTouchTypes = direct + [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pinch.delegate = self
        twoFingerTap.delegate = self
        self.pinch = pinch
        self.twoFingerPan = twoFingerPan
        self.twoFingerTap = twoFingerTap

        // Nur Scroll-Ereignisse von Trackpad/Mausrad, keine Berührungen.
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(handleScroll))
        wheel.allowedTouchTypes = []
        wheel.allowedScrollTypesMask = .all

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover))

        [tap, twoFingerTap, longPress, pan, twoFingerPan, pinch, wheel, hover].forEach(addGestureRecognizer)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        becomeFirstResponder()
        sendPosition(gesture.location(in: self))
        remote?.mouseButton(.left, down: true)
        remote?.mouseButton(.left, down: false)
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        sendPosition(gesture.location(in: self))
        remote?.mouseButton(.right, down: true)
        remote?.mouseButton(.right, down: false)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            sendPosition(point)
            remote?.mouseButton(.left, down: true)
            setAutoPanPoint(point)
        case .changed:
            sendPosition(point)
            setAutoPanPoint(point)
        case .ended, .cancelled, .failed:
            remote?.mouseButton(.left, down: false)
            setAutoPanPoint(nil)
        default:
            break
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        sendPosition(point)
        setAutoPanPoint(gesture.state == .began || gesture.state == .changed ? point : nil)
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        if gesture.state == .began || gesture.state == .changed {
            let point = gesture.location(in: self)
            sendPosition(point)
            setAutoPanPoint(point)
        } else {
            setAutoPanPoint(nil)
        }
    }

    /// Trackpad/Mausrad
    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            scrollAccumulator = 0
            sendPosition(gesture.location(in: self))   // Rad wirkt dort, wo der Zeiger steht
        case .changed:
            scrollRemote(by: gesture.translation(in: self).y)
            gesture.setTranslation(.zero, in: self)
        default:
            break
        }
    }

    /// Finger nach unten = Rad runter (−). Am Gerät ausprobiert: so fühlt es sich richtig an,
    /// die umgekehrte Richtung war verkehrt herum.
    private func scrollRemote(by deltaY: CGFloat) {
        scrollAccumulator -= deltaY
        let steps = Int(scrollAccumulator / scrollThreshold)
        guard steps != 0 else { return }
        scrollAccumulator -= CGFloat(steps) * scrollThreshold
        remote?.scroll(steps: steps)
    }

    // MARK: Zwei Finger: Zoom oder Scrollen

    private let pinchThreshold: CGFloat = 0.08   // 8 % Abstandsänderung = Zoom
    private let scrollDecisionDistance: CGFloat = 12

    private func isActive(_ gesture: UIGestureRecognizer?) -> Bool {
        gesture?.state == .began || gesture?.state == .changed
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            if !isActive(twoFingerPan) { twoFingerMode = .undecided }
        case .changed:
            if twoFingerMode == .undecided, abs(gesture.scale - 1) > pinchThreshold {
                twoFingerMode = .zoom
            }
            guard twoFingerMode == .zoom else { return }   // bis zur Entscheidung sammelt sich scale
            zoom(by: gesture.scale, around: gesture.location(in: self))
            gesture.scale = 1
        case .ended, .cancelled:
            if zoomScale < 1.05, zoomScale != 1 { resetZoom() }   // knapp über 1 → einrasten
        default:
            break
        }
    }

    @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            if !isActive(pinch) { twoFingerMode = .undecided }
            scrollAccumulator = 0
        case .changed:
            let translation = gesture.translation(in: self)
            switch twoFingerMode {
            case .zoom:
                pan(by: translation)
            case .scroll:
                scrollRemote(by: translation.y)
            case .undecided:
                let pinchScale = isActive(pinch) ? pinch?.scale ?? 1 : 1
                guard hypot(translation.x, translation.y) > scrollDecisionDistance,
                      abs(pinchScale - 1) <= pinchThreshold else { return }
                twoFingerMode = .scroll
                sendPosition(gesture.location(in: self))   // Rad wirkt dort, wo die Finger sind
                scrollRemote(by: translation.y)
            }
            gesture.setTranslation(.zero, in: self)
        default:
            break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let group: [UIGestureRecognizer?] = [pinch, twoFingerPan, twoFingerTap]
        return group.contains { $0 === gestureRecognizer } && group.contains { $0 === other }
    }

    // MARK: Trackpad/Maus-Klicks
    // Mit UIApplicationSupportsIndirectInputEvents kommen Klicks als .indirectPointer-Touches
    // mit event.buttonMask; die Gesten oben sehen nur direkte Berührungen.

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if handlePointer(touches, event) { becomeFirstResponder() }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        handlePointer(touches, event)
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        handlePointer(touches, event)
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if touches.contains(where: { $0.type == .indirectPointer }) { updateButtons([]) }
        super.touchesCancelled(touches, with: event)
    }

    @discardableResult
    private func handlePointer(_ touches: Set<UITouch>, _ event: UIEvent?) -> Bool {
        guard let touch = touches.first(where: { $0.type == .indirectPointer }), let event else { return false }
        let point = touch.location(in: self)
        sendPosition(point)
        setAutoPanPoint(touch.phase == .ended || touch.phase == .cancelled ? nil : point)
        // Am Ende eines Klicks ist die Taste in buttonMask schon losgelassen.
        updateButtons(touch.phase == .ended ? [] : event.buttonMask)
        return true
    }

    private func updateButtons(_ mask: UIEvent.ButtonMask) {
        let mapping: [(UIEvent.ButtonMask, AbsoluteMouseReport.Button)] = [
            (.primary, .left), (.secondary, .right), (.button(3), .middle)
        ]
        for (bit, button) in mapping where mask.contains(bit) != pointerButtons.contains(bit) {
            remote?.mouseButton(button, down: mask.contains(bit))
        }
        pointerButtons = mask
    }

    // MARK: Lokalen Zeiger ausblenden

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        .hidden()
    }

    // MARK: Hardware-Tastatur

    override var canBecomeFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        guard resigned else { return false }
        remote?.releaseAll()   // keine hängenden Tasten am Zielrechner
        if softwareKeyboardVisible {
            // Nutzer hat die Bildschirmtastatur ausgeblendet → danach (mit leerer inputView)
            // wieder First Responder werden, damit die Hardware-Tastatur weiter ankommt.
            softwareKeyboardVisible = false
            DispatchQueue.main.async { [weak self] in
                self?.onSoftwareKeyboardDismissed?()
                self?.becomeFirstResponder()
            }
        }
        return true
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = forward(presses, down: true)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = forward(presses, down: false)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = forward(presses, down: false)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    /// Gibt die Presses zurück, die nicht weitergeleitet wurden.
    private func forward(_ presses: Set<UIPress>, down: Bool) -> Set<UIPress> {
        guard let remote else { return presses }
        return presses.filter { press in
            guard let key = press.key else { return true }
            return !PadKeymap.handle(key, down: down, remote: remote, swapISOKeys: swapISOKeys)
        }
    }

    // MARK: Bildschirmtastatur (UIKeyInput)

    override var inputView: UIView? { showsSoftwareKeyboard ? nil : emptyInputView }

    var hasText: Bool { true }   // sonst ist die Löschtaste deaktiviert

    func insertText(_ text: String) {
        remote?.type(text, language: typingLanguage)
    }

    func deleteBackward() {
        remote?.typeKey(HIDUsage.backspace)
    }

    // Keine Autokorrektur & Co. – jeder Anschlag soll unverändert ankommen.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .default
}

struct RemoteScreenView: UIViewRepresentable {
    let remote: RemoteController
    @Binding var showsSoftwareKeyboard: Bool
    var typingLanguage: String
    var swapISOKeys: Bool
    /// Hochzählen, damit die View wieder First Responder wird (z. B. nach einem Sheet).
    var focusRequest = 0
    /// Hochzählen, um auf „eingepasst“ zurückzuzoomen.
    var zoomResetRequest = 0
    var onZoomChange: (CGFloat) -> Void = { _ in }

    final class Coordinator {
        var focusRequest = 0
        var zoomResetRequest = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RemoteScreenUIView {
        let view = RemoteScreenUIView()
        remote.onFrame = { [weak view] image in view?.display(image) }
        update(view)
        return view
    }

    func updateUIView(_ view: RemoteScreenUIView, context: Context) {
        update(view)
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
        if context.coordinator.zoomResetRequest != zoomResetRequest {
            context.coordinator.zoomResetRequest = zoomResetRequest
            view.resetZoom()
        }
    }

    private func update(_ view: RemoteScreenUIView) {
        view.remote = remote
        view.typingLanguage = typingLanguage
        view.swapISOKeys = swapISOKeys
        view.onSoftwareKeyboardDismissed = { showsSoftwareKeyboard = false }
        view.onZoomChange = onZoomChange
        view.showsSoftwareKeyboard = showsSoftwareKeyboard
    }
}

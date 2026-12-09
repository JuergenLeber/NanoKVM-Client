import SwiftUI
import UIKit

/// Zeigt das Video (Aspect-Fit) und leitet Eingaben weiter.
///
/// Finger (absolute Maus):
///   - Tippen = Linksklick an der Stelle
///   - Ziehen = Mauszeiger folgt dem Finger
///   - Halten, dann ziehen = Ziehen mit gedrückter linker Taste
///   - Zwei Finger tippen = Rechtsklick, zwei Finger ziehen = Scrollen
/// Trackpad/Maus: Zeiger, Links-/Rechts-/Mittelklick und Scrollen direkt; der lokale Zeiger
/// wird über dem Bild ausgeblendet, man sieht den des Zielrechners.
/// Hardware-Tastatur: alle Tasten, die iPadOS an die App gibt (nicht ⌘⇥, ⌘Leertaste, Globus …).
/// Bildschirmtastatur: Text über `/api/hid/paste`, Löschtaste als Backspace.
final class RemoteScreenUIView: UIView, UIKeyInput, UIPointerInteractionDelegate {
    weak var remote: RemoteController?
    var typingLanguage = "de"
    var swapISOKeys = false
    /// Meldet, wenn der Nutzer die Bildschirmtastatur selbst ausblendet.
    var onSoftwareKeyboardDismissed: (() -> Void)?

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
    private var pointerButtons: UIEvent.ButtonMask = []
    private var scrollAccumulator: CGFloat = 0
    private let scrollThreshold: CGFloat = 16
    /// Leere inputView: Ohne sie zeigt iPadOS die Bildschirmtastatur, sobald die View
    /// First Responder ist. Hardware-Tasten kommen trotzdem über pressesBegan an.
    private let emptyInputView = UIView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.contentsGravity = .resizeAspect
        layer.magnificationFilter = .linear
        isMultipleTouchEnabled = true
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        setUpGestures()
        addInteraction(UIPointerInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func display(_ image: CGImage) {
        imageSize = CGSize(width: image.width, height: image.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }

    /// Rechteck, in dem das Bild bei Aspect-Fit tatsächlich liegt.
    private var imageRect: CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func sendPosition(_ point: CGPoint) {
        let rect = imageRect
        guard rect.width > 0, rect.height > 0 else { return }
        remote?.mouseMove(nx: (point.x - rect.minX) / rect.width,
                          ny: (point.y - rect.minY) / rect.height)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() } }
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

        let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleScroll))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.allowedTouchTypes = direct

        // Nur Scroll-Ereignisse von Trackpad/Mausrad, keine Berührungen.
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(handleScroll))
        wheel.allowedTouchTypes = []
        wheel.allowedScrollTypesMask = .all

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover))

        [tap, twoFingerTap, longPress, pan, twoFingerPan, wheel, hover].forEach(addGestureRecognizer)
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
        switch gesture.state {
        case .began:
            sendPosition(gesture.location(in: self))
            remote?.mouseButton(.left, down: true)
        case .changed:
            sendPosition(gesture.location(in: self))
        case .ended, .cancelled, .failed:
            remote?.mouseButton(.left, down: false)
        default:
            break
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        sendPosition(gesture.location(in: self))
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        if gesture.state == .began || gesture.state == .changed {
            sendPosition(gesture.location(in: self))
        }
    }

    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            scrollAccumulator = 0
            sendPosition(gesture.location(in: self))   // Rad wirkt dort, wo der Zeiger steht
        case .changed:
            // Finger nach unten = Inhalt nach unten = Rad hoch (+), wie beim Wischen gewohnt.
            scrollAccumulator += gesture.translation(in: self).y
            gesture.setTranslation(.zero, in: self)
            let steps = Int(scrollAccumulator / scrollThreshold)
            guard steps != 0 else { return }
            scrollAccumulator -= CGFloat(steps) * scrollThreshold
            remote?.scroll(steps: steps)
        default:
            break
        }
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
        sendPosition(touch.location(in: self))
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

    final class Coordinator { var focusRequest = 0 }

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
    }

    private func update(_ view: RemoteScreenUIView) {
        view.remote = remote
        view.typingLanguage = typingLanguage
        view.swapISOKeys = swapISOKeys
        view.onSoftwareKeyboardDismissed = { showsSoftwareKeyboard = false }
        view.showsSoftwareKeyboard = showsSoftwareKeyboard
    }
}

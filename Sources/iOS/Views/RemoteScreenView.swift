import SwiftUI
import UIKit

/// Shows the video (aspect fit) and forwards input.
///
/// Fingers (absolute mouse):
///   - Tap = left click at that spot
///   - Drag = pointer follows the finger
///   - Hold, then drag = drag with the left button pressed
///   - Two-finger tap = right click, two-finger drag = scroll
///   - Pinch = zoom (1…5×); afterwards a two-finger drag pans the view. Whether a two-finger
///     gesture zooms or scrolls is decided at its start: distance changes first = zoom,
///     fingers move together first = scroll.
///   - Zoomed: when a finger or the pointer gets near the edge, the view pans along.
/// Trackpad/mouse: pointer, left/right/middle click and scrolling directly; the local pointer
/// is hidden over the picture, you see the target's pointer instead.
/// Hardware keyboard: every key iPadOS passes to the app (not ⌘⇥, ⌘Space, Globe …).
/// On-screen keyboard: text via `/api/hid/paste`, delete key as Backspace.
final class RemoteScreenUIView: UIView, UIKeyInput, UIPointerInteractionDelegate, UIGestureRecognizerDelegate {
    weak var remote: RemoteController?
    var typingLanguage = "de"
    var swapISOKeys = false
    /// Called when the user hides the on-screen keyboard themselves.
    var onSoftwareKeyboardDismissed: (() -> Void)?
    /// Reports the zoom factor (1 = fit).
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
    /// Position of the picture in view coordinates; at zoom 1 = fit (aspect fit).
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
    /// Empty inputView: without it iPadOS shows the on-screen keyboard as soon as the view is
    /// first responder. Hardware keys still arrive via pressesBegan.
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

    /// Rectangle the picture occupies at aspect fit (zoom 1).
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
        if window == nil { stopAutoPan() }   // otherwise CADisplayLink keeps the view alive
        if window != nil { DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() } }
    }

    // MARK: Zoom

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastLayoutBounds { relayoutVideo() }
    }

    /// After rotation, keyboard show/hide or a new resolution: keep the zoom, the picture point
    /// in the center stays in the center.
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

    /// Keeps the picture inside the visible area; smaller than the view → centered.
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

    // MARK: View follows finger/pointer at the edge

    private let autoPanMargin: CGFloat = 48
    private let autoPanMaxSpeed: CGFloat = 900   // points per second right at the edge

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
        guard videoFrame != before else { return stopAutoPan() }   // edge reached
        sendPosition(point)   // a different picture point is now under the resting finger
    }

    private func stopAutoPan() {
        displayLink?.invalidate()
        displayLink = nil
    }

    // MARK: Gestures (finger, pencil, trackpad scrolling, hover)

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

        // Finger and trackpad pinch
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch))
        pinch.allowedTouchTypes = direct + [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pinch.delegate = self
        twoFingerTap.delegate = self
        self.pinch = pinch
        self.twoFingerPan = twoFingerPan
        self.twoFingerTap = twoFingerTap

        // Only scroll events from trackpad/mouse wheel, no touches.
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

    /// Trackpad/mouse wheel
    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            scrollAccumulator = 0
            sendPosition(gesture.location(in: self))   // the wheel acts where the pointer is
        case .changed:
            scrollRemote(by: gesture.translation(in: self).y)
            gesture.setTranslation(.zero, in: self)
        default:
            break
        }
    }

    /// Fingers down = wheel down (−). Tested on a device: this direction feels right,
    /// the opposite one was reversed.
    private func scrollRemote(by deltaY: CGFloat) {
        scrollAccumulator -= deltaY
        let steps = Int(scrollAccumulator / scrollThreshold)
        guard steps != 0 else { return }
        scrollAccumulator -= CGFloat(steps) * scrollThreshold
        remote?.scroll(steps: steps)
    }

    // MARK: Two fingers: zoom or scroll

    private let pinchThreshold: CGFloat = 0.08   // 8 % distance change = zoom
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
            guard twoFingerMode == .zoom else { return }   // scale accumulates until decided
            zoom(by: gesture.scale, around: gesture.location(in: self))
            gesture.scale = 1
        case .ended, .cancelled:
            if zoomScale < 1.05, zoomScale != 1 { resetZoom() }   // just above 1 → snap to fit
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
                sendPosition(gesture.location(in: self))   // the wheel acts where the fingers are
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

    // MARK: Trackpad/mouse clicks
    // With UIApplicationSupportsIndirectInputEvents, clicks arrive as .indirectPointer touches
    // with event.buttonMask; the gestures above only see direct touches.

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
        // At the end of a click the button is already released in buttonMask.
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

    // MARK: Hide the local pointer

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        .hidden()
    }

    // MARK: Hardware keyboard

    override var canBecomeFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        guard resigned else { return false }
        remote?.releaseAll()   // no stuck keys on the target
        if softwareKeyboardVisible {
            // The user hid the on-screen keyboard → become first responder again afterwards
            // (with the empty inputView) so the hardware keyboard keeps arriving.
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

    /// Returns the presses that were not forwarded.
    private func forward(_ presses: Set<UIPress>, down: Bool) -> Set<UIPress> {
        guard let remote else { return presses }
        return presses.filter { press in
            guard let key = press.key else { return true }
            return !PadKeymap.handle(key, down: down, remote: remote, swapISOKeys: swapISOKeys)
        }
    }

    // MARK: On-screen keyboard (UIKeyInput)

    override var inputView: UIView? { showsSoftwareKeyboard ? nil : emptyInputView }

    var hasText: Bool { true }   // otherwise the delete key is disabled

    func insertText(_ text: String) {
        remote?.type(text, language: typingLanguage)
    }

    func deleteBackward() {
        remote?.typeKey(HIDUsage.backspace)
    }

    // No autocorrection etc. – every keystroke should arrive unchanged.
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
    /// Increment to make the view first responder again (e.g. after a sheet).
    var focusRequest = 0
    /// Increment to zoom back to fit.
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

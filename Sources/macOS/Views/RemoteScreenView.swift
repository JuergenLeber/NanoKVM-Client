import AppKit
import Observation
import SwiftUI

/// Zoom state and actions for one window, shared by the screen view, toolbar, menu and badge.
@Observable
final class MacZoomController {
    /// 1 = fit to window.
    fileprivate(set) var scale: CGFloat = 1
    @ObservationIgnored fileprivate weak var view: RemoteScreenNSView?

    func zoomIn() { view?.zoomStep(by: 1.25) }
    func zoomOut() { view?.zoomStep(by: 1 / 1.25) }
    func fit() { view?.resetZoom() }
}

/// Shows the video (aspect fit) and forwards mouse events as absolute coordinates.
///
/// Zoom: trackpad pinch around the pointer (1…5×), smart zoom (two-finger double tap) toggles
/// fit/2×, plus menu/toolbar commands. While zoomed, the view pans along when the pointer gets
/// near an edge. Scrolling keeps going to the target.
final class RemoteScreenNSView: NSView {
    weak var remote: RemoteController?
    var onClick: (() -> Void)?
    var zoomController: MacZoomController? {
        didSet { zoomController?.view = self }
    }

    private var imageSize: CGSize = .zero
    private var scrollAccumulator: CGFloat = 0
    private var trackingArea: NSTrackingArea?

    private let videoLayer = CALayer()
    /// Position of the picture in view coordinates (y up); at zoom 1 = fit (aspect fit).
    private var videoFrame: CGRect = .zero
    private var lastLayoutBounds: CGRect = .zero
    private var zoomScale: CGFloat = 1
    private let maxZoom: CGFloat = 5

    private var autoPanPoint: CGPoint?
    private var displayLink: CADisplayLink?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        videoLayer.contentsGravity = .resizeAspect
        videoLayer.magnificationFilter = .linear
        layer?.addSublayer(videoLayer)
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

    // MARK: Zoom

    override func layout() {
        super.layout()
        if bounds != lastLayoutBounds { relayoutVideo() }
    }

    /// After a window resize or a new resolution: keep the zoom, the picture point in the
    /// center stays in the center.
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

    private func zoom(by factor: CGFloat, around point: CGPoint, animated: Bool = false) {
        let fit = fitRect
        guard fit.width > 0 else { return }
        let newScale = min(maxZoom, max(1, zoomScale * factor))
        let effective = newScale / zoomScale
        guard effective != 1 else { return }
        zoomScale = newScale
        setVideoFrame(CGRect(x: point.x + (videoFrame.minX - point.x) * effective,
                             y: point.y + (videoFrame.minY - point.y) * effective,
                             width: fit.width * newScale, height: fit.height * newScale),
                      animated: animated)
        zoomController?.scale = zoomScale
    }

    /// Menu/toolbar: zoom around the pointer if it is over the view, otherwise around the center.
    func zoomStep(by factor: CGFloat) {
        var point = CGPoint(x: bounds.midX, y: bounds.midY)
        if let window {
            let mouse = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(mouse) { point = mouse }
        }
        zoom(by: factor, around: point, animated: true)
    }

    func resetZoom() {
        zoomScale = 1
        setVideoFrame(fitRect, animated: true)
        zoomController?.scale = 1
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil))
        if event.phase == .ended || event.phase == .cancelled, zoomScale < 1.05, zoomScale != 1 {
            resetZoom()   // just above 1 → snap to fit
        }
    }

    /// Two-finger double tap on the trackpad: fit ↔ 2×.
    override func smartMagnify(with event: NSEvent) {
        if zoomScale > 1 {
            resetZoom()
        } else {
            zoom(by: 2, around: convert(event.locationInWindow, from: nil), animated: true)
        }
    }

    // MARK: View follows the pointer at the edge

    private let autoPanMargin: CGFloat = 40
    private let autoPanMaxSpeed: CGFloat = 900   // points per second right at the edge

    private func setAutoPanPoint(_ point: CGPoint?) {
        autoPanPoint = point
        if let point, zoomScale > 1, autoPanVelocity(at: point) != .zero, displayLink == nil {
            let link = displayLink(target: self, selector: #selector(autoPanTick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    /// Works in both coordinate directions: near the low edge → positive, near the high edge → negative.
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
        setVideoFrame(videoFrame.offsetBy(dx: velocity.x * dt, dy: velocity.y * dt))
        guard videoFrame != before else { return stopAutoPan() }   // edge reached
        sendPosition(point)   // a different picture point is now under the resting pointer
    }

    private func stopAutoPan() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopAutoPan() }   // otherwise the display link keeps the view alive
    }

    // MARK: Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Mouse

    private func sendPosition(_ point: CGPoint) {
        let rect = videoFrame
        guard rect.width > 0, rect.height > 0 else { return }
        let nx = (point.x - rect.minX) / rect.width
        let ny = 1 - (point.y - rect.minY) / rect.height   // NSView: y grows upwards
        remote?.mouseMove(nx: nx, ny: ny)
    }

    /// Sends the position and lets the view follow the pointer at the edges.
    private func track(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        sendPosition(point)
        setAutoPanPoint(point)
    }

    override func mouseMoved(with event: NSEvent) { track(event) }
    override func mouseDragged(with event: NSEvent) { track(event) }
    override func rightMouseDragged(with event: NSEvent) { track(event) }
    override func otherMouseDragged(with event: NSEvent) { track(event) }
    override func mouseExited(with event: NSEvent) { setAutoPanPoint(nil) }

    override func mouseDown(with event: NSEvent) {
        onClick?()
        track(event)
        remote?.mouseButton(.left, down: true)
    }
    override func mouseUp(with event: NSEvent) { remote?.mouseButton(.left, down: false) }
    override func rightMouseDown(with event: NSEvent) { track(event); remote?.mouseButton(.right, down: true) }
    override func rightMouseUp(with event: NSEvent) { remote?.mouseButton(.right, down: false) }
    override func otherMouseDown(with event: NSEvent) { track(event); remote?.mouseButton(button(for: event), down: true) }
    override func otherMouseUp(with event: NSEvent) { remote?.mouseButton(button(for: event), down: false) }

    private func button(for event: NSEvent) -> AbsoluteMouseReport.Button {
        switch event.buttonNumber {
        case 3: return .back
        case 4: return .forward
        default: return .middle
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // Trackpads deliver many small deltas → accumulate and convert into wheel notches.
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 12 : 1
        // scrollingDeltaY already includes the local "natural scrolling". We remove that and send
        // the physical direction – the target applies its own setting, otherwise the direction
        // would be inverted twice.
        let deltaY = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        scrollAccumulator += deltaY
        let steps = Int(scrollAccumulator / threshold)
        guard steps != 0 else { return }
        scrollAccumulator -= CGFloat(steps) * threshold
        remote?.scroll(steps: steps)
    }
}

struct RemoteScreenView: NSViewRepresentable {
    let remote: RemoteController
    let zoom: MacZoomController
    var onClick: () -> Void

    func makeNSView(context: Context) -> RemoteScreenNSView {
        let view = RemoteScreenNSView()
        view.remote = remote
        view.onClick = onClick
        view.zoomController = zoom
        remote.onFrame = { [weak view] image in view?.display(image) }
        return view
    }

    func updateNSView(_ view: RemoteScreenNSView, context: Context) {
        view.remote = remote
        view.onClick = onClick
        if view.zoomController !== zoom { view.zoomController = zoom }
    }
}

// MARK: Menu commands (View → Zoom In/Out/Fit) for the focused window

struct ZoomControllerKey: FocusedValueKey {
    typealias Value = MacZoomController
}

extension FocusedValues {
    var zoomController: MacZoomController? {
        get { self[ZoomControllerKey.self] }
        set { self[ZoomControllerKey.self] = newValue }
    }
}

struct ZoomCommands: Commands {
    @FocusedValue(\.zoomController) private var zoom

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Zoom In") { zoom?.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(zoom == nil)
            Button("Zoom Out") { zoom?.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(zoom == nil)
            Button("Fit to Window") { zoom?.fit() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(zoom == nil)
            Divider()
        }
    }
}

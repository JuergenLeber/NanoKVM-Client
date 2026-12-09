import AppKit
import SwiftUI

/// Zeigt das Video (Aspect-Fit) und leitet Maus-Ereignisse als absolute Koordinaten weiter.
final class RemoteScreenNSView: NSView {
    weak var remote: RemoteController?
    var onClick: (() -> Void)?

    private var imageSize: CGSize = .zero
    private var scrollAccumulator: CGFloat = 0
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.magnificationFilter = .linear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func display(_ image: CGImage) {
        imageSize = CGSize(width: image.width, height: image.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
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

    // MARK: Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Maus

    private func sendPosition(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let rect = imageRect
        guard rect.width > 0, rect.height > 0 else { return }
        let nx = (point.x - rect.minX) / rect.width
        let ny = 1 - (point.y - rect.minY) / rect.height   // NSView: y wächst nach oben
        remote?.mouseMove(nx: nx, ny: ny)
    }

    override func mouseMoved(with event: NSEvent) { sendPosition(event) }
    override func mouseDragged(with event: NSEvent) { sendPosition(event) }
    override func rightMouseDragged(with event: NSEvent) { sendPosition(event) }
    override func otherMouseDragged(with event: NSEvent) { sendPosition(event) }

    override func mouseDown(with event: NSEvent) {
        onClick?()
        sendPosition(event)
        remote?.mouseButton(.left, down: true)
    }
    override func mouseUp(with event: NSEvent) { remote?.mouseButton(.left, down: false) }
    override func rightMouseDown(with event: NSEvent) { sendPosition(event); remote?.mouseButton(.right, down: true) }
    override func rightMouseUp(with event: NSEvent) { remote?.mouseButton(.right, down: false) }
    override func otherMouseDown(with event: NSEvent) { sendPosition(event); remote?.mouseButton(button(for: event), down: true) }
    override func otherMouseUp(with event: NSEvent) { remote?.mouseButton(button(for: event), down: false) }

    private func button(for event: NSEvent) -> AbsoluteMouseReport.Button {
        switch event.buttonNumber {
        case 3: return .back
        case 4: return .forward
        default: return .middle
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // Trackpads liefern viele kleine Deltas → sammeln und in Rasten umrechnen.
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 12 : 1
        // scrollingDeltaY enthält bereits das lokale „natürliche Scrollen“. Das rechnen wir heraus
        // und senden die physische Richtung – der Zielrechner wendet seine eigene Einstellung an,
        // sonst wäre die Richtung doppelt invertiert.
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
    var onClick: () -> Void

    func makeNSView(context: Context) -> RemoteScreenNSView {
        let view = RemoteScreenNSView()
        view.remote = remote
        view.onClick = onClick
        remote.onFrame = { [weak view] image in view?.display(image) }
        return view
    }

    func updateNSView(_ view: RemoteScreenNSView, context: Context) {
        view.remote = remote
        view.onClick = onClick
    }
}

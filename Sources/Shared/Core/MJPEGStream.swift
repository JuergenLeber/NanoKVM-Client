import CoreGraphics
import Foundation
import ImageIO

/// Liest `/api/stream/mjpeg` (multipart/x-mixed-replace; boundary=frame) und liefert CGImages.
///
/// Statt die Multipart-Header zu parsen, werden JPEGs an SOI (FFD8) / EOI (FFD9) erkannt –
/// robust und einfach. Pro Datenpaket wird nur das neueste vollständige Bild dekodiert.
///
/// TODO: H.264 (`/api/stream/h264/direct` bzw. WebRTC über `/api/stream/h264`) mit
/// VideoToolbox für weniger Latenz und Bandbreite.
final class MJPEGStream: NSObject, URLSessionDataDelegate {
    var onFrame: ((CGImage) -> Void)?
    var onEnd: ((Error?) -> Void)?

    private var task: URLSessionDataTask?
    private var buffer = Data()
    private let soi = Data([0xFF, 0xD8])
    private let eoi = Data([0xFF, 0xD9])
    private let maxBuffer = 16 * 1024 * 1024

    func start(session: NanoKVMSession) throws {
        stop()
        var request = try session.authorizedRequest(path: "api/stream/mjpeg")
        request.timeoutInterval = 30
        let task = session.urlSession.dataTask(with: request)
        task.delegate = self
        self.task = task
        task.resume()
    }

    func stop() {
        task?.cancel()
        task = nil
        buffer.removeAll()
    }

    // MARK: URLSessionDataDelegate (läuft auf der Delegate-Queue der Session, nicht auf main)

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        buffer.append(data)

        var latest: Data?
        while let start = buffer.range(of: soi),
              let end = buffer.range(of: eoi, in: start.upperBound..<buffer.endIndex) {
            latest = Data(buffer[start.lowerBound..<end.upperBound])
            buffer.removeSubrange(buffer.startIndex..<end.upperBound)
        }
        if buffer.count > maxBuffer { buffer.removeAll() }

        guard let jpeg = latest,
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }

        DispatchQueue.main.async { [weak self] in self?.onFrame?(image) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task === self.task else { return }
        DispatchQueue.main.async { [weak self] in self?.onEnd?(error) }
    }
}

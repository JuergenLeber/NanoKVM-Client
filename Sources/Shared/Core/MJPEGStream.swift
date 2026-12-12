import CoreGraphics
import Foundation
import ImageIO

/// A video source: delivers CGImages on the main thread and reports its end once.
protocol VideoStream: AnyObject {
    var onFrame: ((CGImage) -> Void)? { get set }
    var onEnd: ((Error?) -> Void)? { get set }
    func start(session: NanoKVMSession) throws
    func stop()
}

/// Video transport, chosen in the settings.
enum VideoCodec: String, CaseIterable, Identifiable {
    case h264, mjpeg

    static let defaultsKey = "videoCodec"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .h264: return String(localized: "H.264 (less bandwidth)")
        case .mjpeg: return String(localized: "MJPEG (most compatible)")
        }
    }

    /// The setting as stored by `@AppStorage`; H.264 unless chosen otherwise.
    static var current: VideoCodec {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(VideoCodec.init) ?? .h264
    }
}

/// Reads `/api/stream/mjpeg` (multipart/x-mixed-replace; boundary=frame) and delivers CGImages.
///
/// Instead of parsing the multipart headers, JPEGs are detected by SOI (FFD8) / EOI (FFD9) –
/// robust and simple. Per data chunk only the newest complete frame is decoded.
final class MJPEGStream: NSObject, URLSessionDataDelegate, VideoStream {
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

    // MARK: URLSessionDataDelegate (runs on the session's delegate queue, not on main)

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

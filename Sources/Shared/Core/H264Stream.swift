import CoreGraphics
import CoreMedia
import Foundation
import VideoToolbox

/// Reads `/api/stream/h264/direct` and decodes it with VideoToolbox (server/service/stream/direct).
///
/// WebSocket, one binary message per frame:
///   byte 0     = 1 for a keyframe, else 0
///   bytes 1…8  = timestamp in microseconds, little-endian
///   bytes 9…   = H.264 Annex B (start codes); keyframes carry SPS and PPS in-band
/// Much less bandwidth than MJPEG and no JPEG decoding per frame.
final class H264Stream: VideoStream {
    var onFrame: ((CGImage) -> Void)?
    var onEnd: ((Error?) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var pingTask: Task<Void, Never>?
    private let decoder = H264Decoder()

    init() {
        decoder.onImage = { [weak self] image in self?.onFrame?(image) }
    }

    func start(session: NanoKVMSession) throws {
        stop()
        let request = try session.authorizedRequest(path: "api/stream/h264/direct", websocket: true)
        let task = session.urlSession.webSocketTask(with: request)
        task.maximumMessageSize = 16 * 1024 * 1024
        self.task = task
        task.resume()
        receiveLoop(task)

        // A stream that dies silently (Wi-Fi gone) is noticed by the missing pong.
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                self?.ping(task)
            }
        }
    }

    /// Main thread only.
    private var pongPending = false

    private func ping(_ task: URLSessionWebSocketTask) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.task === task else { return }
            if self.pongPending { self.end(task, URLError(.timedOut)); return }
            self.pongPending = true
            task.sendPing { [weak self] error in
                DispatchQueue.main.async {
                    guard let self, self.task === task else { return }
                    if let error { self.end(task, error) } else { self.pongPending = false }
                }
            }
        }
    }

    func stop() {
        pongPending = false
        pingTask?.cancel()
        pingTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        decoder.reset()
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, self.task === task else { return }
            switch result {
            case .success(.data(let message)):
                self.handle(message)
                self.receiveLoop(task)
            case .success:
                self.receiveLoop(task)
            case .failure(let error):
                self.end(task, error)
            }
        }
    }

    private func handle(_ message: Data) {
        guard message.count > 9 else { return }
        let bytes = [UInt8](message)
        var timestamp: UInt64 = 0
        for index in 0..<8 { timestamp |= UInt64(bytes[1 + index]) << (8 * index) }
        decoder.decode(annexB: bytes[9...], isKeyFrame: bytes[0] == 1, timestamp: timestamp)
    }

    private func end(_ task: URLSessionWebSocketTask, _ error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.task === task else { return }
            self.stop()
            self.onEnd?(error)
        }
    }
}

/// Annex B → AVCC samples → VTDecompressionSession → CGImage on the main thread.
/// All decoder state lives on `queue`, so `reset()` from the main thread cannot race a decode.
final class H264Decoder {
    var onImage: ((CGImage) -> Void)?

    private let queue = DispatchQueue(label: "H264Decoder")

    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var sps: [UInt8]?
    private var pps: [UInt8]?
    /// After a start or an error, delta frames are useless until the next keyframe.
    private var waitsForKeyFrame = true

    /// Only the newest decoded image is handed to the main thread; older ones are dropped.
    private let lock = NSLock()
    private var pendingImage: CGImage?

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    func reset() {
        queue.async { [weak self] in self?.resetNow() }
    }

    func decode(annexB data: ArraySlice<UInt8>, isKeyFrame: Bool, timestamp: UInt64) {
        queue.async { [weak self] in
            self?.decodeNow(annexB: data, isKeyFrame: isKeyFrame, timestamp: timestamp)
        }
    }

    private func resetNow() {
        if let session {
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
        format = nil
        sps = nil
        pps = nil
        waitsForKeyFrame = true
    }

    private func decodeNow(annexB data: ArraySlice<UInt8>, isKeyFrame: Bool, timestamp: UInt64) {
        var sample: [UInt8] = []
        var parametersChanged = false
        for nal in Self.nalUnits(in: data) {
            switch nal.first.map({ $0 & 0x1F }) {
            case 7:   // SPS
                if sps != nal { sps = nal; parametersChanged = true }
            case 8:   // PPS
                if pps != nal { pps = nal; parametersChanged = true }
            case 9:   // access unit delimiter – not part of the sample
                break
            default:
                // AVCC: 4-byte big-endian length instead of the start code.
                let length = UInt32(nal.count)
                sample += [UInt8(length >> 24), UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)]
                sample += nal
            }
        }

        if parametersChanged || session == nil {
            guard isKeyFrame, createSession() else { return }
        }
        if waitsForKeyFrame {
            guard isKeyFrame else { return }
            waitsForKeyFrame = false
        }
        guard !sample.isEmpty, let session, let format,
              let sampleBuffer = Self.sampleBuffer(sample, format: format, timestamp: timestamp) else { return }

        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sampleBuffer, flags: [],
                                                       infoFlagsOut: nil) { [weak self] status, _, imageBuffer, _, _ in
            guard status == noErr, let imageBuffer else { return }
            self?.deliver(imageBuffer)
        }
        if status != noErr {
            // E.g. kVTInvalidSessionErr after the iOS app was in the background.
            print("[H264Decoder] decode error \(status)")
            resetNow()
        }
    }

    private func createSession() -> Bool {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
        guard let sps, let pps else { return false }

        var newFormat: CMVideoFormatDescription?
        let status = sps.withUnsafeBufferPointer { spsPointer in
            pps.withUnsafeBufferPointer { ppsPointer in
                let pointers = [spsPointer.baseAddress!, ppsPointer.baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: pointers, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &newFormat)
            }
        }
        guard status == noErr, let newFormat else {
            print("[H264Decoder] format error \(status)")
            return false
        }

        // BGRA so that VTCreateCGImageFromCVPixelBuffer needs no conversion.
        let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA]
        let specification: [CFString: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: true
        ]
        var newSession: VTDecompressionSession?
        let sessionStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: newFormat,
            decoderSpecification: specification as CFDictionary,
            imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil, decompressionSessionOut: &newSession)
        guard sessionStatus == noErr, let newSession else {
            print("[H264Decoder] session error \(sessionStatus)")
            return false
        }
        VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        format = newFormat
        session = newSession
        waitsForKeyFrame = true
        return true
    }

    private func deliver(_ imageBuffer: CVImageBuffer) {
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(imageBuffer, options: nil, imageOut: &image)
        guard let image else { return }
        lock.lock()
        let alreadyScheduled = pendingImage != nil
        pendingImage = image
        lock.unlock()
        guard !alreadyScheduled else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let image = self.pendingImage
            self.pendingImage = nil
            self.lock.unlock()
            if let image { self.onImage?(image) }
        }
    }

    // MARK: Helpers

    /// Splits Annex B at the start codes 00 00 01 / 00 00 00 01.
    static func nalUnits(in data: ArraySlice<UInt8>) -> [[UInt8]] {
        var units: [[UInt8]] = []
        var index = data.startIndex
        var unitStart: Int?
        let end = data.endIndex
        while index + 2 < end {
            if data[index] == 0, data[index + 1] == 0, data[index + 2] == 1 {
                if let start = unitStart {
                    // A 4-byte start code leaves a trailing zero on the previous unit.
                    var unitEnd = index
                    while unitEnd > start, data[unitEnd - 1] == 0 { unitEnd -= 1 }
                    if unitEnd > start { units.append(Array(data[start..<unitEnd])) }
                }
                index += 3
                unitStart = index
            } else {
                index += 1
            }
        }
        if let start = unitStart, start < end {
            units.append(Array(data[start..<end]))
        }
        return units
    }

    private static func sampleBuffer(_ sample: [UInt8], format: CMVideoFormatDescription,
                                     timestamp: UInt64) -> CMSampleBuffer? {
        var blockBuffer: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: sample.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: sample.count, flags: 0, blockBufferOut: &blockBuffer) == noErr,
              let blockBuffer,
              sample.withUnsafeBytes({ bytes in
                  CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: blockBuffer,
                                                offsetIntoDestination: 0, dataLength: sample.count)
              }) == noErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: CMTimeValue(timestamp), timescale: 1_000_000),
            decodeTimeStamp: .invalid)
        var sampleSize = sample.count
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: blockBuffer, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer) == noErr else { return nil }
        return sampleBuffer
    }
}

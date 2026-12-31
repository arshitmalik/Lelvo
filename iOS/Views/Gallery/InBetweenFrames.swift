import CoreVideo
import LelvoCore
import VideoToolbox
import Vision

/// Makes the frames between two frames of a video, on this iPhone. One task at a time uses it.
protocol FrameMaker: AnyObject, Sendable {
    /// The size and pixel format its frames must have.
    var width: Int { get }
    var height: Int { get }
    var format: OSType { get }
    /// The frames at these phases (0 is `first`, 1 is `second`), one after the other.
    func between(_ first: CVPixelBuffer, _ second: CVPixelBuffer, phases: [Float]) async throws -> [CVPixelBuffer]
    func stop()
}

enum FrameMakers {
    /// The best one for this iPhone and video: Apple's own from iOS 26 on newer iPhones, else one that follows the movement
    /// with Vision. Nothing is downloaded. Slow to start (it loads a model), so never on the main thread.
    static func best(for size: CGSize, isHDR: Bool) -> FrameMaker? {
        #if !targetEnvironment(simulator)
        if #available(iOS 26.0, *), let made = SystemFrameMaker(size: size, isHDR: isHDR) { return made }
        #endif
        return FlowFrameMaker(size: size)
    }
}

private enum FrameMakerError: Error { case failed }

/// A pool of pixel buffers of one size.
private func bufferPool(width: Int, height: Int, format: OSType, attributes: [String: Any] = [:]) -> CVPixelBufferPool? {
    var wanted = attributes
    wanted[kCVPixelBufferWidthKey as String] = width
    wanted[kCVPixelBufferHeightKey as String] = height
    wanted[kCVPixelBufferPixelFormatTypeKey as String] = format
    if wanted[kCVPixelBufferIOSurfacePropertiesKey as String] == nil { wanted[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]() }
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, wanted as CFDictionary, &pool)
    return pool
}

private func buffer(from pool: CVPixelBufferPool, like source: CVPixelBuffer) throws -> CVPixelBuffer {
    var made: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let made else { throw FrameMakerError.failed }
    // The colours of the video, HDR included.
    CVBufferPropagateAttachments(source, made)
    return made
}

#if !targetEnvironment(simulator)
/// Apple's low-latency frame interpolation: made for live video, so it keeps up with a slowed-down one.
@available(iOS 26.0, macOS 26.0, *)
private final class SystemFrameMaker: FrameMaker, @unchecked Sendable {
    let width: Int
    let height: Int
    let format: OSType
    private let processor = VTFrameProcessor()
    private let pool: CVPixelBufferPool
    private var count: Int64 = 0

    init?(size: CGSize, isHDR: Bool) {
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported else { return nil }
        // iOS 26 takes a few sizes only, iOS 27 any up to 1080p. The video is squeezed into 720p and shown in its own
        // shape again, so a 4:3 one works too.
        let isWide = size.width >= size.height
        var fitted = isWide ? (width: 1280, height: 720) : (width: 720, height: 1280)
        if #available(iOS 27.0, *) { fitted = SlowMotion.fitted(size, longest: 1920, pixels: 1920 * 1080) }
        guard let configuration = VTLowLatencyFrameInterpolationConfiguration(frameWidth: fitted.width, frameHeight: fitted.height, numberOfInterpolatedFrames: 3)
        else { return nil }
        let formats = configuration.supportedPixelFormats
        let deep = [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange].first(where: formats.contains)
        guard let format = (isHDR ? deep : nil) ?? formats.first,
              let pool = bufferPool(width: fitted.width, height: fitted.height, format: format, attributes: configuration.destinationPixelBufferAttributes),
              (try? processor.startSession(configuration: configuration)) != nil else { return nil }
        (width, height) = fitted
        self.format = format
        self.pool = pool
    }

    func between(_ first: CVPixelBuffer, _ second: CVPixelBuffer, phases: [Float]) async throws -> [CVPixelBuffer] {
        // Any even times will do: only their order matters.
        func time(_ part: Float) -> CMTime { CMTime(value: count * 1000 + Int64(part * 1000), timescale: 30000) }
        defer { count += 1 }
        let made = try phases.map { _ in try buffer(from: pool, like: first) }
        guard let before = VTFrameProcessorFrame(buffer: first, presentationTimeStamp: time(0)),
              let after = VTFrameProcessorFrame(buffer: second, presentationTimeStamp: time(1)) else { throw FrameMakerError.failed }
        let targets = zip(made, phases).compactMap { VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: time($1)) }
        guard targets.count == phases.count,
              let parameters = VTLowLatencyFrameInterpolationParameters(sourceFrame: after, previousFrame: before, interpolationPhase: phases, destinationFrames: targets)
        else { throw FrameMakerError.failed }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            processor.process(parameters: parameters) { _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        return made
    }

    func stop() { processor.endSession() }
}
#endif

/// Finds where every point moved with Vision and draws the frames in between from that (`InBetween`), for iPhones that
/// can't use Apple's.
private final class FlowFrameMaker: FrameMaker, @unchecked Sendable {
    let width: Int
    let height: Int
    let format = kCVPixelFormatType_32BGRA
    private let pool: CVPixelBufferPool

    init?(size: CGSize) {
        let fitted = SlowMotion.fitted(size, longest: 960, pixels: 960 * 720)
        guard fitted.width > 0, let pool = bufferPool(width: fitted.width, height: fitted.height, format: kCVPixelFormatType_32BGRA) else { return nil }
        (width, height) = fitted
        self.pool = pool
    }

    func between(_ first: CVPixelBuffer, _ second: CVPixelBuffer, phases: [Float]) async throws -> [CVPixelBuffer] {
        let request = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: second)
        request.computationAccuracy = .medium
        request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        try VNImageRequestHandler(cvPixelBuffer: first).perform([request])
        guard let flow = request.results?.first?.pixelBuffer else { throw FrameMakerError.failed }
        let made = try phases.map { _ in try buffer(from: pool, like: first) }
        let inputs = [first, second, flow]
        inputs.forEach { CVPixelBufferLockBaseAddress($0, .readOnly) }
        defer { inputs.forEach { CVPixelBufferUnlockBaseAddress($0, .readOnly) } }
        guard let a = Self.picture(first), let b = Self.picture(second), let values = CVPixelBufferGetBaseAddress(flow) else { throw FrameMakerError.failed }
        let grid = InBetween.Flow(width: CVPixelBufferGetWidth(flow), height: CVPixelBufferGetHeight(flow), values: values.assumingMemoryBound(to: Float.self),
                                  stride: CVPixelBufferGetBytesPerRow(flow) / MemoryLayout<Float>.size,
                                  scale: Float(width) / Float(CVPixelBufferGetWidth(flow)))
        for (target, phase) in zip(made, phases) {
            CVPixelBufferLockBaseAddress(target, [])
            defer { CVPixelBufferUnlockBaseAddress(target, []) }
            guard let out = Self.picture(target) else { throw FrameMakerError.failed }
            InBetween.draw(a, b, flow: grid, phase: phase, into: out)
        }
        return made
    }

    func stop() {}

    private static func picture(_ buffer: CVPixelBuffer) -> InBetween.Picture? {
        CVPixelBufferGetBaseAddress(buffer).map {
            InBetween.Picture(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bytes: $0.assumingMemoryBound(to: UInt8.self),
                              rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        }
    }
}

import AVFoundation
import LelvoCore
import UIKit

/// Touch and hold a playing video and it slows to a quarter of its speed until you let go. The player shows the video's own
/// frames; over them, once they are made, come those frames with new ones in between.
@MainActor
final class SlowMotionHold {
    /// A frame of the video, read from the player. It's only read after this, never written.
    private struct Frame: @unchecked Sendable {
        let buffer: CVPixelBuffer
        let due: Double
        let gap: Double?
    }

    private weak var player: AVPlayer?
    private weak var view: PlayerView.LayerView?
    private var rateBefore: Float = 1
    private var volumeBefore: Float = 1
    private var overlay: AVSampleBufferDisplayLayer?
    private var output: AVPlayerItemVideoOutput?
    private weak var item: AVPlayerItem?
    private var link: CADisplayLink?
    private var frames: AsyncStream<Frame>.Continuation?
    private var work: Task<Void, Never>?
    private var clock = SlowMotion.Clock()
    /// How the video is turned upright.
    private var turn = CGAffineTransform.identity

    private(set) var isHolding = false

    /// False when there's nothing to slow down: paused, waiting for data, or playing on a TV. `smooths` makes frames in
    /// between, only for videos on this iPhone: Lelvo doesn't look into videos that are only in the cloud, and those
    /// slow down with the frames they have.
    func begin(_ player: AVPlayer, in view: PlayerView.LayerView, smooths: Bool) -> Bool {
        guard !isHolding, player.timeControlStatus == .playing, !player.isExternalPlaybackActive, let item = player.currentItem else { return false }
        isHolding = true
        self.player = player
        self.view = view
        rateBefore = player.rate
        volumeBefore = player.volume
        // Slowed-down speech is only noise.
        player.volume = 0
        player.rate = SlowMotion.rate
        if smooths { work = Task { await smooth(item, over: view) } }
        return true
    }

    func end() {
        guard isHolding else { return }
        isHolding = false
        // Paused in the meantime (a call, the headphones): it stays paused.
        if let player {
            if player.rate != 0 { player.rate = rateBefore }
            player.volume = volumeBefore
        }
        stopReading()
        work?.cancel()
        work = nil
        clock = SlowMotion.Clock()
        if let overlay {
            self.overlay = nil
            CATransaction.begin()
            CATransaction.setCompletionBlock { overlay.removeFromSuperlayer() }
            overlay.opacity = 0
            CATransaction.commit()
        }
    }

    private func smooth(_ item: AVPlayerItem, over view: PlayerView.LayerView) async {
        guard let video = await Self.video(of: item), !Task.isCancelled else { return }
        guard let maker = await Task.detached(priority: .userInitiated, operation: { FrameMakers.best(for: video.size, isHDR: video.isHDR) }).value else { return }
        guard !Task.isCancelled, isHolding else { maker.stop(); return }

        var settings: [String: Any] = [
            kCVPixelBufferWidthKey as String: maker.width, kCVPixelBufferHeightKey as String: maker.height,
            kCVPixelBufferPixelFormatTypeKey as String: maker.format, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        if video.isHDR, !SystemColours.isDeep(maker.format) { settings[AVVideoColorPropertiesKey] = SystemColours.standard }
        let output = AVPlayerItemVideoOutput(outputSettings: settings)
        item.add(output)
        self.output = output
        self.item = item
        let overlay = AVSampleBufferDisplayLayer()
        overlay.videoGravity = .resize
        overlay.opacity = 0
        view.layer.addSublayer(overlay)
        self.overlay = overlay
        turn = video.turn
        place()
        let (stream, continuation) = AsyncStream.makeStream(of: Frame.self, bufferingPolicy: .bufferingNewest(2))
        frames = continuation
        let link = CADisplayLink(target: WeakTarget(self), selector: #selector(WeakTarget.tick))
        link.add(to: .main, forMode: .common)
        self.link = link

        await Self.make(stream, with: maker, into: overlay.sampleBufferRenderer) { [weak self, weak overlay] isShown in
            guard let self, let overlay, self.overlay === overlay else { return }
            overlay.opacity = isShown ? 1 : 0
        }
        maker.stop()
        if !Task.isCancelled { stopReading() }
    }

    private func stopReading() {
        link?.invalidate()
        link = nil
        frames?.finish()
        frames = nil
        if let output { item?.remove(output) }
        output = nil
    }

    /// Takes each new frame of the player as it comes on screen.
    fileprivate func tick() {
        guard let output, let player, player.rate == SlowMotion.rate else { return }
        place()
        let now = CACurrentMediaTime(), time = output.itemTime(forHostTime: now)
        guard output.hasNewPixelBuffer(forItemTime: time) else { return }
        var shown = CMTime.zero
        guard let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &shown), shown.isNumeric else { return }
        let (due, gap) = clock.frame(at: shown.seconds, shownAt: now)
        frames?.yield(Frame(buffer: buffer, due: due, gap: gap))
    }

    /// Makes the frames between each two and queues them all at their time. When this iPhone can't keep up, the overlay
    /// goes and the player's own frames stay.
    private nonisolated static func make(_ stream: AsyncStream<Frame>, with maker: FrameMaker, into renderer: AVSampleBufferVideoRenderer,
                                         show: @escaping @MainActor (Bool) -> Void) async {
        var before: Frame?, pace = SlowMotion.Pace(), isShown = false
        for await frame in stream {
            guard !Task.isCancelled else { return }
            defer { before = frame }
            guard let before, let gap = frame.gap else {
                if isShown { isShown = false; renderer.flush(); await show(false) }
                continue
            }
            let count = min(SlowMotion.wanted(gap: gap), pace.most)
            guard count > 0 else {
                if isShown { isShown = false; await show(false) }
                if pace.most == 0 { return }
                continue
            }
            let began = CACurrentMediaTime(), phases = SlowMotion.phases(count)
            guard let made = try? await maker.between(before.buffer, frame.buffer, phases: phases) else {
                if isShown { await show(false) }
                return
            }
            pace.took(CACurrentMediaTime() - began, gap: gap)
            // The frame before is due one gap earlier. Its own picture goes first, then the made ones.
            let start = frame.due - gap
            for (buffer, phase) in zip([before.buffer] + made, [0] + phases) {
                if let sample = Self.sample(buffer, at: start + Double(phase) * gap) { renderer.enqueue(sample) }
            }
            if !isShown {
                isShown = true
                // The layer has nothing to show before that.
                let wait = max(0, start - CACurrentMediaTime())
                Task {
                    try? await Task.sleep(for: .seconds(wait))
                    await show(true)
                }
            }
        }
    }

    private nonisolated static func sample(_ buffer: CVPixelBuffer, at time: Double) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid)
        guard let format = try? CMVideoFormatDescription(imageBuffer: buffer) else { return nil }
        return try? CMSampleBuffer(imageBuffer: buffer, formatDescription: format, sampleTiming: timing)
    }

    // MARK: - The video

    private struct Video: Sendable {
        /// Before it is turned upright.
        let size: CGSize
        let turn: CGAffineTransform
        let isHDR: Bool
    }

    private static func video(of item: AVPlayerItem) async -> Video? {
        guard let track = try? await item.asset.loadTracks(withMediaType: .video).first,
              let (size, turn, kinds) = try? await track.load(.naturalSize, .preferredTransform, .mediaCharacteristics) else { return nil }
        let isHDR = kinds.contains(.containsHDRVideo)
        // An edited video is composed upright already.
        if let composed = item.videoComposition { return Video(size: composed.renderSize, turn: .identity, isHDR: isHDR) }
        return Video(size: size, turn: CGAffineTransform(a: turn.a, b: turn.b, c: turn.c, d: turn.d, tx: 0, ty: 0), isHDR: isHDR)
    }

    /// Exactly over the picture of the player, also after the iPhone is turned. The frames come as they were filmed, so the
    /// layer is turned like the video.
    private func place() {
        guard let overlay, let view else { return }
        let shown = view.playerLayer?.videoRect ?? view.bounds
        let isSideways = abs(turn.b) > abs(turn.a)
        let bounds = CGRect(origin: .zero, size: isSideways ? CGSize(width: shown.height, height: shown.width) : shown.size)
        guard overlay.bounds != bounds || overlay.position != CGPoint(x: shown.midX, y: shown.midY) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.setAffineTransform(turn)
        overlay.bounds = bounds
        overlay.position = CGPoint(x: shown.midX, y: shown.midY)
        CATransaction.commit()
    }
}

/// What a video shown in fewer colours is changed to.
private enum SystemColours {
    static let standard: [String: Any] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
    ]

    static func isDeep(_ format: OSType) -> Bool {
        format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
    }
}

/// A display link keeps its target alive: this one lets go of the video.
private final class WeakTarget: NSObject {
    private weak var hold: SlowMotionHold?
    init(_ hold: SlowMotionHold) { self.hold = hold }

    @MainActor @objc func tick() { hold?.tick() }
}

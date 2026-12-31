import CoreGraphics
import Dispatch
import Foundation

/// Hold a playing video and it slows down. The numbers behind it: how many frames to make between two frames of the
/// video, at which size, and what to do when the iPhone can't keep up.
public enum SlowMotion {
    /// A quarter of the normal speed: a 30 fps video has 7.5 frames a second left, which stutters without frames in between.
    public static let rate: Float = 0.25

    /// How many frames to make between two that are `gap` seconds apart on screen. None where the video has enough of
    /// its own, like one filmed in slow motion.
    public static func wanted(gap: Double) -> Int {
        guard gap.isFinite, gap > 1.0 / 45 else { return 0 }
        return gap > 1.0 / 25 ? 3 : 1
    }

    /// Where the made frames lie between the two: 0 is the first, 1 the second.
    public static func phases(_ count: Int) -> [Float] {
        count > 0 ? (1...count).map { Float($0) / Float(count + 1) } : []
    }

    /// The video's size within a limit, with the same shape, in even numbers. Never larger than the video.
    public static func fitted(_ size: CGSize, longest: Int, pixels: Int) -> (width: Int, height: Int) {
        guard size.width > 0, size.height > 0 else { return (0, 0) }
        let scale = min(1, CGFloat(longest) / max(size.width, size.height), (CGFloat(pixels) / (size.width * size.height)).squareRoot())
        func even(_ value: CGFloat) -> Int { max(2, Int((value * scale + 0.001) / 2) * 2) }
        return (even(size.width), even(size.height))
    }

    /// Where the frames go on the clock. Slowed-down frames arrive late by one gap plus the time it takes to make them.
    public struct Clock: Sendable {
        private var anchor: (video: Double, screen: Double)?
        private var last: Double?
        public private(set) var delay = 0.0

        public init() {}

        /// When a frame of the video was due on screen, and how long after the frame before it. The gap is nil for the
        /// first frame, and after a jump: somebody moved to another place, or the video waited for data.
        public mutating func frame(at video: Double, shownAt screen: Double) -> (due: Double, gap: Double?) {
            if let anchor, let last, video > last {
                let due = anchor.screen + (video - anchor.video) / Double(SlowMotion.rate)
                if abs(due - screen) < 0.2 {
                    let gap = (video - last) / Double(SlowMotion.rate)
                    self.last = video
                    if delay == 0 { delay = min(gap, 0.25) + 0.1 }
                    return (due + delay, gap)
                }
            }
            anchor = (video, screen)
            last = video
            return (screen + delay, nil)
        }
    }

    /// Makes fewer frames when making them takes longer than showing them.
    public struct Pace: Sendable {
        /// The most frames to make between two. 0 means: show the video's own frames.
        public private(set) var most = 3
        private var late = 0

        public init() {}

        public mutating func took(_ seconds: Double, gap: Double) {
            guard seconds > gap * 0.9 else { late = 0; return }
            late += 1
            guard late >= 3 else { return }
            most = most > 1 ? 1 : 0
            late = 0
        }
    }
}

/// Draws a frame between two frames of a video from how far each point moved (its "flow"), for iPhones without Apple's
/// own frame maker.
public enum InBetween {
    /// How far each point of the first picture moved, in points of the picture, on a grid that can be coarser than it.
    public struct Flow {
        public let width: Int
        public let height: Int
        /// Pairs of x and y, row by row from the top.
        public let values: UnsafePointer<Float>
        /// Floats from one row to the next.
        public let stride: Int
        /// Flow values are in pixels of this size.
        public let scale: Float

        public init(width: Int, height: Int, values: UnsafePointer<Float>, stride: Int, scale: Float) {
            self.width = width
            self.height = height
            self.values = values
            self.stride = stride
            self.scale = scale
        }
    }

    /// One picture with four bytes a pixel.
    public struct Picture {
        public let width: Int
        public let height: Int
        public let bytes: UnsafeMutablePointer<UInt8>
        public let rowBytes: Int

        public init(width: Int, height: Int, bytes: UnsafeMutablePointer<UInt8>, rowBytes: Int) {
            self.width = width
            self.height = height
            self.bytes = bytes
            self.rowBytes = rowBytes
        }
    }

    /// Fills `out` with the picture at `phase` (0 is `first`, 1 is `second`). All three have the same size.
    public static func draw(_ first: Picture, _ second: Picture, flow: Flow, phase: Float, into out: Picture) {
        guard out.width > 1, out.height > 1, flow.width > 1, flow.height > 1 else { return }
        DispatchQueue.concurrentPerform(iterations: out.height) { y in
            row(y, first, second, flow, phase, out)
        }
    }

    private static func row(_ y: Int, _ first: Picture, _ second: Picture, _ flow: Flow, _ phase: Float, _ out: Picture) {
        let line = out.bytes + y * out.rowBytes
        let stepX = Float(flow.width) / Float(out.width), stepY = Float(flow.height) / Float(out.height)
        let fy = min(max((Float(y) + 0.5) * stepY - 0.5, 0), Float(flow.height - 1))
        let row0 = min(Int(fy), flow.height - 2), partY = fy - Float(row0)
        let above = flow.values + row0 * flow.stride, below = above + flow.stride
        for x in 0..<out.width {
            let fx = min(max((Float(x) + 0.5) * stepX - 0.5, 0), Float(flow.width - 1))
            let c = min(Int(fx), flow.width - 2), partX = fx - Float(c)
            func at(_ i: Int) -> Float {
                let top = above[c * 2 + i] * (1 - partX) + above[c * 2 + 2 + i] * partX
                let bottom = below[c * 2 + i] * (1 - partX) + below[c * 2 + 2 + i] * partX
                return (top * (1 - partY) + bottom * partY) * flow.scale
            }
            let dx = at(0), dy = at(1)
            let a = sample(first, Float(x) - phase * dx, Float(y) - phase * dy)
            let b = sample(second, Float(x) + (1 - phase) * dx, Float(y) + (1 - phase) * dy)
            // Where the two disagree, something came out from behind something else: take the one closer in time instead
            // of a ghost of both.
            let away = a - b
            let apart = min(1, max(0, (abs(away[0]) + abs(away[1]) + abs(away[2]) - 60) / 120))
            let share = phase * (1 - apart) + (phase < 0.5 ? 0 : 1) * apart
            let mixed = a * (1 - share) + b * share
            for i in 0..<4 { line[x * 4 + i] = UInt8(min(255, max(0, mixed[i] + 0.5))) }
        }
    }

    private static func sample(_ picture: Picture, _ x: Float, _ y: Float) -> SIMD4<Float> {
        let px = min(max(x, 0), Float(picture.width - 1)), py = min(max(y, 0), Float(picture.height - 1))
        let left = min(Int(px), picture.width - 2), top = min(Int(py), picture.height - 2)
        let u = px - Float(left), v = py - Float(top)
        let p = picture.bytes + top * picture.rowBytes + left * 4, q = p + picture.rowBytes
        func pixel(_ at: UnsafeMutablePointer<UInt8>) -> SIMD4<Float> { SIMD4(Float(at[0]), Float(at[1]), Float(at[2]), Float(at[3])) }
        let upper = pixel(p) * (1 - u) + pixel(p + 4) * u
        let lower = pixel(q) * (1 - u) + pixel(q + 4) * u
        return upper * (1 - v) + lower * v
    }
}

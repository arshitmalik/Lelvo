import CoreGraphics
import XCTest
@testable import LelvoCore

final class SlowMotionTests: XCTestCase {
    func testFramesInBetweenFillTheGaps() {
        let slowed = 1 / Double(SlowMotion.rate)
        XCTAssertEqual(SlowMotion.wanted(gap: slowed / 30), 3, "A normal video")
        XCTAssertEqual(SlowMotion.wanted(gap: slowed / 60), 3)
        XCTAssertEqual(SlowMotion.wanted(gap: slowed / 120), 1)
        XCTAssertEqual(SlowMotion.wanted(gap: slowed / 240), 0, "Filmed in slow motion: enough frames of its own")
        XCTAssertEqual(SlowMotion.wanted(gap: 0), 0)
        XCTAssertEqual(SlowMotion.wanted(gap: .nan), 0)
        XCTAssertEqual(SlowMotion.phases(3), [0.25, 0.5, 0.75])
        XCTAssertEqual(SlowMotion.phases(1), [0.5])
        XCTAssertEqual(SlowMotion.phases(0), [])
    }

    func testSizesStayInTheirLimitAndEven() {
        func fit(_ w: CGFloat, _ h: CGFloat, _ longest: Int, _ pixels: Int) -> [Int] {
            let size = SlowMotion.fitted(CGSize(width: w, height: h), longest: longest, pixels: pixels)
            return [size.width, size.height]
        }
        XCTAssertEqual(fit(3840, 2160, 1920, 1920 * 1080), [1920, 1080])
        XCTAssertEqual(fit(2160, 3840, 1920, 1920 * 1080), [1080, 1920])
        XCTAssertEqual(fit(1280, 720, 1920, 1920 * 1080), [1280, 720], "Never larger than the video")
        XCTAssertEqual(fit(641, 361, 1920, 1920 * 1080), [640, 360])
        XCTAssertEqual(fit(0, 0, 1920, 1920 * 1080), [0, 0])
        for (w, h) in [(4000.0, 3000.0), (3000, 3000), (5000, 700), (700, 5000)] {
            let size = fit(w, h, 1920, 1920 * 1080)
            XCTAssertLessThanOrEqual(size[0] * size[1], 1920 * 1080)
            XCTAssertLessThanOrEqual(max(size[0], size[1]), 1920)
            XCTAssertEqual(Double(size[0]) / Double(size[1]), w / h, accuracy: 0.03 * w / h)
        }
    }

    func testFramesKeepTheirPlaceOnTheClock() throws {
        var clock = SlowMotion.Clock()
        XCTAssertNil(clock.frame(at: 5, shownAt: 100).gap, "Nothing before the first frame")
        // The screen shows frames a little early or late. The times stay even.
        let second = clock.frame(at: 5 + 1.0 / 30, shownAt: 100.14), third = clock.frame(at: 5 + 2.0 / 30, shownAt: 100.26)
        XCTAssertEqual(try XCTUnwrap(second.gap), 4.0 / 30, accuracy: 1e-9)
        XCTAssertEqual(third.due - second.due, 4.0 / 30, accuracy: 1e-9)
        XCTAssertGreaterThan(second.due - 100.14, 4.0 / 30, "Late enough to make the frames before it")
        XCTAssertNil(clock.frame(at: 90, shownAt: 100.4).gap, "A jump to another place is no gap to fill")
        XCTAssertNil(clock.frame(at: 3, shownAt: 100.5).gap, "Nor is a jump back")
        _ = clock.frame(at: 3 + 1.0 / 30, shownAt: 100.63)
        XCTAssertNil(clock.frame(at: 3 + 2.0 / 30, shownAt: 104).gap, "Nor is a wait for data")
    }

    func testFallingBehindMakesFewerFrames() {
        var pace = SlowMotion.Pace()
        for _ in 0..<10 { pace.took(0.05, gap: 0.133) }
        XCTAssertEqual(pace.most, 3)
        pace.took(0.2, gap: 0.133); pace.took(0.2, gap: 0.133); pace.took(0.05, gap: 0.133)
        XCTAssertEqual(pace.most, 3, "A hiccup changes nothing")
        for _ in 0..<3 { pace.took(0.2, gap: 0.133) }
        XCTAssertEqual(pace.most, 1)
        for _ in 0..<3 { pace.took(0.2, gap: 0.133) }
        XCTAssertEqual(pace.most, 0, "The video's own frames, rather than late ones")
    }

    // MARK: - Drawing

    /// A white square on black, its left edge at `x`.
    private func square(at x: Int, width: Int = 64, height: Int = 32) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let on = (8..<24).contains(row) && (x..<x + 16).contains(column)
                for i in 0..<3 { out[(row * width + column) * 4 + i] = on ? 255 : 0 }
                out[(row * width + column) * 4 + 3] = 255
            }
        }
        return out
    }

    private func between(_ first: [UInt8], _ second: [UInt8], flow: (Float, Float), phase: Float, scale: Float = 1) -> [UInt8] {
        let width = 64, height = 32
        var a = first, b = second, out = [UInt8](repeating: 0, count: width * height * 4)
        let grid = (width: 16, height: 8)
        let values = (0..<grid.width * grid.height).flatMap { _ in [flow.0 / scale, flow.1 / scale] }
        a.withUnsafeMutableBufferPointer { a in
            b.withUnsafeMutableBufferPointer { b in
                out.withUnsafeMutableBufferPointer { out in
                    values.withUnsafeBufferPointer { values in
                        InBetween.draw(.init(width: width, height: height, bytes: a.baseAddress!, rowBytes: width * 4),
                                       .init(width: width, height: height, bytes: b.baseAddress!, rowBytes: width * 4),
                                       flow: .init(width: grid.width, height: grid.height, values: values.baseAddress!, stride: grid.width * 2, scale: scale),
                                       phase: phase, into: .init(width: width, height: height, bytes: out.baseAddress!, rowBytes: width * 4))
                    }
                }
            }
        }
        return out
    }

    func testWhatMovesIsDrawnHalfWay() {
        let made = between(square(at: 8), square(at: 24), flow: (16, 0), phase: 0.5)
        XCTAssertEqual(made, square(at: 16), "Halfway, and sharp: not two faint squares")
        XCTAssertEqual(between(square(at: 8), square(at: 24), flow: (16, 0), phase: 0.25), square(at: 12))
        XCTAssertEqual(between(square(at: 8), square(at: 24), flow: (16, 0), phase: 0.75, scale: 4), square(at: 20), "Flow measured on a smaller picture")
    }

    func testWithoutMovementTheTwoAreMixed() {
        let grey = { (value: UInt8) in [UInt8](repeating: value, count: 64 * 32 * 4) }
        XCTAssertEqual(between(grey(100), grey(110), flow: (0, 0), phase: 0.5), grey(105))
    }

    func testWhatAppearsLeavesNoGhost() {
        let empty = between(square(at: 8), square(at: 8), flow: (0, 0), phase: 0.5)
        XCTAssertEqual(empty, square(at: 8))
        // Nothing moved there, and a square is suddenly in place: shown or not, never half.
        let black = square(at: 100)
        XCTAssertEqual(between(black, square(at: 8), flow: (0, 0), phase: 0.25), black)
        XCTAssertEqual(between(black, square(at: 8), flow: (0, 0), phase: 0.75), square(at: 8))
    }
}

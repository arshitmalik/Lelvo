import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox
import LelvoCore

let out = URL(fileURLWithPath: "out"); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let context = CIContext()

func frames(_ file: String, width: Int, height: Int, format: OSType, from start: Double, count: Int) async throws -> [CVPixelBuffer] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: file)), track = try await asset.loadTracks(withMediaType: .video)[0]
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: .positiveInfinity)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
    reader.add(output); reader.startReading()
    var got: [CVPixelBuffer] = []
    while got.count < count, let sample = output.copyNextSampleBuffer() { if let b = CMSampleBufferGetImageBuffer(sample) { got.append(b) } }
    reader.cancelReading()
    return got
}

func image(_ b: CVPixelBuffer) -> CGImage { let i = CIImage(cvPixelBuffer: b); return context.createCGImage(i, from: i.extent)! }
func bytes(_ i: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: i.width * i.height * 4)
    let c = CGContext(data: &data, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return data
}
func psnr(_ a: [UInt8], _ b: [UInt8]) -> Double {
    var sum = 0.0; for i in 0..<a.count where i % 4 != 3 { let d = Double(a[i]) - Double(b[i]); sum += d * d }
    return 10 * log10(255 * 255 / max(1e-9, sum / Double(a.count / 4 * 3)))
}
func save(_ i: CGImage, _ name: String) {
    let d = CGImageDestinationCreateWithURL(out.appendingPathComponent(name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary); CGImageDestinationFinalize(d)
}

print("low latency:", VTLowLatencyFrameInterpolationConfiguration.isSupported, "frame rate conversion:", VTFrameRateConversionConfiguration.isSupported)
if let c = VTLowLatencyFrameInterpolationConfiguration(frameWidth: 1280, frameHeight: 720, numberOfInterpolatedFrames: 3) {
    print("formats", c.supportedPixelFormats.map { String(format: "%c%c%c%c", ($0 >> 24) & 255, ($0 >> 16) & 255, ($0 >> 8) & 255, $0 & 255) }, c.destinationPixelBufferAttributes, c.sourcePixelBufferAttributes)
}
for (file, start) in [("video01.mp4", 1.0), ("video01.mp4", 4.0), ("video02.mp4", 1.0), ("video02.mp4", 3.0)] {
    let path = "../iOS/DemoLibrary/" + file
    let asset = AVURLAsset(url: URL(fileURLWithPath: path)), track = try await asset.loadTracks(withMediaType: .video)[0]
    let size = try await track.load(.naturalSize), rate = try await track.load(.nominalFrameRate)
    var makers: [(String, FrameMaker)] = []
    if let m = SystemFrameMaker(size: size, isHDR: false) { makers.append(("apple", m)) }
    if let m = FlowFrameMaker(size: size) { makers.append(("flow", m)) }
    for (name, maker) in makers {
        // Every fourth frame, three frames apart in time, so the movement is as large as in a fast video. The true ones are known.
        let all = try await frames(path, width: maker.width, height: maker.height, format: maker.format, from: start, count: 13)
        guard all.count == 13 else { print(file, "too short"); continue }
        for step in [1, 2] {
            var line = "\(file)@\(start) \(Int(size.width))x\(Int(size.height)) \(rate)fps \(name) \(maker.width)x\(maker.height) every \(step * 2). frame:"
            for i in stride(from: 0, to: 12 - step * 2 + 1, by: 4) {
                let clock = ContinuousClock(), began = clock.now
                do {
                    let made = try await maker.between(all[i], all[i + step * 2], phases: step == 1 ? [0.5] : [0.25, 0.5, 0.75])
                    let took = clock.now - began
                    let real = bytes(image(all[i + step])), middle = image(made[made.count / 2]), a = bytes(image(all[i])), b = bytes(image(all[i + step * 2]))
                    let mixed = zip(a, b).map { UInt8((Int($0) + Int($1)) / 2) }
                    line += String(format: " made %.1f mixed %.1f repeated %.1f (%.0f ms)", psnr(real, bytes(middle)), psnr(real, mixed), psnr(real, a), Double(took.components.attoseconds) / 1e15 + Double(took.components.seconds) * 1000)
                    if i == 4 {
                        let base = file.prefix(7) + "-\(Int(start))-\(name)-\(step)"
                        save(middle, base + "-made.jpg"); save(image(all[i + step]), base + "-true.jpg"); save(image(all[i]), base + "-before.jpg"); save(image(all[i + step * 2]), base + "-later.jpg")
                    }
                } catch { line += " \(error)" }
            }
            print(line)
        }
        maker.stop()
    }
}

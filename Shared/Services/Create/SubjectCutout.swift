import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

/// The people and things in front in one photo, each one apart, found with Apple's Vision on this device.
final class SubjectCutout: @unchecked Sendable {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    let image: CGImage
    /// Everyone and everything found.
    let all: IndexSet
    /// The biggest one and those at least a fifth as big: not the bird in the sky behind.
    let main: IndexSet
    private let handler: VNImageRequestHandler
    private let found: VNInstanceMaskObservation
    /// Which one each point of a small copy of the photo belongs to, 0 for the background.
    private let labels: (width: Int, height: Int, of: [UInt8])
    private let lock = NSLock()

    /// Nil when nothing stands out.
    init?(_ image: CGImage) {
        let request = VNGenerateForegroundInstanceMaskRequest()
        handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty else { return nil }
        self.image = image
        self.found = found
        all = found.allInstances
        labels = Self.labels(of: found.instanceMask)
        var sizes = [Int](repeating: 0, count: 256)
        for label in labels.of { sizes[Int(label)] += 1 }
        let biggest = found.allInstances.map { sizes[$0] }.max() ?? 0
        main = found.allInstances.filteredIndexSet { sizes[$0] * 5 >= biggest }
    }

    /// The people or things in front, without the rest of the photo, and where they are in it. Nil when nothing stands
    /// out, or when it fills the whole photo.
    static func cut(from image: CGImage) -> (CGImage, CGRect)? {
        guard let subjects = SubjectCutout(image), let (cut, box) = subjects.cut(subjects.main) else { return nil }
        return (box.width < 0.98 || box.height < 0.98) && box.width * box.height > 0.03 ? (cut, box) : nil
    }

    /// The one at a point (0…1 from the top left corner), or right beside it: a finger is wider than a cat's tail.
    func one(at point: CGPoint) -> Int? {
        guard labels.width > 0, labels.height > 0 else { return nil }
        let x = Int(point.x * CGFloat(labels.width)), y = Int(point.y * CGFloat(labels.height))
        let reach = max(labels.width, labels.height) / 40
        var nearest: (label: Int, distance: Int)?
        for dy in -reach...reach {
            for dx in -reach...reach where (0..<labels.width).contains(x + dx) && (0..<labels.height).contains(y + dy) {
                let label = Int(labels.of[(y + dy) * labels.width + x + dx]), distance = dx * dx + dy * dy
                if label > 0, distance < nearest?.distance ?? .max { nearest = (label, distance) }
            }
        }
        return nearest?.label
    }

    /// These ones together, trimmed to their edges, and where they are in the photo (0…1 from the top left corner).
    func cut(_ ones: IndexSet) -> (CGImage, CGRect)? {
        guard !ones.isEmpty, let mask = lock.withLock({ try? found.generateScaledMaskForImage(forInstances: ones, from: handler) }),
              let box = Self.extent(of: mask) else { return nil }
        let photo = CIImage(cgImage: image)
        let blend = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: photo, kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: CIImage(cvPixelBuffer: mask)
        ])
        let w = photo.extent.width, h = photo.extent.height
        let part = CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h).integral.intersection(photo.extent)
        guard let out = blend?.outputImage,
              let cut = Self.context.createCGImage(out, from: part, format: .RGBA8, colorSpace: image.colorSpace ?? CGColorSpaceCreateDeviceRGB()) else { return nil }
        return (cut, box)
    }

    private static func labels(of mask: CVPixelBuffer) -> (Int, Int, [UInt8]) {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask), CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return (0, 0, []) }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
        var out: [UInt8] = []
        out.reserveCapacity(width * height)
        for y in 0..<height {
            out.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: y * row).assumingMemoryBound(to: UInt8.self), count: width))
        }
        return (width, height, out)
    }

    /// The box around everything in the mask, 0…1 from the top left corner.
    private static func extent(of mask: CVPixelBuffer) -> CGRect? {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask), CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent32Float else { return nil }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float.self)
            for x in 0..<width where line[x] > 0.3 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right >= left else { return nil }
        return CGRect(x: Double(left) / Double(width), y: Double(top) / Double(height),
                      width: Double(right + 1 - left) / Double(width), height: Double(bottom + 1 - top) / Double(height))
    }

    /// The cutout with a white line around it, like a sticker. The picture is two lines larger on every side.
    static func sticker(_ cutout: CGImage, line width: CGFloat) -> CGImage? {
        let image = CIImage(cgImage: cutout)
        let room = image.extent.insetBy(dx: -width * 2, dy: -width * 2)
        let clear = CIImage(color: .clear).cropped(to: room)
        let white = CIFilter.colorMatrix()
        white.inputImage = image
        white.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        white.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        white.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        white.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        white.biasVector = CIVector(x: 1, y: 1, z: 1, w: 0)
        let grow = CIFilter.morphologyMaximum()
        grow.inputImage = white.outputImage?.composited(over: clear)
        grow.radius = Float(width)
        // Rounds off the corners that hair and fingers leave.
        let soft = CIFilter.gaussianBlur()
        soft.inputImage = grow.outputImage
        soft.radius = Float(width * 0.45)
        let sharp = CIFilter.colorMatrix()
        sharp.inputImage = soft.outputImage
        sharp.aVector = CIVector(x: 0, y: 0, z: 0, w: 6)
        sharp.biasVector = CIVector(x: 1, y: 1, z: 1, w: -2.5)
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = sharp.outputImage
        guard let line = clamp.outputImage?.cropped(to: room) else { return nil }
        return context.createCGImage(image.composited(over: line), from: room, format: .RGBA8, colorSpace: cutout.colorSpace ?? CGColorSpaceCreateDeviceRGB())
    }
}

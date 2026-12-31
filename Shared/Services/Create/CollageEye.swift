import CoreGraphics
import CoreImage
import Foundation
import LelvoCore
import Vision

/// Looks at one photo for a collage with Apple's Vision, on this device: where the faces are, who or what can be cut
/// out, and which colours it has.
enum CollageEye {
    struct Look {
        var focus: CGRect?
        var faceHeight: Double?
        var subject: CGRect?
        var cutout: CGImage?
        var colours: [Collage.Colour] = []
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// `reading` is off for photos that are only in the cloud: Telegram's terms don't allow machine learning on what comes
    /// from there, so only their colours are measured.
    static func look(at image: CGImage, reading: Bool) -> Look {
        var look = Look()
        look.colours = colours(of: image)
        guard reading else { return look }
        let handler = VNImageRequestHandler(cgImage: image)
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([faces])
        let heads = (faces.results ?? []).map { fromTop($0.boundingBox) }
        // A face in the crowd behind doesn't count.
        let tallest = heads.map(\.height).max() ?? 0
        let main = heads.filter { $0.height >= tallest * 0.4 }
        if !main.isEmpty {
            look.faceHeight = tallest
            // Vision's box goes from the eyebrows to the chin: some room for hair, ears and neck.
            look.focus = main.map { CGRect(x: $0.minX - $0.width * 0.2, y: $0.minY - $0.height * 0.5, width: $0.width * 1.4, height: $0.height * 1.75) }
                .reduce(CGRect.null) { $0.union($1) }.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        } else {
            try? handler.perform([saliency])
            let seen = saliency.results?.first?.salientObjects?.map { fromTop($0.boundingBox) } ?? []
            if !seen.isEmpty { look.focus = seen.reduce(CGRect.null) { $0.union($1) } }
        }
        if let (cutout, box) = cutout(of: image) {
            look.cutout = cutout
            look.subject = box
        }
        return look
    }

    private static func fromTop(_ box: CGRect) -> CGRect { CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height) }

    /// The people or things in front, without the rest of the photo, and where they are in it. Nil when nothing stands
    /// out, or when it fills the whole photo.
    static func cutout(of image: CGImage) -> (CGImage, CGRect)? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first else { return nil }
        let instances = mainInstances(of: found)
        guard !instances.isEmpty, let mask = try? found.generateScaledMaskForImage(forInstances: instances, from: handler) else { return nil }
        guard let box = extent(of: mask), box.width < 0.98 || box.height < 0.98, box.width * box.height > 0.03 else { return nil }
        let photo = CIImage(cgImage: image)
        let blend = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: photo, kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: CIImage(cvPixelBuffer: mask)
        ])
        let w = photo.extent.width, h = photo.extent.height
        let part = CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h).integral.intersection(photo.extent)
        guard let out = blend?.outputImage,
              let cut = context.createCGImage(out, from: part, format: .RGBA8, colorSpace: image.colorSpace ?? CGColorSpaceCreateDeviceRGB()) else { return nil }
        return (cut, box)
    }

    /// The biggest one and those at least a fifth as big: not the bird in the sky behind.
    private static func mainInstances(of found: VNInstanceMaskObservation) -> IndexSet {
        let mask = found.instanceMask
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask), CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return found.allInstances }
        var sizes = [Int](repeating: 0, count: 256)
        let row = CVPixelBufferGetBytesPerRow(mask)
        for y in 0..<CVPixelBufferGetHeight(mask) {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt8.self)
            for x in 0..<CVPixelBufferGetWidth(mask) { sizes[Int(line[x])] += 1 }
        }
        let biggest = found.allInstances.map { sizes[$0] }.max() ?? 0
        return found.allInstances.filteredIndexSet { sizes[$0] * 5 >= biggest }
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

    /// 24 × 24 averaged pixels are enough to know the colours.
    private static func colours(of image: CGImage) -> [Collage.Colour] {
        let side = 24
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        return (0..<side * side).map { i in
            Collage.Colour(red: Double(data[i * 4]) / 255, green: Double(data[i * 4 + 1]) / 255, blue: Double(data[i * 4 + 2]) / 255)
        }
    }
}

import CoreGraphics
import Foundation
import LelvoCore
import Vision

/// Looks at one photo for a collage with Apple's Vision, on this device: where the faces are, who or what can be cut out
/// (`SubjectCutout`), and which colours it has.
enum CollageEye {
    struct Look {
        var focus: CGRect?
        var faceHeight: Double?
        var subject: CGRect?
        var cutout: CGImage?
        var colours: [Collage.Colour] = []
    }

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
        if let (cutout, box) = SubjectCutout.cut(from: image) {
            look.cutout = cutout
            look.subject = box
        }
        return look
    }

    private static func fromTop(_ box: CGRect) -> CGRect { CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height) }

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

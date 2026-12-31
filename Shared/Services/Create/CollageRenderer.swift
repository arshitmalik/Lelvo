import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import LelvoCore

/// Draws a `Collage.Plan` with Core Graphics, the same way for the preview and the saved picture, on iPhone and Mac.
enum CollageRenderer {
    /// Saved collages are this wide: sharp on any phone and good for a print of 20 cm.
    static let exportWidth: CGFloat = 2400

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// `picture` returns the photo of a piece, or for a cutout only the part that was cut out. It is asked for one piece
    /// at a time, so a saved collage never holds twelve full-size photos in memory. Nil when the task was cancelled.
    static func draw(_ plan: Collage.Plan, width: CGFloat, variant: Int, behind: CGImage? = nil,
                     picture: (Collage.Piece) async -> CGImage?) async -> CGImage? {
        let scale = width / plan.canvas.width
        let height = (plan.canvas.height * scale).rounded()
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let ctx = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        // The plan counts from the top left corner, Core Graphics from the bottom left.
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: scale, y: -scale)
        drawBackdrop(plan.backdrop, canvas: plan.canvas, variant: variant, behind: behind, in: ctx)
        for (index, piece) in plan.pieces.enumerated() {
            if Task.isCancelled { return nil }
            guard let image = await picture(piece) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: piece.frame.midX, y: piece.frame.midY)
            ctx.rotate(by: piece.angle)
            let frame = CGRect(x: -piece.frame.width / 2, y: -piece.frame.height / 2, width: piece.frame.width, height: piece.frame.height)
            switch piece.style {
            case .tiles: drawTile(image, crop: piece.crop, in: frame, scale: scale, ctx: ctx)
            case .prints: drawPrint(image, in: frame, tape: tape(index, piece, plan.backdrop), scale: scale, ctx: ctx)
            case .cutouts: drawCutout(image, in: frame, scale: scale, ctx: ctx)
            }
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    // MARK: - Photos

    /// `setShadow` ignores the drawing scale and turning, so every shadow falls the same way.
    private static func shadow(_ ctx: CGContext, down: CGFloat, blur: CGFloat, strength: CGFloat, scale: CGFloat) {
        ctx.setShadow(offset: CGSize(width: 0, height: -down * scale), blur: blur * scale, color: CGColor(gray: 0, alpha: strength))
    }

    private static func put(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private static func drawTile(_ image: CGImage, crop: CGRect, in frame: CGRect, scale: CGFloat, ctx: CGContext) {
        let shape = CGPath(roundedRect: frame, cornerWidth: 16, cornerHeight: 16, transform: nil)
        ctx.saveGState()
        shadow(ctx, down: 4, blur: 14, strength: 0.28, scale: scale)
        ctx.setFillColor(gray: 0.5, alpha: 1)
        ctx.addPath(shape)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        put(image.part(crop), in: frame, ctx: ctx)
        ctx.restoreGState()
    }

    private static func drawPrint(_ image: CGImage, in frame: CGRect, tape: (CGColor, CGFloat)?, scale: CGFloat, ctx: CGContext) {
        let border = min(frame.width, frame.height) * Collage.printBorder
        let paper = frame.insetBy(dx: -border, dy: -border)
        ctx.saveGState()
        shadow(ctx, down: 7, blur: 22, strength: 0.38, scale: scale)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.995, blue: 0.985, alpha: 1))
        ctx.addPath(CGPath(roundedRect: paper, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()
        put(image, in: frame, ctx: ctx)
        ctx.setStrokeColor(gray: 0, alpha: 0.08)
        ctx.setLineWidth(1)
        ctx.stroke(frame)
        guard let (colour, angle) = tape else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: paper.minY)
        ctx.rotate(by: angle)
        let strip = CGRect(x: -min(75, frame.width * 0.17), y: -17, width: 2 * min(75, frame.width * 0.17), height: 34)
        shadow(ctx, down: 1.5, blur: 4, strength: 0.18, scale: scale)
        ctx.setFillColor(colour)
        ctx.fill(strip)
        ctx.restoreGState()
    }

    /// Two of three prints are stuck on with a strip of coloured tape.
    private static func tape(_ index: Int, _ piece: Collage.Piece, _ backdrop: Collage.Backdrop) -> (CGColor, CGFloat)? {
        guard index % 3 != 2, !backdrop.inks.isEmpty else { return nil }
        return (backdrop.inks[index % backdrop.inks.count].cg(0.82), -piece.angle * 1.7)
    }

    private static func drawCutout(_ image: CGImage, in frame: CGRect, scale: CGFloat, ctx: CGContext) {
        // As wide on every sticker, however big the photo was.
        let line: CGFloat = 9
        let pixels = line * CGFloat(image.width) / frame.width
        ctx.saveGState()
        shadow(ctx, down: 6, blur: 20, strength: 0.42, scale: scale)
        if let sticker = sticker(image, border: pixels) {
            put(sticker, in: frame.insetBy(dx: -line * 2, dy: -line * 2), ctx: ctx)
        } else {
            put(image, in: frame, ctx: ctx)
        }
        ctx.restoreGState()
    }

    /// The cutout with a white line around it, like a sticker. The picture is two lines larger on every side.
    private static func sticker(_ cutout: CGImage, border: CGFloat) -> CGImage? {
        let image = CIImage(cgImage: cutout)
        let room = image.extent.insetBy(dx: -border * 2, dy: -border * 2)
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
        grow.radius = Float(border)
        // Rounds off the corners that hair and fingers leave.
        let soft = CIFilter.gaussianBlur()
        soft.inputImage = grow.outputImage
        soft.radius = Float(border * 0.45)
        let sharp = CIFilter.colorMatrix()
        sharp.inputImage = soft.outputImage
        sharp.aVector = CIVector(x: 0, y: 0, z: 0, w: 6)
        sharp.biasVector = CIVector(x: 1, y: 1, z: 1, w: -2.5)
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = sharp.outputImage
        guard let line = clamp.outputImage?.cropped(to: room) else { return nil }
        return context.createCGImage(image.composited(over: line), from: room, format: .RGBA8, colorSpace: cutout.colorSpace ?? CGColorSpaceCreateDeviceRGB())
    }

    // MARK: - Background

    private static func drawBackdrop(_ backdrop: Collage.Backdrop, canvas: CGSize, variant: Int, behind: CGImage?, in ctx: CGContext) {
        let all = CGRect(origin: .zero, size: canvas)
        let space = CGColorSpace(name: CGColorSpace.sRGB)
        if let gradient = CGGradient(colorsSpace: space, colors: [backdrop.from.cg(), backdrop.to.cg()] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: canvas.width, y: canvas.height), options: [])
        }
        if backdrop.kind == .blurred, let behind, let blurred = blur(behind) {
            let photo = CGSize(width: blurred.width, height: blurred.height)
            let fill = max(canvas.width / photo.width, canvas.height / photo.height)
            let size = CGSize(width: photo.width * fill, height: photo.height * fill)
            put(blurred, in: CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2, width: size.width, height: size.height), ctx: ctx)
            ctx.setFillColor(backdrop.from.cg(0.28))
            ctx.fill(all)
            return
        }
        let corners = [CGPoint(x: canvas.width * 0.95, y: canvas.height * 0.08), CGPoint(x: canvas.width * 0.04, y: canvas.height * 0.86)]
        for (glow, corner) in zip(backdrop.glows, corners) {
            guard let light = CGGradient(colorsSpace: space, colors: [glow.cg(0.95), glow.cg(0)] as CFArray, locations: [0, 1]) else { continue }
            ctx.drawRadialGradient(light, startCenter: corner, startRadius: 0, endCenter: corner, endRadius: max(canvas.width, canvas.height) * 0.62, options: [])
        }
        guard !backdrop.inks.isEmpty, backdrop.kind != .paper else { return }
        if let motif = backdrop.motif {
            for mark in Collage.marks(on: canvas, variant: variant) { draw(mark, motif: motif, inks: backdrop.inks, in: ctx) }
        } else {
            // Nothing in the photos asks for a shape: large soft bubbles.
            for mark in Collage.marks(on: canvas, variant: variant, spacing: 260) {
                let radius = 95 * mark.size
                let circle = CGRect(x: mark.centre.x - radius, y: mark.centre.y - radius, width: 2 * radius, height: 2 * radius)
                let ink = backdrop.inks[mark.ink % backdrop.inks.count]
                ctx.setFillColor(ink.cg(0.20))
                ctx.fillEllipse(in: circle)
                ctx.setStrokeColor(ink.cg(0.35))
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: circle)
            }
        }
    }

    /// A small blurred copy: the blur hides that it is small.
    private static func blur(_ image: CGImage) -> CGImage? {
        let source = CIImage(cgImage: image)
        let small = source.transformed(by: CGAffineTransform(scaleX: 480 / source.extent.width, y: 480 / source.extent.width))
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = small.clampedToExtent()
        filter.radius = 22
        return filter.outputImage.flatMap { context.createCGImage($0, from: small.extent) }
    }

    private static func draw(_ mark: Collage.Mark, motif: Collage.Motif, inks: [Collage.Colour], in ctx: CGContext) {
        let ink = inks[mark.ink % inks.count]
        ctx.saveGState()
        ctx.translateBy(x: mark.centre.x, y: mark.centre.y)
        ctx.scaleBy(x: mark.size, y: mark.size)
        ctx.setFillColor(ink.cg(0.8))
        ctx.setStrokeColor(ink.cg(0.8))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        func dot(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) { ctx.fillEllipse(in: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry)) }
        switch motif {
        case .confetti:
            ctx.rotate(by: mark.angle)
            ctx.setLineWidth(6)
            switch mark.form {
            case 0:
                ctx.addPath(CGPath(roundedRect: CGRect(x: -14, y: -5, width: 28, height: 10), cornerWidth: 3, cornerHeight: 3, transform: nil))
                ctx.fillPath()
            case 1:
                dot(0, 0, 8, 8)
            default:
                ctx.move(to: CGPoint(x: -20, y: 0))
                ctx.addCurve(to: .zero, control1: CGPoint(x: -13, y: -16), control2: CGPoint(x: -7, y: -16))
                ctx.addCurve(to: CGPoint(x: 20, y: 0), control1: CGPoint(x: 7, y: 16), control2: CGPoint(x: 13, y: 16))
                ctx.strokePath()
            }
        case .waves:
            ctx.setLineWidth(5)
            ctx.move(to: CGPoint(x: -33, y: 0))
            for i in 0..<3 {
                let x = -33 + CGFloat(i) * 22
                ctx.addQuadCurve(to: CGPoint(x: x + 22, y: 0), control: CGPoint(x: x + 11, y: 15))
            }
            ctx.strokePath()
        case .snow:
            ctx.rotate(by: mark.angle)
            ctx.setLineWidth(3.5)
            for _ in 0..<6 {
                ctx.move(to: .zero)
                ctx.addLine(to: CGPoint(x: 0, y: -19))
                if mark.form > 0 {
                    ctx.move(to: CGPoint(x: -6, y: -17))
                    ctx.addLine(to: CGPoint(x: 0, y: -11))
                    ctx.addLine(to: CGPoint(x: 6, y: -17))
                }
                ctx.strokePath()
                ctx.rotate(by: .pi / 3)
            }
        case .petals:
            ctx.rotate(by: mark.angle)
            for _ in 0..<5 {
                dot(0, -12, 7, 10)
                ctx.rotate(by: 2 * .pi / 5)
            }
            ctx.setFillColor(inks[(mark.ink + 1) % inks.count].cg())
            dot(0, 0, 5, 5)
        case .paws:
            ctx.rotate(by: sin(mark.angle) * 0.6)
            dot(0, 7, 11, 9)
            dot(-13, -5, 4.5, 6)
            dot(-5, -13, 4.5, 6.5)
            dot(5, -13, 4.5, 6.5)
            dot(13, -5, 4.5, 6)
        case .dots:
            dot(0, 0, 9, 9)
        }
        ctx.restoreGState()
    }
}

extension Collage.Colour {
    func cg(_ alpha: Double = 1) -> CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

private extension CGImage {
    /// The part of the picture inside `rect` (0…1, from the top left corner).
    func part(_ rect: CGRect) -> CGImage {
        let w = CGFloat(width), h = CGFloat(height)
        let pixels = CGRect(x: rect.minX * w, y: rect.minY * h, width: rect.width * w, height: rect.height * h).integral
            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
        return cropping(to: pixels) ?? self
    }
}

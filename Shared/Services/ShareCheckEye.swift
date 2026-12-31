import CoreGraphics
import Foundation
import LelvoCore
import Vision

/// Looks for what a photo gives away with Apple's Vision, on this device (`ShareCheck` has the rules for text), and
/// covers it so that it can't be brought back.
enum ShareCheckEye {
    /// Vision's names for what carries a number plate.
    private static let vehicles: Set<String> = ["vehicle", "automobile", "car", "bus", "truck", "van", "motorcycle", "motorhome", "convertible", "suv", "sportscar"]

    static func look(at image: CGImage) -> [ShareCheck.Spot] {
        let codes = VNDetectBarcodesRequest()
        let things = VNClassifyImageRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        // A language model "corrects" numbers and plates into words.
        text.usesLanguageCorrection = false
        // Down to a plate on a car across the street.
        text.minimumTextHeight = 0
        let handler = VNImageRequestHandler(cgImage: image)
        // One by one: a request that fails must not lose what the others found.
        for request in [codes, things, text] as [VNRequest] { try? handler.perform([request]) }

        var spots: [ShareCheck.Spot] = []
        func add(_ kind: ShareCheck.Kind, _ corners: [CGPoint]) { spots.append(ShareCheck.Spot(id: spots.count, kind: kind, corners: corners)) }

        let people = faces(in: image)
        let background = ShareCheck.background(heights: people.map { Double($0.height) })
        for (index, face) in people.enumerated() {
            spots.append(ShareCheck.Spot(id: spots.count, kind: background.contains(index) ? .bystander : .face, box: face))
        }

        for code in codes.results ?? [] { add(.code, corners(code)) }

        let vehicle = (things.results ?? []).contains { $0.confidence >= 0.3 && vehicles.contains($0.identifier) }
        let read = (text.results ?? []).compactMap { o in o.topCandidates(1).first.map { (observation: o, candidate: $0) } }
        let lines = read.map { ShareCheck.Line(text: $0.candidate.string, box: fromTop($0.observation.boundingBox)) }
        for finding in ShareCheck.find(in: lines, vehicle: vehicle) {
            for part in finding.parts {
                let line = read[part.line], string = line.candidate.string
                let from = string.index(string.startIndex, offsetBy: part.characters.lowerBound)
                let to = string.index(string.startIndex, offsetBy: part.characters.upperBound)
                // Without a place for the part, the whole line is covered.
                let place = (try? line.candidate.boundingBox(for: from..<to)).flatMap { $0 }
                add(finding.kind, place.map { corners($0) } ?? corners(line.observation))
            }
        }
        return spots
    }

    /// 0…1 from the top left corner. Vision looks at a small copy of the picture, where a face in the crowd is a few pixels:
    /// so also in four overlapping parts, each larger.
    private static func faces(in image: CGImage) -> [CGRect] {
        func find(_ part: CGRect) -> [CGRect] {
            let w = CGFloat(image.width), h = CGFloat(image.height)
            guard let crop = image.cropping(to: CGRect(x: part.minX * w, y: part.minY * h, width: part.width * w, height: part.height * h).integral) else { return [] }
            let request = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cgImage: crop).perform([request])
            return (request.results ?? []).filter { $0.confidence >= 0.4 }.map { fromTop($0.boundingBox) }.map {
                CGRect(x: part.minX + $0.minX * part.width, y: part.minY + $0.minY * part.height, width: $0.width * part.width, height: $0.height * part.height)
            }
        }
        var boxes = find(CGRect(x: 0, y: 0, width: 1, height: 1))
        for x in [0, 0.42] { for y in [0, 0.42] { boxes += find(CGRect(x: x, y: y, width: 0.58, height: 0.58)) } }
        return ShareCheck.distinct(boxes)
    }

    private static func fromTop(_ box: CGRect) -> CGRect { CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height) }

    private static func corners(_ shape: VNRectangleObservation) -> [CGPoint] {
        [shape.topLeft, shape.topRight, shape.bottomRight, shape.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
    }

    // MARK: - Covering

    enum Cover: String, CaseIterable, Identifiable {
        case blur, block, emoji

        var id: String { rawValue }
        var title: String {
            switch self {
            case .blur: return "Blur"
            case .block: return "Block"
            case .emoji: return "Emoji"
            }
        }
    }

    /// The photo with the spots covered. A strong blur or mosaic of text and faces can be worked back (Hill et al. 2016,
    /// McPherson et al. 2016), so "Blur" only looks like one: nine averaged colours with some noise are all that is left.
    static func cover(_ image: CGImage, spots: [ShareCheck.Spot], with style: Cover) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        guard let space = image.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        for spot in spots {
            // The corners count from the top, Core Graphics from the bottom.
            let points = ShareCheck.cover(spot, in: size).map { CGPoint(x: $0.x, y: size.height - $0.y) }
            let isFace = spot.kind == .face || spot.kind == .bystander
            let path = isFace ? oval(points) : rounded(points)
            let box = path.boundingBoxOfPath.integral.intersection(CGRect(origin: .zero, size: size))
            guard !box.isEmpty else { continue }
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if style == .block {
                ctx.setFillColor(gray: 0.08, alpha: 1)
                ctx.fill(box)
            } else if let left = remains(of: image, in: box, space: space) {
                ctx.draw(left, in: box)
            } else {
                ctx.setFillColor(gray: 0.5, alpha: 1)
                ctx.fill(box)
            }
            ctx.restoreGState()
            if style == .emoji, isFace { drawFace(in: box, number: spot.id, ctx: ctx) }
        }
        return ctx.makeImage()
    }

    /// 3 × 3 averaged colours of the place, each moved a little by chance.
    private static func remains(of image: CGImage, in box: CGRect, space: CGColorSpace) -> CGImage? {
        let fromTop = CGRect(x: box.minX, y: CGFloat(image.height) - box.maxY, width: box.width, height: box.height)
        guard let part = image.cropping(to: fromTop),
              let tiny = CGContext(data: nil, width: 3, height: 3, bitsPerComponent: 8, bytesPerRow: 12, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        tiny.interpolationQuality = .high
        tiny.draw(part, in: CGRect(x: 0, y: 0, width: 3, height: 3))
        guard let pixels = tiny.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var colours = [[Double]](repeating: [0, 0, 0], count: 9)
        for i in 0..<9 {
            let shift = Int.random(in: -10...10)
            for c in 0..<3 { colours[i][c] = Double(Int(pixels[i * 4 + c]) + shift + Int.random(in: -4...4)) }
        }
        // Drawn larger with soft steps between the nine, so it looks like frosted glass and not like a mosaic.
        let side = 64
        guard let soft = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let out = soft.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        func step(_ i: Int) -> (cell: Int, part: Double) {
            let at = Double(i) / Double(side - 1) * 2, cell = min(1, Int(at)), t = at - Double(cell)
            return (cell, t * t * (3 - 2 * t))
        }
        for y in 0..<side {
            let row = step(y)
            for x in 0..<side {
                let column = step(x), i = row.cell * 3 + column.cell
                for c in 0..<3 {
                    let top = colours[i][c] * (1 - column.part) + colours[i + 1][c] * column.part
                    let bottom = colours[i + 3][c] * (1 - column.part) + colours[i + 4][c] * column.part
                    out[(y * side + x) * 4 + c] = UInt8(clamping: Int(top * (1 - row.part) + bottom * row.part))
                }
            }
        }
        return soft.makeImage()
    }

    private static func oval(_ p: [CGPoint]) -> CGPath {
        // An ellipse in the (tilted) place.
        let unit = CGAffineTransform(a: p[1].x - p[0].x, b: p[1].y - p[0].y, c: p[3].x - p[0].x, d: p[3].y - p[0].y, tx: p[0].x, ty: p[0].y)
        return CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 1, height: 1), transform: [unit])
    }

    private static func rounded(_ p: [CGPoint]) -> CGPath {
        let radius = min(hypot(p[1].x - p[0].x, p[1].y - p[0].y), hypot(p[3].x - p[0].x, p[3].y - p[0].y)) * 0.18
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (p[0].x + p[1].x) / 2, y: (p[0].y + p[1].y) / 2))
        for i in 1...4 { path.addArc(tangent1End: p[i % 4], tangent2End: p[(i + 1) % 4], radius: radius) }
        path.closeSubpath()
        return path
    }

    /// A drawn smiley, a little different for each person.
    private static func drawFace(in box: CGRect, number: Int, ctx: CGContext) {
        let side = max(box.width, box.height) * 1.02
        let circle = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
        let looks = [(1.0, 0.80, 0.20), (0.55, 0.85, 0.45), (0.45, 0.75, 1.0), (1.0, 0.60, 0.65)]
        let c = looks[number % looks.count]
        ctx.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
        ctx.fillEllipse(in: circle)
        ctx.setFillColor(CGColor(srgbRed: 0.25, green: 0.17, blue: 0.08, alpha: 1))
        for x in [0.34, 0.66] { ctx.fillEllipse(in: CGRect(x: circle.minX + side * (x - 0.05), y: circle.minY + side * 0.55, width: side * 0.1, height: side * 0.15)) }
        ctx.setStrokeColor(CGColor(srgbRed: 0.25, green: 0.17, blue: 0.08, alpha: 1))
        ctx.setLineWidth(side * 0.05)
        ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: circle.midX, y: circle.minY + side * 0.47), radius: side * 0.24, startAngle: .pi * 1.15, endAngle: .pi * 1.85, clockwise: false)
        ctx.strokePath()
    }
}

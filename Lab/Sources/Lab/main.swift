import CoreGraphics
import Foundation
import ImageIO
import LelvoCore
import UniformTypeIdentifiers
import Vision

setvbuf(stdout, nil, _IONBF, 0)
func save(_ image: CGImage, _ name: String) {
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "out/\(name)") as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
    CGImageDestinationFinalize(d)
}
try? FileManager.default.createDirectory(atPath: "out", withIntermediateDirectories: true)
for file in try FileManager.default.contentsOfDirectory(atPath: "photos").sorted() {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "photos/\(file)") as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 4096,
                                                                 kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { continue }
    let t = Date()
    let spots = ShareCheckEye.look(at: image)
    print("look", file, String(format: "%.2f s", Date().timeIntervalSince(t)), spots.map { "\($0.kind.rawValue)" }.joined(separator: " "))
    let r = VNRecognizeTextRequest(); r.usesLanguageCorrection = false; r.minimumTextHeight = 0
    try? VNImageRequestHandler(cgImage: image).perform([r])
    print("  text:", (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | "))
    let c = VNClassifyImageRequest(); try? VNImageRequestHandler(cgImage: image).perform([c])
    print("  things:", (c.results ?? []).filter { $0.confidence > 0.2 }.map(\.identifier).joined(separator: " "))
    for spot in spots { print("  ", spot.kind.rawValue, spot.box) }
    for style in ShareCheckEye.Cover.allCases {
        let t = Date()
        if let out = ShareCheckEye.cover(image, spots: spots, with: style) { save(out, "\(file.replacingOccurrences(of: ".jpg", with: ""))-\(style.rawValue).jpg") }
        print("cover", file, style, String(format: "%.2f s", Date().timeIntervalSince(t)))
    }
}

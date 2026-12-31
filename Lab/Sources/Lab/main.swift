import CoreGraphics
import Foundation
import ImageIO
import LelvoCore
import UniformTypeIdentifiers

func load(_ url: URL, _ pixels: Int) -> CGImage? {
    guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
                                                      kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
}
func save(_ image: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: "out/\(name)")
    let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
    CGImageDestinationFinalize(d)
}
setvbuf(stdout, nil, _IONBF, 0)
try? FileManager.default.createDirectory(atPath: "out", withIntermediateDirectories: true)

/// name, photos (file, things), what to draw
struct Job { let name: String; let files: [String]; let things: [String]; let views: [(Collage.Style, Collage.Shape, Int, Int)] }
let lines = try String(contentsOfFile: "jobs.txt", encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
for line in lines {
    let f = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    let name = f[0], files = f[1].split(separator: ",").map(String.init), things = f[2].split(separator: ",").map(String.init)
    var photos: [Collage.Photo] = [], colours: [Collage.Colour] = [], images: [String: CGImage] = [:], cutouts: [String: CGImage] = [:]
    for (i, file) in files.enumerated() {
        guard let image = load(URL(fileURLWithPath: "photos/\(file)"), 1400) else { print("no", file); continue }
        let t = Date()
        let look = CollageEye.look(at: image, reading: true)
        print(name, file, "look", String(format: "%.2f s", Date().timeIntervalSince(t)), "focus", look.focus as Any, "face", look.faceHeight as Any, "subject", look.subject as Any)
        photos.append(Collage.Photo(id: file, date: Date(timeIntervalSince1970: Double(i) * 5000), aspect: Double(image.width) / Double(image.height),
                                    things: things, focus: look.focus, subject: look.subject, faceHeight: look.faceHeight))
        colours += look.colours
        images[file] = image
        cutouts[file] = look.cutout
    }
    let t = Date()
    let swatches = Collage.swatches(of: colours)
    let backdrops = Collage.backdrops(for: photos, swatches: swatches)
    print(name, "colours", String(format: "%.2f s", Date().timeIntervalSince(t)), backdrops.map(\.kind), "styles", Collage.Style.available(for: photos))
    for view in f[3].split(separator: ",") {
        let v = view.split(separator: "/").map(String.init)
        let style = Collage.Style(rawValue: v[0])!, shape = Collage.Shape(rawValue: v[1])!, variant = Int(v[2])!, back = Int(v[3])!
        let t = Date()
        let plan = Collage.plan(photos, colours: backdrops, style: style, shape: shape, variant: variant, backdrop: back)
        let planned = Date().timeIntervalSince(t)
        let out = await CollageRenderer.draw(plan, width: 1200, variant: variant, behind: images[files[0]]) { $0.style == .cutouts ? cutouts[$0.id] : images[$0.id] }
        print(name, view, String(format: "plan %.3f s, draw %.2f s", planned, Date().timeIntervalSince(t) - planned))
        if let out { save(out, "\(name)-\(view.replacingOccurrences(of: "/", with: "-")).jpg") }
    }
}

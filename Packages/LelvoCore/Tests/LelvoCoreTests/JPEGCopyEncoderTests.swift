import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LelvoCore

@Suite struct JPEGCopyEncoderTests {
    /// A folder like the ones Share makes, holding one picture with a date, a place and a turned orientation.
    private func picture(_ name: String, type: UTType, width: Int = 1600, height: Int = 1200) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("JPEGCopy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = folder.appendingPathComponent(name)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2019:03:04 05:06:07"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 11.25, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 75.78, kCGImagePropertyGPSLongitudeRef: "E"]
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    private func properties(_ url: URL) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    @Test func keepsDatePlaceOrientationAndColour() throws {
        let file = try picture("IMG_1.HEIC", type: .heic)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let old = Date(timeIntervalSince1970: 1_550_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        let copy = try JPEGCopyEncoder.replace(file, isVideo: false, size: .full)
        #expect(copy.lastPathComponent == "IMG_1.jpg")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let p = try properties(copy)
        #expect(max(p[kCGImagePropertyPixelWidth] as? Int ?? 0, p[kCGImagePropertyPixelHeight] as? Int ?? 0) == 1600)
        #expect(p[kCGImagePropertyOrientation] as? Int == 6)
        #expect((p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String == "2019:03:04 05:06:07")
        #expect((p[kCGImagePropertyGPSDictionary] as? [CFString: Any])?[kCGImagePropertyGPSLatitude] != nil)
        #expect((p[kCGImagePropertyProfileName] as? String)?.contains("P3") == true)
        let modified = try FileManager.default.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date
        #expect(modified == old)
    }

    @Test func makesABigPhotoSmallerAndNeverASmallOneBigger() throws {
        let big = try picture("big.jpg", type: .jpeg, width: 3000, height: 1500)
        let small = try picture("small.png", type: .png, width: 300, height: 200)
        defer { for f in [big, small] { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) } }
        #expect(JPEGCopyEncoder.longSide(of: try JPEGCopyEncoder.replace(big, isVideo: false, size: .small)) == 1024)
        #expect(JPEGCopyEncoder.longSide(of: try JPEGCopyEncoder.replace(small, isVideo: false, size: .large)) == 300)
    }

    @Test func aFullSizeJPEGIsHandedOverUntouched() throws {
        let file = try picture("a.jpg", type: .jpeg)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let before = try Data(contentsOf: file)
        #expect(try JPEGCopyEncoder.replace(file, isVideo: false, size: .full) == file)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func aFileThatIsntAPhotoFailsAndStays() throws {
        let file = try picture("a.png", type: .png)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try Data("not an image".utf8).write(to: file)
        #expect(throws: JPEGCopyError.self) { try JPEGCopyEncoder.replace(file, isVideo: false, size: .full) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["a.png"])
    }
}

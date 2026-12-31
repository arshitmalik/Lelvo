import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum JPEGCopyError: LocalizedError {
    case unreadable
    public var errorDescription: String? { "This photo can't be turned into a JPEG." }
}

/// Writes the JPEG for `JPEGCopy`. ImageIO carries over the date, place, camera, orientation and colour profile, and
/// the HDR part where the photo has one.
public enum JPEGCopyEncoder {
    /// Long side of the picture in `file`, read from its header only.
    public static func longSide(of file: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }

    public static func encode(_ source: URL, to output: URL, size: JPEGCopySize) throws {
        guard let image = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(image) > 0,
              let dest = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw JPEGCopyError.unreadable
        }
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: JPEGCopy.quality,
                                        kCGImageDestinationPreserveGainMap: true]
        // Given only when the photo is bigger, so a small one is never touched up in size.
        if let limit = size.maxPixel, (longSide(of: source) ?? .max) > limit { options[kCGImageDestinationImageMaxPixelSize] = limit }
        CGImageDestinationAddImageFromSource(dest, image, 0, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: output)
            throw JPEGCopyError.unreadable
        }
    }

    /// Turns a prepared share file into its JPEG, in the same folder and with the same file dates. Returns `file`
    /// itself when no copy is needed. The prepared file is Lelvo's own temporary copy, so it goes once the JPEG is there.
    public static func replace(_ file: URL, isVideo: Bool, size: JPEGCopySize) throws -> URL {
        let name = file.lastPathComponent
        guard JPEGCopy.isNeeded(filename: name, isVideo: isVideo, longSide: isVideo ? nil : longSide(of: file), size: size) else { return file }
        let fm = FileManager.default
        let folder = file.deletingLastPathComponent()
        let working = folder.appendingPathComponent("\(UUID().uuidString).jpg")
        try autoreleasepool { try encode(file, to: working, size: size) }
        let dates = (try? fm.attributesOfItem(atPath: file.path))?.filter { $0.key == .creationDate || $0.key == .modificationDate }
        if let dates { try? fm.setAttributes(dates, ofItemAtPath: working.path) }
        try fm.removeItem(at: file)
        let output = folder.appendingPathComponent(JPEGCopy.filename(for: name))
        try fm.moveItem(at: working, to: output)
        return output
    }
}

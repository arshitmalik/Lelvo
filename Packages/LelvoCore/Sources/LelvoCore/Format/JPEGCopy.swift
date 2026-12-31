import Foundation

/// Sharing or exporting photos as JPEG, for a website, a printer or an older computer that can't open HEIC or RAW. The
/// photo itself never changes: the copy is a new temporary file.
public enum JPEGCopySize: String, CaseIterable, Sendable, Identifiable {
    case full, large, small

    public var id: String { rawValue }

    /// Long side at most, in pixels. Nil keeps the photo's own size. A photo is never made bigger.
    public var maxPixel: Int? {
        switch self {
        case .full: return nil
        case .large: return 2048
        case .small: return 1024
        }
    }

    public var title: String {
        switch self {
        case .full: return "Full Size"
        case .large: return "Large (2048 px)"
        case .small: return "Small (1024 px)"
        }
    }
}

public enum JPEGCopy {
    /// At this quality the eye sees no difference, the same as the JPEG that Copy puts on the clipboard.
    public static let quality = 0.92

    private static let jpegExtensions: Set<String> = ["jpg", "jpeg", "jpe"]

    /// Whether `filename` needs a copy at all. Videos stay as they are, a GIF would lose its movement, and a JPEG at
    /// full size is already what was asked for: rewriting it would only lose quality.
    public static func isNeeded(filename: String, isVideo: Bool, longSide: Int?, size: JPEGCopySize) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        guard !isVideo, ext != "gif" else { return false }
        guard jpegExtensions.contains(ext) else { return true }
        guard let limit = size.maxPixel else { return false }
        return longSide.map { $0 > limit } ?? true
    }

    /// "IMG_1234.HEIC" becomes "IMG_1234.jpg". Only the last extension goes, so "Trip 2.0.png" keeps its "2.0".
    public static func filename(for original: String) -> String {
        let base = (original as NSString).deletingPathExtension
        return (base.isEmpty ? "Photo" : base) + ".jpg"
    }
}

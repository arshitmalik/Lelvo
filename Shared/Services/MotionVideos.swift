import Foundation
import LelvoCore

/// The video inside an Android Motion Photo in the library, copied out to the viewing cache so the player can read it
/// (a few MB). Android plays these already. The photo itself is never changed.
enum MotionVideos {
    private static let extensions: Set<String> = ["jpg", "jpeg", "heic", "heif"]

    /// Nil when the item isn't a Motion Photo, or can't be told without a download: a photo shown as its smaller screen
    /// copy is checked in the cloud only when its name says it moves, else once its original is on this device.
    static func video(for item: MediaItem) async -> URL? {
        guard item.kind == .photo, item.hasEdit != true, item.isViewableFromCloud, !DemoMode.isActive,
              extensions.contains((item.filename as NSString).pathExtension.lowercased()) else { return nil }
        let env = AppEnvironment.shared
        let key = "m_\(item.id)"
        if let cached = env.originalsCache.url(for: key) { return cached }
        do {
            let found: Data?
            if let original = env.originalsCache.url(for: CloudMediaService.originalKey(item, role: "o")) {
                found = try await Task.detached(priority: .userInitiated) { try copy(from: original) }.value
            } else if MotionPhoto.hasTypicalName(item.filename) {
                found = try await download(item, reader: env.reader)
            } else {
                return nil
            }
            guard let found, !Task.isCancelled else { return nil }
            return try env.originalsCache.store(data: found, for: key, ext: "mp4")
        } catch {
            if !(error is CancellationError) { appLog("Motion Photo: couldn't read the video of \(item.filename): \(error.localizedDescription)") }
            return nil
        }
    }

    private static func copy(from original: URL) throws -> Data? {
        guard let range = try MotionPhoto.find(in: original) else { return nil }
        let handle = try FileHandle(forReadingFrom: original)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        guard let bytes = try handle.read(upToCount: Int(range.upperBound - range.lowerBound)),
              Int64(bytes.count) == range.upperBound - range.lowerBound else { return nil }
        return bytes
    }

    /// The photo's first bytes say where the video is; then only the video is fetched, not the whole original.
    private static func download(_ item: MediaItem, reader: MediaReader) async throws -> Data? {
        let length = try await reader.plaintextSize(item, role: "o")
        let head = try await reader.read(item, role: "o", range: 0..<min(length, Int64(MotionPhoto.headBytes)), priority: 16)
        guard let start = MotionPhoto.startInXMP(head, fileLength: length) else { return nil }
        let bytes = try await reader.read(item, role: "o", range: start..<length, priority: 16)
        guard MotionPhoto.startsLikeMovie(bytes), Int64(bytes.count) == length - start else { return nil }
        return bytes
    }
}

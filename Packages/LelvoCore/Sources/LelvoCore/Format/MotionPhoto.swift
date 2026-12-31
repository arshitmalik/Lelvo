import Foundation

/// Finds the video inside an Android Motion Photo: one JPEG or HEIC file with an MP4 appended. The same rules as
/// Android's `MotionPhoto.kt`, tried in order:
/// - Camera XMP v1 (Pixel since 2021, most phones now): `Camera:MotionPhoto="1"` and a container directory whose
///   `MotionPhoto` item gives the video's length, counted from the end of the file;
/// - the older Google one: `GCamera:MicroVideo="1"` with `GCamera:MicroVideoOffset`, also from the end;
/// - Samsung's trailer (ends with `SEFT`), whose `MotionPhoto_Data` entry holds the video.
/// Every answer is checked: an MP4 starts with a `ftyp` box, so a wrong offset is never played.
public enum MotionPhoto {
    /// XMP sits in the first part of the file (JPEG APP1, or HEIC's `mime` item, which comes early too).
    public static let headBytes = 256 << 10

    /// Reads `count` bytes at `offset`; fewer only at the end of the file.
    public typealias Read = (_ offset: Int64, _ count: Int) throws -> Data

    /// The video's bytes inside the file, or nil when the file isn't a Motion Photo.
    public static func find(fileLength: Int64, read: Read) rethrows -> Range<Int64>? {
        guard fileLength >= 16 else { return nil }
        let head = try read(0, Int(min(Int64(headBytes), fileLength)))
        if let start = startInXMP(head, fileLength: fileLength), let video = try verified(start, fileLength, read) { return video }
        return try samsungTrailer(fileLength, read)
    }

    public static func find(in file: URL) throws -> Range<Int64>? {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let length = Int64(try handle.seekToEnd())
        return try find(fileLength: length) { offset, count in
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: count) ?? Data()
        }
    }

    /// Where the XMP in the file's first bytes says the video starts. Not checked yet: see `startsLikeMovie`.
    public static func startInXMP(_ head: Data, fileLength: Int64) -> Int64? {
        // Most photos end here, without turning the bytes into text.
        guard head.range(of: Data("MotionPhoto".utf8)) != nil || head.range(of: Data("MicroVideo".utf8)) != nil else { return nil }
        guard let xmp = String(data: head, encoding: .isoLatin1),
              value("MotionPhoto", in: xmp) == "1" || value("MicroVideo", in: xmp) == "1" else { return nil }
        var from = xmp.startIndex
        while let tag = xmp.range(of: #"<\w+:Item\b[^>]*>"#, options: .regularExpression, range: from..<xmp.endIndex) {
            from = tag.upperBound
            let item = String(xmp[tag])
            if value("Semantic", in: item) == "MotionPhoto", let length = value("Length", in: item).flatMap({ Int64($0) }),
               length > 0, length < fileLength { return fileLength - length }
        }
        guard let offset = value("MicroVideoOffset", in: xmp).flatMap({ Int64($0) }), offset > 0, offset < fileLength else { return nil }
        return fileLength - offset
    }

    /// An MP4 opens with a `ftyp` box.
    public static func startsLikeMovie(_ bytes: Data) -> Bool {
        bytes.count >= 8 && bytes.dropFirst(4).prefix(4) == Data("ftyp".utf8)
    }

    /// Pixel and older Google phones name them `PXL_….MP.jpg` and `MVIMG_….jpg`. Only a hint: other phones don't.
    public static func hasTypicalName(_ filename: String) -> Bool {
        let name = filename.lowercased()
        return name.hasPrefix("mvimg_") || name.range(of: #"\.mp(\(\d+\)|~\d+)?\.(jpe?g|heic)$"#, options: .regularExpression) != nil
    }

    /// `Prefix:Name="value"` or `<Prefix:Name>value</Prefix:Name>`, whatever the namespace prefix.
    private static func value(_ name: String, in text: String) -> String? {
        for pattern in [#"\b\w+:"# + name + #"\s*=\s*"[^"]*""#, #"<\w+:"# + name + #">[^<]*</"#] {
            guard let match = text.range(of: pattern, options: .regularExpression) else { continue }
            let found = text[match]
            if found.hasSuffix("\"") {
                return found.dropLast().split(separator: "\"", omittingEmptySubsequences: false).last.map(String.init)
            }
            return found.split(separator: ">", maxSplits: 1).last.map { $0.dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return nil
    }

    /// Samsung: `[data…][directory "SEFH"…][size LE32]["SEFT"]`, each entry pointing back to its data.
    private static func samsungTrailer(_ fileLength: Int64, _ read: Read) rethrows -> Range<Int64>? {
        let tail = [UInt8](try read(fileLength - 8, 8))
        guard tail.count == 8, tail[4...].elementsEqual("SEFT".utf8) else { return nil }
        let directorySize = le32(tail, 0)
        let directoryStart = fileLength - 8 - directorySize
        guard directorySize >= 12, directorySize <= 1 << 20, directoryStart >= 0 else { return nil }
        let directory = [UInt8](try read(directoryStart, Int(directorySize)))
        guard directory.count == Int(directorySize), directory.starts(with: "SEFH".utf8) else { return nil }
        let name = Data("MotionPhoto_Data".utf8)
        var entry = 12
        for _ in 0..<le32(directory, 8) where entry + 12 <= directory.count {
            defer { entry += 12 }
            let start = directoryStart - le32(directory, entry + 4)
            let size = le32(directory, entry + 8)
            guard start >= 0, size > 0, start + size <= directoryStart else { continue }
            // Entry data: a small header, the entry's name, then the payload.
            let header = Data(try read(start, Int(min(64, size))))
            guard let label = header.range(of: name) else { continue }
            if let video = try verified(start + Int64(label.upperBound), start + size, read) { return video }
        }
        return nil
    }

    private static func verified(_ start: Int64, _ end: Int64, _ read: Read) rethrows -> Range<Int64>? {
        guard start >= 0, end - start >= 16, startsLikeMovie(try read(start, 8)) else { return nil }
        return start..<end
    }

    private static func le32(_ bytes: [UInt8], _ at: Int) -> Int64 {
        (0..<4).reduce(Int64(0)) { $0 | Int64(bytes[at + $1]) << (8 * $1) }
    }
}

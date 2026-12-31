import Foundation
import Testing
@testable import LelvoCore

/// The same cases as Android's `MotionPhotoTest`, plus the ones only the Apple apps need.
@Suite struct MotionPhotoTests {
    private let jpeg = Data(repeating: 0x11, count: 1000)
    private let mp4 = Data([0, 0, 0, 0x18]) + Data("ftypmp42".utf8) + Data(repeating: 0x22, count: 500)

    private func find(_ file: Data) -> Range<Int64>? {
        MotionPhoto.find(fileLength: Int64(file.count)) { offset, count in
            file.subdata(in: Int(offset)..<min(file.count, Int(offset) + count))
        }
    }

    private func photo(_ xmp: String) -> Data { Data(xmp.utf8) + jpeg + mp4 }
    private func videoRange(_ file: Data) -> Range<Int64> { Int64(file.count - mp4.count)..<Int64(file.count) }

    private var cameraXMP: String {
        """
        <x:xmpmeta><rdf:Description Camera:MotionPhoto="1" Camera:MotionPhotoVersion="1">
        <Container:Directory><rdf:Seq>
        <rdf:li rdf:parseType="Resource"><Container:Item Item:Mime="image/jpeg" Item:Semantic="Primary" Item:Length="0" Item:Padding="0"/></rdf:li>
        <rdf:li rdf:parseType="Resource"><Container:Item Item:Mime="video/mp4" Item:Semantic="MotionPhoto" Item:Length="\(mp4.count)"/></rdf:li>
        </rdf:Seq></Container:Directory></rdf:Description></x:xmpmeta>
        """
    }

    @Test func cameraXMPVersionOne() {
        let file = photo(cameraXMP)
        #expect(find(file) == videoRange(file))
    }

    @Test func olderMicroVideoWithAnotherPrefix() {
        let file = photo("""
        <rdf:Description xmlns:GCamera="http://ns.google.com/photos/1.0/camera/" GCamera:MicroVideo="1"
        GCamera:MicroVideoVersion="1" GCamera:MicroVideoOffset="\(mp4.count)"/>
        """)
        #expect(find(file) == videoRange(file))
    }

    @Test func xmpWrittenAsElements() {
        let file = photo("<GCamera:MicroVideo>1</GCamera:MicroVideo><GCamera:MicroVideoOffset>\(mp4.count)</GCamera:MicroVideoOffset>")
        #expect(find(file) == videoRange(file))
    }

    @Test func aWrongOffsetIsNeverPlayed() {
        #expect(find(photo(#"GCamera:MicroVideo="1" GCamera:MicroVideoOffset="\#(mp4.count + 7)""#)) == nil)
        #expect(find(photo(#"GCamera:MicroVideo="1" GCamera:MicroVideoOffset="999999999""#)) == nil)
        #expect(find(photo(#"GCamera:MicroVideo="1" GCamera:MicroVideoOffset="-5""#)) == nil)
        #expect(find(photo(#"GCamera:MicroVideo="1" GCamera:MicroVideoOffset="""#)) == nil)
    }

    @Test func anOrdinaryPhotoHasNoVideo() {
        #expect(find(photo(#"<rdf:Description GCamera:MicroVideo="0"/>"#)) == nil)
        #expect(find(jpeg) == nil)
        #expect(find(Data()) == nil)
    }

    @Test func samsungTrailer() {
        let name = Data("MotionPhoto_Data".utf8)
        let entry = Data([0, 0, 0x30, 0x0a]) + le(name.count) + name + mp4
        let body = jpeg + entry
        let directory = Data("SEFH".utf8) + le(106) + le(1) + Data([0, 0, 0x30, 0x0a]) + le(entry.count) + le(entry.count)
        let file = body + directory + le(directory.count) + Data("SEFT".utf8)
        let start = Int64(jpeg.count + 8 + name.count)
        #expect(find(file) == start..<start + Int64(mp4.count))
        // A trailer cut short or pointing outside the file finds nothing, and doesn't crash.
        #expect(find(Data(file.dropFirst(jpeg.count + 200))) == nil)
        #expect(find(jpeg + le(4000) + Data("SEFT".utf8)) == nil)
        #expect(find(jpeg + directory.prefix(12) + le(12) + Data("SEFT".utf8)) == nil)
    }

    @Test func readsAFileOnDisk() throws {
        let file = photo(cameraXMP)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("motion-\(UUID().uuidString).jpg")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try MotionPhoto.find(in: url) == videoRange(file))
    }

    @Test func namesThatHintAtMotion() {
        for name in ["PXL_20230101_101010123.MP.jpg", "PXL_20230101_101010123.MP~2.jpg", "PXL_1.MP(1).jpg", "MVIMG_20190101_101010.jpg"] {
            #expect(MotionPhoto.hasTypicalName(name), "\(name)")
        }
        for name in ["IMG_0001.jpg", "PXL_20230101_101010123.jpg", "20230101_101010.jpg", "clip.mp4", "x.mpg.jpg"] {
            #expect(!MotionPhoto.hasTypicalName(name), "\(name)")
        }
    }

    private func le(_ value: Int) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
}

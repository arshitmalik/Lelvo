import Foundation
import Testing
@testable import LelvoCore

@Suite struct JPEGCopyTests {
    private func needed(_ name: String, video: Bool = false, longSide: Int? = 4032, _ size: JPEGCopySize) -> Bool {
        JPEGCopy.isNeeded(filename: name, isVideo: video, longSide: longSide, size: size)
    }

    @Test func otherPhotoFormatsAlwaysNeedACopy() {
        for name in ["IMG_1.HEIC", "a.dng", "a.png", "a.tiff", "a.webp", "noextension"] {
            #expect(needed(name, .full))
            #expect(needed(name, longSide: 10, .small))
        }
    }

    @Test func aJPEGIsLeftAloneUnlessItIsTooBig() {
        #expect(!needed("a.JPG", .full))
        #expect(needed("a.jpeg", .large))
        #expect(!needed("a.jpg", longSide: 2048, .large))
        #expect(!needed("a.jpg", longSide: 800, .small))
        // A size that can't be read is checked again while writing.
        #expect(needed("a.jpg", longSide: nil, .small))
    }

    @Test func videosAndGIFsStayAsTheyAre() {
        for size in JPEGCopySize.allCases {
            #expect(!needed("a.mov", video: true, size))
            #expect(!needed("a.GIF", size))
        }
    }

    @Test func theNameOnlyChangesItsLastExtension() {
        #expect(JPEGCopy.filename(for: "IMG_1234.HEIC") == "IMG_1234.jpg")
        #expect(JPEGCopy.filename(for: "Trip 2.0.png") == "Trip 2.0.jpg")
        #expect(JPEGCopy.filename(for: "scan") == "scan.jpg")
        #expect(JPEGCopy.filename(for: "") == "Photo.jpg")
    }
}

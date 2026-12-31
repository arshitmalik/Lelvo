import Foundation
import Testing
@testable import LelvoCore

@Suite struct HiddenAlbumTests {
    private func item(_ id: String, day: Double? = 1, local: String? = nil, status: ItemStatus = .backedUp,
                      hidden: Bool? = true, locked: Bool? = nil) -> MediaItem {
        var item = MediaItem(id: id, localIdentifier: local, sha256: "h", filename: "a.jpg", kind: .photo,
                             creationDate: day.map { Date(timeIntervalSince1970: $0 * 86_400) }, fileSize: 10, status: status)
        item.hidden = hidden
        item.locked = locked
        return item
    }

    private func ids(_ items: [MediaItem], shown: Set<String> = []) -> [String] {
        HiddenAlbum.items(in: items, shownInPhotos: shown).map(\.id)
    }

    @Test func onlyHiddenBackedUpPhotos() {
        #expect(ids([item("a"), item("b", hidden: nil), item("c", hidden: false), item("d", status: .trashed),
                     item("e", status: .queued), item("f", locked: true)]) == ["a"])
    }

    @Test func newestFirstAndUndatedLast() {
        #expect(ids([item("old", day: 1), item("none", day: nil), item("new", day: 9), item("mid", day: 5)]) == ["new", "mid", "old", "none"])
    }

    @Test func aPhotoUnhiddenInPhotosLeaves() {
        let items = [item("a", local: "A"), item("b", local: "B"), item("c")]
        #expect(ids(items, shown: ["A"]) == ["c", "b"])
    }
}

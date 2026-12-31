import Foundation
import Testing
@testable import LelvoCore

@Suite struct AlbumSortTests {
    private func album(_ id: String, _ title: String? = nil) -> AlbumTreeNode { .album(id: id, title: title ?? id, localIds: []) }
    private func day(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 86_400) }
    private func facts(_ count: Int, _ oldest: Double? = nil, _ newest: Double? = nil) -> AlbumSort.Facts {
        AlbumSort.Facts(count: count, newest: newest.map(day), oldest: oldest.map(day))
    }

    private var nodes: [AlbumTreeNode] { [album("Goa"), album("empty"), album("Trip 10"), album("trip 2")] }
    private var known: [String: AlbumSort.Facts] {
        ["Goa": facts(5, 10, 20), "Trip 10": facts(9, 1, 30), "trip 2": facts(5, 5, 6)]
    }

    private func order(_ sort: AlbumSort) -> [String] {
        AlbumFolderTree.sorted(nodes, by: sort, facts: known).map(\.title)
    }

    @Test func eachOrder() {
        #expect(order(.custom) == ["Goa", "empty", "Trip 10", "trip 2"])
        #expect(order(.newest) == ["Trip 10", "Goa", "trip 2", "empty"])
        #expect(order(.oldest) == ["Trip 10", "trip 2", "Goa", "empty"])
        #expect(order(.count) == ["Trip 10", "Goa", "trip 2", "empty"])
        // Like Finder: capitals don't matter, and 2 comes before 10.
        #expect(order(.name) == ["empty", "Goa", "trip 2", "Trip 10"])
    }

    @Test func aFolderCountsAsWhatIsInsideAndIsSortedToo() {
        let tree = [album("A"), .folder(id: "f", title: "Old", children: [album("x"), album("y")]), album("B")]
        let known = ["A": facts(1, 1, 5), "x": facts(1, 2, 3), "y": facts(2, 4, 9), "B": facts(2, 7, 8)]
        let sorted = AlbumFolderTree.sorted(tree, by: .newest, facts: known)
        #expect(sorted.map(\.id) == ["f", "B", "A"])
        #expect(AlbumFolderTree.allAlbums(in: sorted).map(\.id) == ["y", "x", "B", "A"])
        #expect(AlbumFolderTree.sorted(tree, by: .count, facts: known).map(\.id) == ["f", "B", "A"])
    }

    @Test func sameNamesKeepTheirOrder() {
        let twins = [album("1", "Goa"), album("2", "Goa"), album("3", "Goa")]
        for sort in AlbumSort.allCases {
            #expect(AlbumFolderTree.sorted(twins, by: sort, facts: [:]).map(\.id) == ["1", "2", "3"])
        }
    }

    @Test func addingPhotosTracksTheirDates() {
        var f = AlbumSort.Facts()
        for d in [day(3), nil, day(1), day(2)] { f.add(d) }
        #expect(f == facts(4, 1, 3))
    }
}

import Foundation

/// How albums are ordered in Collections and the Mac sidebar.
public enum AlbumSort: String, CaseIterable, Sendable, Identifiable {
    /// The order in Photos, or the one the user dragged them into.
    case custom
    /// The album with the newest photo first.
    case newest
    /// The album that began first comes first.
    case oldest
    case name
    case count

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .custom: return "My Order"
        case .newest: return "Newest Photos First"
        case .oldest: return "Oldest Photos First"
        case .name: return "Name"
        case .count: return "Most Photos First"
        }
    }

    /// What an album holds, as far as ordering goes.
    public struct Facts: Equatable, Sendable {
        public var count = 0
        public var newest: Date?
        public var oldest: Date?

        public init(count: Int = 0, newest: Date? = nil, oldest: Date? = nil) {
            self.count = count
            self.newest = newest
            self.oldest = oldest
        }

        public mutating func add(_ date: Date?) {
            merge(Facts(count: 1, newest: date, oldest: date))
        }

        mutating func merge(_ other: Facts) {
            count += other.count
            newest = [newest, other.newest].compactMap { $0 }.max()
            oldest = [oldest, other.oldest].compactMap { $0 }.min()
        }
    }
}

extension AlbumFolderTree {
    /// Orders albums and folders together, at every level, the way Finder does. A folder counts as everything inside
    /// it. Albums without a date go last, equal ones by name, and `custom` changes nothing.
    public static func sorted(_ nodes: [AlbumTreeNode], by sort: AlbumSort, facts: [String: AlbumSort.Facts]) -> [AlbumTreeNode] {
        guard sort != .custom else { return nodes }
        return sortedWithFacts(nodes, by: sort, facts: facts).nodes
    }

    private static func sortedWithFacts(_ nodes: [AlbumTreeNode], by sort: AlbumSort,
                                        facts: [String: AlbumSort.Facts]) -> (nodes: [AlbumTreeNode], total: AlbumSort.Facts) {
        var total = AlbumSort.Facts()
        let rows = nodes.map { node -> (node: AlbumTreeNode, facts: AlbumSort.Facts) in
            var row = (node: node, facts: facts[node.id] ?? AlbumSort.Facts())
            if case .folder(let id, let title, let children) = node {
                let inside = sortedWithFacts(children, by: sort, facts: facts)
                row = (.folder(id: id, title: title, children: inside.nodes), inside.total)
            }
            total.merge(row.facts)
            return row
        }
        let ordered = rows.enumerated().sorted { a, b in
            switch sort {
            case .custom, .name: break
            case .count: if a.element.facts.count != b.element.facts.count { return a.element.facts.count > b.element.facts.count }
            case .newest: if let first = isBefore(a.element.facts.newest, b.element.facts.newest, newestFirst: true) { return first }
            case .oldest: if let first = isBefore(a.element.facts.oldest, b.element.facts.oldest, newestFirst: false) { return first }
            }
            switch a.element.node.title.localizedStandardCompare(b.element.node.title) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return a.offset < b.offset
            }
        }
        return (ordered.map(\.element.node), total)
    }

    /// Nil when the dates don't decide it.
    private static func isBefore(_ a: Date?, _ b: Date?, newestFirst: Bool) -> Bool? {
        switch (a, b) {
        case (nil, nil): return nil
        case (nil, _): return false
        case (_, nil): return true
        case let (a?, b?): return a == b ? nil : (newestFirst ? a > b : a < b)
        }
    }
}

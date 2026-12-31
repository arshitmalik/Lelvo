import Foundation

/// A collage that arranges itself: which of the chosen photos go in, where each one goes and what is behind them.
/// Everything here works from numbers (shapes, faces, colours, scores), so each choice can be tested without a picture;
/// `CollageRenderer` draws the result. Nothing leaves the device.
public enum Collage {
    /// What is known about one photo. All rectangles are 0…1 in the photo as shown, from its top left corner.
    public struct Photo: Equatable, Sendable {
        public let id: String
        public let date: Date
        /// Width divided by height, as shown.
        public let aspect: Double
        /// Vision's aesthetics score (-1…1), when known.
        public var score: Double?
        /// A screenshot, receipt or document (Vision's "utility" photos).
        public var isUtility: Bool
        /// Vision's labels, for a background that suits the photos.
        public var things: [String]
        /// The faces, or else what stands out. Nil when nobody looked: the middle is kept.
        public var focus: CGRect?
        /// The person or thing that can be cut out. Nil when there is none.
        public var subject: CGRect?
        /// How tall the biggest face is, as a part of the photo's height. Makes cut-out people the same size.
        public var faceHeight: Double?

        /// Something to cut out that the photo's own edges don't cut on more than one side (standing on the lower edge is
        /// fine): half a cat or two loose shoes make a poor sticker.
        public var canBeCutOut: Bool {
            guard let subject, subject.width > 0, subject.height > 0 else { return false }
            return [subject.minX < 0.01, subject.maxX > 0.99, subject.minY < 0.01].filter { $0 }.count < 2
        }

        public init(id: String, date: Date, aspect: Double, score: Double? = nil, isUtility: Bool = false, things: [String] = [],
                    focus: CGRect? = nil, subject: CGRect? = nil, faceHeight: Double? = nil) {
            self.id = id
            self.date = date
            self.aspect = aspect.isFinite && aspect > 0 ? aspect : 1
            self.score = score
            self.isUtility = isUtility
            self.things = things
            self.focus = focus
            self.subject = subject
            self.faceHeight = faceHeight
        }
    }

    public enum Shape: String, CaseIterable, Sendable, Identifiable {
        case square, portrait, story, landscape

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .square: return "Square"
            case .portrait: return "Portrait"
            case .story: return "Story"
            case .landscape: return "Landscape"
            }
        }

        /// The canvas every position is given on: 1000 wide.
        public var canvas: CGSize {
            switch self {
            case .square: return CGSize(width: 1000, height: 1000)
            case .portrait: return CGSize(width: 1000, height: 1250)
            case .story: return CGSize(width: 1000, height: 1778)
            case .landscape: return CGSize(width: 1000, height: 667)
            }
        }
    }

    public enum Style: String, CaseIterable, Sendable, Identifiable {
        /// Photos side by side with even gaps.
        case tiles
        /// Whole photos with a white border, lying on the background a little turned.
        case prints
        /// People and things cut out of their photos, standing together.
        case cutouts

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .tiles: return "Tiles"
            case .prints: return "Prints"
            case .cutouts: return "Cutouts"
            }
        }

        /// The styles these photos allow: cutouts need two that can be cut out.
        public static func available(for photos: [Photo]) -> [Style] {
            photos.filter(\.canBeCutOut).count >= 2 ? allCases : [.tiles, .prints]
        }
    }

    /// One photo on the canvas. Pieces are listed back to front.
    public struct Piece: Equatable, Sendable, Identifiable {
        public let id: String
        public let style: Style
        /// Where it goes, before turning.
        public var frame: CGRect
        /// The part of the photo that shows in `frame`.
        public var crop: CGRect
        /// Clockwise, in radians, around the middle of `frame`.
        public var angle: Double
    }

    public struct Plan: Equatable, Sendable {
        public let canvas: CGSize
        public let pieces: [Piece]
        public let backdrop: Backdrop

        public init(canvas: CGSize, pieces: [Piece], backdrop: Backdrop) {
            self.canvas = canvas
            self.pieces = pieces
            self.backdrop = backdrop
        }

        /// The same collage with two photos in each other's place.
        public func swapping(_ a: String, _ b: String, photos: [Photo]) -> Plan {
            guard a != b, let i = pieces.firstIndex(where: { $0.id == a }), let j = pieces.firstIndex(where: { $0.id == b }),
                  let first = photos.first(where: { $0.id == a }), let second = photos.first(where: { $0.id == b }) else { return self }
            var pieces = pieces
            // The place keeps its spot in the order, so what was in front stays in front.
            pieces[i] = Collage.piece(second, inPlaceOf: self.pieces[i], was: self.pieces[j], canvas: canvas)
            pieces[j] = Collage.piece(first, inPlaceOf: self.pieces[j], was: self.pieces[i], canvas: canvas)
            return Plan(canvas: canvas, pieces: pieces, backdrop: backdrop)
        }
    }

    public static let maximumPhotos = 12
    /// How many photos go in on their own; the user can add more.
    public static let usualPhotos = 9
    /// Shots closer together than this are takes of one moment: only the best of them goes in.
    static let sameMoment: TimeInterval = 10

    /// The best photos of a selection, oldest first: no screenshots or receipts, one shot of each moment, spread over
    /// the whole time. When everything fits, everything goes in, because the user chose it.
    public static func pick(_ photos: [Photo], limit: Int = usualPhotos) -> [Photo] {
        let limit = max(1, limit)
        let ordered = photos.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        guard ordered.count > limit else { return ordered }
        let real = ordered.filter { !$0.isUtility }
        let usable = real.count >= min(limit, 2) ? real : ordered
        guard usable.count > limit else { return usable }
        var moments: [[Photo]] = []
        for p in usable {
            if let last = moments.last?.last, p.date.timeIntervalSince(last.date) < sameMoment {
                moments[moments.count - 1].append(p)
            } else {
                moments.append([p])
            }
        }
        // Too few moments to fill the collage: the next best takes come in as well.
        var chosen = moments.compactMap(best)
        if chosen.count < limit {
            let taken = Set(chosen.map(\.id))
            let rest = usable.filter { !taken.contains($0.id) }.sorted { value($0) != value($1) ? value($0) > value($1) : $0.id < $1.id }
            return (chosen + rest.prefix(limit - chosen.count)).sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        }
        if chosen.count > limit {
            let step = Double(chosen.count) / Double(limit)
            chosen = (0..<limit).compactMap { i in best(Array(chosen[Int(Double(i) * step) ..< min(chosen.count, Int(Double(i + 1) * step))])) }
        }
        return chosen
    }

    private static func best(_ photos: [Photo]) -> Photo? {
        photos.max { value($0) != value($1) ? value($0) < value($1) : $0.id > $1.id }
    }

    /// A good score and somebody in it. Photos nobody has looked at yet count as average.
    static func value(_ p: Photo) -> Double { (p.score ?? 0) + (p.faceHeight != nil ? 0.25 : 0) }

    /// The whole collage. `variant` goes through the good arrangements one by one (Shuffle); `backdrop` picks one of
    /// `Backdrop.choices`.
    public static func plan(_ photos: [Photo], colours: [Backdrop], style: Style, shape: Shape, variant: Int = 0, backdrop: Int = 0) -> Plan {
        let canvas = shape.canvas
        let behind = colours.isEmpty ? Backdrop.plain : colours[((backdrop % colours.count) + colours.count) % colours.count]
        let pieces: [Piece]
        switch style {
        case .tiles: pieces = tiles(photos, canvas: canvas, variant: variant)
        case .prints: pieces = prints(photos, canvas: canvas, variant: variant)
        case .cutouts: pieces = cutouts(photos, canvas: canvas, variant: variant)
        }
        return Plan(canvas: canvas, pieces: pieces, backdrop: behind)
    }
}

/// SplitMix64: the same collage every time for the same photos and variant, on every device.
struct CollageDice: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0..<1, from the top bits, so it doesn't depend on how the standard library makes doubles.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func below(_ n: Int) -> Int { min(n - 1, Int(unit() * Double(n))) }
    mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
}

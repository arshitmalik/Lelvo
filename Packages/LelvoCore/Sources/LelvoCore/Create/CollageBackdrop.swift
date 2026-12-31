import Foundation

extension Collage {
    /// A colour in sRGB, 0…1.
    public struct Colour: Equatable, Hashable, Sendable {
        public let red: Double, green: Double, blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = min(max(red, 0), 1)
            self.green = min(max(green, 0), 1)
            self.blue = min(max(blue, 0), 1)
        }

        /// WCAG relative luminance.
        public var luminance: Double {
            0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
        }

        public func contrast(with other: Colour) -> Double {
            let (a, b) = (luminance, other.luminance)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }

        static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        static func encoded(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
    }

    /// A colour as lightness, strength and hue in OKLab (Björn Ottosson, 2020). Equal steps look equal there, so a tint
    /// of a photo's blue stays blue instead of turning purple as in RGB or HSB.
    struct Tone: Equatable {
        var lightness: Double
        var chroma: Double
        /// Radians.
        var hue: Double

        init(lightness: Double, chroma: Double, hue: Double) {
            self.lightness = lightness
            self.chroma = chroma
            self.hue = hue
        }

        init(_ colour: Colour) {
            let lab = Self.lab(colour)
            self.init(lightness: lab.0, chroma: (lab.1 * lab.1 + lab.2 * lab.2).squareRoot(), hue: atan2(lab.2, lab.1))
        }

        static func lab(_ colour: Colour) -> (Double, Double, Double) {
            let r = Colour.linear(colour.red), g = Colour.linear(colour.green), b = Colour.linear(colour.blue)
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
        }

        /// The colour, a little weaker when a screen can't show it this strong.
        var colour: Colour {
            var strength = chroma
            for _ in 0..<24 {
                let (r, g, b) = Self.linearRGB(lightness, strength * cos(hue), strength * sin(hue))
                if [r, g, b].allSatisfy({ $0 >= -0.0005 && $0 <= 1.0005 }) {
                    return Colour(red: Colour.encoded(max(0, r)), green: Colour.encoded(max(0, g)), blue: Colour.encoded(max(0, b)))
                }
                strength *= 0.88
            }
            let grey = Colour.encoded(min(max(pow(lightness, 3), 0), 1))
            return Colour(red: grey, green: grey, blue: grey)
        }

        private static func linearRGB(_ lightness: Double, _ a: Double, _ b: Double) -> (Double, Double, Double) {
            let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
            let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
            let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
            return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        }
    }

    /// The main colours of the photos and how much of them each one covers, most first.
    public struct Swatch: Equatable, Sendable {
        public let colour: Colour
        public let share: Double
    }

    /// Groups a few hundred to a few thousand sampled pixels into their main colours: k-means in OKLab, started from the
    /// colours that lie farthest apart, so the same photos always give the same result.
    public static func swatches(of pixels: [Colour], count: Int = 6) -> [Swatch] {
        guard !pixels.isEmpty, count > 0 else { return [] }
        let points = pixels.map(Tone.lab)
        func distance(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
            let (l, m, n) = (a.0 - b.0, a.1 - b.1, a.2 - b.2)
            // Differences in hue matter more here than light and shade on one thing.
            return 0.4 * l * l + m * m + n * n
        }
        let mean = points.reduce((0.0, 0.0, 0.0)) { ($0.0 + $1.0, $0.1 + $1.1, $0.2 + $1.2) }
        let middle = (mean.0 / Double(points.count), mean.1 / Double(points.count), mean.2 / Double(points.count))
        var centres = [points.min { distance($0, middle) < distance($1, middle) }!]
        var nearest = points.map { distance($0, centres[0]) }
        while centres.count < count, let far = nearest.indices.max(by: { nearest[$0] < nearest[$1] }), nearest[far] > 0.0004 {
            centres.append(points[far])
            for i in points.indices { nearest[i] = min(nearest[i], distance(points[i], points[far])) }
        }
        var members = [Int](repeating: 0, count: centres.count)
        for _ in 0..<12 {
            var sums = [(Double, Double, Double)](repeating: (0, 0, 0), count: centres.count)
            members = [Int](repeating: 0, count: centres.count)
            for p in points {
                let c = centres.indices.min { distance(p, centres[$0]) < distance(p, centres[$1]) }!
                sums[c] = (sums[c].0 + p.0, sums[c].1 + p.1, sums[c].2 + p.2)
                members[c] += 1
            }
            var moved = 0.0
            for c in centres.indices where members[c] > 0 {
                let n = Double(members[c]), new = (sums[c].0 / n, sums[c].1 / n, sums[c].2 / n)
                moved = max(moved, distance(new, centres[c]))
                centres[c] = new
            }
            if moved < 0.000001 { break }
        }
        return centres.indices.filter { members[$0] > 0 }.map { c in
            let (l, a, b) = centres[c]
            let tone = Tone(lightness: l, chroma: (a * a + b * b).squareRoot(), hue: atan2(b, a))
            return Swatch(colour: tone.colour, share: Double(members[c]) / Double(points.count))
        }.sorted { $0.share != $1.share ? $0.share > $1.share : $0.colour.luminance > $1.colour.luminance }
    }

    /// What lies behind the photos: colours taken from them, and small shapes that suit what they show.
    public struct Backdrop: Equatable, Sendable, Identifiable {
        public enum Kind: String, CaseIterable, Sendable {
            case light, colourful, dark, blurred, paper

            public var title: String {
                switch self {
                case .light: return "Light"
                case .colourful: return "Colorful"
                case .dark: return "Dark"
                case .blurred: return "Blurred photo"
                case .paper: return "Paper"
                }
            }
        }

        public let kind: Kind
        /// Corner to corner.
        public let from: Colour, to: Colour
        /// Soft spots of light on top of it.
        public let glows: [Colour]
        /// The colours of the shapes.
        public let inks: [Colour]
        public let motif: Motif?
        public var id: String { kind.rawValue }

        /// For when there are no colours to go by.
        public static let plain = Backdrop(kind: .paper, from: Colour(red: 0.98, green: 0.97, blue: 0.95), to: Colour(red: 0.94, green: 0.93, blue: 0.90),
                                           glows: [], inks: [Colour(red: 0.80, green: 0.78, blue: 0.74)], motif: nil)
    }

    /// Small shapes strewn over the background.
    public enum Motif: String, CaseIterable, Sendable {
        case confetti, waves, snow, petals, paws, dots

        /// The one most of the photos ask for, by what Vision saw in them. Nil when fewer than a third agree.
        static func suiting(_ photos: [Photo]) -> Motif? {
            let themes: [(Motif, [Memories.Theme])] = [(.confetti, [.celebrations]), (.snow, [.snow]), (.waves, [.beach]), (.petals, [.flowers]),
                                                      (.paws, [.dogs, .cats]), (.dots, [.food])]
            let counts = themes.map { motif, themes in
                (motif, photos.filter { p in themes.contains { !$0.labels.isDisjoint(with: p.things) } }.count)
            }
            guard let most = counts.map(\.1).max(), most > 0, most * 3 >= photos.count else { return nil }
            return counts.first { $0.1 == most }?.0
        }
    }

    /// Backgrounds for these photos, the best one first. `swatches` are the photos' own colours.
    public static func backdrops(for photos: [Photo], swatches: [Swatch]) -> [Backdrop] {
        guard !swatches.isEmpty else { return [.plain] }
        let tones = swatches.map { (tone: Tone($0.colour), share: $0.share) }
        // The colour people would name: strong and covering a good part. A small red kite beats a large grey sky.
        let ranked = tones.sorted { $0.tone.chroma * $0.share.squareRoot() > $1.tone.chroma * $1.share.squareRoot() }
        let main = ranked[0].tone
        // Black and white photos stay black and white.
        let grey = main.chroma < 0.02
        let hue = main.hue
        // A second colour that is really another one, else a neighbour of the first.
        let second = ranked.dropFirst().first { $0.tone.chroma > 0.03 && $0.share > 0.02 && turn(from: hue, to: $0.tone.hue) > 0.5 }?.tone.hue ?? hue + 0.6
        let motif = Motif.suiting(photos)
        func tone(_ l: Double, _ c: Double, _ h: Double) -> Colour { Tone(lightness: l, chroma: grey ? 0 : c, hue: h).colour }

        let light = Backdrop(kind: .light, from: tone(0.955, 0.022, hue), to: tone(0.885, 0.05, hue), glows: [tone(0.97, 0.035, second)],
                             inks: [tone(0.79, 0.085, hue), tone(0.82, 0.09, second)], motif: motif)
        let strength = min(max(main.chroma, 0.10), 0.16)
        let colourful = Backdrop(kind: .colourful, from: tone(0.76, strength, hue), to: tone(0.60, strength, second),
                                 glows: [tone(0.86, strength * 0.8, second), tone(0.70, strength, hue)],
                                 inks: [tone(0.93, 0.05, hue), tone(0.90, 0.07, second)], motif: motif)
        let dark = Backdrop(kind: .dark, from: tone(0.31, 0.055, hue), to: tone(0.17, 0.035, second), glows: [tone(0.42, 0.09, hue)],
                            inks: [tone(0.55, 0.09, hue), tone(0.60, 0.09, second)], motif: motif)
        let blurred = Backdrop(kind: .blurred, from: dark.from, to: dark.to, glows: [], inks: [], motif: nil)
        // Night and dusk photos glow on a dark background; a pale one makes them look dull.
        let brightness = tones.reduce(0) { $0 + $1.tone.lightness * $1.share }
        let nights = brightness < 0.42
        if grey { return (nights ? [dark, light] : [light, dark]) + [.plain, blurred] }
        return (nights ? [dark, colourful, light] : [light, colourful, dark]) + [blurred, .plain]
    }

    /// How far apart two hues are, 0…π.
    private static func turn(from a: Double, to b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 2 * .pi)
        return min(d, 2 * .pi - d)
    }

    /// One shape of the background.
    public struct Mark: Equatable, Sendable {
        public let centre: CGPoint
        public let size: Double
        public let angle: Double
        /// Which of the backdrop's `inks`.
        public let ink: Int
        /// Which form of the motif (confetti has strips, dots and rings).
        public let form: Int
    }

    /// Where the shapes go: strewn, but never on top of each other (Mitchell's best of several tries).
    public static func marks(on canvas: CGSize, variant: Int, spacing: Double = 92) -> [Mark] {
        var dice = CollageDice(3000 + variant)
        var out: [Mark] = []
        let wanted = Int(canvas.width * canvas.height / (spacing * spacing) * 1.1)
        for _ in 0..<wanted {
            var best = (distance: -1.0, point: CGPoint.zero)
            for _ in 0..<10 {
                let p = CGPoint(x: dice.unit() * canvas.width, y: dice.unit() * canvas.height)
                let d = out.map { ($0.centre.x - p.x) * ($0.centre.x - p.x) + ($0.centre.y - p.y) * ($0.centre.y - p.y) }.min() ?? .infinity
                if d > best.distance { best = (d, p) }
            }
            guard best.distance >= spacing * spacing * 0.3 else { continue }
            out.append(Mark(centre: best.point, size: dice.between(0.7, 1.35), angle: dice.between(0, 2 * .pi), ink: dice.below(2), form: dice.below(3)))
        }
        return out
    }
}

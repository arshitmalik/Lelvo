import XCTest
@testable import LelvoCore

final class CollageTests: XCTestCase {
    private func photo(_ id: Int, at seconds: TimeInterval? = nil, aspect: Double = 0.75, score: Double? = nil, utility: Bool = false,
                       things: [String] = [], focus: CGRect? = nil, subject: CGRect? = nil, face: Double? = nil) -> Collage.Photo {
        Collage.Photo(id: "p\(id)", date: Date(timeIntervalSince1970: 1_700_000_000 + (seconds ?? Double(id) * 3600)), aspect: aspect, score: score,
                      isUtility: utility, things: things, focus: focus, subject: subject, faceHeight: face)
    }

    // MARK: - Which photos

    func testEverythingGoesInWhenItFits() {
        let photos = [photo(3), photo(1, utility: true), photo(2)]
        XCTAssertEqual(Collage.pick(photos).map(\.id), ["p1", "p2", "p3"], "The user chose them, so also a screenshot goes in, oldest first")
    }

    func testPickLeavesOutScreenshotsAndTakesOfOneMoment() {
        // Ten takes within seconds, two receipts and four other photos; there is room for five.
        let takes = (0..<10).map { photo($0, at: Double($0) * 2, score: $0 == 6 ? 0.8 : 0.1) }
        let receipts = [photo(20, at: 500, score: 0.9, utility: true), photo(21, at: 600, score: 0.9, utility: true)]
        let others = (30..<34).map { photo($0, at: Double($0) * 1000, score: 0) }
        XCTAssertEqual(Collage.pick(takes + receipts + others, limit: 5).map(\.id), ["p6", "p30", "p31", "p32", "p33"])
    }

    func testPickSpreadsOverTheWholeTimeAndTakesTheBest() {
        let photos = (0..<40).map { photo($0, score: $0 % 4 == 2 ? 0.5 : 0) }
        let picked = Collage.pick(photos, limit: 10)
        XCTAssertEqual(picked.map(\.id), (0..<10).map { "p\($0 * 4 + 2)" })
    }

    func testPickFillsUpWithTheNextBestTakes() {
        let photos = (0..<12).map { photo($0, at: Double($0), score: Double($0) / 20) }
        XCTAssertEqual(Collage.pick(photos, limit: 4).map(\.id), ["p8", "p9", "p10", "p11"])
    }

    func testPickPrefersPhotosWithPeople() {
        let photos = [photo(0, at: 0, score: 0.3), photo(1, at: 1, score: 0.2, face: 0.2), photo(2, at: 900), photo(3, at: 1800)]
        XCTAssertEqual(Collage.pick(photos, limit: 3).map(\.id), ["p1", "p2", "p3"])
    }

    // MARK: - Tiles

    private func check(tiles pieces: [Collage.Piece], canvas: CGSize, _ note: String) {
        let inside = CGRect(origin: .zero, size: canvas).insetBy(dx: Collage.margin - 0.01, dy: Collage.margin - 0.01)
        for (i, a) in pieces.enumerated() {
            XCTAssertTrue(inside.contains(a.frame), "\(note): a tile leaves the collage")
            XCTAssertGreaterThanOrEqual(a.crop.minX, -1e-9, note)
            XCTAssertGreaterThanOrEqual(a.crop.minY, -1e-9, note)
            XCTAssertLessThanOrEqual(a.crop.maxX, 1 + 1e-9, note)
            XCTAssertLessThanOrEqual(a.crop.maxY, 1 + 1e-9, note)
            for b in pieces[(i + 1)...] {
                XCTAssertFalse(a.frame.insetBy(dx: 0.01, dy: 0.01).intersects(b.frame.insetBy(dx: 0.01, dy: 0.01)), "\(note): two tiles overlap")
            }
        }
        // Tiles and gaps cover the whole area: no hole.
        let covered = pieces.reduce(0) { $0 + ($1.frame.width + Collage.gap) * ($1.frame.height + Collage.gap) }
        let area = (canvas.width - 2 * Collage.margin + Collage.gap) * (canvas.height - 2 * Collage.margin + Collage.gap)
        XCTAssertEqual(covered, area, accuracy: 1, "\(note): tiles don't fill the collage")
    }

    func testTilesFillTheCollageAndKeepTheShapeOfPhotos() {
        let shapes = [0.75, 1.333, 0.75, 1.777, 1, 0.5625, 0.75, 1.333, 0.75, 2.4, 0.75, 1.5]
        for shape in Collage.Shape.allCases {
            for count in 1...Collage.maximumPhotos {
                let photos = (0..<count).map { photo($0, aspect: shapes[$0]) }
                for variant in [0, 1, 5] {
                    let pieces = Collage.tiles(photos, canvas: shape.canvas, variant: variant)
                    XCTAssertEqual(pieces.map(\.id), photos.map(\.id))
                    check(tiles: pieces, canvas: shape.canvas, "\(shape) \(count) \(variant)")
                    for (piece, p) in zip(pieces, photos) {
                        // Not stretched: the part that shows has the tile's shape.
                        XCTAssertEqual(piece.crop.width * p.aspect / piece.crop.height, piece.frame.width / piece.frame.height, accuracy: 0.001)
                    }
                }
            }
        }
    }

    func testTilesLoseLittleOfThePhotos() {
        let photos = (0..<6).map { photo($0, aspect: [0.75, 1.333, 0.75, 1.333, 0.75, 1.333][$0]) }
        let pieces = Collage.tiles(photos, canvas: Collage.Shape.portrait.canvas, variant: 0)
        let shown = pieces.map { $0.crop.width * $0.crop.height }
        XCTAssertGreaterThan(shown.reduce(0, +) / 6, 0.8)
        XCTAssertGreaterThan(shown.min()!, 0.6)
    }

    func testFacesStayInTheTile() {
        // A face near the edge of every photo.
        let corners = [CGRect(x: 0.02, y: 0.05, width: 0.25, height: 0.2), CGRect(x: 0.7, y: 0.08, width: 0.25, height: 0.2),
                       CGRect(x: 0.05, y: 0.7, width: 0.3, height: 0.25), CGRect(x: 0.4, y: 0.02, width: 0.2, height: 0.15)]
        for shape in Collage.Shape.allCases {
            let photos = corners.enumerated().map { photo($0.offset, aspect: $0.offset % 2 == 0 ? 0.75 : 1.333, focus: $0.element, face: 0.2) }
            for (piece, corner) in zip(Collage.tiles(photos, canvas: shape.canvas, variant: 0), corners) {
                let seen = piece.crop.intersection(corner)
                XCTAssertEqual(seen.width * seen.height, corner.width * corner.height, accuracy: 0.0001, "\(shape): a face is cut")
            }
        }
    }

    func testAFocusTooBigForTheTileKeepsItsTop() {
        let tall = photo(0, aspect: 0.5, focus: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.85))
        let crop = Collage.crop(tall, to: CGRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertEqual(crop.minY, 0.07, accuracy: 0.001)
    }

    func testShuffleChangesTheTilesAndComesBack() {
        let photos = (0..<6).map { photo($0, aspect: $0 % 2 == 0 ? 0.75 : 1.333) }
        let area = CGRect(x: 0, y: 0, width: 1000, height: 1250)
        let all = Collage.arrangements(photos, in: area)
        XCTAssertGreaterThan(all.count, 3)
        let canvas = Collage.Shape.portrait.canvas
        let first = Collage.tiles(photos, canvas: canvas, variant: 0)
        XCTAssertNotEqual(first, Collage.tiles(photos, canvas: canvas, variant: 1))
        XCTAssertEqual(first, Collage.tiles(photos, canvas: canvas, variant: 0), "The same choice gives the same collage")
        XCTAssertFalse(Collage.tiles(photos, canvas: canvas, variant: -1).isEmpty)
    }

    func testTheBestPhotoGetsABigTile() {
        let photos = (0..<7).map { photo($0, aspect: 0.75, score: $0 == 4 ? 0.9 : 0) }
        let sizes = Collage.tiles(photos, canvas: Collage.Shape.portrait.canvas, variant: 0).map { $0.frame.width * $0.frame.height }
        XCTAssertEqual(sizes.indices.max { sizes[$0] < sizes[$1] }, 4)
    }

    func testAPanoramaAmongManyPhotosStillGivesACollage() {
        let photos = [photo(0, aspect: 12)] + (1..<12).map { photo($0, aspect: 0.2) }
        for shape in Collage.Shape.allCases {
            let pieces = Collage.tiles(photos, canvas: shape.canvas, variant: 3)
            XCTAssertEqual(pieces.count, 12)
            check(tiles: pieces, canvas: shape.canvas, "\(shape)")
        }
    }

    // MARK: - Prints

    func testPrintsShowWholePhotosInsideTheCollage() {
        for shape in Collage.Shape.allCases {
            for count in [1, 2, 5, 9, 12] {
                let photos = (0..<count).map { photo($0, aspect: [0.75, 1.333, 1.777][$0 % 3]) }
                for variant in 0..<3 {
                    let pieces = Collage.prints(photos, canvas: shape.canvas, variant: variant)
                    XCTAssertEqual(Set(pieces.map(\.id)), Set(photos.map(\.id)))
                    for piece in pieces {
                        XCTAssertEqual(piece.crop, CGRect(x: 0, y: 0, width: 1, height: 1))
                        let aspect = photos.first { $0.id == piece.id }!.aspect
                        XCTAssertEqual(piece.frame.width / piece.frame.height, aspect, accuracy: 0.001)
                        XCTAssertLessThan(abs(piece.angle), 0.1)
                        // The turned corners stay on the canvas.
                        let c = abs(cos(piece.angle)), s = abs(sin(piece.angle))
                        let box = CGSize(width: piece.frame.width * c + piece.frame.height * s, height: piece.frame.width * s + piece.frame.height * c)
                        let bounds = CGRect(x: piece.frame.midX - box.width / 2, y: piece.frame.midY - box.height / 2, width: box.width, height: box.height)
                        XCTAssertTrue(CGRect(origin: .zero, size: shape.canvas).insetBy(dx: -1, dy: -1).contains(bounds), "\(shape) \(count) \(variant)")
                    }
                }
            }
        }
    }

    // MARK: - Cutouts

    func testCutoutsNeedTwoSubjects() {
        let one = [photo(0, subject: CGRect(x: 0.2, y: 0.1, width: 0.5, height: 0.9)), photo(1)]
        XCTAssertEqual(Collage.Style.available(for: one), [.tiles, .prints])
        XCTAssertEqual(Collage.Style.available(for: one + [photo(2, subject: CGRect(x: 0, y: 0.2, width: 0.6, height: 0.8))]), Collage.Style.allCases)
        // Cut on two sides by the photo itself.
        XCTAssertEqual(Collage.Style.available(for: one + [photo(2, subject: CGRect(x: 0, y: 0, width: 0.7, height: 1))]), [.tiles, .prints])
    }

    func testPeopleInCutoutsAreTheSameSize() {
        // One close-up, one full figure from farther away: their heads end up about equally tall.
        let near = photo(0, subject: CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.8), face: 0.3)
        let far = photo(1, subject: CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.6), face: 0.2)
        let pieces = Collage.cutouts([near, far], canvas: Collage.Shape.square.canvas, variant: 0)
        let faces = zip(pieces, [near, far]).map { $0.frame.height / $1.subject!.height * $1.faceHeight! }
        XCTAssertEqual(faces[0], faces[1], accuracy: 1)
    }

    /// The box around a turned piece.
    private func bounds(_ piece: Collage.Piece) -> CGRect {
        let c = abs(cos(piece.angle)), s = abs(sin(piece.angle))
        let size = CGSize(width: piece.frame.width * c + piece.frame.height * s, height: piece.frame.width * s + piece.frame.height * c)
        return CGRect(x: piece.frame.midX - size.width / 2, y: piece.frame.midY - size.height / 2, width: size.width, height: size.height)
    }

    func testCutoutsFillTheCollage() {
        for shape in Collage.Shape.allCases {
            for people in [true, false] {
                for count in 2...12 {
                    let photos = (0..<count).map {
                        photo($0, aspect: $0 % 2 == 0 ? 0.75 : 1.333, subject: CGRect(x: 0.2, y: 0.15, width: 0.5, height: $0 % 3 == 0 ? 0.85 : 0.6), face: people ? 0.2 : nil)
                    }
                    for variant in 0..<3 {
                        let pieces = Collage.cutouts(photos, canvas: shape.canvas, variant: variant)
                        let note = "\(shape) \(count) \(variant) \(people)"
                        XCTAssertEqual(Set(pieces.map(\.id)), Set(photos.map(\.id)), note)
                        for piece in pieces {
                            XCTAssertTrue(CGRect(origin: .zero, size: shape.canvas).insetBy(dx: -0.5, dy: -0.5).contains(bounds(piece)), "\(note): \(piece.frame)")
                        }
                        let all = pieces.map(bounds).reduce(CGRect.null) { $0.union($1) }
                        XCTAssertGreaterThan(all.width / shape.canvas.width, 0.4, "\(note): too narrow")
                        XCTAssertGreaterThan(all.height / shape.canvas.height, 0.45, "\(note): too low")
                    }
                }
            }
        }
    }

    func testPeopleCutByThePhotoStandOnTheEdge() {
        let photos = [photo(0, subject: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.8), face: 0.2), photo(1, subject: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5), face: 0.2)]
        let pieces = Collage.cutouts(photos, canvas: Collage.Shape.square.canvas, variant: 0)
        XCTAssertEqual(pieces[0].frame.maxY, 1000, accuracy: 0.001)
        XCTAssertLessThan(pieces[1].frame.maxY, 980)
    }

    // MARK: - Colours

    func testTonesComeBackAsTheSameColour() {
        for colour in [Collage.Colour(red: 0.9, green: 0.2, blue: 0.1), .init(red: 0.1, green: 0.4, blue: 0.8), .init(red: 1, green: 1, blue: 1), .init(red: 0, green: 0, blue: 0)] {
            let back = Collage.Tone(colour).colour
            XCTAssertEqual(back.red, colour.red, accuracy: 0.01)
            XCTAssertEqual(back.green, colour.green, accuracy: 0.01)
            XCTAssertEqual(back.blue, colour.blue, accuracy: 0.01)
        }
    }

    func testSwatchesFindTheMainColours() {
        let sea = Collage.Colour(red: 0.1, green: 0.4, blue: 0.7), sand = Collage.Colour(red: 0.9, green: 0.8, blue: 0.6)
        let swatches = Collage.swatches(of: [Collage.Colour](repeating: sea, count: 70) + [Collage.Colour](repeating: sand, count: 30))
        XCTAssertEqual(swatches.count, 2)
        XCTAssertEqual(swatches[0].share, 0.7, accuracy: 0.001)
        XCTAssertEqual(swatches[0].colour.blue, sea.blue, accuracy: 0.02)
        XCTAssertEqual(swatches[1].colour.red, sand.red, accuracy: 0.02)
        XCTAssertTrue(Collage.swatches(of: []).isEmpty)
    }

    func testBackdropsUseThePhotosColours() {
        let sea = Collage.Swatch(colour: .init(red: 0.1, green: 0.4, blue: 0.7), share: 0.6)
        let sand = Collage.Swatch(colour: .init(red: 0.9, green: 0.8, blue: 0.6), share: 0.4)
        let backdrops = Collage.backdrops(for: [photo(0)], swatches: [sea, sand])
        XCTAssertEqual(Set(backdrops.map(\.kind)), Set(Collage.Backdrop.Kind.allCases))
        let light = backdrops.first { $0.kind == .light }!
        XCTAssertGreaterThan(light.to.blue, light.to.red, "The sea is the strongest colour")
        XCTAssertGreaterThan(light.from.luminance, 0.75)
        XCTAssertLessThan(backdrops.first { $0.kind == .dark }!.from.luminance, 0.1)
    }

    func testBlackAndWhitePhotosGetNoColour() {
        let grey = Collage.Swatch(colour: .init(red: 0.6, green: 0.6, blue: 0.6), share: 1)
        let backdrops = Collage.backdrops(for: [photo(0)], swatches: [grey])
        XCTAssertFalse(backdrops.contains { $0.kind == .colourful })
        let light = backdrops[0].from
        XCTAssertEqual(light.red, light.blue, accuracy: 0.001)
    }

    func testNightPhotosGetADarkBackground() {
        let night = Collage.Swatch(colour: .init(red: 0.05, green: 0.06, blue: 0.2), share: 0.8), lamp = Collage.Swatch(colour: .init(red: 0.9, green: 0.6, blue: 0.2), share: 0.2)
        XCTAssertEqual(Collage.backdrops(for: [photo(0)], swatches: [night, lamp])[0].kind, .dark)
    }

    func testShapesOfTheBackgroundSuitThePhotos() {
        let swatch = [Collage.Swatch(colour: .init(red: 0.2, green: 0.5, blue: 0.9), share: 1)]
        let party = [photo(0, things: ["birthday_cake", "people"]), photo(1, things: ["celebration"]), photo(2)]
        XCTAssertEqual(Collage.backdrops(for: party, swatches: swatch)[0].motif, .confetti)
        XCTAssertEqual(Collage.backdrops(for: [photo(0, things: ["ocean"])], swatches: swatch)[0].motif, .waves)
        let mostlyOther = [photo(0, things: ["dog"])] + (1..<5).map { photo($0) }
        XCTAssertNil(Collage.backdrops(for: mostlyOther, swatches: swatch)[0].motif, "One dog among five photos isn't what the collage is about")
    }

    func testShapesDontOverlap() {
        let marks = Collage.marks(on: Collage.Shape.portrait.canvas, variant: 0)
        XCTAssertGreaterThan(marks.count, 60)
        for (i, a) in marks.enumerated() {
            for b in marks[(i + 1)...] { XCTAssertGreaterThan(hypot(a.centre.x - b.centre.x, a.centre.y - b.centre.y), 45) }
        }
    }

    // MARK: - The whole plan

    func testSwappingTwoPhotos() {
        let photos = [photo(0, aspect: 0.75), photo(1, aspect: 1.5, subject: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.8)),
                      photo(2, aspect: 1, subject: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.8)), photo(3, aspect: 0.75)]
        for style in Collage.Style.allCases {
            let plan = Collage.plan(photos, colours: [], style: style, shape: .portrait)
            let swapped = plan.swapping("p1", "p2", photos: photos)
            func piece(_ id: String, _ plan: Collage.Plan) -> Collage.Piece { plan.pieces.first { $0.id == id }! }
            XCTAssertEqual(piece("p1", swapped).frame.midX, piece("p2", plan).frame.midX, accuracy: 160, "\(style)")
            XCTAssertEqual(piece("p2", swapped).frame.midX, piece("p1", plan).frame.midX, accuracy: 160, "\(style)")
            for (id, aspect) in [("p1", 1.5), ("p2", 1.0)] {
                let p = piece(id, swapped)
                XCTAssertEqual(p.crop.width * aspect / p.crop.height, p.frame.width / p.frame.height, accuracy: 0.001, "\(style): stretched")
            }
            XCTAssertEqual(plan.swapping("p1", "gone", photos: photos), plan)
        }
    }

    func testPlanWithoutColoursOrPhotos() {
        let photos = (0..<5).map { photo($0) }
        let plan = Collage.plan(photos, colours: [], style: .prints, shape: .square, variant: 0, backdrop: 0)
        XCTAssertEqual(plan.backdrop, .plain)
        XCTAssertTrue(Collage.plan([], colours: [], style: .tiles, shape: .square).pieces.isEmpty)
        // Cutouts of photos without a subject fall back to prints.
        XCTAssertEqual(Collage.plan(photos, colours: [], style: .cutouts, shape: .square).pieces.first?.style, .prints)
    }
}

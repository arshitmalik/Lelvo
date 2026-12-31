import Foundation

extension Collage {
    static let gap = 14.0
    static let margin = 22.0

    // MARK: - Tiles

    /// The canvas cut in two again and again until every photo has a piece. The cuts follow the photos' own shapes, so
    /// little of them is lost.
    private indirect enum Cut {
        case photo(Int)
        case sideBySide(Cut, Cut)
        case stacked(Cut, Cut)

        /// The shape this part would like to have.
        func aspect(_ photos: [Photo]) -> Double {
            switch self {
            case .photo(let i): return photos[i].aspect
            case .sideBySide(let a, let b): return a.aspect(photos) + b.aspect(photos)
            case .stacked(let a, let b): return 1 / (1 / a.aspect(photos) + 1 / b.aspect(photos))
            }
        }

        func place(in rect: CGRect, photos: [Photo], into frames: inout [CGRect]) {
            switch self {
            case .photo(let i):
                frames[i] = rect
            case .sideBySide(let a, let b):
                let share = a.aspect(photos) / (a.aspect(photos) + b.aspect(photos))
                let width = (rect.width - gap) * share
                a.place(in: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height), photos: photos, into: &frames)
                b.place(in: CGRect(x: rect.minX + width + gap, y: rect.minY, width: rect.width - gap - width, height: rect.height),
                        photos: photos, into: &frames)
            case .stacked(let a, let b):
                let share = (1 / a.aspect(photos)) / (1 / a.aspect(photos) + 1 / b.aspect(photos))
                let height = (rect.height - gap) * share
                a.place(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height), photos: photos, into: &frames)
                b.place(in: CGRect(x: rect.minX, y: rect.minY + height + gap, width: rect.width, height: rect.height - gap - height),
                        photos: photos, into: &frames)
            }
        }
    }

    private static func randomCut(_ order: ArraySlice<Int>, dice: inout CollageDice) -> Cut {
        guard order.count > 1 else { return .photo(order.first ?? 0) }
        let at = order.startIndex + 1 + dice.below(order.count - 1)
        let a = randomCut(order[order.startIndex..<at], dice: &dice), b = randomCut(order[at...], dice: &dice)
        return dice.unit() < 0.5 ? .sideBySide(a, b) : .stacked(a, b)
    }

    static func tiles(_ photos: [Photo], canvas: CGSize, variant: Int) -> [Piece] {
        guard !photos.isEmpty else { return [] }
        let area = CGRect(x: margin, y: margin, width: canvas.width - 2 * margin, height: canvas.height - 2 * margin)
        let good = arrangements(photos, in: area)
        let frames = good[((variant % good.count) + good.count) % good.count]
        return photos.indices.map { i in
            Piece(id: photos[i].id, style: .tiles, frame: frames[i], crop: crop(photos[i], to: frames[i]), angle: 0)
        }
    }

    /// The best arrangements, best first. A few hundred are tried; the ones that differ and come close to the best stay.
    static func arrangements(_ photos: [Photo], in area: CGRect, tries: Int = 1200, keep: Int = 12) -> [[CGRect]] {
        guard photos.count > 1 else { return [[area]] }
        var dice = CollageDice(photos.count)
        var found: [String: (cost: Double, frames: [CGRect])] = [:]
        for attempt in 0..<tries {
            var order = Array(photos.indices)
            // Half of them keep the photos in the order they were taken, to be read like a story.
            if attempt % 2 == 1 {
                for i in stride(from: order.count - 1, to: 0, by: -1) { order.swapAt(i, dice.below(i + 1)) }
            }
            var frames = [CGRect](repeating: .zero, count: photos.count)
            randomCut(order[...], dice: &dice).place(in: area, photos: photos, into: &frames)
            guard frames.allSatisfy({ $0.width >= 60 && $0.height >= 60 }) else { continue }
            let key = frames.map { "\(Int($0.minX / 40)),\(Int($0.minY / 40)),\(Int($0.width / 40))" }.joined(separator: ";")
            let cost = cost(of: frames, photos: photos, area: area)
            if let known = found[key], known.cost <= cost { continue }
            found[key] = (cost, frames)
        }
        let ranked = found.sorted { ($0.value.cost, $0.key) < ($1.value.cost, $1.key) }.map(\.value)
        guard let best = ranked.first else { return [grid(photos.count, in: area)] }
        return ranked.prefix(keep).filter { $0.cost <= best.cost + 0.12 }.map(\.frames)
    }

    /// What is wrong with an arrangement: photos that lose much, faces that are cut, tiles that are tiny or very narrow,
    /// and a weak photo in the biggest tile.
    static func cost(of frames: [CGRect], photos: [Photo], area: CGRect) -> Double {
        let n = Double(frames.count)
        var total = 0.0
        for (frame, photo) in zip(frames, photos) {
            let shown = crop(photo, to: frame)
            total += 1 - shown.width * shown.height
            if let focus = photo.focus, focus.width * focus.height > 0 {
                let kept = shown.intersection(focus)
                let part = kept.isNull ? 0 : kept.width * kept.height / (focus.width * focus.height)
                if part < 0.999 { total += 1 + 3 * (1 - part) }
            }
            let share = frame.width * frame.height / (area.width * area.height) * n
            total += 1.5 * max(0, 0.5 - share)
            let aspect = frame.width / frame.height
            if aspect > 2.2 || aspect < 0.45 { total += 0.6 }
        }
        let sizes = frames.map { $0.width * $0.height }
        if let big = sizes.indices.max(by: { sizes[$0] < sizes[$1] }), let top = photos.map(value).max(), value(photos[big]) < top {
            total += 1
        }
        // One photo should lead when there are enough of them.
        if frames.count >= 4, let most = sizes.max(), let least = sizes.min(), most < least * 1.4 { total += 0.3 }
        return total / n
    }

    /// Plain rows, for when no arrangement was good enough (a panorama among many photos).
    static func grid(_ count: Int, in area: CGRect) -> [CGRect] {
        let columns = max(1, Int(Double(count).squareRoot().rounded(.up)))
        let rows = (count + columns - 1) / columns
        let height = (area.height - gap * Double(rows - 1)) / Double(rows)
        return (0..<count).map { i in
            let row = i / columns
            let inRow = row == rows - 1 ? count - row * columns : columns
            let width = (area.width - gap * Double(inRow - 1)) / Double(inRow)
            return CGRect(x: area.minX + Double(i % columns) * (width + gap), y: area.minY + Double(row) * (height + gap), width: width, height: height)
        }
    }

    /// The biggest part of the photo with the frame's shape, around the faces.
    static func crop(_ photo: Photo, to frame: CGRect) -> CGRect {
        let wanted = frame.width / frame.height
        var size = CGSize(width: 1, height: 1)
        if photo.aspect > wanted { size.width = wanted / photo.aspect } else { size.height = photo.aspect / wanted }
        let focus = photo.focus ?? CGRect(x: 0.5, y: 0.5, width: 0, height: 0)
        var x = focus.midX - size.width / 2, y = focus.midY - size.height / 2
        // Bigger than what fits: heads matter more than feet.
        if focus.height > size.height { y = focus.minY - 0.03 }
        x = min(max(0, x), 1 - size.width)
        y = min(max(0, y), 1 - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    // MARK: - Prints

    /// Whole photos, a little turned and a little over each other, the biggest at the back.
    static func prints(_ photos: [Photo], canvas: CGSize, variant: Int) -> [Piece] {
        guard !photos.isEmpty else { return [] }
        let inset = 0.07 * min(canvas.width, canvas.height)
        let area = CGRect(origin: .zero, size: canvas).insetBy(dx: inset, dy: inset)
        let good = arrangements(photos, in: area)
        let cells = good[((variant % good.count) + good.count) % good.count]
        var dice = CollageDice(1000 + variant)
        let pieces = photos.indices.map { i -> Piece in
            let cell = cells[i], aspect = photos[i].aspect
            // A little bigger than its place, so the prints touch.
            let grow = photos.count == 1 ? 0.92 : 1.06
            let angle = dice.between(1.5, 5) * (i % 2 == variant % 2 ? 1 : -1) * .pi / 180
            let width = min(cell.width, cell.height * aspect) * grow
            let middle = CGPoint(x: cell.midX + dice.between(-0.03, 0.03) * cell.width, y: cell.midY + dice.between(-0.03, 0.03) * cell.height)
            return laid(photos[i], .prints, crop: whole, width: width, middle: middle, angle: angle, canvas: canvas)
        }
        return bigFirst(pieces)
    }

    /// A print or a cutout lying at `middle`, moved or made smaller as needed: turned and with its border, all of it stays
    /// on the collage. `aspect` is the shape of the part that shows.
    private static func laid(_ photo: Photo, _ style: Style, crop: CGRect, width: Double, middle: CGPoint, angle: Double, canvas: CGSize) -> Piece {
        let aspect = crop.width * photo.aspect / crop.height
        let height = width / aspect
        let c = abs(cos(angle)), s = abs(sin(angle)), border = 1 + 2 * printBorder
        let room = CGSize(width: (width * c + height * s) * border, height: (width * s + height * c) * border)
        let fit = min(1, canvas.width / room.width, canvas.height / room.height)
        let size = CGSize(width: width * fit, height: height * fit)
        let x = min(max(middle.x, room.width * fit / 2), canvas.width - room.width * fit / 2)
        let y = min(max(middle.y, room.height * fit / 2), canvas.height - room.height * fit / 2)
        return Piece(id: photo.id, style: style, frame: CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height),
                     crop: crop, angle: angle)
    }

    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// The white border of a print, as a part of the photo's shorter side.
    public static let printBorder = 0.045

    /// `photo` where `place` is; `was` is the piece it had until now.
    static func piece(_ photo: Photo, inPlaceOf place: Piece, was: Piece, canvas: CGSize) -> Piece {
        switch place.style {
        case .tiles:
            return Piece(id: photo.id, style: .tiles, frame: place.frame, crop: crop(photo, to: place.frame), angle: 0)
        case .prints:
            // As big as the print that was there.
            let width = (place.frame.width * place.frame.height * photo.aspect).squareRoot()
            return laid(photo, .prints, crop: whole, width: width, middle: CGPoint(x: place.frame.midX, y: place.frame.midY), angle: place.angle, canvas: canvas)
        case .cutouts where place.angle != 0 || was.angle != 0:
            let width = (place.frame.width * place.frame.height * was.frame.width / was.frame.height).squareRoot()
            return laid(photo, .cutouts, crop: was.crop, width: width, middle: CGPoint(x: place.frame.midX, y: place.frame.midY), angle: place.angle, canvas: canvas)
        case .cutouts:
            let size = was.frame.size
            let x = min(max(place.frame.midX, size.width / 2), max(size.width / 2, canvas.width - size.width / 2))
            return Piece(id: photo.id, style: .cutouts, frame: CGRect(x: x - size.width / 2, y: place.frame.maxY - size.height, width: size.width, height: size.height),
                         crop: was.crop, angle: 0)
        }
    }

    // MARK: - Cutouts

    /// Everybody together when they are all people, otherwise stickers. Shuffle goes through both.
    static func cutouts(_ photos: [Photo], canvas: CGSize, variant: Int) -> [Piece] {
        let chosen = photos.filter(\.canBeCutOut)
        guard chosen.count >= 2 else { return prints(photos, canvas: canvas, variant: variant) }
        let areAllPeople = chosen.allSatisfy { ($0.faceHeight ?? 0) > 0.02 }
        if areAllPeople, chosen.count <= 7, variant % 2 == 0 {
            let group = together(chosen, canvas: canvas, variant: variant)
            // Two people side by side would leave most of a tall collage empty.
            if let top = group.map(\.frame.minY).min(), top < 0.52 * canvas.height { return group }
        }
        return stickers(chosen, canvas: canvas, variant: variant)
    }

    /// Cutouts all over the collage, each as big as its place allows, a little turned.
    private static func stickers(_ photos: [Photo], canvas: CGSize, variant: Int) -> [Piece] {
        let area = CGRect(origin: .zero, size: canvas).insetBy(dx: 0.05 * canvas.width, dy: 0.05 * canvas.width)
        let shapes = photos.map { p in
            Photo(id: p.id, date: p.date, aspect: p.subject!.width * p.aspect / p.subject!.height, score: p.score, faceHeight: p.faceHeight)
        }
        let good = arrangements(shapes, in: area)
        let cells = good[((variant % good.count) + good.count) % good.count]
        var dice = CollageDice(4000 + variant)
        let pieces = photos.indices.map { i -> Piece in
            let cell = cells[i]
            let width = min(cell.width, cell.height * shapes[i].aspect) * 1.06
            let angle = dice.between(2, 7) * (i % 2 == variant % 2 ? 1 : -1) * .pi / 180
            return laid(photos[i], .cutouts, crop: photos[i].subject!, width: width, middle: CGPoint(x: cell.midX, y: cell.midY), angle: angle, canvas: canvas)
        }
        // The lower one lies on top: a head is at the top of a cutout, and nobody's head is covered by what is above it.
        return pieces.enumerated().sorted { ($0.element.frame.midY, $0.offset) < ($1.element.frame.midY, $1.offset) }.map(\.element)
    }

    private static func bigFirst(_ pieces: [Piece]) -> [Piece] {
        pieces.enumerated().sorted { a, b in
            let sizes = (a.element.frame.width * a.element.frame.height, b.element.frame.width * b.element.frame.height)
            return sizes.0 != sizes.1 ? sizes.0 > sizes.1 : a.offset < b.offset
        }.map(\.element)
    }

    /// Like a group photo of people who were never in one: in up to three rows, as big as they fit. They are scaled by
    /// their faces, so somebody photographed from far away stands beside a close-up at the same size.
    private static func together(_ people: [Photo], canvas: CGSize, variant: Int) -> [Piece] {
        var chosen = people
        var dice = CollageDice(2000 + variant)
        if variant != 0 { for i in stride(from: chosen.count - 1, to: 0, by: -1) { chosen.swapAt(i, dice.below(i + 1)) } }

        // Sizes before fitting: every face as tall as the others. A close-up next to a full figure is limited, or one of
        // them would be tiny.
        let tall = chosen.map { $0.subject!.height / $0.faceHeight! }
        let typical = tall.reduce(0, +) / Double(tall.count)
        let heights = tall.map { min(max($0 / typical, 0.7), 1.35) }
        let shapes = chosen.map { p -> Double in p.subject!.width * p.aspect / p.subject!.height }

        // Two stand side by side, more in up to three rows, whichever makes them biggest. A row stands half a person higher
        // than the one in front.
        let overlap = 0.2, step = 0.5, top = heights.max() ?? 1
        let natural = chosen.indices.map { heights[$0] * shapes[$0] }
        func split(_ rows: Int) -> [[Int]] {
            var out: [[Int]] = [], next = 0
            for r in 0..<rows {
                // The front row, drawn last, gets the most.
                let size = (chosen.count + r) / rows
                out.append(Array(next..<(next + size)))
                next += size
            }
            return out
        }
        /// Width of a row at a scale of 1, minus what neighbours cover.
        func length(_ row: [Int]) -> Double {
            row.map { natural[$0] }.reduce(0, +) - zip(row, row.dropFirst()).reduce(0) { $0 + min(natural[$1.0], natural[$1.1]) * overlap }
        }
        func scale(_ rows: [[Int]]) -> Double {
            min(0.9 * canvas.height / (top * (1 + step * Double(rows.count - 1))), 0.95 * canvas.width / (rows.map(length).max() ?? 1))
        }
        let rows = (1...min(3, max(1, chosen.count - 1))).map(split).max { scale($0) < scale($1) } ?? [Array(chosen.indices)]
        let size = scale(rows)
        var pieces: [Piece] = []
        for (r, row) in rows.enumerated() {
            let bottom = canvas.height - step * top * size * Double(rows.count - 1 - r)
            var x = canvas.width / 2 - length(row) * size / 2
            for (n, i) in row.enumerated() {
                let width = natural[i] * size, height = heights[i] * size, subject = chosen[i].subject!
                // Somebody cut by the photo's own lower edge stands on the edge of the collage; a whole figure gets some air.
                let lift = subject.maxY >= 0.97 ? 0 : 0.03 * canvas.height
                pieces.append(Piece(id: chosen[i].id, style: .cutouts, frame: CGRect(x: x, y: bottom - lift - height, width: width, height: height),
                                    crop: subject, angle: 0))
                if n + 1 < row.count { x += width - min(natural[i], natural[row[n + 1]]) * size * overlap }
            }
        }
        return pieces
    }
}

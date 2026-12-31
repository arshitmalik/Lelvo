import Foundation

/// Finds what a photo gives away before it is shared: card, account and ID numbers, phone numbers, addresses, number
/// plates and passwords in the text Vision reads. Only rules and check digits, nothing leaves the device. Faces and
/// codes come from Vision directly (`ShareCheckEye`).
public enum ShareCheck {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case face, bystander, plate, card, idNumber, account, password, phone, email, address, code
        /// Marked by hand.
        case marked

        public var id: String { rawValue }

        /// "2 faces", "Number plate".
        public func title(count: Int) -> String {
            let (one, many): (String, String) = switch self {
            case .face: ("face", "faces")
            case .bystander: ("person in the background", "people in the background")
            case .plate: ("number plate", "number plates")
            case .card: ("card number", "card numbers")
            case .idNumber: ("ID number", "ID numbers")
            case .account: ("account number", "account numbers")
            case .password: ("password", "passwords")
            case .phone: ("phone number", "phone numbers")
            case .email: ("email address", "email addresses")
            case .address: ("address", "addresses")
            case .code: ("scannable code", "scannable codes")
            case .marked: ("place you marked", "places you marked")
            }
            return "\(count) \(count == 1 ? one : many)"
        }

        /// Covered from the start. The people the photo is of are found but stay visible until the user covers them.
        public var isCoveredAtFirst: Bool { self != .face }
    }

    /// One piece of text Vision found. `box` is 0…1 from the photo's top left corner.
    public struct Line: Equatable, Sendable {
        public let text: String
        public let box: CGRect

        public init(text: String, box: CGRect) {
            self.text = text
            self.box = box
        }
    }

    /// Something to cover: a part of one or more lines (a card number is often read as four).
    public struct Finding: Equatable, Sendable {
        public struct Part: Equatable, Sendable {
            /// Index into the lines given to `find`.
            public let line: Int
            /// Characters of that line.
            public let characters: Range<Int>
        }

        public let kind: Kind
        public let parts: [Part]
    }

    // MARK: - Text

    /// `vehicle`: Vision saw a car, bus, motorcycle or the like. Number plates look different in every country, so short
    /// mixes of letters and digits count as one only then; Indian ones are recognised anywhere.
    public static func find(in lines: [Line], vehicle: Bool = false) -> [Finding] {
        var findings: [Finding] = []
        for row in rows(lines) {
            var taken: [Range<Int>] = []
            func add(_ kind: Kind, _ range: Range<Int>) {
                guard !taken.contains(where: { $0.overlaps(range) }) else { return }
                taken.append(range)
                findings.append(Finding(kind: kind, parts: row.parts(range)))
            }
            // The surest first: what one rule took, the next leaves alone.
            for range in passwords(row.text) { add(.password, range) }
            for range in cards(row.text) { add(.card, range) }
            for range in accounts(row.text) { add(.account, range) }
            for range in idNumbers(row.text) { add(.idNumber, range) }
            for range in emails(row.text) { add(.email, range) }
            for range in plates(row.text, vehicle: vehicle) { add(.plate, range) }
            for range in phones(row.text) { add(.phone, range) }
            for range in addresses(row.text) { add(.address, range) }
        }
        // The date and the three digits belong to the card.
        if findings.contains(where: { $0.kind == .card }) {
            for row in rows(lines) {
                for range in matches(#"(?<![\d/])(0[1-9]|1[0-2])\s?[/-]\s?(\d{4}|\d{2})(?![\d/])"#, in: row.text) {
                    findings.append(Finding(kind: .card, parts: row.parts(range)))
                }
            }
        }
        return findings
    }

    /// Lines that stand beside each other, read as one: Vision splits "4111 1111 1111 1111" and "AB 12" "CD 3456" at wide
    /// gaps.
    struct Row {
        var text = ""
        var spans: [(line: Int, start: Int, count: Int)] = []

        func parts(_ range: Range<Int>) -> [Finding.Part] {
            spans.compactMap { span in
                let from = max(range.lowerBound, span.start), to = min(range.upperBound, span.start + span.count)
                return from < to ? Finding.Part(line: span.line, characters: (from - span.start)..<(to - span.start)) : nil
            }
        }
    }

    static func rows(_ lines: [Line]) -> [Row] {
        var out: [Row] = []
        var used = Set<Int>()
        for i in lines.indices.sorted(by: { (lines[$0].box.minX, $0) < (lines[$1].box.minX, $1) }) where !used.contains(i) {
            var row = Row()
            var last = i
            var next: Int? = i
            while let j = next {
                used.insert(j)
                if !row.text.isEmpty { row.text += " " }
                row.spans.append((j, row.text.count, lines[j].text.count))
                row.text += lines[j].text
                last = j
                let a = lines[last].box
                next = lines.indices.filter { k in
                    guard !used.contains(k) else { return false }
                    let b = lines[k].box
                    let shared = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                    let gap = b.minX - a.maxX
                    // Similar height, the same level, and no wider apart than two and a half letters are tall.
                    return shared > 0.6 * min(a.height, b.height) && max(a.height, b.height) < 1.6 * min(a.height, b.height)
                        && gap > -0.5 * a.height && gap < 2.5 * a.height
                }.min { lines[$0].box.minX < lines[$1].box.minX }
            }
            out.append(row)
        }
        return out.sorted { ($0.spans[0].line) < ($1.spans[0].line) }
    }

    // MARK: - Rules

    static func matches(_ pattern: String, in text: String, group: Int = 0, caseless: Bool = false) -> [Range<Int>] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseless ? [.caseInsensitive] : []) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range(at: group), in: text) else { return nil }
            let from = text.distance(from: text.startIndex, to: range.lowerBound)
            return from..<(from + text.distance(from: range.lowerBound, to: range.upperBound))
        }
    }

    private static func string(_ text: String, _ range: Range<Int>) -> Substring {
        text[text.index(text.startIndex, offsetBy: range.lowerBound)..<text.index(text.startIndex, offsetBy: range.upperBound)]
    }

    private static func digits(_ text: Substring) -> [Int] { text.compactMap { $0.isASCII ? $0.wholeNumberValue : nil } }

    /// 13 to 19 digits whose last one fits (Luhn), as on every payment card.
    static func cards(_ text: String) -> [Range<Int>] {
        matches(#"(?<!\d)[2-6]\d{3}(?:[ -]?\d){9,15}(?!\d)"#, in: text).filter { luhn(digits(string(text, $0))) }
    }

    static func luhn(_ digits: [Int]) -> Bool {
        guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
        return digits.reversed().enumerated().reduce(0) { sum, d in
            let doubled = d.offset % 2 == 1 ? d.element * 2 : d.element
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        } % 10 == 0
    }

    /// IBANs (their check digits fit), UPI addresses, and numbers that say they are an account.
    static func accounts(_ text: String) -> [Range<Int>] {
        let iban = matches(#"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,3})?\b"#, in: text).filter { isIBAN(String(string(text, $0))) }
        // name@okaxis: like an e-mail address, but no dot after the @.
        let upi = matches(#"(?<![\w.-])[A-Za-z0-9][\w.-]{1,}@[A-Za-z]{2,}(?![\w.@-])"#, in: text)
        let named = matches(#"\b(?:a/?c|acct|account|konto|compte|cuenta)\b[^\d]{0,14}(\d[\d -]{6,20}\d)"#, in: text, group: 1, caseless: true)
        let ifsc = matches(#"\b[A-Z]{4}0[A-Z0-9]{6}\b"#, in: text)
        return iban + upi + named + ifsc
    }

    static func isIBAN(_ text: String) -> Bool {
        let clean = text.filter { $0 != " " }
        guard (15...34).contains(clean.count) else { return false }
        var rest = 0
        for c in clean.dropFirst(4) + clean.prefix(4) {
            guard let v = Int(String(c), radix: 36) else { return false }
            rest = (rest * (v > 9 ? 100 : 10) + v) % 97
        }
        return rest == 1
    }

    /// Aadhaar numbers (their check digit fits), PAN, US and UK social security numbers, the lines at the foot of a
    /// passport, and numbers that say what they are.
    static func idNumbers(_ text: String) -> [Range<Int>] {
        let aadhaar = matches(#"(?<!\d)[2-9]\d{3} ?\d{4} ?\d{4}(?!\d| \d)"#, in: text).filter { verhoeff(digits(string(text, $0))) }
        let pan = matches(#"\b[A-Z]{3}[ABCFGHJLPT][A-Z]\d{4}[A-Z]\b"#, in: text)
        let ssn = matches(#"(?<![\d-])(?!000|666|9)\d{3}-(?!00)\d{2}-(?!0000)\d{4}(?![\d-])"#, in: text)
        let nino = matches(#"\b[A-CEGHJ-PR-TW-Z][A-CEGHJ-NPR-TW-Z] ?\d{2} ?\d{2} ?\d{2} ?[A-D]\b"#, in: text)
        let passport = matches(#"[A-Z0-9<]{5,}<[A-Z0-9<]{8,}"#, in: text)
        let words = #"passport|licen[cs]e|aadhaar|aadhar|voter|identity|personal[ -]?ausweis|id[ -]?(?:card|no|number)|ssn|social security|roll no|dob|date of birth|birth date|born"#
        let named = matches(#"\b(?:"# + words + #")\b[^\d]{0,16}?([A-Z]{0,3}\d[A-Z0-9 /.-]{3,18}[A-Z0-9])"#, in: text, group: 1, caseless: true)
        return aadhaar + pan + ssn + nino + passport + named
    }

    /// Verhoeff's check digit, used by Aadhaar. It catches every single wrong digit, so an ordinary 12-digit number
    /// passes only one time in ten.
    static func verhoeff(_ digits: [Int]) -> Bool {
        let d = [[0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 2, 3, 4, 0, 6, 7, 8, 9, 5], [2, 3, 4, 0, 1, 7, 8, 9, 5, 6], [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
                 [4, 0, 1, 2, 3, 9, 5, 6, 7, 8], [5, 9, 8, 7, 6, 0, 4, 3, 2, 1], [6, 5, 9, 8, 7, 1, 0, 4, 3, 2], [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
                 [8, 7, 6, 5, 9, 3, 2, 1, 0, 4], [9, 8, 7, 6, 5, 4, 3, 2, 1, 0]]
        let p = [[0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 5, 7, 6, 2, 8, 3, 0, 9, 4], [5, 8, 0, 3, 7, 9, 6, 1, 4, 2], [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
                 [9, 4, 5, 3, 1, 2, 6, 8, 7, 0], [4, 2, 8, 6, 5, 7, 3, 9, 0, 1], [2, 7, 9, 3, 8, 0, 6, 4, 1, 5], [7, 0, 4, 6, 9, 1, 3, 2, 5, 8]]
        return digits.reversed().enumerated().reduce(0) { d[$0][p[$1.offset % 8][$1.element]] } == 0
    }

    /// What follows "password", "PIN", "OTP" and the like.
    static func passwords(_ text: String) -> [Range<Int>] {
        matches(#"\b(?:password|passcode|passwort|contraseña|mot de passe|pwd|pin|otp|cvv2?|cvc2?|wi-?fi key|network key|security code|one[ -]time code|verification code)\b\s*(?:is|code|no\.?)?\s*[:=\-–]?\s*(\S*\d\S*|(?<=[:=] )\S{4,}|(?<=[:=])\S{4,})"#,
                in: text, group: 1, caseless: true)
    }

    static func emails(_ text: String) -> [Range<Int>] {
        matches(#"[A-Za-z0-9][\w.+-]*\s?@\s?[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+"#, in: text)
    }

    /// 10 to 15 digits written like a phone number. Dates, prices and the 13 digits under a barcode aren't.
    static func phones(_ text: String) -> [Range<Int>] {
        matches(#"(?<![\d.,/])(?:\+\s?\d|\(\d{2,5}\)|\d)(?:[ ().-]{0,2}\d){7,14}(?![\d,/:]|[ .-]\d)"#, in: text).filter { range in
            let match = string(text, range), n = digits(match).count
            if match.first == "+" { return (8...15).contains(n) }
            // Twelve digits without a plus: India's 91 in front, or no phone number.
            guard n == 10 || n == 11 || (n == 12 && match.hasPrefix("91")) else { return false }
            // 2026-12-31 21:14 and 31.12.2026 21:14.
            return matches(#"(?:19|20)\d{2}[.-]\d{2}[.-]\d{2}|\d{1,2}[.-]\d{1,2}[.-](?:19|20)\d{2}"#, in: String(match)).isEmpty
        }
    }

    private static let states = "AN|AP|AR|AS|BR|CG|CH|DD|DL|DN|GA|GJ|HP|HR|JH|JK|KA|KL|LA|LD|MH|ML|MN|MP|MZ|NL|OD|OR|PB|PY|RJ|SK|TN|TG|TR|TS|UK|UA|UP|WB"

    static func plates(_ text: String, vehicle: Bool) -> [Range<Int>] {
        // DL 3C AB 1234, KL07CD0123 and the all-India 22 BH 1234 AA.
        let indian = matches(#"\b(?:"# + states + #")[ .-]?\d{1,2}[ .-]?[A-Z]{1,2}[ .-]?[A-Z]{0,2}[ .-]?\d{3,4}\b"#, in: text) + matches(#"\b\d{2} ?BH ?\d{4} ?[A-Z]{1,2}\b"#, in: text)
        guard vehicle else { return indian }
        let any = matches(#"(?<![\w-])[A-Z0-9]{1,4}(?:[ ·.-]{0,3}[A-Z0-9]{1,5}){1,3}(?![\w-])"#, in: text).filter { range in
            let match = string(text, range).filter { $0.isLetter || $0.isNumber }
            let numbers = match.filter(\.isNumber).count
            return (5...9).contains(match.count) && numbers >= 2 && numbers < match.count
        }
        return indian + any
    }

    /// Street addresses, by Apple's own detector, and lines with the words Indian ones have.
    static func addresses(_ text: String) -> [Range<Int>] {
        var found: [Range<Int>] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue) {
            found = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                guard let range = Range(match.range, in: text) else { return nil }
                let from = text.distance(from: text.startIndex, to: range.lowerBound)
                return from..<(from + text.distance(from: range.lowerBound, to: range.upperBound))
            }
        }
        let words = #"nagar|marg|colony|vihar|enclave|apartments?|society|sector|phase|block|flat no|house no|h\.? ?no|plot no|street|road|lane|chowk|pin(?: ?code)?"#
        if !matches(#"\b(?:"# + words + #")\b"#, in: text, caseless: true).isEmpty, !matches(#"\d"#, in: text).isEmpty, text.count >= 8 {
            // The whole line: the detector often leaves out "Flat".
            return [0..<text.count]
        }
        return found
    }

    // MARK: - People

    /// Faces found in the whole photo and again in parts of it (small ones only show up there), each once.
    public static func distinct(_ boxes: [CGRect]) -> [CGRect] {
        var out: [CGRect] = []
        for box in boxes.sorted(by: { $0.width * $0.height > $1.width * $1.height }) {
            let known = out.contains { other in
                let shared = other.intersection(box)
                return !shared.isNull && shared.width * shared.height > 0.4 * box.width * box.height
            }
            if !known { out.append(box) }
        }
        return out
    }

    /// Which faces belong to people in the background: much smaller than the people the photo is of. `heights` are the
    /// faces' heights.
    public static func background(heights: [Double]) -> Set<Int> {
        guard let tallest = heights.max() else { return [] }
        return Set(heights.indices.filter { heights[$0] < tallest * 0.45 })
    }
}

extension ShareCheck {
    /// A place in the photo to cover: four corners, 0…1 from the photo's top left corner, in order around it. Text on a
    /// tilted card gives a tilted place.
    public struct Spot: Equatable, Sendable, Identifiable {
        public let id: Int
        public let kind: Kind
        public let corners: [CGPoint]

        public init(id: Int, kind: Kind, corners: [CGPoint]) {
            self.id = id
            self.kind = kind
            self.corners = corners
        }

        public init(id: Int, kind: Kind, box: CGRect) {
            self.init(id: id, kind: kind, corners: [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                                                    CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)])
        }

        public var box: CGRect {
            let x = corners.map(\.x), y = corners.map(\.y)
            guard let left = x.min(), let right = x.max(), let top = y.min(), let bottom = y.max() else { return .zero }
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
    }

    /// The corners in pixels, moved outwards so that nothing shows at the edge: text by a third of its height (letters
    /// reach below the line, and Vision's boxes are tight), a face by enough for hair, ears and chin.
    public static func cover(_ spot: Spot, in size: CGSize) -> [CGPoint] {
        let points = spot.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard points.count == 4, spot.kind != .marked else { return points }
        let middle = CGPoint(x: points.map(\.x).reduce(0, +) / 4, y: points.map(\.y).reduce(0, +) / 4)
        let across = CGVector(dx: points[1].x - points[0].x, dy: points[1].y - points[0].y)
        let down = CGVector(dx: points[3].x - points[0].x, dy: points[3].y - points[0].y)
        let width = max(hypot(across.dx, across.dy), 0.001), height = max(hypot(down.dx, down.dy), 0.001)
        let isFace = spot.kind == .face || spot.kind == .bystander
        let sides = isFace ? 1.35 : (width + 0.7 * height) / width
        let ends = 1.6
        // Vision's face starts at the eyebrows: more is added above than below.
        let lift = isFace ? -0.12 : 0
        return [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)].map { x, y in
            let u = x * sides, v = y * ends + lift
            return CGPoint(x: middle.x + across.dx * u + down.dx * v, y: middle.y + across.dy * u + down.dy * v)
        }
    }
}

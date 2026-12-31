import XCTest
@testable import LelvoCore

final class ShareCheckTests: XCTestCase {
    /// Lines one below the other, as on a page.
    private func page(_ texts: String...) -> [ShareCheck.Line] {
        texts.enumerated().map { ShareCheck.Line(text: $0.element, box: CGRect(x: 0.1, y: 0.05 + 0.08 * Double($0.offset), width: 0.02 * Double($0.element.count), height: 0.04)) }
    }

    /// Kind and covered text of everything found.
    private func found(_ lines: [ShareCheck.Line], vehicle: Bool = false) -> [String] {
        ShareCheck.find(in: lines, vehicle: vehicle).map { finding in
            finding.kind.rawValue + ":" + finding.parts.map { part in
                let text = Array(lines[part.line].text)
                return String(text[part.characters])
            }.joined(separator: "|")
        }
    }

    func testOrdinaryTextIsLeftAlone() {
        XCTAssertEqual(found(page("Happy Birthday Leo", "Open daily 9:00 - 21:30", "31.12.2026 21:14", "2026-12-31 21:14", "Total ₹1,250.00", "Room 204",
                                  "ISBN 978-3-16-148410-0", "4006381333931", "Best of 2024", "iPhone 17 Pro", "2 + 2 = 4")), [])
    }

    func testCardNumberWithItsDate() {
        XCTAssertEqual(found(page("VISA", "4111 1111 1111 1111", "VALID THRU 09/28", "ARSHU MALIK")), ["card:4111 1111 1111 1111", "card:09/28"])
        XCTAssertEqual(found(page("4111 1111 1111 1112")), [], "The last digit doesn't fit")
        XCTAssertEqual(found(page("Offer ends 09/28")), [], "A date alone isn't a card")
    }

    func testACardNumberReadInFourPieces() {
        let lines = ["5555", "5555", "5555", "4444"].enumerated().map { ShareCheck.Line(text: $0.element, box: CGRect(x: 0.1 + 0.15 * Double($0.offset), y: 0.4, width: 0.1, height: 0.05)) }
        XCTAssertEqual(found(lines.reversed()), ["card:5555|5555|5555|4444"])
    }

    func testColumnsFarApartArentJoined() {
        let lines = [ShareCheck.Line(text: "Table 12", box: CGRect(x: 0.05, y: 0.4, width: 0.1, height: 0.03)), ShareCheck.Line(text: "4321", box: CGRect(x: 0.7, y: 0.4, width: 0.1, height: 0.03))]
        XCTAssertEqual(ShareCheck.rows(lines).count, 2)
    }

    func testIDNumbers() {
        // Made-up numbers whose check digits fit.
        XCTAssertEqual(found(page("2341 2341 2346")), ["idNumber:2341 2341 2346"])
        XCTAssertEqual(found(page("2341 2341 2345")), [], "Not an Aadhaar number")
        XCTAssertEqual(found(page("ABCPE1234F")), ["idNumber:ABCPE1234F"])
        XCTAssertEqual(found(page("SSN 123-45-6789")), ["idNumber:123-45-6789"])
        XCTAssertEqual(found(page("P<INDMALIK<<ARSHU<<<<<<<<<<<<<<<<<<<<<<<<<<<")).count, 1)
        XCTAssertEqual(found(page("Passport No. J8369854")), ["idNumber:J8369854"])
        XCTAssertEqual(found(page("Date of Birth: 08/09/1975")), ["idNumber:08/09/1975"])
    }

    func testAccounts() {
        XCTAssertEqual(found(page("DE89 3704 0044 0532 0130 00")), ["account:DE89 3704 0044 0532 0130 00"])
        XCTAssertEqual(found(page("DE88 3704 0044 0532 0130 00")), [], "The check digits don't fit")
        XCTAssertEqual(found(page("Pay leo.m@okaxis")), ["account:leo.m@okaxis"])
        XCTAssertEqual(found(page("A/c No: 50100234567890")), ["account:50100234567890"])
        XCTAssertEqual(found(page("IFSC HDFC0001234")), ["account:HDFC0001234"])
    }

    func testPhonesAndMail() {
        XCTAssertEqual(found(page("Call +91 98765 43210 now")), ["phone:+91 98765 43210"])
        XCTAssertEqual(found(page("(555) 010-0199")), ["phone:(555) 010-0199"])
        XCTAssertEqual(found(page("9876543210")), ["phone:9876543210"])
        XCTAssertEqual(found(page("write to leo.m@example.com")), ["email:leo.m@example.com"])
    }

    func testPasswords() {
        XCTAssertEqual(found(page("Wi-Fi password: sunflower42")), ["password:sunflower42"])
        XCTAssertEqual(found(page("Your OTP is 482913")), ["password:482913"])
        XCTAssertEqual(found(page("PIN: 4821")), ["password:4821"])
        XCTAssertEqual(found(page("Forgot your password?")), [])
    }

    func testNumberPlates() {
        XCTAssertEqual(found(page("DL 3C AB 1234")), ["plate:DL 3C AB 1234"], "Indian plates are known without a car in view")
        XCTAssertEqual(found(page("22 BH 1234 AA")), ["plate:22 BH 1234 AA"])
        XCTAssertEqual(found(page("AB12 CDE")), [], "Could be anything")
        XCTAssertEqual(found(page("AB12 CDE"), vehicle: true), ["plate:AB12 CDE"])
        XCTAssertEqual(found(page("B-MW 1234"), vehicle: true), ["plate:B-MW 1234"])
        XCTAssertEqual(found(page("TOYOTA", "HYBRID", "TAXI"), vehicle: true), [])
    }

    func testIndianAddress() {
        XCTAssertEqual(found(page("Flat No 12, Shanti Vihar")), ["address:Flat No 12, Shanti Vihar"])
        XCTAssertEqual(found(page("Beach Road")), [], "A street without a number says little")
    }

    func testPeopleInTheBackground() {
        XCTAssertEqual(ShareCheck.background(heights: [0.3, 0.28, 0.05, 0.1]), [2, 3])
        XCTAssertEqual(ShareCheck.background(heights: [0.1, 0.09, 0.08]), [], "A group photo: everybody belongs in it")
        XCTAssertEqual(ShareCheck.background(heights: []), [])
    }

    func testAFaceFoundTwiceCountsOnce() {
        let whole = CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.2), again = CGRect(x: 0.41, y: 0.21, width: 0.19, height: 0.19), other = CGRect(x: 0.1, y: 0.1, width: 0.05, height: 0.05)
        XCTAssertEqual(ShareCheck.distinct([other, again, whole]), [whole, other])
    }

    func testTitles() {
        XCTAssertEqual(ShareCheck.Kind.face.title(count: 1), "1 face")
        XCTAssertEqual(ShareCheck.Kind.bystander.title(count: 3), "3 people in the background")
        XCTAssertFalse(ShareCheck.Kind.face.isCoveredAtFirst)
        XCTAssertTrue(ShareCheck.Kind.card.isCoveredAtFirst)
    }
}

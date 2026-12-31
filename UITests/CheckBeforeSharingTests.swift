import XCTest

/// Check Before Sharing on the App Review demo library. Its photos are only in the cloud, so Lelvo doesn't read them:
/// covering by hand and sharing the copy are tested here, the rules in LelvoCore (`ShareCheckTests`).
final class CheckBeforeSharingTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestReset"]
        app.resetAuthorizationStatus(for: .photos)
        app.launch()
    }

    private var grid: XCUIElement { app.collectionViews["galleryGrid"] }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The reviewer sign-in from `DemoModeTests`.
    private func openDemoLibrary() {
        app.passIntro()
        let phone = app.textFields["Phone number"]
        XCTAssertTrue(phone.waitForExistence(timeout: 15))
        let dial = app.textFields["Country code"]
        dial.waitUntilHittable()
        dial.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 3) { dial.tap() }
        dial.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "1")
        phone.tap()
        phone.typeText("5550100199")
        app.buttons["Continue"].tap()
        let code = app.textFields["Login code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap(); code.typeText("24680")
        let allow = app.buttons["Allow Access"]
        let begin = app.buttons["Start using Lelvo"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10) || begin.exists)
        if allow.exists {
            allow.tap()
            let dontAllow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Don’t Allow"]
            if dontAllow.waitForExistence(timeout: 5) { dontAllow.tap() }
        }
        XCTAssertTrue(begin.waitForExistence(timeout: 10))
        begin.tap()
        XCTAssertTrue(grid.cells.firstMatch.waitForExistence(timeout: 15), "The demo library opens")
    }

    func testCoveringByHandAndSharing() {
        openDemoLibrary()
        grid.cells.element(boundBy: 3).tap()
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let check = app.buttons["Check Before Sharing"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()
        let bar = app.navigationBars["Check Before Sharing"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        let share = bar.buttons["Share"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: share)
        wait(for: [ready], timeout: 40)
        screenshot("check-open")

        // Drag over a part of the photo: it's covered, and one tap shows it again.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.35)).press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)))
        let place = app.buttons["place you marked"].firstMatch
        let marked = app.buttons["1 place you marked"].firstMatch
        XCTAssertTrue(marked.waitForExistence(timeout: 10) || place.exists, "What was dragged over is covered")
        screenshot("check-covered")
        app.buttons["Block"].tap()
        screenshot("check-block")
        share.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 20), "Share opens the share sheet with the copy")
        screenshot("check-share")
    }
}

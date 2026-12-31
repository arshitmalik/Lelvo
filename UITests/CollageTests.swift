import XCTest

/// Making a collage on the App Review demo library, from a selection and from a memory.
final class CollageTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestReset"]
        app.resetAuthorizationStatus(for: .photos)
        app.launch()
    }

    private var grid: XCUIElement { app.collectionViews["galleryGrid"] }
    private var save: XCUIElement { app.navigationBars["Collage"].buttons["Save"] }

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

    private func waitForCollage(_ note: String) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: save)
        wait(for: [ready], timeout: 40)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo 1 of")).firstMatch.exists, note)
    }

    func testCollageFromASelection() {
        openDemoLibrary()
        app.buttons["Select"].tap()
        for i in 1...6 { grid.cells.element(boundBy: i).tap() }
        app.buttons["More"].tap()
        let make = app.buttons["Make Collage"]
        XCTAssertTrue(make.waitForExistence(timeout: 5), "Two photos or more can become a collage")
        make.tap()
        waitForCollage("The collage arrives finished")
        screenshot("collage-tiles")

        app.buttons["Prints"].tap()
        waitForCollage("Prints")
        screenshot("collage-prints")

        app.buttons["Story"].tap()
        app.buttons["Shuffle"].tap()
        app.buttons["Dark background"].tap()
        waitForCollage("Shuffle, shape and background")
        screenshot("collage-story-dark")

        // One photo out: five stay.
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND value == %@", "Photo 6 of 6", "In the collage")).firstMatch
        if !last.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        XCTAssertTrue(app.staticTexts["6 of 6 photos"].exists)
        last.tap()
        XCTAssertTrue(app.staticTexts["5 of 6 photos"].waitForExistence(timeout: 10))
        waitForCollage("Five photos")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), "Cancel closes the collage")
    }

    func testCollageFromAMemory() {
        openDemoLibrary()
        app.buttons["Collections"].firstMatch.tap()
        let memory = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Recent Highlights,")).firstMatch
        XCTAssertTrue(memory.waitForExistence(timeout: 15), "The sample library has memories")
        memory.tap()
        let make = app.buttons["Make Collage"]
        XCTAssertTrue(make.waitForExistence(timeout: 10))
        make.tap()
        waitForCollage("A memory becomes a collage by itself")
        screenshot("collage-memory")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Make Collage"].waitForExistence(timeout: 10), "The memory goes on")
    }
}

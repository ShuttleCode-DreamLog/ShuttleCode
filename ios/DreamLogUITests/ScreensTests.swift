import XCTest

// Walks the Skeletal screens against the configured server and keeps a screenshot of each in the test result.
// It adds invented sample dreams and one life note once, so summary, analysis and patterns have something to show.
// The UI test target has no default MainActor isolation, and XCUIApplication and its elements are main-actor only.
@MainActor
final class ScreensTests: XCTestCase {
    let samples = [
        ("Rainy bridge", "I waited beside an old stone bridge in the rain, holding my presentation notes, and felt anxious that nobody came."),
        ("Blue bridge", "I crossed a blue bridge over a quiet river. I felt worried at first, then relieved when I reached the other side."),
        ("Night bridge", "At night I stood on a narrow bridge above a dark river and practised my presentation out loud until I felt calm.")
    ]
    func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    func refresh(_ app: XCUIApplication) {
        let top = app.scrollViews.firstMatch
        top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 0.1, thenDragTo: top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 15))
    }
    func testSkeletalScreens() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launch()
        let acknowledge = app.buttons["I acknowledge this notice"]
        if app.staticTexts["Privacy notice"].waitForExistence(timeout: 5) {
            for _ in 0..<5 where !(acknowledge.exists && acknowledge.isHittable) { app.swipeUp() }
            acknowledge.tap()
        }
        app.signUpIfAsked()
        XCTAssertTrue(app.staticTexts["recordDream"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 15))
        snapshot(app, "S00 Home")
        var seeded = false
        app.buttons["tab_notes"].tap()
        let note = "Crossing the old bridge on my way to the presentation tomorrow."
        if !app.staticTexts[note].waitForExistence(timeout: 5) {
            app.buttons["addNote"].tap()
            let field = app.textViews["noteText"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap(); field.typeText(note)
            app.buttons["saveNote"].tap()
            XCTAssertTrue(app.staticTexts[note].waitForExistence(timeout: 10))
            app.buttons["Done"].tap()
            seeded = true
        }
        XCTAssertTrue(app.staticTexts[note].waitForExistence(timeout: 10))
        snapshot(app, "S07 Life Notes")
        app.buttons["tab_journal"].tap()
        for (title, text) in samples where !app.staticTexts[title].waitForExistence(timeout: 3) {
            app.buttons["tab_add"].tap()
            let titleField = app.textFields["dreamTitle"]
            XCTAssertTrue(titleField.waitForExistence(timeout: 5))
            titleField.tap(); titleField.typeText(title)
            let body = app.textViews["journalText"]
            body.tap(); body.typeText(text)
            app.buttons["saveDream"].tap()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 15))
            seeded = true
        }
        // The server's worker summarizes, analyzes, indexes and matches each dream in the background.
        if seeded { XCTAssertTrue(app.staticTexts["Synced · Summary on its way"].firstMatch.waitForNonExistence(timeout: 180)) }
        refresh(app)
        snapshot(app, "S01 Journal")
        app.buttons["Filter"].tap()
        XCTAssertTrue(app.staticTexts["Filter dreams"].waitForExistence(timeout: 3))
        snapshot(app, "S01 Journal filters")
        app.buttons["Cancel"].tap()

        app.staticTexts["Night bridge"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit Dream"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 15))
        snapshot(app, "S03 Dream Detail 1")
        for page in 2...4 {
            app.swipeUp()
            snapshot(app, "S03 Dream Detail \(page)")
        }
        app.buttons["Back"].firstMatch.tap()

        app.buttons["tab_patterns"].tap()
        XCTAssertTrue(app.buttons["List"].waitForExistence(timeout: 10))
        refresh(app)
        snapshot(app, "S10 Garden")
        app.buttons["List"].tap()
        let card = app.buttons["patternCard"].firstMatch
        let found = card.waitForExistence(timeout: 5)
        snapshot(app, "S06 Patterns")
        if found {
            card.tap()
            XCTAssertTrue(app.buttons["Split"].waitForExistence(timeout: 5))
            snapshot(app, "S06 Pattern")
            app.buttons["Split"].tap()
            XCTAssertTrue(app.staticTexts["Split pattern"].waitForExistence(timeout: 5))
            snapshot(app, "S06 Split pattern")
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["Split pattern"].waitForNonExistence(timeout: 5))
            app.buttons["Back"].firstMatch.tap()
        }

        app.buttons["tab_settings"].tap()
        XCTAssertTrue(app.staticTexts["Make space your way."].waitForExistence(timeout: 5))
        snapshot(app, "S08 Settings")
        app.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["recordDream"].waitForExistence(timeout: 5))
    }
}

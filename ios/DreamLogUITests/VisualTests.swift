import XCTest

@MainActor
final class VisualTests: XCTestCase {
    // A real provider/API smoke run saves this invented fixture first; ordinary UI runs do not buy images.
    func testSavedCreativeImageSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let acknowledge = app.buttons["I acknowledge this notice"]
        if app.staticTexts["Privacy notice"].waitForExistence(timeout: 3) {
            for _ in 0..<8 where !(acknowledge.exists && acknowledge.isHittable) { app.swipeUp() }
            acknowledge.tap()
        }
        app.signUpIfAsked()
        XCTAssertTrue(app.buttons["tab_journal"].waitForExistence(timeout: 15))
        app.buttons["tab_journal"].tap()
        let title = app.staticTexts["[Visual test] Paper boat under the moon"].firstMatch
        guard title.waitForExistence(timeout: 10) else { throw XCTSkip("Run the local image API smoke fixture first.") }
        title.tap()
        let scene = app.descendants(matching: .any)["visualScene"].firstMatch
        XCTAssertTrue(scene.waitForExistence(timeout: 10))
        XCTAssertTrue((scene.value as? String)?.hasPrefix("A white paper boat") == true)
        XCTAssertTrue(app.buttons["generateVisual"].isEnabled)
        for _ in 0..<8 {
            if scene.frame.minY > 160 && scene.frame.maxY < app.frame.maxY - 150 { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scene.frame.minY < 160 ? 0.85 : 0.45))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        let originalScene = try XCTUnwrap(scene.value as? String)
        scene.tap()
        scene.typeText("blue")
        let editedScene = try XCTUnwrap(scene.value as? String)
        XCTAssertEqual(editedScene.count, originalScene.count + 4)
        XCTAssertTrue(app.buttons["generateVisual"].isEnabled)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertEqual(scene.value as? String, editedScene)
        let image = app.images.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visualImage-")).firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 20))
        for _ in 0..<8 {
            if image.frame.maxY < app.frame.maxY - 100 { break }
            app.swipeUp()
        }
        XCTAssertTrue(image.isHittable)
        XCTAssertLessThan(image.frame.maxY, app.frame.maxY - 100)
        XCTAssertTrue(app.staticTexts["AI-generated · Creative interpretation"].exists)
        let setPreview = app.buttons["setDreamPreview"]
        XCTAssertTrue(setPreview.waitForExistence(timeout: 5))
        setPreview.tap()
        XCTAssertTrue(app.staticTexts["This image is the dream preview"].waitForExistence(timeout: 10))
        let first = XCTAttachment(screenshot: app.screenshot())
        first.name = "Saved creative interpretation"; first.lifetime = .keepAlways; add(first)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["tab_journal"].waitForExistence(timeout: 15))
        app.buttons["tab_journal"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10)); title.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 20))
        for _ in 0..<8 {
            if image.frame.maxY < app.frame.maxY - 100 { break }
            app.swipeUp()
        }
        XCTAssertTrue(image.isHittable)
        XCTAssertLessThan(image.frame.maxY, app.frame.maxY - 100)
        let reopened = XCTAttachment(screenshot: app.screenshot())
        reopened.name = "Image after relaunch"; reopened.lifetime = .keepAlways; add(reopened)
    }
}

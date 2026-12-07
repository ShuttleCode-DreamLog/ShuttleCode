import XCTest

// The UI test target has no default MainActor isolation, and XCUIApplication and its elements are main-actor only.
@MainActor
final class TagLibraryTests: XCTestCase {
    func testOverlayCreatesSelectsRenamesAndDeletesTags() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let acknowledge = app.buttons["I acknowledge this notice"]
        if app.staticTexts["Privacy notice"].waitForExistence(timeout: 3) {
            for _ in 0..<5 where !acknowledge.isHittable { app.swipeUp() }
            acknowledge.tap()
        }
        app.signUpIfAsked()
        XCTAssertTrue(app.buttons["tab_journal"].waitForExistence(timeout: 10))
        app.buttons["tab_journal"].tap()
        app.buttons["tab_add"].tap()
        let addTag = app.buttons["addTag"]
        for _ in 0..<4 where !addTag.isHittable { app.swipeUp() }
        XCTAssertTrue(addTag.waitForExistence(timeout: 5))
        addTag.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: app.buttons["tagLibraryDone"])
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        app.buttons["Suggested tags"].tap()
        let suggestion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "suggestedTag_")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
        let suggestionID = suggestion.identifier
        suggestion.tap()
        let suggestedName = String(suggestionID.dropFirst("suggestedTag_".count))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons[suggestionID].exists)
        let suggestionsScreenshot = XCTAttachment(screenshot: app.screenshot())
        suggestionsScreenshot.name = "Suggested tags page"
        suggestionsScreenshot.lifetime = .keepAlways
        add(suggestionsScreenshot)
        app.buttons[suggestionID].tap()
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons[suggestionID].waitForNonExistence(timeout: 5))
        app.buttons["My tags"].tap()
        let suggested = app.buttons["libraryTag_\(suggestedName)"]
        for _ in 0..<25 where !suggested.isHittable { app.scrollViews["tagLibraryList"].swipeUp() }
        XCTAssertTrue(suggested.isSelected)
        app.buttons["Manage \(suggestedName)"].tap()
        app.buttons["Delete from tag library"].tap()
        app.buttons["Delete tag"].tap()
        XCTAssertTrue(suggested.waitForNonExistence(timeout: 5))
        let another = app.buttons["addAnotherTag"]
        let suffix = String(UUID().uuidString.prefix(5))
        let names = ["Ocean", "Calm", "Travel"].map { "\($0) \(suffix)" }
        for name in names {
            for _ in 0..<25 where !another.isHittable { app.scrollViews["tagLibraryList"].swipeUp() }
            another.tap()
            let field = app.alerts.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            field.typeText(name)
            app.alerts.buttons["Save"].tap()
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5))
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Tag library overlay"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["tagLibraryDone"].tap()
        XCTAssertTrue(app.buttons[names[0]].waitForExistence(timeout: 5))
        addTag.tap()
        for _ in 0..<25 where !app.buttons["Manage \(names[0])"].isHittable { app.scrollViews["tagLibraryList"].swipeUp() }
        XCTAssertTrue(app.buttons[names[0]].waitForExistence(timeout: 5))
        app.buttons["Manage \(names[0])"].tap()
        app.buttons["Rename"].tap()
        let renamed = names[0] + " edited"
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        // The alert's field is focused already; a tap on a focused field opens the edit menu, which then swallows the tap on Save.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: names[0].count) + renamed)
        // A Save tapped while the typed text is still settling in the alert is lost; the tap waits for the field to hold the name.
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", renamed), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 5), .completed)
        let save = app.alerts.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 3) && save.isHittable)
        save.tap()
        XCTAssertTrue(app.buttons[renamed].waitForExistence(timeout: 5))
        for name in [renamed, names[1], names[2]] {
            app.buttons["Manage \(name)"].tap()
            app.buttons["Delete from tag library"].tap()
            app.buttons["Delete tag"].tap()
            XCTAssertTrue(app.buttons[name].waitForNonExistence(timeout: 5))
        }
        app.buttons["tagLibraryDone"].tap()
        // An empty draft is discarded without creating a server dream or scheduling AI.
        app.buttons["cancelJournal"].tap()
    }
}


extension TagLibraryTests {
    func testRegenerateSuggestionsDialogCanBeCanceled() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let acknowledge = app.buttons["I acknowledge this notice"]
        if app.staticTexts["Privacy notice"].waitForExistence(timeout: 3) {
            for _ in 0..<5 where !acknowledge.isHittable { app.swipeUp() }
            acknowledge.tap()
        }
        app.signUpIfAsked()
        XCTAssertTrue(app.buttons["tab_journal"].waitForExistence(timeout: 10))
        app.buttons["tab_journal"].tap()
        app.buttons["tab_add"].tap()
        let addTag = app.buttons["addTag"]
        for _ in 0..<4 where !addTag.isHittable { app.swipeUp() }
        addTag.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: app.buttons["tagLibraryDone"])
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        app.buttons["Suggested tags"].tap()
        let regenerate = app.buttons["regenerateTagSuggestions"]
        XCTAssertTrue(regenerate.waitForExistence(timeout: 5))
        let suggestions = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "suggestedTag_"))
        let previous = suggestions.allElementsBoundByIndex.map(\.identifier)
        regenerate.tap()
        XCTAssertTrue(app.alerts["Regenerate suggested tags"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.alerts.buttons.matching(identifier: "confirmTagRegeneration").firstMatch.isEnabled)
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(suggestions.allElementsBoundByIndex.map(\.identifier), previous)
        regenerate.tap()
        app.alerts.textFields.firstMatch.typeText("Suggest English place tags, one or two words each.")
        let dialog = XCTAttachment(screenshot: app.screenshot())
        dialog.name = "Regenerate suggested tags dialog"
        dialog.lifetime = .keepAlways
        add(dialog)
        XCTAssertTrue(app.alerts.buttons.matching(identifier: "confirmTagRegeneration").firstMatch.isEnabled)
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(suggestions.allElementsBoundByIndex.map(\.identifier), previous)
        app.buttons["tagLibraryCancel"].tap()
        app.buttons["cancelJournal"].tap()
    }
}

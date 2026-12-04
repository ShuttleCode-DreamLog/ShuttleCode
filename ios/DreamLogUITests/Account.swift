import XCTest

extension XCUIApplication {
    // A phone without an account shows sign-in after the notice; each run makes a fresh account so runs never share a journal.
    // The fields are filled in Sign in mode and only then switched to Create account: the simulator's strong-password AutoFill
    // takes over a new-password field and drops typed text, while the switch keeps what was typed.
    @MainActor func signUpIfAsked() {
        guard textFields["email"].waitForExistence(timeout: 3) else { return }
        if buttons["switchAccountMode"].label == "I already have an account" { buttons["switchAccountMode"].tap() }
        textFields["email"].tap()
        textFields["email"].typeText("ui-\(UUID().uuidString.lowercased())@example.com")
        secureTextFields["password"].tap()
        secureTextFields["password"].typeText("ui test password")
        buttons["switchAccountMode"].tap()
        buttons["submitAccount"].tap()
        // iOS offers to save the new password over the app; left open, it swallows the test's next tap.
        if buttons["Not Now"].waitForExistence(timeout: 3) { buttons["Not Now"].tap() }
    }
}

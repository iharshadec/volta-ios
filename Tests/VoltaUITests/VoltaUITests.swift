import XCTest

/// Drives the real app against the recorded demo MG server (no MG account needed) and saves screenshots of every
/// screen. Screenshots go to $SCREENSHOT_DIR when set (CI publishes them), and are attached to the test results.
final class VoltaUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: Helpers

    private func launch(
        _ scenario: String,
        signedIn: Bool = false,
        throttled: Bool = false,
        largeText: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["VOLTA_UITEST_SCENARIO"] = scenario
        if signedIn { app.launchEnvironment["VOLTA_UITEST_SIGNED_IN"] = "1" }
        if throttled { app.launchEnvironment["VOLTA_UITEST_THROTTLED"] = "1" }
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SCREENSHOT_DIR"], !dir.isEmpty else { return }
        let device = (env["SIMULATOR_DEVICE_NAME"] ?? "device")
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)__\(name).png"))
    }

    /// Taps until the field has keyboard focus (the first tap can land before the field is ready), then types.
    private func type(_ text: String, into field: XCUIElement) {
        for _ in 0..<5 {
            field.tap()
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { break }
            usleep(500_000)
        }
        field.typeText(text)
    }

    private func signIn(_ app: XCUIApplication, password: String = "secret-pass") {
        let phone = app.textFields["signin.phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10), "sign-in screen did not appear")
        type("9876543210", into: phone)
        type(password, into: app.secureTextFields["signin.password"])
        app.buttons["signin.continue"].tap()
    }

    /// iOS offers to save the password to the Passwords app after a sign-in; the tests decline.
    private func dismissSavePasswordPrompt(_ app: XCUIApplication) {
        for candidate in [app.buttons["Not Now"], XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]] {
            if candidate.waitForExistence(timeout: 4) {
                candidate.tap()
                return
            }
        }
    }

    private func waitForDashboard(_ app: XCUIApplication) {
        let soc = app.staticTexts["dashboard.soc"]
        XCTAssertTrue(soc.waitForExistence(timeout: 40), "dashboard did not show a battery reading")
        dismissSavePasswordPrompt(app)
        let deadline = Date().addingTimeInterval(40)
        while soc.label.contains("–"), Date() < deadline { usleep(300_000) }
        XCTAssertEqual(soc.label, "59 %")
    }

    // MARK: Tests

    func test01SignInValidation() {
        let app = launch("success")
        let phone = app.textFields["signin.phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["VOLTA"].exists)
        shot("01-signin")

        let continueButton = app.buttons["signin.continue"]
        XCTAssertFalse(continueButton.isEnabled, "Continue must wait for a phone number and password")

        // Only digits are kept, at most 10.
        type("98765432109", into: phone)
        XCTAssertEqual(phone.value as? String, "9876543210")
        XCTAssertFalse(continueButton.isEnabled, "Continue must wait for a password")

        let pass = app.secureTextFields["signin.password"]
        type("12345", into: pass)
        XCTAssertFalse(continueButton.isEnabled, "Passwords under 6 characters are refused")
        pass.typeText("6")
        XCTAssertTrue(continueButton.isEnabled)
        // Screenshots don't show the contents of password fields; check the 6 hidden characters are there.
        XCTAssertEqual((pass.value as? String)?.count, 6)
        shot("02-signin-filled")
    }

    func test02SignInShowsDashboard() {
        let app = launch("success")
        signIn(app)
        waitForDashboard(app)
        XCTAssertEqual(app.staticTexts["dashboard.range"].label, "187")
        XCTAssertTrue(app.staticTexts["Windsor Pro"].exists)
        sleep(1)
        shot("03-dashboard")
        app.swipeUp()
        sleep(1)
        shot("04-dashboard-status")
        XCTAssertTrue(app.staticTexts["Locked"].exists)
    }

    func test03WrongPasswordIsNotRetried() {
        let app = launch("wrongPassword")
        signIn(app)
        XCTAssertTrue(app.staticTexts["MG rejected the sign-in"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Incorrect mobile number or password."].exists)
        XCTAssertTrue(app.buttons["signin.continue"].label.contains("Try again"))
        let leftover = (app.secureTextFields["signin.password"].value as? String) ?? ""
        XCTAssertFalse(leftover.contains("•"), "the rejected password must be cleared, found \(leftover)")
        shot("05-signin-rejected")
    }

    func test04MultiFactorExplained() {
        let app = launch("mfa")
        signIn(app)
        XCTAssertTrue(app.staticTexts["Multi-factor login is on"].waitForExistence(timeout: 15))
        shot("06-signin-mfa")
    }

    func test05Offline() {
        let app = launch("offline")
        signIn(app)
        XCTAssertTrue(app.staticTexts["Can't reach MG"].waitForExistence(timeout: 20))
        shot("07-signin-offline")
    }

    func test06ConnectionLostAndKeepShowing() {
        // Signed in before, but MG now rejects the saved password.
        let app = launch("wrongPassword", signedIn: true)
        XCTAssertTrue(app.staticTexts["Car connection lost"].waitForExistence(timeout: 20))
        shot("08-connection-lost")
        app.buttons["Keep showing saved readings"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        shot("09-dashboard-after-lost")
    }

    func test07Throttled() {
        let app = launch("success", signedIn: true, throttled: true)
        XCTAssertTrue(app.staticTexts["Signed in too often this hour"].waitForExistence(timeout: 20))
        shot("10-throttled")
    }

    func test08SettingsAndSignOut() {
        let app = launch("success")
        signIn(app)
        waitForDashboard(app)
        let gear = app.buttons["Settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["+91 98765 •••10"].waitForExistence(timeout: 5))
        shot("11-settings")
        app.buttons["Sign out"].firstMatch.tap()
        let confirm = app.sheets.buttons["Sign out"].firstMatch
        if confirm.waitForExistence(timeout: 3) {
            confirm.tap()
        } else {
            app.buttons.matching(identifier: "Sign out").element(boundBy: 1).tap()
        }
        XCTAssertTrue(app.textFields["signin.phone"].waitForExistence(timeout: 10), "sign-out must return to sign-in")
    }

    func test09LargeText() {
        let app = launch("success", largeText: true)
        XCTAssertTrue(app.textFields["signin.phone"].waitForExistence(timeout: 10))
        shot("12-signin-large-text")
        signIn(app)
        waitForDashboard(app)
        sleep(1)
        shot("13-dashboard-large-text")
        app.swipeUp()
        sleep(1)
        shot("14-dashboard-status-large-text")
    }
}

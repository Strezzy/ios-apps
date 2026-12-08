import XCTest

final class PixliUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testCameraSwipeNavigationAndOneTimeViewing() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["pixli.camera.shutter"].waitForExistence(timeout: 15))
        capture("Pixli-Camera")

        // Literal finger directions requested: left opens Chats, right opens Stories.
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Chats"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pixli.pixel.'")).firstMatch.waitForExistence(timeout: 5))
        capture("Pixli-Chats")

        let newPixel = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pixli.pixel.' AND label CONTAINS 'New Pixel'")).firstMatch
        XCTAssertTrue(newPixel.exists)
        newPixel.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.close"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["pixli.viewer.download"].exists)
        capture("Pixli-Viewer")
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(app.staticTexts["Opened · gone"].waitForExistence(timeout: 5))

        app.buttons["pixli.tab.camera"].tap()
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["Stories"].firstMatch.waitForExistence(timeout: 5))
        capture("Pixli-Stories")
        app.terminate()
    }

    func testPermanentPixelKeepsDownloadAndCanReopen() {
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing"]; app.launch()
        XCTAssertTrue(app.buttons["pixli.tab.chats"].waitForExistence(timeout: 15))
        app.buttons["pixli.tab.chats"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pixli.pixel.' AND label CONTAINS 'Saved Pixel'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5)); saved.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.download"].waitForExistence(timeout: 5))
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 5)); saved.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.download"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testProfileSettingsCanBeEdited() {
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing"]; app.launch()
        XCTAssertTrue(app.buttons["pixli.settings"].waitForExistence(timeout: 15))
        app.buttons["pixli.settings"].tap()
        XCTAssertTrue(app.textFields["pixli.profile.name"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Internet mailbox"].exists)
        XCTAssertTrue(app.switches["Nearby sharing"].exists)
        app.terminate()
    }

    private func capture(_ name: String) {
        let ready = expectation(description: "Settled screen")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ready.fulfill() }
        wait(for: [ready], timeout: 2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

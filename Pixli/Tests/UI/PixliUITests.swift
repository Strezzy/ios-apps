import XCTest

final class PixliUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testCameraSwipeNavigationAndOneTimeViewing() {
        let app = launch()
        assertControlsWithinScreen([app.buttons["pixli.settings"], app.buttons["Add a friend"],
                                    app.buttons["Toggle flash"], app.buttons["pixli.camera.flip"]], in: app)
        capture("Pixli-Camera")

        // Literal finger directions: left opens Chats, right opens Stories.
        app.swipeLeft()
        XCTAssertTrue(app.buttons["pixli.thread.self"].waitForExistence(timeout: 5))
        capture("Pixli-Chats")
        app.buttons["pixli.thread.self"].tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
        capture("Pixli-MyChat")

        let newPixel = pixelButtons(app, containing: "New Pixel").firstMatch
        XCTAssertTrue(newPixel.waitForExistence(timeout: 5))
        let identifier = newPixel.identifier
        newPixel.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.close"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["pixli.viewer.download"].exists)
        capture("Pixli-Viewer")
        app.buttons["pixli.viewer.close"].tap()
        let consumed = app.buttons[identifier]
        XCTAssertTrue(waitForLabel(consumed, containing: "Opened · gone", timeout: 5))
        XCTAssertFalse(consumed.isEnabled)

        app.buttons["pixli.chat.back"].tap()
        selectTab("Camera", in: app)
        app.swipeRight()
        XCTAssertTrue(storyAuthors(app).firstMatch.waitForExistence(timeout: 5))
        capture("Pixli-Stories")
        app.terminate()
    }

    func testPermanentPixelKeepsDownloadAndCanReopen() {
        let app = launch()
        openMyChat(app)
        let saved = pixelButtons(app, containing: "Saved Pixel").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        let identifier = saved.identifier
        saved.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.download"].waitForExistence(timeout: 5))
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[identifier].isEnabled)
        app.buttons[identifier].tap()
        XCTAssertTrue(app.buttons["pixli.viewer.download"].waitForExistence(timeout: 5))
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testSelfConversationSendsTextAndMediaAndRetainsDraft() {
        let app = launch()
        openMyChat(app)
        let input = chatInput(app)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("A real message to myself")
        app.buttons["pixli.chat.send"].tap()

        let textPixel = pixelButtons(app, containing: "Text Pixel").firstMatch
        XCTAssertTrue(textPixel.waitForExistence(timeout: 5))
        let textIdentifier = textPixel.identifier
        textPixel.tap()
        XCTAssertTrue(app.staticTexts["A real message to myself"].waitForExistence(timeout: 5))
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(waitForLabel(app.buttons[textIdentifier], containing: "Opened · gone", timeout: 5))

        let draft = "Keep this draft while I take a photo"
        let sameInput = chatInput(app)
        sameInput.tap()
        sameInput.typeText(draft)
        app.buttons["pixli.chat.camera"].tap()
        XCTAssertTrue(app.buttons["pixli.camera.shutter"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Photo"].exists)
        XCTAssertFalse(app.buttons["Video"].exists)
        app.buttons["pixli.camera.shutter"].tap()

        XCTAssertTrue(app.buttons["pixli.send.confirm"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.sheets.firstMatch.exists, "Captured media must stay in the camera's inline composer.")
        XCTAssertTrue(app.buttons["pixli.destination.pixel"].exists)
        XCTAssertTrue(app.buttons["pixli.destination.story"].exists)
        XCTAssertTrue(app.buttons["pixli.recipient.self"].exists)
        XCTAssertTrue(app.buttons["pixli.destination.pixel"].isSelected)
        XCTAssertTrue(app.buttons["pixli.recipient.self"].isSelected, "The camera opened from My chat must keep that recipient selected.")
        XCTAssertTrue(app.buttons["pixli.send.confirm"].isEnabled)
        assertControlsWithinScreen([app.buttons["pixli.composer.close"], app.buttons["pixli.duration"],
                                    app.buttons["pixli.send.confirm"]], in: app)
        app.buttons["pixli.duration"].tap()
        XCTAssertTrue(element("pixli.duration.wheel", in: app).waitForExistence(timeout: 5))
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.exists)
        wheel.adjust(toPickerWheelValue: "10 seconds")
        app.buttons["pixli.duration.done"].tap()
        capture("Pixli-Composer")
        app.buttons["pixli.send.confirm"].tap()

        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5), "Sending should return to the same conversation.")
        XCTAssertTrue(element("pixli.conversation.self", in: app).exists)
        XCTAssertFalse(app.tabBars.firstMatch.isHittable, "The conversation should keep the system tab bar hidden.")
        XCTAssertEqual(chatInput(app).value as? String, draft)
        let media = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                                     "pixli.pixel.", "Photo Pixel", "New Pixel", "10s"))
        XCTAssertTrue(media.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(media.count, 1, "The captured Pixel must keep the selected ten-second lifetime.")
        let newest = media.firstMatch
        let capturedIdentifier = newest.identifier
        newest.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.close"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pixli.viewer.download"].exists)
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForLabel(app.buttons[capturedIdentifier], containing: "Opened · gone", timeout: 5))
        app.terminate()
    }

    func testStoriesGroupByAuthorNavigateAndAutoplay() {
        let app = launch()
        selectTab("Stories", in: app)
        let authors = storyAuthors(app)
        XCTAssertTrue(authors.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(authors.count, 1, "The three fixture posts should share one author bubble.")
        XCTAssertTrue(authors.firstMatch.label.contains("3 posts"))
        authors.firstMatch.tap()
        let position = app.staticTexts["pixli.story.position"]
        XCTAssertTrue(waitForExactLabel(position, "1 / 3", timeout: 5))
        XCTAssertTrue(element("pixli.story.media", in: app).waitForExistence(timeout: 5))
        capture("Pixli-StoryViewer")

        app.buttons["pixli.story.next"].tap()
        XCTAssertTrue(waitForExactLabel(position, "2 / 3", timeout: 3))
        app.buttons["pixli.story.previous"].tap()
        XCTAssertTrue(waitForExactLabel(position, "1 / 3", timeout: 3))
        // This is a real five-second photo deadline, not a test-only auto-advance.
        XCTAssertTrue(waitForExactLabel(position, "2 / 3", timeout: 8))
        app.buttons["pixli.story.next"].tap()
        XCTAssertTrue(waitForExactLabel(position, "3 / 3", timeout: 3))
        app.buttons["pixli.story.next"].tap()
        XCTAssertTrue(waitForDisappearance(app.buttons["pixli.story.close"], timeout: 5))
        XCTAssertTrue(authors.firstMatch.waitForExistence(timeout: 5))

        // Replaying a Story remains possible within its 24-hour lifetime.
        authors.firstMatch.tap()
        XCTAssertTrue(waitForExactLabel(position, "1 / 3", timeout: 5))
        app.buttons["pixli.story.delete"].tap()
        let deletion = app.alerts["Delete this story post?"]
        XCTAssertTrue(deletion.waitForExistence(timeout: 5))
        deletion.buttons["Cancel"].tap()
        XCTAssertTrue(waitForDisappearance(deletion, timeout: 5))
        XCTAssertTrue(waitForExactLabel(position, "1 / 3", timeout: 5), "Cancelling deletion must keep the current post.")

        app.buttons["pixli.story.delete"].tap()
        XCTAssertTrue(deletion.waitForExistence(timeout: 5))
        deletion.buttons["Delete local copy"].tap()
        XCTAssertTrue(waitForExactLabel(position, "2 / 3", timeout: 5), "Deleting the first post must advance exactly once.")
        app.buttons["pixli.story.close"].tap()
        XCTAssertTrue(authors.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(authors.firstMatch.label.contains("2 posts"), "The deleted post must be removed from the author's story.")

        // A later visit to the camera must receive the current Story destination.
        app.buttons["Create a story"].tap()
        XCTAssertTrue(app.buttons["pixli.camera.shutter"].waitForExistence(timeout: 5))
        app.buttons["pixli.camera.shutter"].tap()
        XCTAssertTrue(app.buttons["pixli.send.confirm"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pixli.destination.story"].isSelected)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        app.buttons["pixli.send.confirm"].tap()
        XCTAssertTrue(authors.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(authors.firstMatch.label.contains("3 posts"))
        app.terminate()
    }

    func testNativeTabBarSupportsPressDragAndDirectSelection() {
        let app = launch()
        let camera = app.tabBars.buttons["Camera"]
        let stories = app.tabBars.buttons["Stories"]
        XCTAssertTrue(camera.waitForExistence(timeout: 5))
        XCTAssertTrue(stories.exists)
        camera.press(forDuration: 0.25, thenDragTo: stories)
        XCTAssertTrue(app.tabBars.firstMatch.exists)
        XCTAssertTrue(storyAuthors(app).firstMatch.waitForExistence(timeout: 5), "Dragging the native tab bar must open Stories.")
        XCTAssertTrue(stories.isSelected, "The native drag must commit selection to the Stories tab.")
        capture("Pixli-NativeTabs")
        // Verify interaction and accessibility after the system's drag gesture.
        // Screenshot review assesses appearance; pixel-level refraction is not asserted.
        selectTab("Chats", in: app)
        XCTAssertTrue(app.buttons["pixli.thread.self"].waitForExistence(timeout: 5))
        selectTab("Camera", in: app)
        XCTAssertTrue(app.buttons["pixli.camera.shutter"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testProfileSettingsCanBeEdited() {
        let app = launch()
        app.buttons["pixli.settings"].tap()
        let name = app.textFields["pixli.profile.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Internet mailbox"].exists)
        XCTAssertTrue(app.switches["Nearby sharing"].exists)
        let old = name.value as? String ?? ""
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + "Pixli Tester")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["pixli.settings"].waitForExistence(timeout: 5))
        app.buttons["pixli.settings"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Pixli Tester")
        app.terminate()
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5), "The previous app host must stop before a new interface session.")
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["pixli.camera.shutter"].waitForExistence(timeout: 15))
        return app
    }
    private func selectTab(_ name: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Expected native \(name) tab.")
        tab.tap()
    }
    private func assertControlsWithinScreen(_ controls: [XCUIElement], in app: XCUIApplication) {
        let screen = app.windows.firstMatch.frame
        for control in controls {
            XCTAssertTrue(control.exists)
            XCTAssertTrue(control.isHittable)
            let frame = control.frame
            XCTAssertGreaterThanOrEqual(frame.minX, screen.minX, "\(control.label) extends past the left edge.")
            XCTAssertLessThanOrEqual(frame.maxX, screen.maxX, "\(control.label) extends past the right edge.")
            XCTAssertGreaterThanOrEqual(frame.minY, screen.minY, "\(control.label) extends past the top edge.")
            XCTAssertLessThanOrEqual(frame.maxY, screen.maxY, "\(control.label) extends past the bottom edge.")
        }
    }
    private func openMyChat(_ app: XCUIApplication) {
        selectTab("Chats", in: app)
        let own = app.buttons["pixli.thread.self"]
        XCTAssertTrue(own.waitForExistence(timeout: 5)); own.tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
    }
    private func chatInput(_ app: XCUIApplication) -> XCUIElement {
        let textView = app.textViews["pixli.chat.input"]
        if textView.waitForExistence(timeout: 1) { return textView }
        return app.textFields["pixli.chat.input"]
    }
    private func pixelButtons(_ app: XCUIApplication, containing text: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "pixli.pixel.", text))
    }
    private func storyAuthors(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pixli.story.author."))
    }
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", value), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
    private func waitForExactLabel(_ element: XCUIElement, _ value: String, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", value), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
    private func capture(_ name: String) {
        let ready = expectation(description: "Settled screen")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ready.fulfill() }
        wait(for: [ready], timeout: 2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

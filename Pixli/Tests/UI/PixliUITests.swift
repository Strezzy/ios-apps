import XCTest

final class PixliUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // XCTest includes simulator launch and automation setup in this budget.
        executionTimeAllowance = 180
    }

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

        // Collect the screenshot only after timed navigation checks are complete;
        // capture overhead must not consume the first post's five-second deadline.
        authors.firstMatch.tap()
        XCTAssertTrue(element("pixli.story.media", in: app).waitForExistence(timeout: 5))
        capture("Pixli-StoryViewer")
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

    func testInboxPillsExposeGridUnreadRingsAndConversationButtons() {
        let app = launch()
        selectTab("Chats", in: app)
        let own = app.buttons["pixli.thread.self"]
        let maya = thread("Maya", in: app)
        let theo = thread("Theo", in: app)
        let jules = thread("Jules", in: app)
        for body in [own, maya, theo, jules] { XCTAssertTrue(body.waitForExistence(timeout: 5)) }
        XCTAssertEqual(threadBodies(app).count, 4)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pixli.thread.avatar.")).count, 4)
        assertControlsWithinScreen([own, maya, theo, jules], in: app)
        XCTAssertLessThan(own.frame.midX, maya.frame.midX)
        XCTAssertEqual(own.frame.midY, maya.frame.midY, accuracy: 6, "The first two pills should share the first grid row.")
        XCTAssertLessThan(theo.frame.midX, jules.frame.midX)
        XCTAssertEqual(theo.frame.midY, jules.frame.midY, accuracy: 6, "The last two pills should share the second grid row.")
        XCTAssertGreaterThan(theo.frame.minY, own.frame.maxY)
        XCTAssertTrue(waitForValue(maya, containing: "1 unread photo", timeout: 5))
        XCTAssertTrue(waitForValue(maya, containing: "1 unread text", timeout: 5))
        XCTAssertTrue(waitForValue(theo, containing: "0 unread photo", timeout: 5))
        XCTAssertTrue(waitForValue(theo, containing: "1 unread text", timeout: 5))
        XCTAssertTrue(waitForValue(jules, containing: "0 unread photo", timeout: 5))
        XCTAssertTrue(waitForValue(jules, containing: "0 unread text", timeout: 5))
        let mayaAvatar = avatar(for: maya, in: app)
        XCTAssertTrue(waitForExactLabel(mayaAvatar, "Open photo from Maya", timeout: 5))
        XCTAssertTrue(waitForValue(mayaAvatar, containing: "Blue ring, new photo or video", timeout: 5))
        capture("Pixli-Inbox-Pills")

        // The pill body opens the conversation even while its avatar has a photo.
        maya.tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pixli.viewer.close"].exists)
        let receivedPhoto = pixelButtons(app, containing: "Photo Pixel").firstMatch
        XCTAssertTrue(receivedPhoto.waitForExistence(timeout: 5))
        XCTAssertTrue(receivedPhoto.label.contains("New Pixel"))
        app.buttons["pixli.chat.back"].tap()
        XCTAssertTrue(waitForHittable(mayaAvatar, timeout: 5))
        app.terminate()
    }

    func testAvatarPhotoOpeningUpdatesUnreadStateAndReturnsToInbox() {
        let app = launch()
        selectTab("Chats", in: app)
        let maya = thread("Maya", in: app)
        let mayaIdentifier = maya.identifier
        let mayaAvatar = avatar(for: maya, in: app)
        XCTAssertTrue(waitForValue(maya, containing: "1 unread photo", timeout: 5))
        XCTAssertTrue(waitForValue(maya, containing: "1 unread text", timeout: 5))
        XCTAssertTrue(waitForExactLabel(mayaAvatar, "Open photo from Maya", timeout: 5))
        XCTAssertTrue(waitForValue(mayaAvatar, containing: "Blue ring, new photo or video", timeout: 5))

        // Keep the prior conversation visit in this regression's navigation history.
        app.buttons[mayaIdentifier].tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
        app.buttons["pixli.chat.back"].tap()
        XCTAssertTrue(waitForHittable(mayaAvatar, timeout: 5))

        // The separate avatar target must return directly to the inbox on close.
        mayaAvatar.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.close"].waitForExistence(timeout: 5))
        assertPhotoShown(in: app, mediaIdentifier: "pixli.viewer.media")
        XCTAssertFalse(app.buttons["pixli.viewer.download"].exists)
        app.buttons["pixli.viewer.close"].tap()
        let viewerClosed = waitForDisappearance(app.buttons["pixli.viewer.close"], timeout: 5)
        if !viewerClosed { captureInboxReturnFailure(in: app) }
        XCTAssertTrue(viewerClosed, "Closing the photo must remove the viewer before restoring the inbox.")
        // Resolve the current native Button by its stable identity after dismissal.
        let returnedMaya = app.buttons[mayaIdentifier]
        let returnedToInbox = waitForHittable(returnedMaya, timeout: 10)
        if !returnedToInbox { captureInboxReturnFailure(in: app) }
        XCTAssertTrue(returnedToInbox, "The inbox's Maya button must be present and hittable after closing the photo.")
        XCTAssertFalse(app.buttons["pixli.chat.back"].exists, "Quick-opening a photo must not enter a conversation underneath it.")
        XCTAssertTrue(waitForValue(returnedMaya, containing: "0 unread photo", timeout: 5))
        XCTAssertTrue(waitForValue(returnedMaya, containing: "1 unread text", timeout: 5))
        XCTAssertTrue(waitForExactLabel(mayaAvatar, "Open chat with Maya", timeout: 5))
        XCTAssertTrue(waitForValue(mayaAvatar, containing: "Yellow ring, new text", timeout: 5))

        // With the photo consumed, the avatar falls back to the chat. Reading the
        // remaining text must clear its separate unread state as well.
        mayaAvatar.tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
        let photos = pixelButtons(app, containing: "Photo Pixel")
        XCTAssertEqual(photos.count, 1, "Maya's fixture conversation contains one photo.")
        let consumed = photos.firstMatch
        XCTAssertTrue(waitForLabel(consumed, containing: "Opened · gone", timeout: 5))
        XCTAssertFalse(consumed.isEnabled)
        let text = pixelButtons(app, containing: "Text Pixel").firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        XCTAssertTrue(app.staticTexts["A little sunshine for your day"].waitForExistence(timeout: 5))
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(app.buttons["pixli.chat.back"].waitForExistence(timeout: 5))
        app.buttons["pixli.chat.back"].tap()
        XCTAssertTrue(waitForValue(app.buttons[mayaIdentifier], containing: "0 unread photo", timeout: 5))
        XCTAssertTrue(waitForValue(app.buttons[mayaIdentifier], containing: "0 unread text", timeout: 5))
        app.terminate()
    }

    func testLongPressPinsChatBeforeMyChatAndUnpinsIt() {
        let app = launch()
        selectTab("Chats", in: app)
        let own = app.buttons["pixli.thread.self"]
        let jules = thread("Jules", in: app)
        XCTAssertTrue(jules.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForVisualOrder(own, before: jules, in: app, timeout: 10))
        XCTAssertFalse((jules.value as? String ?? "").contains("Pinned"))

        jules.press(forDuration: 1)
        let pin = app.buttons["Pin chat"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        pin.tap()
        XCTAssertTrue(waitForDisappearance(pin, timeout: 5))
        XCTAssertTrue(waitForValue(jules, containing: "Pinned", timeout: 5))
        XCTAssertTrue(waitForVisualOrder(jules, before: own, in: app, timeout: 10), "A pinned chat should appear before My chat.")
        capture("Pixli-Pinned-Chats")

        jules.press(forDuration: 1)
        let unpin = app.buttons["Unpin chat"]
        XCTAssertTrue(unpin.waitForExistence(timeout: 5))
        unpin.tap()
        XCTAssertTrue(waitForDisappearance(unpin, timeout: 5))
        let unpinned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND NOT (value CONTAINS %@)", "Pinned"), object: jules)
        XCTAssertEqual(XCTWaiter.wait(for: [unpinned], timeout: 5), .completed)
        XCTAssertTrue(waitForVisualOrder(own, before: jules, in: app, timeout: 10), "Unpinning should restore the regular inbox order.")
        XCTAssertTrue(waitForVisualOrder(thread("Theo", in: app), before: jules, in: app, timeout: 10))
        app.terminate()
    }

    func testLegacyCaptureShieldPreferenceStillShowsPhotoAndStoryImages() {
        let app = launch(additionalArguments: ["-pixli.experimentalCaptureShield", "YES"])
        openMyChat(app)
        let photo = pixelButtons(app, containing: "New Pixel").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        let identifier = photo.identifier
        photo.tap()
        XCTAssertTrue(app.buttons["pixli.viewer.close"].waitForExistence(timeout: 5))
        assertPhotoShown(in: app, mediaIdentifier: "pixli.viewer.media")
        XCTAssertFalse(app.buttons["pixli.viewer.download"].exists)
        assertNoCaptureWarning(in: app)
        app.buttons["pixli.viewer.close"].tap()
        XCTAssertTrue(waitForLabel(app.buttons[identifier], containing: "Opened · gone", timeout: 5))
        XCTAssertFalse(app.buttons[identifier].isEnabled)
        app.buttons["pixli.chat.back"].tap()

        selectTab("Stories", in: app)
        let authors = storyAuthors(app)
        XCTAssertTrue(authors.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(authors.count, 1)
        XCTAssertTrue(authors.firstMatch.label.contains("3 posts"))
        authors.firstMatch.tap()
        XCTAssertTrue(app.buttons["pixli.story.close"].waitForExistence(timeout: 5))
        assertPhotoShown(in: app, mediaIdentifier: "pixli.story.media")
        assertNoCaptureWarning(in: app)
        app.buttons["pixli.story.close"].tap()
        XCTAssertTrue(authors.firstMatch.waitForExistence(timeout: 5))
        app.terminate()
    }

    private func launch(additionalArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"] + additionalArguments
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
    private func threadBodies(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT (identifier BEGINSWITH %@)",
                                        "pixli.thread.", "pixli.thread.avatar."))
    }
    private func thread(_ title: String, in app: XCUIApplication) -> XCUIElement {
        // Discover by the user-facing title once, then keep later queries exact.
        let match = threadBodies(app).matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 5), "Expected the native \(title) conversation button.")
        return app.buttons[match.identifier]
    }
    private func avatar(for thread: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        let id = String(thread.identifier.dropFirst("pixli.thread.".count))
        return app.buttons["pixli.thread.avatar.\(id)"]
    }
    private func storyAuthors(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pixli.story.author."))
    }
    private func assertPhotoShown(in app: XCUIApplication, mediaIdentifier: String, file: StaticString = #filePath, line: UInt = #line) {
        // A wrapper can exist while its renderer is blank. Require the actual
        // Image trait and Photo label; SwiftUI may propagate the outer ID to it.
        let photo = app.images.matching(NSPredicate(format: "label == %@ AND (identifier == %@ OR identifier == %@)",
                                                   "Photo", "pixli.media.photo", mediaIdentifier)).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5), "Expected the decoded photo Image, not just its media container.", file: file, line: line)
        // Story navigation overlays receive touches above this background image.
        XCTAssertGreaterThan(photo.frame.width, 100, file: file, line: line)
        XCTAssertGreaterThan(photo.frame.height, 100, file: file, line: line)
    }
    private func assertNoCaptureWarning(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Nice try")).firstMatch.exists,
                       "Normal viewing must not trigger the removed photo compositor's warning.", file: file, line: line)
        XCTAssertFalse(app.staticTexts["Stop screen sharing or recording to view this Pixel."].exists, file: file, line: line)
        XCTAssertFalse(app.staticTexts["Stop screen sharing or recording to view this story."].exists, file: file, line: line)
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
    private func waitForValue(_ element: XCUIElement, containing value: String, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value CONTAINS %@", value), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
    private func waitForHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
    private func waitForVisualOrder(_ first: XCUIElement, before second: XCUIElement, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        var lastObservation = "No button snapshots were available."
        let predicate = NSPredicate { _, _ in
            // A successful native Button snapshot proves existence and supplies
            // its frame in one read, instead of resolving each attribute again.
            guard let firstSnapshot = try? first.snapshot(),
                  let secondSnapshot = try? second.snapshot(),
                  firstSnapshot.elementType == .button, secondSnapshot.elementType == .button else { return false }
            let a = firstSnapshot.frame, b = secondSnapshot.frame
            let firstHittable = first.isHittable, secondHittable = second.isHittable
            lastObservation = "First: \(firstSnapshot.identifier), frame: \(a), hittable: \(firstHittable)\nSecond: \(secondSnapshot.identifier), frame: \(b), hittable: \(secondHittable)"
            guard firstHittable, secondHittable else { return false }
            if abs(a.midY - b.midY) <= 6 { return a.midX < b.midX }
            return a.midY < b.midY
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        let completed = XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
        if !completed {
            let hierarchy = XCTAttachment(string: lastObservation + "\n\n" + app.debugDescription)
            hierarchy.name = "Chat order accessibility hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Chat order failure"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        return completed
    }
    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
    private func captureInboxReturnFailure(in app: XCUIApplication) {
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Inbox return accessibility hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Inbox return failure"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    private func capture(_ name: String) {
        let ready = expectation(description: "Settled screen")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ready.fulfill() }
        wait(for: [ready], timeout: 2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

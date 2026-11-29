import XCTest

final class DriftUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    private var photo: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "drift.photo").firstMatch
    }

    private var refresh: XCUIElement { app.buttons["drift.refresh"] }
    private var save: XCUIElement { app.buttons["drift.save"] }
    private var settings: XCUIElement { app.buttons["drift.settings"] }
    private var sourceBadge: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "drift.sourceBadge").firstMatch
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-drift-ui-testing", "-drift-reset-preferences"] + arguments
        app.launch()
    }

    private func waitForPhoto(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "Fixture image never appeared", file: file, line: line)
        XCTAssertTrue(refresh.waitForExistence(timeout: 5), file: file, line: line)
        let ready = NSPredicate(format: "enabled == true")
        expectation(for: ready, evaluatedWith: refresh)
        waitForExpectations(timeout: 5)
    }

    private func attach(_ name: String) {
        // Capture the native screen. App-scoped crops can retain stale portrait
        // coordinates immediately after a simulator rotation.
        let screenshot = XCUIScreen.main.screenshot()
        let size = screenshot.image.size
        if name.contains("Landscape") {
            XCTAssertGreaterThan(size.width, size.height, "Landscape capture must be native landscape pixels")
        } else if name.contains("Portrait") {
            XCTAssertGreaterThan(size.height, size.width, "Portrait capture must be native portrait pixels")
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForLandscape(_ landscape: Bool) {
        let rotated = NSPredicate { [weak self] _, _ in
            guard let frame = self?.app.frame else { return false }
            return landscape ? frame.width > frame.height : frame.height > frame.width
        }
        expectation(for: rotated, evaluatedWith: app)
        waitForExpectations(timeout: 5)
    }

    private func setSwitch(_ control: XCUIElement, to value: String) {
        XCTAssertTrue(control.isHittable)
        if control.value as? String != value {
            // SwiftUI Form can expose the entire label row as the switch element.
            // Target the actual trailing switch, rather than the row's empty center.
            control.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                .withOffset(CGVector(dx: -min(24, control.frame.width / 2), dy: 0))
                .tap()
        }
        expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: control)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(control.value as? String, value)
    }

    private func revealSetting(_ control: XCUIElement) {
        let form = app.descendants(matching: .any).matching(identifier: "drift.preferencesForm").firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        for _ in 0..<6 {
            if control.exists && control.isHittable { return }
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.43))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(control.isHittable, "Expected setting to be reachable in the compact menu")
    }

    func testPortraitLandscapeAndOriginalSaveFeedback() {
        launch()
        waitForPhoto()
        XCTAssertTrue(save.exists)
        XCTAssertTrue(save.isEnabled)
        XCTAssertLessThan(save.frame.midX, refresh.frame.midX)
        XCTAssertGreaterThanOrEqual(save.frame.width, 44)
        XCTAssertGreaterThan(refresh.frame.width, save.frame.width)
        XCTAssertTrue(settings.isHittable)
        XCTAssertTrue(sourceBadge.exists)
        XCTAssertEqual(sourceBadge.value as? String, "Imgur")
        attach("Drift-Home-Portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLandscape(true)
        XCTAssertTrue(refresh.isHittable)
        XCTAssertTrue(save.isHittable)
        XCTAssertTrue(settings.isHittable)
        XCTAssertTrue(sourceBadge.exists)
        attach("Drift-Home-Landscape")

        XCUIDevice.shared.orientation = .portrait
        waitForLandscape(false)
        save.tap()
        let saved = NSPredicate(format: "value == %@", "Saved")
        expectation(for: saved, evaluatedWith: save)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(save.isEnabled, "Duplicate saves should be prevented for the current image")
        attach("Drift-Saved-Portrait")
    }

    func testRefreshAndPreviousGesture() {
        launch()
        waitForPhoto()
        let first = photo.value as? String ?? ""
        XCTAssertFalse(first.isEmpty)
        refresh.tap()
        let different = NSPredicate { [weak self] _, _ in
            guard let value = self?.photo.value as? String else { return false }
            return !value.isEmpty && value != first
        }
        expectation(for: different, evaluatedWith: photo)
        waitForExpectations(timeout: 5)
        photo.swipeRight()
        let restored = NSPredicate(format: "value == %@", first)
        expectation(for: restored, evaluatedWith: photo)
        waitForExpectations(timeout: 5)
    }

    func testOptionsAndReducedEffectsPersist() {
        launch()
        waitForPhoto()
        settings.tap()
        let effects = app.switches["drift.effects"]
        revealSetting(effects)
        let initial = effects.value as? String ?? ""
        XCTAssertTrue(["0", "1"].contains(initial), "Expected an accessible Boolean switch value")
        let changed = initial == "1" ? "0" : "1"
        setSwitch(effects, to: changed)
        app.buttons["drift.done"].tap()
        app.terminate()
        app.launchArguments.removeAll { $0 == "-drift-reset-preferences" }
        app.launch()
        waitForPhoto()
        settings.tap()
        revealSetting(effects)
        XCTAssertEqual(effects.value as? String, changed)
        // Leave the fixture's preferences as they were for subsequent checks.
        setSwitch(effects, to: initial)
    }

    func testSourcesPersistAndBadgeFollowsDisplayedPhoto() {
        launch()
        waitForPhoto()
        XCTAssertEqual(sourceBadge.value as? String, "Imgur")
        settings.tap()
        let imgur = app.switches["drift.source.imgur"]
        let freeimage = app.switches["drift.source.freeimage"]
        XCTAssertTrue(freeimage.waitForExistence(timeout: 5))
        setSwitch(freeimage, to: "1")
        setSwitch(imgur, to: "0")
        XCTAssertFalse(freeimage.isEnabled, "The last enabled source must remain selected")
        attach("Drift-Sources-Portrait")
        app.buttons["drift.done"].tap()
        XCTAssertEqual(sourceBadge.value as? String, "Imgur", "Changing sources must not mislabel the current image")

        refresh.tap()
        expectation(for: NSPredicate(format: "value == %@", "Freeimage.host"), evaluatedWith: sourceBadge)
        waitForExpectations(timeout: 8)
        attach("Drift-Freeimage-Portrait")
        app.terminate()
        app.launchArguments.removeAll { $0 == "-drift-reset-preferences" }
        app.launch()
        waitForPhoto()
        XCTAssertEqual(sourceBadge.value as? String, "Freeimage.host")
        settings.tap()
        XCTAssertTrue(freeimage.waitForExistence(timeout: 5))
        XCTAssertEqual(freeimage.value as? String, "1")
        XCTAssertEqual(imgur.value as? String, "0")
    }

    func testOfflineFailureCanRetry() {
        launch(["-drift-ui-offline"])
        let notice = app.descendants(matching: .any).matching(identifier: "drift.notice").firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 8))
        XCTAssertFalse(save.isEnabled)
        attach("Drift-Offline-Portrait")
        refresh.tap()
        waitForPhoto()
        XCTAssertTrue(save.isEnabled)
    }
}

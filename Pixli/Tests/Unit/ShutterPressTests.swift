import XCTest
@testable import Pixli

final class ShutterPressTests: XCTestCase {
    func testShortPressProducesOnePhoto() {
        var press = ShutterPressState()
        XCTAssertTrue(press.begin())
        XCTAssertEqual(press.finish(cancelled: false), .photo)
        XCTAssertEqual(press.finish(cancelled: false), .none)
        XCTAssertFalse(press.holdThresholdPassed())
    }
    func testHoldReleaseStopsVideoWithoutPhoto() {
        var press = ShutterPressState()
        XCTAssertTrue(press.begin())
        XCTAssertTrue(press.holdThresholdPassed())
        XCTAssertFalse(press.holdThresholdPassed())
        XCTAssertEqual(press.finish(cancelled: false), .stopVideo)
        XCTAssertEqual(press.finish(cancelled: false), .none)
    }
    func testInterruptedTouchCannotTakePhotoOrKeepRecording() {
        var press = ShutterPressState()
        XCTAssertTrue(press.begin())
        XCTAssertEqual(press.finish(cancelled: true), .none)
        XCTAssertTrue(press.begin())
        XCTAssertTrue(press.holdThresholdPassed())
        XCTAssertEqual(press.finish(cancelled: true), .cancelVideo)
        XCTAssertFalse(press.holdThresholdPassed())
    }
    func testSecondTouchDoesNotReplaceActiveHold() {
        var press = ShutterPressState()
        XCTAssertTrue(press.begin())
        XCTAssertFalse(press.begin())
        XCTAssertTrue(press.holdThresholdPassed())
        XCTAssertFalse(press.begin())
        XCTAssertEqual(press.finish(cancelled: false), .stopVideo)
        XCTAssertTrue(press.begin())
    }
}

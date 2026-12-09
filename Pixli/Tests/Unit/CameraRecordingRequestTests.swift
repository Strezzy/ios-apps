import XCTest
@testable import Pixli

final class CameraRecordingRequestTests: XCTestCase {
    func testReleaseDuringMicrophonePromptCannotStartRecording() throws {
        var request = CameraRecordingRequest()
        let hold = try XCTUnwrap(request.begin())
        XCTAssertNil(request.release())
        XCTAssertFalse(request.authorize(hold))
        XCTAssertFalse(request.isBusy)
    }

    func testOldPermissionResultCannotAuthorizeANewerHold() throws {
        var request = CameraRecordingRequest()
        let first = try XCTUnwrap(request.begin())
        _ = request.release()
        let second = try XCTUnwrap(request.begin())
        XCTAssertFalse(request.authorize(first))
        XCTAssertTrue(request.authorize(second))
        XCTAssertFalse(request.canStart(first))
        XCTAssertTrue(request.canStart(second))
    }

    func testReleaseBeforeRecordingDelegateStartStopsAndFinishesThatHold() throws {
        var request = CameraRecordingRequest()
        let hold = try XCTUnwrap(request.begin())
        XCTAssertTrue(request.authorize(hold))
        XCTAssertEqual(request.release(), hold)
        XCTAssertFalse(request.canStart(hold))
        XCTAssertTrue(request.isBusy)
        XCTAssertNil(request.begin())
        XCTAssertTrue(request.finish(hold))
        XCTAssertFalse(request.isBusy)
    }

    func testCancellationDiscardsLateStartAndFinishWithoutTouchingNewHold() throws {
        var request = CameraRecordingRequest()
        let abandoned = try XCTUnwrap(request.begin())
        XCTAssertTrue(request.authorize(abandoned))
        request.cancel()
        let current = try XCTUnwrap(request.begin())
        XCTAssertFalse(request.canStart(abandoned))
        XCTAssertFalse(request.finish(abandoned))
        XCTAssertEqual(request.id, current)
        XCTAssertTrue(request.authorize(current))
    }
}

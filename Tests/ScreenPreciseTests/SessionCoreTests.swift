import XCTest
#if SWIFT_PACKAGE
@testable import ScreenPreciseCore
#else
@testable import ScreenPreciseCore
#endif

final class SessionCoreTests: XCTestCase {
    func testFocusLimitRequiresConfiguredBreak() {
        var session = SessionEngine(focusLimit: 3, breakDuration: 2)
        session.start()
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.phase, .breakRequired)
        XCTAssertEqual(session.tick(looking: false), .away)
        XCTAssertEqual(session.tick(looking: false), .breakTime)
        XCTAssertEqual(session.phase, .focusing)
        XCTAssertEqual(session.breaksCompleted, 1)
    }
    func testUnknownCameraTimeDoesNotAdvanceFocus() {
        var session = SessionEngine(focusLimit: 2, breakDuration: 1)
        session.start()
        XCTAssertEqual(session.tick(looking: nil), .untracked)
        XCTAssertEqual(session.tick(looking: true), .screen)
        XCTAssertEqual(session.phase, .focusing)
    }
    func testDurationFormatting() {
        XCTAssertEqual(DurationText.string(65), "01:05")
        XCTAssertEqual(DurationText.string(3661), "1:01:01")
    }
}

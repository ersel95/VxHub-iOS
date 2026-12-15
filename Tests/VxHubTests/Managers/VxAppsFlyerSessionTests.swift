#if os(iOS)
import XCTest
@testable import VxHubAppsFlyer

@MainActor
final class VxAppsFlyerSessionTests: XCTestCase {
    private var undecided = true
    private var starts = 0

    private func makeSession() -> VxAppsFlyerSession {
        VxAppsFlyerSession(
            isTrackingUndecided: { self.undecided },
            startSession: { self.starts += 1 },
            pollInterval: 0.02)
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testStartsAtOnceWhenTheUserHasAnswered() {
        undecided = false
        makeSession().sessionReady(attTimeout: 60)
        XCTAssertEqual(starts, 1)
    }

    func testWaitsForTheTrackingAnswer() async {
        let session = makeSession()
        session.sessionReady(attTimeout: 60)
        await wait(0.2)
        XCTAssertEqual(starts, 0)
        undecided = false
        await wait(0.3)
        XCTAssertEqual(starts, 1)
    }

    func testStartsWithoutAnAnswerAfterTheTimeout() async {
        let session = makeSession()
        session.sessionReady(attTimeout: 0.1)
        await wait(0.5)
        XCTAssertEqual(starts, 1)
    }

    func testReturningToTheForegroundWhileWaitingStartsOnce() async {
        let session = makeSession()
        session.sessionReady(attTimeout: 60)
        session.sessionReady(attTimeout: 60)
        undecided = false
        await wait(0.3)
        XCTAssertEqual(starts, 1)
    }
}
#endif

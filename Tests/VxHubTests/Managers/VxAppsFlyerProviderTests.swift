#if os(iOS)
import XCTest
@testable import VxHubAppsFlyer

final class VxAppsFlyerProviderTests: XCTestCase {
    func testWorkFromABackgroundQueueRunsOnTheMainThread() {
        let done = expectation(description: "ran")
        DispatchQueue.global().async {
            VxAppsFlyerProvider.onMain {
                XCTAssertTrue(Thread.isMainThread)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
    }

    @MainActor func testWorkOnTheMainThreadRunsAtOnce() {
        var ran = false
        VxAppsFlyerProvider.onMain { ran = true }
        XCTAssertTrue(ran)
    }
}
#endif

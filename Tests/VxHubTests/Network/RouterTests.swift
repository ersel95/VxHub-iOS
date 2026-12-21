import XCTest
@testable import VxHub
@testable import VxHubCore

final class RouterTests: XCTestCase {

    func testRouterBuildRequestSetsHTTPMethod() throws {
        let router = Router<VxHubApi>()
        // Use getAppStoreVersion since it doesn't need config
        let request = try router.buildRequest(from: .getAppStoreVersion)
        XCTAssertEqual(request.httpMethod, "GET")
    }

    func testRouterBuildRequestSetsURL() throws {
        let router = Router<VxHubApi>()
        let request = try router.buildRequest(from: .getAppStoreVersion)
        let urlString = request.url?.absoluteString ?? ""
        XCTAssertTrue(urlString.contains("itunes.apple.com"), "Request URL should contain itunes.apple.com")
    }

    func testRouterBuildRequestTimeoutInterval() throws {
        let router = Router<VxHubApi>()
        let request = try router.buildRequest(from: .getAppStoreVersion)
        XCTAssertEqual(request.timeoutInterval, 10.0)
    }

    func testRouterBuildRequestCachePolicy() throws {
        let router = Router<VxHubApi>()
        let request = try router.buildRequest(from: .getAppStoreVersion)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
    }

    func testRouterCancelDoesNotCrash() {
        let router = Router<VxHubApi>()
        // Cancel without any active task should not crash
        router.cancel()
    }

    /// `VxNetworkManager().send…` keeps no reference to its router.
    func testARequestOutlivesItsRouter() {
        defer { StubURLProtocol.reset() }
        let answered = expectation(description: "answered after a retry")
        do {
            let router = Router<VxHubApi>(session: StubURLProtocol.session(.fail(.networkConnectionLost), .http(200, "{}")))
            router.request(.getAppStoreVersion) { _, response, _ in
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                answered.fulfill()
            }
        }
        wait(for: [answered], timeout: 5)
    }
}

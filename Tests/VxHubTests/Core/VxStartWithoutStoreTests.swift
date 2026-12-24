import XCTest
@testable import VxHub
@testable import VxHubCore

/// Answers `device/register` like the backend answers an app that sells nothing: no RevenueCat key and no
/// AppsFlyer key. Every other path gets a 404. Keeps what was asked.
private final class BackendWithoutKeys: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _paths: [String] = []
    nonisolated(unsafe) private static var _registerBody: [String: Any] = [:]

    static var paths: [String] { lock.withLock { _paths } }
    static var registerBody: [String: Any] { lock.withLock { _registerBody } }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BackendWithoutKeys.self]
        return URLSession(configuration: config)
    }()

    private static let register = """
    {"status":"success","vid":"d7a92324-6136-4783-9f34-2def69d02543",
     "device":{"premium_status":false,"ban_status":false,"balance":3},
     "config":{"force_update":false,"supported_languages":["en"]},
     "third_party":{"app_store_app_id":"1"},
     "remote_config":{"greeting":"hello"}}
    """

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url!.path
        let isRegister = path.hasSuffix("device/register")
        let body = isRegister ? Self.read(request.httpBodyStream) : [:]
        Self.lock.withLock {
            Self._paths.append(path)
            if isRegister { Self._registerBody = body }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: isRegister ? 200 : 404, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((isRegister ? Self.register : "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func read(_ stream: InputStream?) -> [String: Any] {
        guard let stream else { return [:] }
        stream.open()
        defer { stream.close() }
        return (try? JSONSerialization.jsonObject(with: stream) as? [String: Any]) ?? [:]
    }
}

private final class StartDelegate: VxHubDelegate, @unchecked Sendable {
    let initialized = XCTestExpectation(description: "vxHubDidInitialize")
    let failed = XCTestExpectation(description: "vxHubDidFailWithError")
    init() { failed.isInverted = true }
    func vxHubDidInitialize() { initialized.fulfill() }
    func vxHubDidStart() {}
    func vxHubDidFailWithError(error: String?) { failed.fulfill() }
}

/// The whole cold start, from `initialize` to the delegate, on `VxHub.shared`: the network layer answers to no other.
final class VxStartWithoutStoreTests: XCTestCase {

    func testColdStartEndsWithoutTheStoreAndAttributionKeys() {
        // Stays for the rest of the process: what the started hub sends later must not reach the real server.
        RouterConfig.lock.withLock { RouterConfig.sharedSession = BackendWithoutKeys.session }

        let hub = VxHub.shared
        let delegate = StartDelegate()
        hub.initialize(config: VxHubConfig(hubId: "test-hub"), delegate: delegate, sceneOptions: nil)
        // Under the 10 s after which a request gives up: nothing may be waited for.
        wait(for: [delegate.initialized], timeout: 5)
        wait(for: [delegate.failed], timeout: 0.5)

        XCTAssertEqual(hub.coldStartState, .succeeded)
        XCTAssertFalse(hub.isPremium)
        XCTAssertEqual(hub.balance, 3)
        XCTAssertEqual(hub.remoteConfig["greeting"] as? String, "hello")

        let paths = BackendWithoutKeys.paths
        XCTAssertEqual(paths.filter { $0.hasSuffix("device/register") }.count, 1)
        XCTAssertFalse(paths.contains { $0.hasSuffix("product/app") }, "No products are asked for")

        // The same body as light-mode's.
        let body = BackendWithoutKeys.registerBody
        XCTAssertEqual(Set(body.keys), [
            "user_type", "device_platform", "device_type", "device_brand", "device_model", "country_code",
            "language_code", "idfa", "appsflyer_id", "op_region", "carrier_region", "os", "resolution",
            "one_signal_token", "one_signal_player_id", "apns_token", "startup_time_ms", "installed_apps", "firebase_id"
        ])
        for key in ["idfa", "appsflyer_id", "firebase_id"] { XCTAssertEqual(body[key] as? String, "", key) }
    }

    func testNothingRegistersFirebaseByItself() {
        VxProviderRegistry.shared.autoRegister()
        XCTAssertNil(NSClassFromString("VxFirebaseRegistrar"))
        XCTAssertNil(VxProviderRegistry.shared.firebaseProvider)
    }
}

import XCTest
@testable import VxHubCore

/// The translations file: an answer that is not one must never replace the stored strings.
final class VxDownloaderTests: XCTestCase {
    private var stored: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        URLProtocol.registerClass(StubURLProtocol.self)
        stored = UserDefaults.VxHub_localizeFile
        UserDefaults.VxHub_localizeFile = ["Greeting": "Merhaba"]
    }

    override func tearDown() {
        UserDefaults.VxHub_localizeFile = stored
        URLProtocol.unregisterClass(StubURLProtocol.self)
        super.tearDown()
    }

    private func download(_ url: String) -> Error? {
        let done = expectation(description: "download")
        nonisolated(unsafe) var result: Error?
        VxDownloader().downloadLocalizables(from: url) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return result
    }

    func testATranslationsFileReplacesTheStoredStrings() {
        XCTAssertNil(download(StubURLProtocol.url(.http(200, #"{"Greeting":"Selam"}"#))))
        XCTAssertEqual("Greeting".localize(), "Selam")
    }

    func testAnErrorAnswerKeepsTheStoredStrings() {
        let url = StubURLProtocol.url(.http(429, #"{"statusCode":429,"message":"Too Many Requests"}"#))
        XCTAssertNotNil(download(url))
        XCTAssertEqual("Greeting".localize(), "Merhaba")
    }

    func testAfterAnErrorAnswerTheFileIsDownloadedNextTime() {
        let url = StubURLProtocol.url(.http(500, #"{"statusCode":500}"#), .http(200, #"{"Greeting":"Selam"}"#))
        _ = download(url)
        XCTAssertNil(download(url))
        XCTAssertEqual("Greeting".localize(), "Selam")
        XCTAssertEqual(StubURLProtocol.requests(to: url), 2)
    }

    func testAnAnswerThatIsNoJSONIsDownloadedAgainNextTime() {
        let url = StubURLProtocol.url(.http(200, "<html>"), .http(200, #"{"Greeting":"Selam"}"#))
        XCTAssertNotNil(download(url))
        XCTAssertEqual("Greeting".localize(), "Merhaba")
        _ = download(url)
        XCTAssertEqual("Greeting".localize(), "Selam")
    }

    func testTheLaunchDoesNotWaitAMinuteForASilentNetwork() async throws {
        let callback = StubURLProtocol.url(.http(200, "{}")), async = StubURLProtocol.url(.http(200, "{}"))
        _ = download(callback)
        try await VxDownloader().downloadLocalizables(from: async)
        XCTAssertEqual(StubURLProtocol.timeout(of: callback), 10)
        XCTAssertEqual(StubURLProtocol.timeout(of: async), 10)
    }

    /// `try await initialize` fails when this throws: a missing translation must not stop the launch.
    func testAsyncAnErrorAnswerNeitherThrowsNorIsKept() async throws {
        let url = StubURLProtocol.url(.http(503, #"{"statusCode":503}"#), .http(200, #"{"Greeting":"Selam"}"#))
        try await VxDownloader().downloadLocalizables(from: url)
        XCTAssertEqual("Greeting".localize(), "Merhaba")
        try await VxDownloader().downloadLocalizables(from: url)
        XCTAssertEqual("Greeting".localize(), "Selam")
    }

    func testAFailedPlistDownloadIsTriedAgain() async throws {
        let url = StubURLProtocol.url(.http(404, "missing"))
        let done = expectation(description: "plist")
        VxDownloader().downloadGoogleServiceInfoPlist(from: url) { file, _ in
            XCTAssertNil(file)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertFalse(UserDefaults.VxHub_downloadedUrls.contains(url))
        let file = try await VxDownloader().downloadGoogleServiceInfoPlist(from: url)
        XCTAssertNil(file)
        XCTAssertFalse(UserDefaults.VxHub_downloadedUrls.contains(url))
    }
}

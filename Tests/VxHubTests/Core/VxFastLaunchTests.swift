import XCTest
@testable import VxHub
@testable import VxHubCore

/// Counts the "open with what you have" signal and what the app could read at that moment.
private final class LaunchDelegate: VxHubDelegate, @unchecked Sendable {
    var restored = 0
    var premiumWhenRestored: Bool?
    weak var hub: VxHub?
    func vxHubDidInitialize() {}
    func vxHubDidStart() {}
    func vxHubDidFailWithError(error: String?) {}
    func vxHubDidRestoreLastKnownState() {
        restored += 1
        premiumWhenRestored = hub?.isPremium
    }
}

final class VxFastLaunchTests: XCTestCase {

    private let suite = "VxFastLaunchTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// One process of the app: reads the disk, then runs a cold start that ends in `outcome`.
    @discardableResult
    private func launch(stamp: String = "1.0 (1) en", ending outcome: VxColdStartState?,
                        during body: (VxHub) -> Void = { _ in })
        -> (delegate: LaunchDelegate, hub: VxHub, store: VxLastKnownStateStore) {
        let store = VxLastKnownStateStore(hubId: "hub", environment: .prod, defaults: defaults)
        let hub = VxHub()
        let delegate = LaunchDelegate()
        delegate.hub = hub
        hub.delegate = delegate
        hub.restoreLastKnownState(from: store, launchStamp: stamp)
        XCTAssertTrue(hub.beginColdStart())
        hub.announceLastKnownState()
        let delivered = expectation(description: "main queue drained")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        body(hub)
        if outcome == .succeeded { hub.rememberLaunch(translations: nil) }
        if let outcome { hub.finishColdStart(outcome) }
        store.flush()
        return (delegate, hub, store)
    }

    func testFirstLaunchWaitsForTheServer() {
        XCTAssertEqual(launch(ending: .succeeded).delegate.restored, 0)
    }

    func testLaunchAfterASuccessfulOneOpensWithTheLastKnownState() {
        launch(ending: .succeeded) { $0.isPremium = true }
        let next = launch(ending: .succeeded)
        XCTAssertEqual(next.delegate.restored, 1)
        XCTAssertEqual(next.delegate.premiumWhenRestored, true, "Premium is restored before the signal")
    }

    /// Products can take longer than people wait, and the app opens without them.
    func testALaunchLeftBeforeItsProductsArrivedIsEnough() {
        launch(ending: nil) { $0.rememberLaunch(translations: nil) }
        XCTAssertEqual(launch(ending: nil).delegate.restored, 1)
    }

    func testALaunchWithoutItsTranslationsIsNotEnough() {
        let url = "https://stub.vxhub.test/\(UUID().uuidString)"
        launch(ending: nil) { $0.rememberLaunch(translations: url) }
        XCTAssertEqual(launch(ending: nil).delegate.restored, 0)

        UserDefaults.appendDownloadedUrl(url)
        defer { UserDefaults.removeDownloadedUrl(url) }
        launch(ending: nil) { $0.rememberLaunch(translations: url) }
        XCTAssertEqual(launch(ending: nil).delegate.restored, 1)
    }

    func testSignalComesOncePerProcess() {
        launch(ending: .succeeded)
        let next = launch(ending: .failed) { $0.announceLastKnownState() }
        let drained = expectation(description: "drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(next.delegate.restored, 1)
    }

    func testALaunchThatNeverSucceededGivesNothingToOpenWith() {
        launch(ending: .failed)
        XCTAssertEqual(launch(ending: nil).delegate.restored, 0)
    }

    func testAnOfflineLaunchKeepsTheEarlierSuccess() {
        launch(ending: .succeeded)
        launch(ending: .failed)
        XCTAssertEqual(launch(ending: nil).delegate.restored, 1)
    }

    func testBanAndForcedUpdateMakeTheNextLaunchWait() {
        for outcome in [VxColdStartState.banned, .forceUpdateRequired] {
            launch(ending: .succeeded)
            launch(ending: outcome)
            XCTAssertEqual(launch(ending: nil).delegate.restored, 0, "\(outcome)")
        }
    }

    func testABanAnsweredAfterTheLaunchMakesTheNextOneWait() throws {
        let banned = try JSONDecoder().decode(
            DeviceRegisterResponse.self, from: Data(#"{"status":"success","device":{"ban_status":true}}"#.utf8))
        launch(ending: .succeeded) { _ in }
        let running = launch(ending: .succeeded)
        running.hub.configureRegisterResponse(banned, [:])
        running.hub.rememberLaunch(translations: nil) // start(restoreTransactions: true) goes on to the assets
        // The next launch reads through a store, and a queue, of its own: it does not wait for this one's writes.
        running.store.flush()
        XCTAssertEqual(launch(ending: nil).delegate.restored, 0)
    }

    func testANewVersionOrLanguageWaitsOnce() {
        launch(stamp: "1.0 (1) en", ending: .succeeded)
        XCTAssertEqual(launch(stamp: "1.1 (2) en", ending: nil).delegate.restored, 0)
        XCTAssertEqual(launch(stamp: "1.0 (1) tr", ending: nil).delegate.restored, 0)
        XCTAssertEqual(launch(stamp: "1.0 (1) en", ending: nil).delegate.restored, 1)
    }

    // MARK: - Translations

    func testOnlyALaunchWithStoredStringsOfThisVersionSkipsTheWait() {
        let saved = UserDefaults.VxHub_localizeFile
        defer { UserDefaults.VxHub_localizeFile = saved }

        UserDefaults.VxHub_localizeFile = ["title": "Hello"]
        XCTAssertTrue(launch(ending: .succeeded).hub.waitsForTranslations, "Strings may be of another version")
        XCTAssertFalse(launch(ending: nil).hub.waitsForTranslations)

        UserDefaults.VxHub_localizeFile = [:]
        XCTAssertTrue(launch(ending: nil).hub.waitsForTranslations, "Nothing to show yet")
    }
}

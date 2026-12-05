import XCTest
@testable import VxHub
@testable import VxHubCore

/// A value shared with `@Sendable` callbacks.
private final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    init(_ value: Value) { _value = value }
    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

// MARK: - Last-known state

final class VxLastKnownStateTests: XCTestCase {

    private let suite = "VxLastKnownStateTests"
    private let hubId = "8c6a1f0e-2b7d-4f3a-9e51-0d2c4b6a8e17"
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

    private func makeStore(hubId: String? = nil, environment: VxHubEnvironment = .prod) -> VxLastKnownStateStore {
        VxLastKnownStateStore(hubId: hubId ?? self.hubId, environment: environment, defaults: defaults)
    }

    private func registerResponse(premium: Bool, balance: Int) throws -> DeviceRegisterResponse {
        let json = #"{"status":"success","vid":"d7a92324-6136-4783-9f34-2def69d02543","device":{"premium_status":\#(premium),"balance":\#(balance)}}"#
        return try JSONDecoder().decode(DeviceRegisterResponse.self, from: Data(json.utf8))
    }

    /// A launch that reads only the disk, as `initialize` does before any network call.
    private func offlineLaunch(hubId: String? = nil, environment: VxHubEnvironment = .prod) -> VxHub {
        let hub = VxHub()
        hub.restoreLastKnownState(from: makeStore(hubId: hubId, environment: environment))
        return hub
    }

    func testFirstLaunchRestoresNothing() {
        let hub = offlineLaunch()
        XCTAssertFalse(hub.isPremium)
        XCTAssertEqual(hub.balance, 0)
        XCTAssertTrue(hub.remoteConfig.isEmpty)
    }

    func testRegisterAnswerIsRestoredByTheNextLaunch() throws {
        let store = makeStore()
        let online = VxHub()
        online.restoreLastKnownState(from: store)
        online.configureRegisterResponse(try registerResponse(premium: true, balance: 12),
                                         ["paywall": "v4", "free_limit": 3, "show_promo": true])
        store.flush()

        let offline = offlineLaunch()
        XCTAssertTrue(offline.isPremium, "A subscriber who starts offline must stay premium")
        XCTAssertEqual(offline.balance, 12)
        XCTAssertEqual(offline.remoteConfig["paywall"] as? String, "v4")
        XCTAssertEqual(offline.remoteConfig["free_limit"] as? Int, 3)
        XCTAssertEqual(offline.remoteConfig["show_promo"] as? Bool, true)
    }

    func testServerNotPremiumClearsStoredPremium() throws {
        let store = makeStore()
        let hub = VxHub()
        hub.restoreLastKnownState(from: store)
        hub.configureRegisterResponse(try registerResponse(premium: true, balance: 5), [:])
        store.flush()
        XCTAssertTrue(offlineLaunch().isPremium)

        // The subscription was cancelled: the next online start says so.
        let next = VxHub()
        next.restoreLastKnownState(from: store)
        XCTAssertTrue(next.isPremium)
        next.configureRegisterResponse(try registerResponse(premium: false, balance: 2), [:])
        store.flush()

        let offline = offlineLaunch()
        XCTAssertFalse(offline.isPremium, "No stale premium once the server said not premium")
        XCTAssertEqual(offline.balance, 2)
    }

    func testPurchaseRestoreAndBalanceUpdatesArePersisted() {
        let store = makeStore()
        let hub = VxHub()
        hub.restoreLastKnownState(from: store)
        // What verifyPendingPurchase / restorePurchases / spendCoins (and apps) write.
        hub.isPremium = true
        hub.balance = 40
        hub.balance = 39
        store.flush()

        let offline = offlineLaunch()
        XCTAssertTrue(offline.isPremium)
        XCTAssertEqual(offline.balance, 39)
    }

    func testOnlyTheLatestWriteSurvivesManyWrites() {
        let store = makeStore()
        let hub = VxHub()
        hub.restoreLastKnownState(from: store)
        for value in 0...200 { hub.balance = value }
        hub.isPremium = true
        hub.isPremium = false
        store.flush()

        let offline = offlineLaunch()
        XCTAssertEqual(offline.balance, 200)
        XCTAssertFalse(offline.isPremium)
    }

    func testStateIsKeptPerHubAndEnvironment() {
        let store = makeStore()
        let hub = VxHub()
        hub.restoreLastKnownState(from: store)
        hub.isPremium = true
        hub.balance = 7
        store.flush()

        let otherHub = offlineLaunch(hubId: "1f2e3d4c-5b6a-4978-8a1b-2c3d4e5f6a7b")
        XCTAssertFalse(otherHub.isPremium)
        XCTAssertEqual(otherHub.balance, 0)

        let stage = offlineLaunch(environment: .stage)
        XCTAssertFalse(stage.isPremium)
    }

    func testDiskNeverOverridesARegisterAnswerOfThisProcess() throws {
        let store = makeStore()
        let seeded = VxHub()
        seeded.restoreLastKnownState(from: store)
        seeded.isPremium = true
        seeded.balance = 99
        store.flush()

        // initialize called again after the backend already answered (e.g. a second initialize).
        let hub = VxHub()
        hub.configureRegisterResponse(try registerResponse(premium: false, balance: 1), [:])
        hub.restoreLastKnownState(from: makeStore())
        XCTAssertFalse(hub.isPremium)
        XCTAssertEqual(hub.balance, 1)
    }

    func testRestorePostsAStateChangeSoObserversRefresh() {
        let store = makeStore()
        let seeded = VxHub()
        seeded.restoreLastKnownState(from: store)
        seeded.isPremium = true
        store.flush()

        let posted = expectation(forNotification: .vxHubStateDidChange, object: nil)
        _ = offlineLaunch()
        wait(for: [posted], timeout: 1)
    }

    func testNothingIsWrittenBeforeInitializeNamesTheHub() {
        let hub = VxHub()
        hub.isPremium = true
        hub.balance = 3
        makeStore().flush()

        let offline = offlineLaunch()
        XCTAssertFalse(offline.isPremium)
        XCTAssertEqual(offline.balance, 0)
    }
}

// MARK: - Retrying a failed cold start

final class VxColdStartRetryTests: XCTestCase {

    /// A hub whose cold-start network part is counted instead of run.
    private func makeHub(_ runs: Box<Int>) -> VxHub {
        let hub = VxHub()
        hub.coldStartRegistrationOverride = { isRetry in
            XCTAssertTrue(isRetry)
            runs.value += 1
        }
        return hub
    }

    /// The state an offline launch leaves behind: initialize ran and its register failed.
    private func failedHub(_ runs: Box<Int>) -> VxHub {
        let hub = makeHub(runs)
        XCTAssertTrue(hub.beginColdStart())
        hub.finishColdStart(.failed)
        XCTAssertEqual(hub.coldStartState, .failed)
        return hub
    }

    func testStartRetriesAFailedColdStartAndReportsItsOutcome() {
        let runs = Box(0)
        let hub = failedHub(runs)
        let outcome = Box<Bool?>(nil)
        let done = expectation(description: "start completion")

        hub.start { success in
            outcome.value = success
            done.fulfill()
        }
        XCTAssertEqual(runs.value, 1, "start() after a failed cold start must actually retry it")
        XCTAssertEqual(hub.coldStartState, .running)
        XCTAssertNil(outcome.value, "The completion waits for the retry")

        hub.finishColdStart(.succeeded)
        wait(for: [done], timeout: 1)
        XCTAssertEqual(outcome.value, true)
    }

    func testFailedRetryReportsFalseAndCanBeRetriedAgain() {
        let runs = Box(0)
        let hub = failedHub(runs)
        let outcomes = Box<[Bool]>([])

        hub.start { outcomes.value.append($0) }
        hub.finishColdStart(.failed)
        hub.start { outcomes.value.append($0) }
        hub.finishColdStart(.succeeded)

        XCTAssertEqual(runs.value, 2)
        XCTAssertEqual(outcomes.value, [false, true], "Each start() hears its own attempt exactly once")
    }

    func testStartsDuringARunningRetryDoNotRegisterTwice() {
        let runs = Box(0)
        let hub = failedHub(runs)
        let second = Box<Bool?>(nil)

        hub.start()
        hub.start { second.value = $0 }

        XCTAssertEqual(runs.value, 1)
        XCTAssertEqual(second.value, false, "Answered at once, as a start during the cold start always was")
    }

    func testSecondInitializeJoinsTheRunningColdStart() {
        let hub = VxHub()
        XCTAssertTrue(hub.beginColdStart())
        XCTAssertFalse(hub.beginColdStart())
        hub.finishColdStart(.failed)
        XCTAssertTrue(hub.beginColdStart(), "initialize after a failure runs again")
    }

    func testStartBeforeInitializeStillRefuses() {
        let runs = Box(0)
        let hub = makeHub(runs)
        let outcome = Box<Bool?>(nil)
        hub.start { outcome.value = $0 }
        XCTAssertEqual(outcome.value, false)
        XCTAssertEqual(runs.value, 0)
    }

    func testNothingRetriesAfterSuccess() {
        let runs = Box(0)
        let hub = makeHub(runs)
        XCTAssertTrue(hub.beginColdStart())
        hub.finishColdStart(.succeeded)

        hub.handleConnectivityChange(isConnected: false)
        hub.handleConnectivityChange(isConnected: true)
        XCTAssertFalse(hub.retryFailedColdStart(trigger: "test"))
        XCTAssertEqual(runs.value, 0, "A successful cold start is never repeated")
        XCTAssertEqual(hub.coldStartState, .succeeded)
    }

    func testBannedOrForceUpdateIsNotRetried() {
        for terminal in [VxColdStartState.banned, .forceUpdateRequired] {
            let runs = Box(0)
            let hub = makeHub(runs)
            XCTAssertTrue(hub.beginColdStart())
            hub.finishColdStart(terminal)
            hub.start()
            hub.handleConnectivityChange(isConnected: false)
            hub.handleConnectivityChange(isConnected: true)
            XCTAssertEqual(runs.value, 0)
        }
    }

    func testReturningNetworkRetriesOnce() {
        let runs = Box(0)
        let hub = failedHub(runs)

        hub.handleConnectivityChange(isConnected: false)
        XCTAssertEqual(runs.value, 0)
        hub.handleConnectivityChange(isConnected: true)
        XCTAssertEqual(runs.value, 1)
        hub.handleConnectivityChange(isConnected: true)   // a second "online" report
        XCTAssertEqual(runs.value, 1, "Only a switch from offline to online retries")
    }

    func testFirstReachabilityReportIsNotAReconnect() {
        let runs = Box(0)
        let hub = failedHub(runs)
        hub.handleConnectivityChange(isConnected: true)
        XCTAssertEqual(runs.value, 0)
    }

    func testReachabilityDelegateDrivesTheRetry() {
        let runs = Box(0)
        let hub = failedHub(runs)
        hub.reachabilityStatusChanged(["isConnected": false])
        hub.reachabilityStatusChanged(["isConnected": true])
        XCTAssertEqual(runs.value, 1)
        XCTAssertTrue(hub.isConnectedToInternet)
    }

    func testNetworkReturningDuringAFailingAttemptRetriesOnceMore() {
        let runs = Box(0)
        let hub = makeHub(runs)
        XCTAssertTrue(hub.beginColdStart())
        hub.handleConnectivityChange(isConnected: false)
        hub.handleConnectivityChange(isConnected: true)   // while the attempt runs
        XCTAssertEqual(runs.value, 0)

        hub.finishColdStart(.failed)
        let retried = expectation(description: "one retry")
        DispatchQueue.main.async { retried.fulfill() }
        wait(for: [retried], timeout: 1)
        XCTAssertEqual(runs.value, 1)
        XCTAssertEqual(hub.coldStartState, .running)
    }

    func testAsyncInitializeWaitsForTheRunningAttempt() async throws {
        let hub = VxHub()
        XCTAssertTrue(hub.beginColdStart())
        let bodyRuns = Box(0)
        Task {
            try? await Task.sleep(nanoseconds: 50_000_000)
            hub.finishColdStart(.succeeded)
        }
        let result = try await hub.runColdStartAsync {
            bodyRuns.value += 1
            return .success
        }
        XCTAssertEqual(result, .success)
        XCTAssertEqual(bodyRuns.value, 0, "A second initialize must not register again")
    }

    func testAsyncInitializeFailureIsRetryable() async {
        let hub = VxHub()
        do {
            _ = try await hub.runColdStartAsync { throw VxHubError.networkUnavailable }
            XCTFail("The error must reach the caller")
        } catch {}
        XCTAssertEqual(hub.coldStartState, .failed)
        let result = try? await hub.runColdStartAsync { .success }
        XCTAssertEqual(result, .success)
        XCTAssertEqual(hub.coldStartState, .succeeded)
    }
}

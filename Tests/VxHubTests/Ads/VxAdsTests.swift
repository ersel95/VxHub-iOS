#if os(iOS)
import XCTest
@testable import VxHubCore

@MainActor
private final class FakeAd: VxRewardedAd {
    var earned = true
    var onPresent: (VxAdVerification?) -> Void = { _ in }
    func present(from viewController: UIViewController, verification: VxAdVerification?) async throws -> Bool {
        onPresent(verification)
        return earned
    }
}

@MainActor
private final class FakeProvider: VxAdsProvider {
    var isConfigured = true
    var isPrivacyOptionsRequired: Bool?
    var isPrivacyOptionsRequiredOnceAsked: Bool?
    var consent: VxAdsConsent = .allowed
    var consentAfterForm: VxAdsConsent = .allowed
    var failures = 0
    var earned = true
    var forms = 0
    var consentUpdates = 0
    var loads: [(unit: String, isTest: Bool)] = []
    var onLoad: () -> Void = {}
    var verifications: [VxAdVerification?] = []

    func updateConsent() async -> VxAdsConsent {
        consentUpdates += 1
        isPrivacyOptionsRequired = isPrivacyOptionsRequiredOnceAsked
        return consent
    }
    func presentConsentForm(from viewController: UIViewController) async -> VxAdsConsent { forms += 1; return consentAfterForm }
    func presentPrivacyOptions(from viewController: UIViewController) async throws {}
    func loadRewarded(adUnitId: String, isTest: Bool) async throws -> any VxRewardedAd {
        loads.append((adUnitId, isTest))
        onLoad()
        if failures > 0 { failures -= 1; throw URLError(.notConnectedToInternet) }
        let ad = FakeAd()
        ad.earned = earned
        ad.onPresent = { self.verifications.append($0) }
        return ad
    }
}

@MainActor
final class VxAdsTests: XCTestCase {
    private let suite = "VxAdsTests"
    private let key = "extra"
    private var defaults: UserDefaults!
    private var provider: FakeProvider?
    private var config: [String: Any] = [:]
    private var isPremium = false
    private var now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 12))!
    private var tracked: [(name: String, properties: [String: Any])] = []
    private var events: [String] { tracked.map(\.name) }
    private var vid: String? = "vid-1"
    /// The hub's answers, the last one repeated.
    private var confirmations = [true]
    private var asked: [String] = []

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        provider = FakeProvider()
        config = Self.config()
        isPremium = false
        tracked = []
    }

    private static func config(enabled: Bool = true, format: String = "rewarded", cap: Int = 2, interval: Int = 0, percent: Int = 100) -> [String: Any] {
        ["vx_ads": #"{"enabled":\#(enabled),"placements":[{"key":"extra","format":"\#(format)","ad_unit_id":"unit-1","daily_cap":\#(cap),"min_interval_seconds":\#(interval),"audience_percent":\#(percent)}]}"#]
    }

    private func makeAds(testAds: Bool = false) -> VxAds {
        let screen = UIViewController()
        return VxAds(environment: .init(
            provider: { self.provider }, remoteConfig: { self.config }, isPremium: { self.isPremium }, usesTestAds: testAds, isTest: testAds,
            defaults: defaults, now: { self.now }, topViewController: { screen }, sleep: { _ in },
            track: { self.tracked.append(($0, $1)) }, vid: { self.vid },
            isConfirmed: { nonce in
                self.asked.append(nonce)
                return self.confirmations.count > 1 ? self.confirmations.removeFirst() : self.confirmations[0]
            }))
    }

    private func settle() async { for _ in 0..<200 { await Task.yield() } }

    // MARK: - Showing

    func testAPreparedAdIsOfferedShownAndRewarded() async {
        let ads = makeAds()
        XCTAssertFalse(ads.canOffer(key))
        ads.prepare(key)
        await settle()
        XCTAssertTrue(ads.canOffer(key))
        let result = await ads.showRewarded(key)
        XCTAssertEqual(result, .rewarded)
        XCTAssertFalse(ads.canOffer(key), "an ad is shown once")
        XCTAssertEqual(events, ["ad_shown", "ad_rewarded"])
        XCTAssertEqual(provider?.loads.map(\.unit), ["unit-1"])
    }

    func testTheRewardWaitsForTheHub() async {
        confirmations = [false, false, true]
        let result = await makeAds().showRewarded(key)
        XCTAssertEqual(result, .rewarded)
        XCTAssertEqual(asked.count, 3)
        XCTAssertEqual(provider?.verifications.first??.vid, "vid-1")
        XCTAssertEqual(Set(asked), [provider?.verifications.first??.nonce])
    }

    func testWithoutTheHubsConfirmationThereIsNoReward() async {
        confirmations = [false]
        let ads = makeAds()
        let result = await ads.showRewarded(key)
        XCTAssertEqual(result, .unavailable(.unconfirmed))
        XCTAssertEqual(events, ["ad_shown", "ad_failed"])
        _ = await ads.showRewarded(key)
        XCTAssertEqual(Set(asked).count, 2, "every showing has its own nonce")
    }

    func testNoAdBeforeTheDeviceIsKnownToTheHub() async {
        vid = nil
        let result = await makeAds().showRewarded(key)
        XCTAssertEqual(result, .unavailable(.disabled))
        XCTAssertEqual(provider?.verifications.count, 0)
    }

    func testGooglesDemoAdsAreNotConfirmed() async {
        confirmations = [false]
        let result = await makeAds(testAds: true).showRewarded(key)
        XCTAssertEqual(result, .rewarded)
        XCTAssertEqual(asked, [])
        XCTAssertNil(provider?.verifications.first ?? nil)
    }

    func testClosingEarlyEarnsNothing() async {
        provider?.earned = false
        let result = await makeAds().showRewarded(key)
        XCTAssertEqual(result, .dismissed)
        XCTAssertEqual(events, ["ad_shown", "ad_dismissed"])
    }

    func testTestBuildsAskForTestAds() async {
        _ = await makeAds(testAds: true).showRewarded(key)
        XCTAssertEqual(provider?.loads.map(\.isTest), [true])
        provider?.loads = []
        _ = await makeAds(testAds: false).showRewarded(key)
        XCTAssertEqual(provider?.loads.map(\.isTest), [false])
    }

    func testAnAdExpiresAfterAnHour() async {
        let ads = makeAds()
        ads.prepare(key)
        await settle()
        now += 3601
        XCTAssertFalse(ads.canOffer(key))
        ads.prepare(key)
        await settle()
        XCTAssertTrue(ads.canOffer(key))
    }

    func testAFailedLoadIsTriedAgain() async {
        provider?.failures = 2
        let ads = makeAds()
        ads.prepare(key)
        ads.prepare(key)
        await settle()
        XCTAssertTrue(ads.canOffer(key))
        XCTAssertEqual(provider?.loads.count, 3)
    }

    func testNoAd() async {
        provider?.failures = 99
        let result = await makeAds().showRewarded(key)
        XCTAssertEqual(result, .unavailable(.noAd))
        XCTAssertEqual(events, ["ad_failed"])
    }

    // MARK: - Who sees ads

    private func assertNothingStarts(_ reason: VxAdUnavailableReason, line: UInt = #line) async {
        let ads = makeAds()
        ads.prepare(key)
        await settle()
        XCTAssertFalse(ads.canOffer(key), line: line)
        let result = await ads.showRewarded(key)
        XCTAssertEqual(result, .unavailable(reason), line: line)
        XCTAssertEqual(provider?.consentUpdates ?? 0, 0, line: line)
        XCTAssertEqual(provider?.loads.count ?? 0, 0, line: line)
    }

    func testPremiumUsersNeverReachTheAdNetwork() async {
        isPremium = true
        await assertNothingStarts(.premium)
    }

    func testBuyingPremiumWhileTheAdLoadsWins() async {
        provider?.onLoad = { self.isPremium = true }
        let ads = makeAds()
        let result = await ads.showRewarded(key)
        XCTAssertEqual(result, .unavailable(.premium))
        XCTAssertFalse(events.contains("ad_shown"))
    }

    func testOffInThePanelOrNoAnswerYet() async {
        config = Self.config(enabled: false)
        await assertNothingStarts(.disabled)
        config = [:]
        await assertNothingStarts(.disabled)
        config = Self.config(format: "banner")
        await assertNothingStarts(.disabled)
    }

    func testNotLinkedOrNoAppId() async {
        provider?.isConfigured = false
        await assertNothingStarts(.notSetUp)
        provider = nil
        await assertNothingStarts(.notSetUp)
    }

    // MARK: - Consent

    func testTheFormWaitsUntilTheAdIsChosen() async {
        provider?.consent = .formRequired
        let ads = makeAds()
        ads.prepare(key)
        await settle()
        XCTAssertEqual(provider?.forms, 0)
        XCTAssertEqual(provider?.loads.count, 0)
        XCTAssertTrue(ads.canOffer(key))
        let result = await ads.showRewarded(key)
        XCTAssertEqual(result, .rewarded)
        XCTAssertEqual(provider?.forms, 1)
    }

    func testNoAdWithoutConsent() async {
        provider?.consent = .formRequired
        provider?.consentAfterForm = .denied
        let ads = makeAds()
        let result = await ads.showRewarded(key)
        XCTAssertEqual(result, .unavailable(.noConsent))
        XCTAssertEqual(provider?.loads.count, 0)
        XCTAssertFalse(ads.canOffer(key))
    }

    func testThePrivacyRowSurvivesARelaunch() async {
        provider?.isPrivacyOptionsRequiredOnceAsked = true
        let ads = makeAds()
        XCTAssertFalse(ads.isPrivacyOptionsRequired)
        ads.prepare(key)
        await settle()
        XCTAssertTrue(ads.isPrivacyOptionsRequired)

        // The next launch, before anybody asked the consent service; then it cannot be reached.
        provider = FakeProvider()
        let relaunched = makeAds()
        XCTAssertTrue(relaunched.isPrivacyOptionsRequired)
        relaunched.prepare(key)
        await settle()
        XCTAssertTrue(relaunched.isPrivacyOptionsRequired)

        provider?.isPrivacyOptionsRequiredOnceAsked = false
        await relaunched.showPrivacyOptions()
        XCTAssertFalse(relaunched.isPrivacyOptionsRequired)
    }

    // MARK: - Measuring

    func testEveryOpportunityIsRecordedWithItsReason() async {
        let ads = makeAds()
        XCTAssertFalse(ads.offer(key))
        ads.prepare(key)
        await settle()
        XCTAssertTrue(ads.offer(key))
        _ = await ads.showRewarded(key)
        config = Self.config(cap: 1)
        XCTAssertFalse(ads.offer(key))
        let opportunities = tracked.filter { $0.name == "ad_opportunity" }.map(\.properties)
        XCTAssertEqual(opportunities.map { $0["offered"] as? Bool }, [false, true, false])
        XCTAssertEqual(opportunities.map { $0["reason"] as? String }, ["no_ad", nil, "frequency"])
        XCTAssertEqual(Set(opportunities.map { $0["group"] as? String }), ["ads"])
        XCTAssertEqual(opportunities[0]["placement"] as? String, key)
        XCTAssertEqual(opportunities[0]["is_test"] as? Bool, false)
    }

    func testNothingIsRecordedWhileAdsAreOffOrForPremium() async {
        config = Self.config(enabled: false)
        XCTAssertFalse(makeAds().offer(key))
        config = Self.config()
        isPremium = true
        XCTAssertFalse(makeAds().offer(key))
        XCTAssertEqual(events, [])
    }

    func testEventsNameTheShowingTheHubConfirms() async {
        _ = await makeAds().showRewarded(key)
        let nonces = tracked.map { $0.properties["nonce"] as? String }
        XCTAssertEqual(nonces, [asked.first, asked.first])
        XCTAssertNotNil(asked.first)
    }

    func testDemoAdsAreMarked() async {
        _ = await makeAds(testAds: true).showRewarded(key)
        XCTAssertEqual(tracked.map { $0.properties["is_test"] as? Bool }, [true, true])
    }

    func testTheControlGroupGetsNoAdButIsMeasured() async {
        config = Self.config(percent: 0)
        await assertNothingStarts(.control)
        tracked = []
        XCTAssertFalse(makeAds().offer(key))
        XCTAssertEqual(tracked.first?.properties["group"] as? String, "control")
        XCTAssertEqual(tracked.first?.properties["reason"] as? String, "control")
        XCTAssertEqual(makeAds().group(key), .control)
        config = [:]
        XCTAssertNil(makeAds().group(key))
    }

    func testGroupsAreStableAndGrowWithThePercentage() throws {
        func ads(_ percent: Int) throws -> Set<String> {
            config = Self.config(percent: percent)
            let placement = try XCTUnwrap(VxAdsConfig(remoteConfig: config)?.placement(key, format: .rewarded))
            return Set((0..<2000).map { "device-\($0)" }.filter { placement.group(vid: $0) == .ads })
        }
        let half = try ads(50)
        XCTAssertEqual(Double(half.count), 1000, accuracy: 100)
        XCTAssertEqual(half, try ads(50))
        XCTAssertTrue(try ads(20).isSubset(of: half))
        XCTAssertEqual(try ads(100).count, 2000)
        XCTAssertEqual(try ads(0).count, 0)
    }

    // MARK: - Frequency

    func testDailyCapStartsAgainTheNextDay() async {
        let ads = makeAds()
        for _ in 0..<2 {
            let result = await ads.showRewarded(key)
            XCTAssertEqual(result, .rewarded)
        }
        let third = await ads.showRewarded(key)
        XCTAssertEqual(third, .unavailable(.frequency))
        now += 24 * 3600
        let tomorrow = await ads.showRewarded(key)
        XCTAssertEqual(tomorrow, .rewarded)
    }

    func testMinimumInterval() async {
        config = Self.config(cap: 0, interval: 60)
        let ads = makeAds()
        _ = await ads.showRewarded(key)
        now += 59
        let early = await ads.showRewarded(key)
        XCTAssertEqual(early, .unavailable(.frequency))
        now += 1
        let later = await ads.showRewarded(key)
        XCTAssertEqual(later, .rewarded)
    }

    // MARK: - Config

    func testReadingTheConfig() {
        func read(_ value: Any) -> [String]? { VxAdsConfig(remoteConfig: ["vx_ads": value])?.placements.map(\.key) }
        let good: [String: Any] = ["key": "a", "format": "rewarded", "ad_unit_id": "u"]
        XCTAssertEqual(read(["enabled": true, "placements": [good]]), ["a"])
        XCTAssertEqual(read(["enabled": true, "placements": [good, ["key": "b", "format": "hologram", "ad_unit_id": "u"]]]), ["a"])
        XCTAssertEqual(read(["enabled": false, "placements": [good]]), [])
        func percent(_ value: Any?) -> Int? {
            var placement = good
            placement["audience_percent"] = value
            return VxAdsConfig(remoteConfig: ["vx_ads": ["enabled": true, "placements": [placement]]])?.placements.first?.audiencePercent
        }
        XCTAssertEqual([percent(nil), percent(30), percent(-5), percent(400)], [100, 30, 0, 100])
        XCTAssertNil(read("{broken"))
        XCTAssertNil(read(3))
        XCTAssertNil(VxAdsConfig(remoteConfig: [:]))
    }
}
#endif

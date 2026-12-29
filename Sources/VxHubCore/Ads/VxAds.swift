#if os(iOS)
import Combine
import UIKit

public enum VxRewardedAdResult: Equatable, Sendable {
    /// Watched to the end, and Google confirmed it to the hub: give the reward.
    case rewarded
    /// Closed too early: no reward.
    case dismissed
    case unavailable(VxAdUnavailableReason)
}

public enum VxAdUnavailableReason: String, Sendable {
    /// `VxHubAds` is not linked, or `GADApplicationIdentifier` is missing from Info.plist.
    case notSetUp = "not_set_up"
    /// Ads or this placement are off in the panel, or the hub has not answered yet.
    case disabled
    case premium
    /// This device is in the control group (`audience_percent`).
    case control
    /// The placement's daily cap or minimum interval.
    case frequency
    case noConsent = "no_consent"
    case noAd = "no_ad"
    /// Another ad is on screen, or there is no screen to show one on.
    case busy
    /// Watched to the end on this device, but Google did not confirm it to the hub in time: no reward.
    case unconfirmed
}

/// Ads, driven by the `vx_ads` remote config. Nothing happens before the app calls `prepare`: no SDK start, no request,
/// no form. Premium users never get that far.
@MainActor
public final class VxAds: ObservableObject {
    public static let shared = VxAds(environment: .live)

    struct Environment {
        var provider: @MainActor () -> (any VxAdsProvider)?
        /// Empty until the hub has answered once on this install, so ads stay off while premium is unknown.
        var remoteConfig: @MainActor () -> [String: Any]
        var isPremium: @MainActor () -> Bool
        var usesTestAds: Bool
        /// Marks the events: ads on simulators earn nothing either.
        var isTest: Bool
        var defaults: UserDefaults
        var now: @MainActor () -> Date
        var topViewController: @MainActor () -> UIViewController?
        var sleep: @Sendable (TimeInterval) async -> Void
        var track: @MainActor (_ event: String, _ properties: [String: Any]) -> Void
        /// The device's id on the hub, nil until it registered.
        var vid: @MainActor () -> String?
        /// Asks the hub whether Google confirmed the ad.
        var isConfirmed: @MainActor (_ nonce: String) async -> Bool
    }

    private struct Loaded {
        let ad: any VxRewardedAd
        let date: Date
    }

    /// Google's ads expire after an hour.
    private static let lifetime: TimeInterval = 60 * 60
    private static let retryPauses: [TimeInterval] = [5, 20, 60, 180]
    /// Google calls the hub when the reward is earned, and up to five more times a second apart when that fails.
    private static let confirmationPauses: [TimeInterval] = [0, 1, 1, 1, 2, 2, 3, 5]

    private static let privacyOptionsKey = "vx_ads_privacy_options_required"

    private let environment: Environment
    private var loaded: [String: Loaded] = [:]
    private var loading: [String: Task<Void, Never>] = [:]
    private var consent: VxAdsConsent?
    private var isPresenting = false
    private var observer: AnyCancellable?

    init(environment: Environment) {
        self.environment = environment
        observer = NotificationCenter.default.publisher(for: .vxHubStateDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.hubStateChanged() }
            }
    }

    // MARK: - Public API

    /// The app is about to offer this ad: load it now. Shows nothing.
    public func prepare(_ key: String) {
        guard case .success(let placement) = check(key), freshAd(key) == nil, loading[key] == nil else { return }
        loading[key] = Task { [weak self] in
            await self?.load(placement, retries: true)
            self?.loading[key] = nil
        }
    }

    /// Whether to offer the ad: it is loaded, or the person only has to answer the consent form first.
    public func canOffer(_ key: String) -> Bool {
        guard case .success = check(key), !isPresenting else { return false }
        return freshAd(key) != nil || consent == .formRequired
    }

    /// Call once at the moment the ad would be offered, and offer it only on true. Same answer as `canOffer`, and it records
    /// `ad_opportunity`: how often the moment comes, in both groups, and why no ad could be offered.
    public func offer(_ key: String) -> Bool {
        let reason: VxAdUnavailableReason?
        switch check(key) {
        case .failure(let refusal): reason = refusal.reason
        case .success where canOffer(key): reason = nil
        case .success: reason = isPresenting ? .busy : consent == .denied ? .noConsent : .noAd
        }
        // Without ads in the panel, and for premium users, there is nothing to measure.
        if reason != .disabled, reason != .premium {
            var properties: [String: Any] = ["offered": reason == nil]
            properties["reason"] = reason?.rawValue
            log("ad_opportunity", key, properties)
        }
        return reason == nil
    }

    /// The group this device is in for an ad that is on in the panel. nil: ads are off, or the hub has not answered yet.
    public func group(_ key: String) -> VxAdGroup? {
        guard let vid = environment.vid() else { return nil }
        return VxAdsConfig(remoteConfig: environment.remoteConfig())?.placement(key, format: .rewarded)?.group(vid: vid)
    }

    /// Shows a rewarded ad and returns after it was closed. Give the reward only on `.rewarded`.
    public func showRewarded(_ key: String) async -> VxRewardedAdResult {
        let start = environment.now()
        // The hub stores a confirmed ad under the same nonce.
        let nonce = UUID().uuidString.lowercased()
        let result = await present(key, nonce: nonce)
        var properties: [String: Any] = ["nonce": nonce, "seconds": Int(environment.now().timeIntervalSince(start))]
        switch result {
        case .rewarded: log("ad_rewarded", key, properties)
        case .dismissed: log("ad_dismissed", key, properties)
        case .unavailable(let reason):
            properties["reason"] = reason.rawValue
            log("ad_failed", key, properties)
        }
        return result
    }

    /// Whether the app must show an "Ad privacy" row that calls `showPrivacyOptions`.
    /// Remembered between launches: the consent service is asked only when an ad is about to be offered, but somebody who
    /// answered the form must find the row at any time.
    public var isPrivacyOptionsRequired: Bool {
        guard let provider = environment.provider(), provider.isConfigured else { return false }
        return provider.isPrivacyOptionsRequired ?? environment.defaults.bool(forKey: Self.privacyOptionsKey)
    }

    public func showPrivacyOptions() async {
        guard let provider = environment.provider(), let presenter = environment.topViewController() else { return }
        // Google's form needs this launch's consent information.
        await updateConsent(provider)
        do {
            try await provider.presentPrivacyOptions(from: presenter)
        } catch {
            VxLogger.shared.warning("Ad privacy options could not be shown: \(error.localizedDescription)")
        }
        // The answer may have changed: ads loaded under the old one are not shown.
        consent = nil
        loaded = [:]
        objectWillChange.send()
    }

    // MARK: - Rules

    private struct Refusal: Error { let reason: VxAdUnavailableReason }

    private func check(_ key: String) -> Result<VxAdsConfig.Placement, Refusal> {
        guard let provider = environment.provider(), provider.isConfigured else { return .failure(.init(reason: .notSetUp)) }
        guard !environment.isPremium() else { return .failure(.init(reason: .premium)) }
        guard let placement = VxAdsConfig(remoteConfig: environment.remoteConfig())?.placement(key, format: .rewarded)
        else { return .failure(.init(reason: .disabled)) }
        if let vid = environment.vid(), placement.group(vid: vid) == .control { return .failure(.init(reason: .control)) }
        guard history.allows(placement, now: environment.now()) else { return .failure(.init(reason: .frequency)) }
        return .success(placement)
    }

    private var history: VxAdHistory { VxAdHistory(defaults: environment.defaults) }

    private func freshAd(_ key: String) -> (any VxRewardedAd)? {
        guard let entry = loaded[key], environment.now().timeIntervalSince(entry.date) < Self.lifetime else { return nil }
        return entry.ad
    }

    // MARK: - Loading

    private func updateConsent(_ provider: any VxAdsProvider) async {
        consent = await provider.updateConsent()
        if let isRequired = provider.isPrivacyOptionsRequired {
            environment.defaults.set(isRequired, forKey: Self.privacyOptionsKey)
        }
        objectWillChange.send()
    }

    private func load(_ placement: VxAdsConfig.Placement, retries: Bool) async {
        guard let provider = environment.provider() else { return }
        if consent != .allowed {
            await updateConsent(provider)
        }
        guard consent == .allowed else { return }

        for pause in (retries ? Self.retryPauses : []) + [nil] {
            // Premium, or switched off, while waiting.
            guard case .success = check(placement.key) else { return }
            do {
                let ad = try await provider.loadRewarded(adUnitId: placement.adUnitId, isTest: environment.usesTestAds)
                guard case .success = check(placement.key) else { return }
                loaded[placement.key] = Loaded(ad: ad, date: environment.now())
                objectWillChange.send()
                return
            } catch {
                VxLogger.shared.warning("Ad \(placement.key) did not load: \(error.localizedDescription)")
            }
            guard let pause else { return }
            await environment.sleep(pause)
            if Task.isCancelled { return }
        }
    }

    private func present(_ key: String, nonce: String) async -> VxRewardedAdResult {
        let placement: VxAdsConfig.Placement
        switch check(key) {
        case .success(let value): placement = value
        case .failure(let refusal): return .unavailable(refusal.reason)
        }
        guard !isPresenting, let presenter = environment.topViewController(), let provider = environment.provider()
        else { return .unavailable(.busy) }
        isPresenting = true
        defer {
            isPresenting = false
            objectWillChange.send()
        }

        if freshAd(key) == nil {
            loading[key]?.cancel()
            loading[key] = nil
            if consent == nil { await updateConsent(provider) }
            if consent == .formRequired { consent = await provider.presentConsentForm(from: presenter) }
            guard consent == .allowed else { return .unavailable(.noConsent) }
            await load(placement, retries: false)
        }
        // Buying premium while the ad was loading wins.
        if case .failure(let refusal) = check(key) { return .unavailable(refusal.reason) }
        guard let ad = freshAd(key) else { return .unavailable(.noAd) }
        // Google's demo ads belong to Google and are never confirmed; they are only in builds outside the store.
        var verification: VxAdVerification?
        if !environment.usesTestAds {
            guard let vid = environment.vid() else { return .unavailable(.disabled) }
            verification = VxAdVerification(vid: vid, nonce: nonce)
        }

        loaded[key] = nil
        history.recordShown(key, now: environment.now())
        log("ad_shown", key, ["nonce": nonce])
        do {
            let screen = environment.topViewController() ?? presenter
            guard try await ad.present(from: screen, verification: verification) else { return .dismissed }
            guard let verification else { return .rewarded }
            return await isConfirmed(verification.nonce) ? .rewarded : .unavailable(.unconfirmed)
        } catch {
            VxLogger.shared.warning("Ad \(key) could not be shown: \(error.localizedDescription)")
            return .unavailable(.noAd)
        }
    }

    private func isConfirmed(_ nonce: String) async -> Bool {
        for pause in Self.confirmationPauses {
            if pause > 0 { await environment.sleep(pause) }
            if await environment.isConfirmed(nonce) { return true }
        }
        return false
    }

    private func hubStateChanged() {
        if environment.isPremium() {
            loading.values.forEach { $0.cancel() }
            loaded = [:]
        }
        objectWillChange.send()
    }

    private func log(_ event: String, _ key: String, _ more: [String: Any] = [:]) {
        var properties = more
        properties["placement"] = key
        properties["format"] = VxAdsConfig.Format.rewarded.rawValue
        properties["group"] = group(key)?.rawValue
        properties["is_test"] = environment.isTest
        environment.track(event, properties)
    }
}

// MARK: - Frequency

/// When each placement was last shown, and how often on that local day.
struct VxAdHistory {
    let defaults: UserDefaults

    private func countKey(_ key: String) -> String { "vx_ads_count_\(key)" }
    private func dateKey(_ key: String) -> String { "vx_ads_last_\(key)" }

    func allows(_ placement: VxAdsConfig.Placement, now: Date) -> Bool {
        guard let last = defaults.object(forKey: dateKey(placement.key)) as? Date else { return true }
        // A clock set back must not lock the ad until that date comes again.
        if last <= now, now.timeIntervalSince(last) < placement.minInterval { return false }
        return placement.dailyCap == 0 || shownToday(placement.key, now: now) < placement.dailyCap
    }

    func shownToday(_ key: String, now: Date) -> Int {
        guard let last = defaults.object(forKey: dateKey(key)) as? Date, Calendar.current.isDate(last, inSameDayAs: now)
        else { return 0 }
        return defaults.integer(forKey: countKey(key))
    }

    func recordShown(_ key: String, now: Date) {
        defaults.set(shownToday(key, now: now) + 1, forKey: countKey(key))
        defaults.set(now, forKey: dateKey(key))
    }
}

// MARK: - Live

extension VxAds.Environment {
    @MainActor static var live: Self {
        Self(
            provider: { VxProviderRegistry.shared.adsProvider },
            remoteConfig: {
                #if DEBUG
                // Ads can be tried without touching the panel.
                if let local = ProcessInfo.processInfo.environment["VX_ADS_CONFIG"] {
                    return [VxAdsConfig.remoteConfigKey: local]
                }
                #endif
                return VxHub.shared.remoteConfig
            },
            isPremium: { VxHub.shared.isPremium },
            usesTestAds: usesTestAds,
            isTest: usesTestAds || VxHub.shared.isSimulator(),
            defaults: .standard,
            now: { Date() },
            topViewController: { UIApplication.shared.topViewController() },
            sleep: { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
            track: { VxHub.shared.trackEvent($0, properties: $1) },
            vid: { VxHub.shared.deviceInfo?.vid },
            isConfirmed: { (try? await VxNetworkManager().isAdRewarded(nonce: $0)) ?? false }
        )
    }

    /// Real ads only in a build from the store: clicking our own can close the AdMob account.
    /// Simulators load the app's own ad unit, for which Google shows them test ads: so the confirmation can be tried.
    private static var usesTestAds: Bool {
        #if targetEnvironment(simulator)
        return false
        #elseif DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }
}

public extension VxHub {
    /// Ads, for apps that link `VxHubAds`.
    @MainActor var ads: VxAds { VxAds.shared }
}
#endif

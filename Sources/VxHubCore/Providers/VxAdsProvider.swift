#if os(iOS)
import UIKit

/// What the consent service says about this person.
public enum VxAdsConsent: Sendable {
    /// Ads may be requested.
    case allowed
    /// The law asks for a choice first. The form is shown when the person picks an ad, not before.
    case formRequired
    case denied
}

/// The ad network behind `VxAds`. Implemented by `VxHubAds`; core never links Google's SDK.
@MainActor
public protocol VxAdsProvider: AnyObject, Sendable {
    /// The app carries a well-formed network app id. This cannot save an app without one: Google's SDK stops it at launch
    /// as soon as it is linked (docs/ads.md).
    var isConfigured: Bool { get }
    /// Whether the app must offer a way to change the consent (`VxAds.showPrivacyOptions`).
    /// nil until the consent service answered in this launch.
    var isPrivacyOptionsRequired: Bool? { get }

    /// Asks the consent service without showing anything.
    func updateConsent() async -> VxAdsConsent
    func presentConsentForm(from viewController: UIViewController) async -> VxAdsConsent
    func presentPrivacyOptions(from viewController: UIViewController) async throws

    /// Loads a rewarded ad, starting the network's SDK first when needed. `isTest` loads the network's demo ad instead.
    func loadRewarded(adUnitId: String, isTest: Bool) async throws -> any VxRewardedAd
}

/// A loaded ad. It can be shown once.
@MainActor
public protocol VxRewardedAd: AnyObject {
    /// Returns after the ad was closed: whether the reward was earned.
    func present(from viewController: UIViewController) async throws -> Bool
}
#endif

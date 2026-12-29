#if os(iOS)
import GoogleMobileAds
import UIKit
import UserMessagingPlatform
import VxHubCore

/// Google AdMob, with Google's consent form (UMP).
@MainActor
final class VxAdMobProvider: VxAdsProvider {
    /// Google's public demo unit: https://developers.google.com/admob/ios/test-ads
    private static let demoRewarded = "ca-app-pub-3940256099942544/1712485313"

    private static let consentErrorDomain = "com.google.user_messaging_platform"

    private var isStarted = false

    nonisolated init() {}

    var isConfigured: Bool {
        let id = Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") as? String
        return id?.range(of: #"^ca-app-pub-\d+~\d+$"#, options: .regularExpression) != nil
    }

    // MARK: - Consent

    var isPrivacyOptionsRequired: Bool? {
        switch ConsentInformation.shared.privacyOptionsRequirementStatus {
        case .required: return true
        case .notRequired: return false
        default: return nil
        }
    }

    func updateConsent() async -> VxAdsConsent {
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: Self.consentParameters)
        } catch {
            VxLogger.shared.warning("Ad consent could not be updated: \(error.localizedDescription)")
        }
        return currentConsent
    }

    private static var consentParameters: RequestParameters {
        let parameters = RequestParameters()
        #if DEBUG
        // Google's form as people in the EU see it, from anywhere. Works on simulators.
        if ProcessInfo.processInfo.environment["VX_ADS_EEA"] != nil {
            let debug = DebugSettings()
            debug.geography = .EEA
            parameters.debugSettings = debug
        }
        #endif
        return parameters
    }

    func presentConsentForm(from viewController: UIViewController) async -> VxAdsConsent {
        do {
            try await ConsentForm.loadAndPresentIfRequired(from: viewController)
        } catch {
            VxLogger.shared.warning("Ad consent form failed: \(error.localizedDescription)")
        }
        return ConsentInformation.shared.canRequestAds ? .allowed : .denied
    }

    func presentPrivacyOptions(from viewController: UIViewController) async throws {
        // Google starts loading this form after the consent update and refuses to show it until then (code 7).
        for _ in 0..<20 {
            do {
                return try await ConsentForm.presentPrivacyOptionsForm(from: viewController)
            } catch let error as NSError where error.domain == Self.consentErrorDomain && error.code == 7 {
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        try await ConsentForm.presentPrivacyOptionsForm(from: viewController)
    }

    private var currentConsent: VxAdsConsent {
        if ConsentInformation.shared.canRequestAds { return .allowed }
        return ConsentInformation.shared.consentStatus == .required ? .formRequired : .denied
    }

    // MARK: - Ads

    func loadRewarded(adUnitId: String, isTest: Bool) async throws -> any VxRewardedAd {
        if !isStarted {
            isStarted = true
            await MobileAds.shared.start()
        }
        let ad = try await RewardedAd.load(with: isTest ? Self.demoRewarded : adUnitId, request: Request())
        return VxAdMobRewardedAd(ad)
    }
}

@MainActor
private final class VxAdMobRewardedAd: NSObject, VxRewardedAd, FullScreenContentDelegate {
    private let ad: RewardedAd
    private var isEarned = false
    private var continuation: CheckedContinuation<Bool, any Error>?

    init(_ ad: RewardedAd) {
        self.ad = ad
        super.init()
        ad.fullScreenContentDelegate = self
    }

    func present(from viewController: UIViewController, verification: VxAdVerification?) async throws -> Bool {
        if let verification {
            let options = ServerSideVerificationOptions()
            options.userIdentifier = verification.vid
            options.customRewardText = verification.nonce
            ad.serverSideVerificationOptions = options
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            ad.present(from: viewController) { [weak self] in self?.isEarned = true }
        }
    }

    func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) {
        continuation?.resume(returning: isEarned)
        continuation = nil
    }

    func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: any Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
#endif

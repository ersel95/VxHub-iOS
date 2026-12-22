// The Swift Programming Language
// https://docs.swift.org/swift-book

#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif
#if os(iOS)
import AppTrackingTransparency
#endif
import SwiftUI
import StoreKit
import Combine
import AuthenticationServices
import CloudKit

public protocol VxHubDelegate: AnyObject {
    // Core methods (required)
    /// Products, translations and the server's answer are in place.
    func vxHubDidInitialize()
    func vxHubDidStart()
    func vxHubDidFailWithError(error: String?)

    /**
     An earlier launch of this app version, in this language, was let in by the server: premium, balance, remote config and
     translations are already the last known ones, so the app can open now instead of waiting for the network.

     Comes at most once per process, before any network answer. `vxHubDidInitialize`, a ban, a forced update or
     a failure still follows and must be handled after the app opened. Until `vxHubDidInitialize`,
     `revenueCatProducts` is empty and `deviceInfo` is nil. Not called on a first launch.
     */
    func vxHubDidRestoreLastKnownState()

    // Optional SDK-specific methods
    func onConversionDataSuccess(_ conversionInfo: [AnyHashable: Any])
    func onConversionDataFail(_ error: Error)
    func oneSignalDidReceiveNotification(_ info: [String: Any])
    func vxHubDidReceiveForceUpdate()
    func vxHubDidReceiveBanned()

    func onPurchaseComplete(didSucceed: Bool, error: String?)
    func onRestorePurchases(didSucceed: Bool, error: String?)
    func onFetchProducts(products: [any VxPurchaseProduct]?, error: String?)
    func vxHubDidChangeNetworkStatus(isConnected: Bool, connectionType: String)

    /**
     The signed-in session ended and could not be renewed — the refresh token
     was spent, revoked, or the account was banned or deleted.

     The SDK has already cleared the session; the app should show its sign-in
     screen rather than leaving the person on a screen that will keep failing.
     */
    func vxHubUserSessionExpired()
}

// Default implementations for optional methods
public extension VxHubDelegate {
    func vxHubDidRestoreLastKnownState() {}
    func onConversionDataSuccess(_ conversionInfo: [AnyHashable: Any]) {}
    func onConversionDataFail(_ error: Error) {}
    func oneSignalDidReceiveNotification(_ info: [String: Any]) {}
    func vxHubDidReceiveForceUpdate() {}
    func vxHubDidReceiveBanned() {}
    func onPurchaseComplete(didSucceed: Bool, error: String?) {}
    func onRestorePurchases(didSucceed: Bool, error: String?) {}
    func onFetchProducts(products: [any VxPurchaseProduct]?, error: String?) {}
    func vxHubDidChangeNetworkStatus(isConnected: Bool, connectionType: String) {}
    func vxHubUserSessionExpired() {}
}


public extension Notification.Name {
    static let vxHubStateDidChange = Notification.Name("vxHubStateDidChange")
}

final public class VxHub : NSObject, @unchecked Sendable{
    public static let shared = VxHub()

    // MARK: - Thread-safe state queue
    private let stateQueue = DispatchQueue(label: "com.vxhub.state", qos: .userInitiated)

    // MARK: - Thread-safe backing stores
    private var _config: VxHubConfig?
    private var _deviceInfo: VxDeviceInfo?
    private var _deviceConfig: VxDeviceConfig?
    private var _remoteConfig = [String: Any]()
    private var _isPremium: Bool = false
    private var _balance: Int = 0
    private var _isConnectedToInternet: Bool = false
    private var _currentConnectionType: String = VxConnection.unavailable.description
    private var _isFirstLaunch: Bool = true
    private var _revenueCatProducts: [VxStoreProduct] = []
    private var _initStartTime: CFAbsoluteTime = 0
    internal var startupTimeMs: Int?

    // Offline start: last-known state on disk, and a cold start that can be retried.
    private var _lastKnownStateStore: VxLastKnownStateStore?
    /// What this launch must match for the next one to open without waiting: see `currentLaunchStamp`.
    private var _launchStamp: String?
    /// The disk holds what a launch with the same stamp left.
    private var _hasLastKnownLaunch = false
    private var _didAnnounceLastKnownState = false
    private var _coldStartState: VxColdStartState = .notStarted
    private var _coldStartWaiters: [@Sendable (VxColdStartState) -> Void] = []
    /// nil until the current reachability monitor reported once, so its first report is not a "reconnect".
    private var _lastReportedConnectivity: Bool?
    private var _reconnectedDuringColdStart = false
    private var _didSetUpThirdParties = false
    /// Tests replace the network part of a cold start with this.
    internal var coldStartRegistrationOverride: (@Sendable (_ isRetry: Bool) -> Void)?

    // MARK: - Thread-safe public properties
    public internal(set) var config: VxHubConfig? {
        get { stateQueue.sync { _config } }
        set { stateQueue.sync { _config = newValue } }
    }
    public internal(set) var deviceInfo: VxDeviceInfo? {
        get { stateQueue.sync { _deviceInfo } }
        set { stateQueue.sync { _deviceInfo = newValue } }
    }
    public internal(set) var deviceConfig: VxDeviceConfig? {
        get { stateQueue.sync { _deviceConfig } }
        set { stateQueue.sync { _deviceConfig = newValue } }
    }
    // Premium, balance and remote config are written through to the last-known state
    // store (once `initialize` named the hub), so an offline start answers with them.
    public internal(set) var remoteConfig: [String: Any] {
        get { stateQueue.sync { _remoteConfig } }
        set {
            let encoded = VxLastKnownStateStore.encode(remoteConfig: newValue)
            stateQueue.sync {
                _remoteConfig = newValue
                if let encoded { _lastKnownStateStore?.save(remoteConfigData: encoded) }
            }
        }
    }
    public var isPremium: Bool {
        get { stateQueue.sync { _isPremium } }
        set {
            stateQueue.sync {
                _isPremium = newValue
                _lastKnownStateStore?.save(isPremium: newValue)
            }
            NotificationCenter.default.post(name: .vxHubStateDidChange, object: nil)
        }
    }
    public var balance: Int {
        get { stateQueue.sync { _balance } }
        set {
            stateQueue.sync {
                _balance = newValue
                _lastKnownStateStore?.save(balance: newValue)
            }
            NotificationCenter.default.post(name: .vxHubStateDidChange, object: nil)
        }
    }
    public var isConnectedToInternet: Bool {
        get { stateQueue.sync { _isConnectedToInternet } }
        set {
            stateQueue.sync { _isConnectedToInternet = newValue }
            NotificationCenter.default.post(name: .vxHubStateDidChange, object: nil)
        }
    }
    public internal(set) var currentConnectionType: String {
        get { stateQueue.sync { _currentConnectionType } }
        set { stateQueue.sync { _currentConnectionType = newValue } }
    }
    private var isFirstLaunch: Bool {
        get { stateQueue.sync { _isFirstLaunch } }
        set { stateQueue.sync { _isFirstLaunch = newValue } }
    }
    public internal(set) var revenueCatProducts: [VxStoreProduct] {
        get { stateQueue.sync { _revenueCatProducts } }
        set {
            stateQueue.sync { _revenueCatProducts = newValue }
            NotificationCenter.default.post(name: .vxHubStateDidChange, object: nil)
        }
    }

    #if canImport(UIKit)
    public func initialize(
        config: VxHubConfig,
        delegate: VxHubDelegate?,
        launchOptions: [UIApplication.LaunchOptionsKey: Any]?,
        application: UIApplication) {
            _initStartTime = CFAbsoluteTimeGetCurrent()
            VxProviderRegistry.shared.autoRegister()
            self.config = config
            self.restoreLastKnownState(for: config)
            self.delegate = delegate
            self.launchOptions = launchOptions
            self.configureHub(application: application)
        }

    public func initialize(
        config: VxHubConfig,
        delegate: VxHubDelegate?,
        sceneOptions: UIScene.ConnectionOptions?) {
            VxProviderRegistry.shared.autoRegister()
            self.config = config
            self.restoreLastKnownState(for: config)
            self.delegate = delegate
            self.configureHub(application: nil)
        }
    #else
    public func initialize(
        config: VxHubConfig,
        delegate: VxHubDelegate?) {
            VxProviderRegistry.shared.autoRegister()
            self.config = config
            self.restoreLastKnownState(for: config)
            self.delegate = delegate
            self.configureHub()
        }
    #endif

    public weak var delegate: VxHubDelegate?
    #if canImport(UIKit)
    private var launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    #endif

    var reachabilityManager: VxReachabilityManager?
    var downloadManager = VxDownloader()

    #if canImport(UIKit)
    public var deviceBottomHeight: CGFloat?
    #endif
    
    public func getVariantPayload(for key: String) -> [String: Any]? {
        return VxProviderRegistry.shared.analyticsProvider?.getPayload(for: key)
    }
    
    internal var getAppsflyerUUID: String {
        return VxProviderRegistry.shared.attributionProvider?.attributionUID ?? ""
    }
    
    public var deviceId: String {
        return VxKeychainManager().UDID
    }
    
    internal var getOneSignalPlayerId: String {
        #if os(iOS)
        return VxProviderRegistry.shared.pushProvider?.playerId ?? ""
        #else
        return ""
        #endif
    }

    internal var getOneSignalPlayerToken: String {
        #if os(iOS)
        return VxProviderRegistry.shared.pushProvider?.playerToken ?? ""
        #else
        return ""
        #endif
    }

    // MARK: - APNs Token Management

    private var _apnsToken: String?

    internal var getAPNsToken: String {
        return _apnsToken ?? ""
    }

    /// Call this from your AppDelegate's `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`
    public func setAPNsToken(_ deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()
        _apnsToken = token
        VxFirebasePushCoordinator.shared.setAPNsToken(deviceToken)
        VxLogger.shared.info("APNs token set: \(token.prefix(12))...")
    }

    /// Convenience: set APNs token from an already-formatted hex string.
    public func setAPNsToken(_ tokenString: String) {
        _apnsToken = tokenString
        VxLogger.shared.info("APNs token set: \(tokenString.prefix(12))...")
    }

    // MARK: - Session Analytics (User Journey Tracking)

    /// Track a screen view. Call this in viewDidAppear (UIKit) or .onAppear (SwiftUI).
    /// Screen names should be consistent across your app (e.g., "Onboarding", "Paywall", "Home").
    public func trackScreen(_ name: String) {
        VxSessionTracker.shared.trackScreen(name)
    }

    /// Track a custom event with optional properties.
    /// Use this for user actions, state changes, and conversion points.
    /// Example: trackEvent("paywall_shown", properties: ["variant": "v2", "source": "onboarding"])
    public func trackEvent(_ name: String, properties: [String: Any]? = nil) {
        VxSessionTracker.shared.trackEvent(name, properties: properties)
    }

    public func getIDFA() -> String? {
        #if os(iOS)
        let manager = VxPermissionManager()
        return manager.getIDFA()
        #else
        return nil
        #endif
    }
    
    public nonisolated var preferredLanguage: String? {
        return UserDefaults.VxHub_prefferedLanguage ?? Locale.current.language.languageCode?.identifier ?? "en"
    }
    
    public func isSimulator() -> Bool {
        return ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil
    }
    
    /// Warm start: re-registers the device. If the cold start (`initialize`) failed —
    /// typically an offline launch — this retries it instead: on success the delegate
    /// gets `vxHubDidInitialize()` (as from a normal cold start), and `completion`
    /// receives the result.
    public func start(restoreTransactions: Bool = false,completion: (@Sendable(Bool) -> Void)? = nil) {
        self.startHub(restoreTransactions: restoreTransactions ,completion: completion)
    }
    
    public var supportedLanguages : [String] {
        return self.deviceInfo?.appConfig?.supportedLanguages ?? []
    }
    
    public var appStoreId: String {
        return deviceInfo?.thirdPartyInfos?.appStoreAppId ?? ""
    }
    
    public func logAppsFlyerEvent(eventName: String, values: [String: Any]?) {
        VxProviderRegistry.shared.attributionProvider?.logEvent(eventName: eventName, values: values)
    }

    public func logAmplitudeEvent(eventName: String, properties: [AnyHashable: Any]) {
        VxProviderRegistry.shared.analyticsProvider?.logEvent(eventName: eventName, properties: properties)
    }
        
    /// Legacy Bool API. `true` means the backend verified the purchase (whatever the
    /// resulting premium status); every other outcome is `false`. Prefer
    /// `purchase(_:resultCompletion:)`, which tells a cancel from a charged purchase
    /// that is still waiting for verification.
    public func purchase(_ productToBuy: any VxPurchaseProduct, completion: (@Sendable (Bool) -> Void)? = nil) {
        purchase(productToBuy) { result in
            if case .verified = result {
                completion?(true)
            } else {
                completion?(false)
            }
        }
    }

    /// Buys a product and has the VxHub backend verify it. Premium is only ever what
    /// the backend says. If the store charged the user but verification cannot finish
    /// now, the transaction is persisted and re-sent on every start until verified;
    /// the result is then `.pendingVerification`. Completion runs on the main queue.
    public func purchase(_ productToBuy: any VxPurchaseProduct, resultCompletion: @escaping @Sendable (VxPurchaseResult) -> Void) {
        guard let provider = VxProviderRegistry.shared.purchaseProvider else {
            VxLogger.shared.warning("Purchase provider not registered")
            DispatchQueue.main.async { resultCompletion(.failed(message: "Purchase provider not registered")) }
            return
        }
        provider.purchaseWithOutcome(productToBuy) { outcome in
            switch outcome {
            case .cancelled:
                DispatchQueue.main.async { resultCompletion(.cancelled) }
            case .failed(let message):
                DispatchQueue.main.async { resultCompletion(.failed(message: message)) }
            case .purchased(let transactionId, let productId):
                // Persist before any network call: from here on the user has paid.
                VxPendingPurchaseStore.shared.add(transactionId: transactionId, productId: productId)
                Task {
                    let result = await self.verifyPendingPurchase(transactionId: transactionId,
                                                                  productId: productId,
                                                                  productType: productToBuy.productType)
                    DispatchQueue.main.async { resultCompletion(result) }
                }
            }
        }
    }

    /// Re-sends every unverified transaction to the backend. Runs automatically after
    /// each device register; safe to call any time (concurrent calls are coalesced).
    /// Completion receives the number of transactions verified in this pass.
    public func retryPendingPurchaseVerifications(completion: (@Sendable (Int) -> Void)? = nil) {
        Task {
            let verified = await self.retryPendingPurchaseVerificationsAsync()
            DispatchQueue.main.async { completion?(verified) }
        }
    }

    /// Whether any charged transaction is still waiting for backend verification.
    public var hasPendingPurchaseVerifications: Bool {
        !VxPendingPurchaseStore.shared.all.isEmpty
    }

    @discardableResult
    func retryPendingPurchaseVerificationsAsync() async -> Int {
        let store = VxPendingPurchaseStore.shared
        guard store.beginRetryPass() else { return 0 }
        defer { store.endRetryPass() }

        var verifiedCount = 0
        for pending in store.all {
            let result = await verifyPendingPurchase(transactionId: pending.transactionId,
                                                     productId: pending.productId,
                                                     productType: nil)
            if case .verified = result { verifiedCount += 1 }
        }
        if verifiedCount > 0 {
            VxLogger.shared.success("Verified \(verifiedCount) pending purchase(s)")
        }
        return verifiedCount
    }

    private func verifyPendingPurchase(transactionId: String,
                                       productId: String,
                                       productType: VxStoreProductType?) async -> VxPurchaseResult {
        let outcome = await VxNetworkManager().verifyPurchase(transactionId: transactionId, productId: productId)
        switch outcome {
        case .verified(let isPremium, let balance):
            VxPendingPurchaseStore.shared.remove(transactionId: transactionId)
            await MainActor.run {
                self.balance = balance
                self.isPremium = isPremium
                if isPremium, productType == .nonConsumable {
                    self.saveNonConsumablePurchase(productIdentifier: productId)
                }
            }
            return .verified(isPremium: isPremium)
        case .retryLater, .unsupported, .rejected:
            VxPendingPurchaseStore.shared.recordFailedAttempt(transactionId: transactionId)
            return .pendingVerification
        }
    }

    /// Restores purchases through the store, then has the VxHub backend re-verify the
    /// account. Premium is only what the backend says. Backends without device/restore
    /// fall back to a device register, which returns the backend's premium_status.
    /// Completion runs on the main queue.
    public func restorePurchases(resultCompletion: @escaping @Sendable (VxRestoreResult) -> Void) {
        guard let provider = VxProviderRegistry.shared.purchaseProvider else {
            VxLogger.shared.warning("Purchase provider not registered")
            DispatchQueue.main.async { resultCompletion(.failed(message: "Purchase provider not registered")) }
            return
        }
        provider.restorePurchases { hasActiveSubscription, hasActiveNonConsumable, error in
            Task {
                if let error {
                    DispatchQueue.main.async { resultCompletion(.failed(message: error)) }
                    return
                }
                // An unverified transaction is the likeliest reason someone taps Restore.
                await self.retryPendingPurchaseVerificationsAsync()

                guard hasActiveSubscription || hasActiveNonConsumable else {
                    DispatchQueue.main.async { resultCompletion(.nothingToRestore) }
                    return
                }

                let result: VxRestoreResult
                switch await VxNetworkManager().verifyRestore() {
                case .verified(let isPremium, let balance):
                    await MainActor.run {
                        self.balance = balance
                        self.isPremium = isPremium
                    }
                    result = .restored(isPremium: isPremium)
                case .unsupported:
                    do {
                        _ = try await VxNetworkManager().registerDevice()
                        result = .restored(isPremium: self.isPremium)
                    } catch {
                        result = .pendingVerification
                    }
                case .retryLater, .rejected:
                    result = .pendingVerification
                }
                DispatchQueue.main.async { resultCompletion(result) }
            }
        }
    }

    /// Legacy store-only restore: reports what the store found and does not verify
    /// anything with the backend or change premium. Prefer `restorePurchases(resultCompletion:)`.
    public func restorePurchases(completion: (@Sendable (Bool, Bool, String?) -> Void)? = nil) {
        guard let provider = VxProviderRegistry.shared.purchaseProvider else {
            VxLogger.shared.warning("Purchase provider not registered")
            completion?(false, false, "Purchase provider not registered")
            return
        }
        provider.restorePurchases { hasActiveSubscription, hasActiveNonConsumable, error in
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                if let error {
                    completion?(false, false, error)
                    return
                } else {
                    completion?(hasActiveSubscription, hasActiveNonConsumable, nil)
                }
            }
        }
    }
    
    #if canImport(UIKit)
    public func showEula(isFullScreen: Bool = false, showCloseButton: Bool = false) {
        if isConnectedToInternet {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let urlString = self.deviceInfo?.appConfig?.eulaUrl else { return }
                guard let topVc = UIApplication.shared.topViewController() else { return }
                guard let url = URL(string: urlString) else { return }

                if topVc.isModal && topVc is VxWebViewer {
                    topVc.dismiss(animated: true) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                            guard self != nil else { return }
                            VxWebViewer.shared.present(url: url,
                                                       isFullscreen: isFullScreen,
                                                       showCloseButton: showCloseButton)
                        }
                    }
                }else{
                    VxWebViewer.shared.present(url: url,
                                               isFullscreen: isFullScreen,
                                               showCloseButton: showCloseButton)
                }
            }
        } else {
            VxHub.shared.showBanner(VxLocalizables.InternetConnection.checkYourInternetConnection, type: .error, font: .rounded)
        }
    }
    #elseif os(macOS)
    public func showEula() {
        guard let urlString = self.deviceInfo?.appConfig?.eulaUrl,
              let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
    #endif
    
    #if canImport(UIKit)
    public func showPrivacy(isFullScreen: Bool = false, showCloseButton: Bool = false) {
        if isConnectedToInternet {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let urlString = self.deviceInfo?.appConfig?.privacyUrl else { return }
                guard let topVc = UIApplication.shared.topViewController() else { return }
                guard let url = URL(string: urlString) else { return }
                if topVc.isModal && topVc is VxWebViewer {
                    topVc.dismiss(animated: true) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                            guard self != nil else { return }
                            VxWebViewer.shared.present(url: url,
                                                       isFullscreen: isFullScreen,
                                                       showCloseButton: showCloseButton)
                        }
                    }
                }else{
                    VxWebViewer.shared.present(url: url,
                                               isFullscreen: isFullScreen,
                                               showCloseButton: showCloseButton)
                }
            }
        } else {
            VxHub.shared.showBanner(VxLocalizables.InternetConnection.checkYourInternetConnection, type: .error, font: .rounded)
        }
    }
    #elseif os(macOS)
    public func showPrivacy() {
        guard let urlString = self.deviceInfo?.appConfig?.privacyUrl,
              let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
    #endif
    
    #if canImport(UIKit)
    public func presentWebUrl(url: URL, isFullScreen: Bool = false, showCloseButton: Bool = false) {
        DispatchQueue.main.async {
            VxWebViewer.shared.present(url: url,
                                       isFullscreen: isFullScreen,
                                       showCloseButton: showCloseButton)
        }
    }
    #elseif os(macOS)
    public func presentWebUrl(url: URL) {
        NSWorkspace.shared.open(url)
    }
    #endif
    
    public func changePreferredLanguage(to languageCode: String, completion: @Sendable @escaping(Bool) -> Void) {
        //        guard let supportedLanguages = self.deviceInfo?.appConfig?.supportedLanguages else { return }
        //        guard supportedLanguages.contains(languageCode) else { return }
        
        UserDefaults.removeDownloadedUrl(self.deviceInfo?.appConfig?.localizationUrl ?? "")
        UserDefaults.VxHub_prefferedLanguage = languageCode
        let networkManager = VxNetworkManager()
        networkManager.registerDevice { response, remoteConfig, error in
            if error != nil {
                VxLogger.shared.error("VxHub failed with error: \(String(describing: error))")
                completion(false)
                return
            }
            
            self.deviceInfo = VxDeviceInfo(vid: response?.vid,
                                           deviceProfile: response?.device,
                                           appConfig: response?.config,
                                           thirdPartyInfos: response?.thirdParty,
                                           support: response?.support,
                                           social: response?.social)
            VxFirebasePushCoordinator.shared.retry()
            
            self.remoteConfig = remoteConfig ?? [:]
            
            self.downloadManager.downloadLocalizables(from: response?.config?.localizationUrl) { [weak self] error  in
                self?.config?.responseQueue.async { [weak self] in
                    guard self != nil else {
                        completion(false)
                        return }
                    completion(true)
                }
            }
        }
    }
    
    #if os(iOS)
    public func requestAttPerm() {
        self.requestAtt()
    }
    #endif
    
    public func isDownloaded(url: URL) -> Bool {
        return UserDefaults.VxHub_downloadedUrls.contains(url.absoluteString)
    }
    
    //MARK: - Video helpers
    public func downloadVideo(from url: String, completion: @escaping @Sendable (Error?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            downloadManager.downloadVideo(from: url) { [weak self] error in
                DispatchQueue.main.async { [weak self] in
                    guard self != nil else { return }
                    completion(error)
                }
            }
        }
    }
    
    public func getDownloadedVideoPath(from url: String) -> URL? {
        guard let urlString = URL(string: url) else { return nil }
        let urlKey = urlString.lastPathComponent
        let path = VxFileManager().pathForVideo(named: urlKey)
        return path
    }
    
    //MARK: - Image helpers
    #if canImport(UIKit)
    public func vxSetImage(
        on imageView: UIImageView,
        with url: URL?,
        activityIndicatorTintColor: UIColor = .gray,
        placeholderImage: UIImage? = nil,
        showLoadingIndicator: Bool = true,
        indicatorSize: Int = 4,
        completion: (@Sendable (UIImage?, Error?) -> Void)? = nil
    ) {
        guard let provider = VxProviderRegistry.shared.imageCachingProvider else {
            VxLogger.shared.warning("Image caching provider not registered")
            completion?(nil, nil)
            return
        }
        provider.setImage(
            on: imageView,
            with: url,
            activityIndicatorTintColor: activityIndicatorTintColor,
            placeholderImage: placeholderImage,
            showLoadingIndicator: showLoadingIndicator,
            indicatorSize: indicatorSize,
            completion: completion
        )
    }
    #endif
    
    public func downloadImage(from url: String, isLocalized: Bool = false, completion: @escaping @Sendable (Error?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            downloadManager.downloadImage(from: url, isLocalized: isLocalized) { [weak self] error in
                DispatchQueue.main.async { [weak self] in
                    guard self != nil else { return }
                    completion(error)
                }
            }
        }
    }
    
    public func downloadImages(from urls: [String], isLocalized: Bool = false, completion: @escaping @Sendable ([String]) -> Void) {
        let downloadGroup = DispatchGroup()
        nonisolated(unsafe) var downloadedUrls = Array(repeating: "", count: urls.count)
        let lock = NSLock()

        for (index, url) in urls.enumerated() {
            downloadGroup.enter()
            downloadManager.downloadImage(from: url, isLocalized: isLocalized) { error in
                if let error = error {
                    VxLogger.shared.error("Image download failed with error: \(error)")
                } else {
                    lock.lock()
                    downloadedUrls[index] = url
                    lock.unlock()
                }
                downloadGroup.leave()
            }
        }

        downloadGroup.notify(queue: .main) {
            completion(downloadedUrls.filter { !$0.isEmpty })
        }
    }
    
    #if canImport(UIKit)
    public func getDownloadedImage(from url: String, isLocalized: Bool = false, completion: @escaping @Sendable (UIImage?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let url = URL(string: url) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            VxFileManager().getUiImage(url: url.absoluteString, isLocalized: isLocalized) { image in
                DispatchQueue.main.async {
                    completion(image)
                }
            }
        }
    }
    #endif
    
    public func getDownloadedImage(from url: String, isLocalized: Bool = false, completion: @escaping @Sendable (Image?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let url = URL(string: url) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            VxFileManager().getImage(url: url.absoluteString, isLocalized: isLocalized) { image in
                DispatchQueue.main.async {
                    completion(image)
                }
            }
        }
    }
    
    #if canImport(UIKit)
    public func getImages(from urls: [String], isLocalized: Bool = false, completion: @escaping @Sendable ([UIImage]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            nonisolated(unsafe) var images = [UIImage]()
            let imageLock = NSLock()
            let group = DispatchGroup()

            for url in urls {
                guard let url = URL(string: url) else { continue }
                group.enter()
                VxFileManager().getUiImage(url: url.absoluteString, isLocalized: isLocalized) { image in
                    if let image = image {
                        imageLock.lock()
                        images.append(image)
                        imageLock.unlock()
                    }
                    group.leave()
                }
            }

            group.notify(queue: .main) {
                completion(images)
            }
        }
    }
    #endif
    
    public func getImages(from urls: [String], isLocalized: Bool, completion: @escaping @Sendable ([Image]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            nonisolated(unsafe) var images = [Image]()
            let imageLock = NSLock()
            let group = DispatchGroup()

            for url in urls {
                guard let url = URL(string: url) else { continue }
                group.enter()
                VxFileManager().getImage(url: url.absoluteString, isLocalized: isLocalized) { image in
                    if let image = image {
                        imageLock.lock()
                        images.append(image)
                        imageLock.unlock()
                    }
                    group.leave()
                }
            }

            group.notify(queue: .main) {
                completion(images)
            }
        }
    }
    
    //MARK: - Image Compresser
    #if canImport(UIKit)
    public func compressImage(
        _ image: UIImage,
        maxDimension: CGFloat = 2048,
        quality: CGFloat = 1.0,
        maxSize: Int = 2 * 1024 * 1024 // 2MB
    ) -> UIImage {
        let compresser = VxImageCompresser(maxDimension: maxDimension)
        return compresser.compressImage(
            image,
            maxSize: maxSize,
            quality: quality
        )
    }
    #endif
    
    //MARK: - Facebook helpers
    #if os(iOS)
    public func openFbUrlIfNeeded(url: URL) {
        DispatchQueue.main.async { [weak self] in
            guard self != nil else { return }
            VxProviderRegistry.shared.facebookProvider?.openFacebookUrl(url, application: UIApplication.shared)
        }
    }
    #endif
    
    //    //MARK: - Microphone helpers
    //    public func requestMicrophonePermission(
    //        from viewController: UIViewController?,
    //        title: String = VxLocalizables.Permission.microphoneAccessRequiredTitle,
    //        message: String = VxLocalizables.Permission.microphoneAccessRequiredMessage,
    //        askAgainIfDenied: Bool = true,
    //        completion: @escaping @Sendable (Bool) -> Void
    //    ) {
    //        VxPermissionManager().requestMicrophonePermission(from: viewController, title: title, message: message, askAgainIfDenied: askAgainIfDenied, completion: completion)
    //    }
    //
    //    public func isMicrophonePermissionGranted() -> Bool {
    //        return VxPermissionManager().isMicrophonePermissionGranted()
    //    }
    //
    //    //MARK: - Camera helpers
    //    public func requestCameraPermission(
    //        from viewController: UIViewController?,
    //        title: String = VxLocalizables.Permission.cameraAccessRequiredTitle,
    //        message: String = VxLocalizables.Permission.cameraAccessRequiredMessage,
    //        askAgainIfDenied: Bool = true,
    //        completion: @escaping @Sendable (Bool) -> Void
    //    ) {
    //        VxPermissionManager().requestCameraPermission(from: viewController, title: title, message: message, askAgainIfDenied: askAgainIfDenied, completion: completion)
    //    }
    //
    //    public func isCameraPermissionGranted() -> Bool {
    //        return VxPermissionManager().isCameraPermissionGranted()
    //    }
    //
    //    public func requestPhotoLibraryPermission(
    //        from viewController: UIViewController?,
    //        title: String = VxLocalizables.Permission.photoLibraryAccessRequiredTitle,
    //        message: String = VxLocalizables.Permission.photoLibraryAccessRequiredMessage,
    //        askAgainIfDenied: Bool = true,
    //        completion: @escaping @Sendable (Bool) -> Void
    //    ) {
    //        VxPermissionManager().requestPhotoLibraryPermission(from: viewController, title: title, message: message, askAgainIfDenied: askAgainIfDenied, completion: completion)
    //    }
    //
    //    public func isPhotoLibraryPermissionGranted() -> Bool {
    //        return VxPermissionManager().isPhotoLibraryPermissionGranted()
    //    }
    //
    //MARK: - Lottie helpers
    #if canImport(UIKit)
    public func createAndPlayAnimation(
        name: String,
        in view: UIView,
        tag: Int,
        removeOnFinish: Bool = true,
        loopAnimation: Bool = false,
        animationSpeed: CGFloat = 1,
        contentMode: UIView.ContentMode = .scaleAspectFit,
        completion: (@Sendable () -> Void)? = nil
    ) {
        VxProviderRegistry.shared.animationProvider?.createAndPlayAnimation(
            name: name,
            in: view,
            tag: tag,
            removeOnFinish: removeOnFinish,
            loopAnimation: loopAnimation,
            animationSpeed: animationSpeed,
            contentMode: contentMode,
            completion: completion)
    }
    #endif

    #if canImport(UIKit)
    public func removeAnimation(with tag: Int) {
        VxProviderRegistry.shared.animationProvider?.clearAnimation(with: tag)
    }

    public func removeAllAnimations() {
        VxProviderRegistry.shared.animationProvider?.clearAllAnimations()
    }

    public func stopAnimation(with tag: Int) {
        VxProviderRegistry.shared.animationProvider?.stopAnimation(with: tag)
    }

    public func stopAllAnimations() {
        VxProviderRegistry.shared.animationProvider?.stopAllAnimations()
    }

    public func downloadLottieAnimation(from urlString: String?, completion: @escaping @Sendable (Error?) -> Void) {
        guard let provider = VxProviderRegistry.shared.animationProvider else {
            VxLogger.shared.warning("Animation provider not registered")
            completion(nil)
            return
        }
        provider.downloadAnimation(from: urlString, completion: completion)
    }
    #endif
    
    //MARK: - Reachability Helpers
    public func setupReachability() {
        stateQueue.sync { _lastReportedConnectivity = nil }
        reachabilityManager = VxReachabilityManager()
        self.isConnectedToInternet = reachabilityManager?.isConnected ?? false
        reachabilityManager?.delegate = self
        reachabilityManager?.startMonitoring()
    }
    
    public func resetReachability() {
        reachabilityManager?.stopMonitoring()
        reachabilityManager?.delegate = nil
        reachabilityManager = nil
        reachabilityManager = VxReachabilityManager()
        reachabilityManager?.delegate = self
        reachabilityManager?.startMonitoring()
    }
    
    public func killReachability() {
        reachabilityManager?.stopMonitoring()
        reachabilityManager?.delegate = nil
        reachabilityManager = nil
    }
    
    //MARK: - Build Configurations
    public func buildConfigValue(for key: String) -> String? {
        let buildConfig = BuildConfiguration()
        let value = buildConfig.value(for: key)
        return value
    }
    
    //MARK: - Request Review
    public func requestReview() {
        if UserDefaults.shouldRequestReview() {
            requestInApp()
            UserDefaults.updateLastReviewRequestDate()
        } else {
            requestInStorePage()
        }
    }
    
    #if canImport(UIKit)
    private func requestInApp() {
        DispatchQueue.main.async { [weak self] in
            guard self != nil else { return }
            if let windowScene = UIApplication.shared.connectedScenes
                .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                SKStoreReviewController.requestReview(in: windowScene)
            }
        }
    }
    #elseif os(macOS)
    private func requestInApp() {
        // macOS StoreKit review requires different API
    }
    #endif
    
    private func requestInStorePage() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let appId = self.deviceInfo?.thirdPartyInfos?.appStoreAppId else { return }
            if let url = URL(string: "https://apps.apple.com/app/id\(appId)?action=write-review") {
                #if canImport(UIKit)
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                #elseif os(macOS)
                NSWorkspace.shared.open(url)
                #endif
            }
        }
    }
    
    //MARK: - Sentry
    public func startSentry(dsn: String, config: VxSentryConfig? = nil) {
        guard let provider = VxProviderRegistry.shared.crashReportingProvider else {
            VxLogger.shared.warning("Crash reporting provider not registered")
            return
        }
        let sentryConfig = config ?? VxSentryConfig(environment: self.config?.environment ?? .stage)
        provider.start(
            dsn: dsn,
            environment: sentryConfig.environment,
            enableDebug: sentryConfig.enableDebug,
            tracesSampleRate: sentryConfig.tracesSampleRate,
            profilesSampleRate: sentryConfig.profilesSampleRate,
            attachScreenshot: sentryConfig.attachScreenshot,
            attachViewHierarchy: sentryConfig.attachViewHierarchy
        )
        provider.setUserId(self.deviceId)
    }

    public func stopSentry() {
        VxProviderRegistry.shared.crashReportingProvider?.stop()
    }
    
    //MARK: - Paywall
    #if canImport(UIKit)
    public func showMainPaywall(
        from vc: UIViewController,
        configuration: VxMainPaywallConfiguration,
        presentationStyle: Int = VxPaywallPresentationStyle.present.rawValue,
        completion: @escaping @Sendable (Bool, String?) -> Void,
        onRestoreStateChange: @escaping @Sendable (Bool) -> Void,
        onReedemCodeButtonTapped: @escaping @Sendable () -> Void) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let viewModel = VxMainSubscriptionViewModel(
                    configuration: configuration,
                    onPurchaseSuccess: { productIdentifier in
                        DispatchQueue.main.async {
                            self.isPremium = true
                            completion(true, productIdentifier)
                            switch presentationStyle {
                            case 0:
                                vc.dismiss(animated: true)
                            case 1:
                                return
                                //                            vc.navigationController?.popViewController(animated: true)
                            default: return
                            }
                        }
                    },
                    onDismissWithoutPurchase: {
                        DispatchQueue.main.async {
                            completion(false, nil)
                        }
                    },
                    onRestoreAction: { restoreSuccess in
                        DispatchQueue.main.async {
                            onRestoreStateChange(restoreSuccess)
                        }
                    },
                    onReedemCodaButtonTapped: {
                        DispatchQueue.main.async {
                            onReedemCodeButtonTapped()
                        }
                    }
                )
                let subscriptionVC = VxMainSubscriptionViewController(viewModel: viewModel)

                switch presentationStyle {
                case 0:
                    subscriptionVC.modalPresentationStyle = .overFullScreen
                    vc.present(subscriptionVC, animated: true)
                case 1:
                    vc.navigationController?.pushViewController(subscriptionVC, animated: true)
                default: return
                }
            }
        }

    public func showPaywallV3(
        from vc: UIViewController,
        configuration: VxMainPaywallV3Configuration,
        presentationStyle: Int = VxPaywallPresentationStyle.present.rawValue,
        completion: @escaping @Sendable (Bool, String?) -> Void,
        onRestoreStateChange: @escaping @Sendable (Bool) -> Void,
        onReedemCodeButtonTapped: @escaping @Sendable () -> Void) {
            let paywallConfig = VxMainPaywallConfiguration(
                paywallType: VxMainPaywallTypes.v3.rawValue,
                font: configuration.font,
                appLogoImageName: configuration.heroImageName ?? "",
                appNameImageName: nil,
                descriptionFont: configuration.font,
                descriptionItems: configuration.featureItems.map { (image: $0.icon, text: $0.text) },
                mainButtonColor: configuration.ctaButtonColor,
                backgroundColor: configuration.backgroundColor,
                isLightMode: configuration.isLightMode,
                textColor: configuration.textColor,
                analyticsEvents: configuration.analyticsEvents,
                isCloseButtonEnabled: configuration.isCloseButtonEnabled,
                closeButtonColor: configuration.closeButtonColor,
                isRedeemCodeEnabled: configuration.isRedeemCodeEnabled
            )
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let viewModel = VxMainSubscriptionViewModel(
                    configuration: paywallConfig,
                    onPurchaseSuccess: { productIdentifier in
                        DispatchQueue.main.async {
                            self.isPremium = true
                            completion(true, productIdentifier)
                            switch presentationStyle {
                            case 0:
                                vc.dismiss(animated: true)
                            case 1:
                                return
                            default: return
                            }
                        }
                    },
                    onDismissWithoutPurchase: {
                        DispatchQueue.main.async {
                            completion(false, nil)
                        }
                    },
                    onRestoreAction: { restoreSuccess in
                        DispatchQueue.main.async {
                            onRestoreStateChange(restoreSuccess)
                        }
                    },
                    onReedemCodaButtonTapped: {
                        DispatchQueue.main.async {
                            onReedemCodeButtonTapped()
                        }
                    }
                )
                viewModel.v3Configuration = configuration
                let subscriptionVC = VxMainSubscriptionViewController(viewModel: viewModel)

                switch presentationStyle {
                case 0:
                    subscriptionVC.modalPresentationStyle = .overFullScreen
                    vc.present(subscriptionVC, animated: true)
                case 1:
                    vc.navigationController?.pushViewController(subscriptionVC, animated: true)
                default: return
                }
            }
        }
    // MARK: - showPaywallV4
    // V4 Paywall — Apple Guideline 3.1.2(c) compliant variant.
    // Drop-in replacement for showPaywallV3. Configuration API is identical.
    //
    // Key compliance changes vs V3:
    //   - Product cell: billed price ($X.XX/period) is 16pt bold primary — most prominent
    //   - Product cell: trial text is 12pt regular muted gray — subordinate
    //   - CTA button: always includes price ("Start Free Trial — then $9.99/month")
    //   - Dynamic row heights: 72pt with trial info, 56pt without
    //
    // Usage:
    //   let config = VxMainPaywallV4Configuration(font: .rounded, ...)
    //   VxHub.shared.showPaywallV4(from: vc, configuration: config,
    //       completion: { success, productId in },
    //       onRestoreStateChange: { restored in },
    //       onReedemCodeButtonTapped: { })
    //
    // Files involved:
    //   - VxMainPaywallV4Configuration.swift (config struct, identical to V3)
    //   - VxMainSubscriptionV4RootView.swift (root scroll view + CTA logic)
    //   - VxV4PaywallProductCell.swift (compliant product cell)
    //   - VxMainSubscriptionViewController.swift (case .v4 in loadView)
    //   - VxMainSubscriptionViewModel.swift (v4Configuration property)
    public func showPaywallV4(
        from vc: UIViewController,
        configuration: VxMainPaywallV4Configuration,
        presentationStyle: Int = VxPaywallPresentationStyle.present.rawValue,
        completion: @escaping @Sendable (Bool, String?) -> Void,
        onRestoreStateChange: @escaping @Sendable (Bool) -> Void,
        onReedemCodeButtonTapped: @escaping @Sendable () -> Void) {
            let paywallConfig = VxMainPaywallConfiguration(
                paywallType: VxMainPaywallTypes.v4.rawValue,
                font: configuration.font,
                appLogoImageName: configuration.heroImageName ?? "",
                appNameImageName: nil,
                descriptionFont: configuration.font,
                descriptionItems: configuration.featureItems.map { (image: $0.icon, text: $0.text) },
                mainButtonColor: configuration.ctaButtonColor,
                backgroundColor: configuration.backgroundColor,
                isLightMode: configuration.isLightMode,
                textColor: configuration.textColor,
                analyticsEvents: configuration.analyticsEvents,
                isCloseButtonEnabled: configuration.isCloseButtonEnabled,
                closeButtonColor: configuration.closeButtonColor,
                isRedeemCodeEnabled: configuration.isRedeemCodeEnabled
            )
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let viewModel = VxMainSubscriptionViewModel(
                    configuration: paywallConfig,
                    onPurchaseSuccess: { productIdentifier in
                        DispatchQueue.main.async {
                            self.isPremium = true
                            completion(true, productIdentifier)
                            switch presentationStyle {
                            case 0:
                                vc.dismiss(animated: true)
                            case 1:
                                return
                            default: return
                            }
                        }
                    },
                    onDismissWithoutPurchase: {
                        DispatchQueue.main.async {
                            completion(false, nil)
                        }
                    },
                    onRestoreAction: { restoreSuccess in
                        DispatchQueue.main.async {
                            onRestoreStateChange(restoreSuccess)
                        }
                    },
                    onReedemCodaButtonTapped: {
                        DispatchQueue.main.async {
                            onReedemCodeButtonTapped()
                        }
                    }
                )
                viewModel.v4Configuration = configuration
                let subscriptionVC = VxMainSubscriptionViewController(viewModel: viewModel)

                switch presentationStyle {
                case 0:
                    subscriptionVC.modalPresentationStyle = .overFullScreen
                    vc.present(subscriptionVC, animated: true)
                case 1:
                    vc.navigationController?.pushViewController(subscriptionVC, animated: true)
                default: return
                }
            }
        }

    public func showStore(
        from vc: UIViewController,
        v1Configuration: VxStoreV1Configuration? = nil,
        v2Configuration: VxStoreV2Configuration? = nil,
        presentationStyle: Int = VxPaywallPresentationStyle.present.rawValue,
        completion: @escaping @Sendable (Bool, String?) -> Void
    ) {
        guard v1Configuration != nil || v2Configuration != nil else {
            VxLogger.shared.warning("[VxStore] showStore called with no configuration")
            return
        }

        VxLogger.shared.log("[VxStore] showStore called. v1Config: \(v1Configuration != nil), v2Config: \(v2Configuration != nil)", level: .info)
        VxLogger.shared.log("[VxStore] Total revenueCatProducts: \(self.revenueCatProducts.count)", level: .info)

        for product in self.revenueCatProducts {
            VxLogger.shared.log("[VxStore] Product: \(product.storeProduct.productIdentifier) | type: \(product.storeProduct.productType.rawValue) | price: \(product.storeProduct.localizedPriceString)", level: .info)
        }

        let consumableOrNonConsumable = self.revenueCatProducts.filter {
            $0.storeProduct.productType == .consumable || $0.storeProduct.productType == .nonConsumable
        }
        VxLogger.shared.log("[VxStore] Consumable/NonConsumable products: \(consumableOrNonConsumable.count)", level: .info)

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let viewModel = VxStoreViewModel(
                v1Configuration: v1Configuration,
                v2Configuration: v2Configuration,
                onPurchaseSuccess: { productIdentifier in
                    DispatchQueue.main.async {
                        completion(true, productIdentifier)
                        switch presentationStyle {
                        case 0:
                            vc.dismiss(animated: true)
                        case 1:
                            return
                        default: return
                        }
                    }
                },
                onDismissWithoutPurchase: {
                    DispatchQueue.main.async {
                        completion(false, nil)
                    }
                }
            )

            VxLogger.shared.log("[VxStore] ViewModel cellViewModels count: \(viewModel.cellViewModels.count)", level: .info)

            guard !viewModel.cellViewModels.isEmpty else {
                VxLogger.shared.warning("[VxStore] No products to show — store will not open")
                completion(false, nil)
                return
            }

            let storeVC = VxStoreViewController(viewModel: viewModel)

            switch presentationStyle {
            case 0:
                storeVC.modalPresentationStyle = .overFullScreen
                vc.present(storeVC, animated: true)
            case 1:
                vc.navigationController?.pushViewController(storeVC, animated: true)
            default: return
            }
        }
    }
    #endif

    #if canImport(UIKit)
    public func showPromoOffer(
        from vc: UIViewController,
        productIdentifier: String? = nil,
        productToCompareIdentifier: String?,
        presentationStyle: Int = VxPaywallPresentationStyle.present.rawValue,
        type: PromoOfferType = .v1,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        DispatchQueue.main.async {
            let viewModel = PromoOfferViewModel(
                productIdentifier: productIdentifier,
                productToCompareIdentifier: productToCompareIdentifier,
                onPurchaseSuccess: {
                    DispatchQueue.main.async {
                        self.isPremium = true
                        completion(true)
                        vc.dismiss(animated: true)
                    }
                },
                onDismissWithoutPurchase: {
                    DispatchQueue.main.async {
                        completion(false)
                    }
                })
            let viewController = PromoOfferViewController(viewModel: viewModel, type: type)
            if presentationStyle == VxPaywallPresentationStyle.present.rawValue {
                viewController.modalPresentationStyle = .overFullScreen
                vc.present(viewController, animated: true)
            }else{
                vc.navigationController?.pushViewController(viewController, animated: true)
            }
        }
    }
    #endif
    
    #if canImport(UIKit)
    public func showContactUs(
        from vc: UIViewController,
        configuration: VxSupportConfiguration? = nil
    ) {
        DispatchQueue.main.async {
            let viewModel = VxSupportViewModel(
                appController: vc,
                configuration: configuration ?? VxSupportConfiguration()
            )
            let controller = VxSupportViewController(viewModel: viewModel)
            if let navController = vc.navigationController {
                controller.hidesBottomBarWhenPushed = true
                navController.pushViewController(controller, animated: true)
            } else {
                controller.showsCloseButton = true
                let navController = UINavigationController(rootViewController: controller)
                navController.modalPresentationStyle = .fullScreen
                vc.present(navController, animated: true)
            }
        }
    }
    #endif
    
    public func getProducts() {
        let network = VxNetworkManager()
        network.getProducts { products in
            
        }
    }
    
    //MARK: - Google Auth
    #if canImport(UIKit)
    public func signInWithGoogle(
        presenting viewController: UIViewController,
        completion: @escaping @Sendable (_ isSuccess: Bool?, _ error: Error?) -> Void
    ) {
        guard let clientID = self.deviceInfo?.thirdPartyInfos?.googleClientKey else {
            VxLogger.shared.log("Could not find Google Client Key In Response", level: .error, type: .error)
            completion(false, NSError(domain: "VxHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "Could not find Google Client Key In Response"]))
            return
        }

        guard let provider = VxProviderRegistry.shared.googleSignInProvider else {
            VxLogger.shared.warning("Google Sign-In provider not registered")
            completion(false, NSError(domain: "VxHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "Google Sign-In provider not registered"]))
            return
        }

        provider.signIn(clientID: clientID, presenting: viewController) { userID, idToken, name, email, error in
            if let error = error {
                completion(false, error)
                return
            }

            guard let idToken = idToken else {
                completion(false, NSError(domain: "VxHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to get ID token"]))
                return
            }

            let accountId = userID ?? ""
            let unwrappedEmail = email ?? ""

            Task {
                do {
                    let signedIn = try await VxHub.shared.completeSocialSignIn(
                        provider: .google,
                        token: idToken,
                        accountId: accountId,
                        name: name,
                        email: unwrappedEmail
                    )
                    guard signedIn else {
                        throw VxHubError.signInFailed(provider: "Google", reason: "Sign in failed")
                    }
                    await MainActor.run {
                        VxHub.shared.shareSignInWithProviders(name: name, email: unwrappedEmail)
                        VxLogger.shared.success("Sign in with Google success")
                        completion(true, nil)
                    }
                } catch {
                    VxLogger.shared.error("Sign in with Google failed: \(error)")
                    await MainActor.run { completion(false, error) }
                }
            }
        }
    }
    #endif
    
    /// Tells the purchase, push and analytics services who signed in.
    internal func shareSignInWithProviders(name: String?, email: String?) {
        let registry = VxProviderRegistry.shared
        registry.purchaseProvider?.setDisplayName(name)
        registry.purchaseProvider?.setEmail(email)
        #if os(iOS)
        if let email, !email.isEmpty {
            registry.pushProvider?.addEmail(email)
        }
        #endif
        registry.analyticsProvider?.setLoginDatas(name, email)
    }

    //MARK: - Apple Auth
    private var appleSignInCompletion: ((_ isSuccess: Bool?, _ error: Error?) -> Void)?
    #if canImport(UIKit)
    public func signInWithApple(
        presenting viewController: UIViewController,
        completion: @escaping @Sendable (_ isSuccess: Bool?, _ error: Error?) -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let appleIDProvider = ASAuthorizationAppleIDProvider()
            let request = appleIDProvider.createRequest()
            request.requestedScopes = [.fullName, .email]

            VxLogger.shared.error("Sign in with Apple request: \(request)")

            let authorizationController = ASAuthorizationController(authorizationRequests: [request])
            authorizationController.delegate = self
            authorizationController.presentationContextProvider = self

            self.appleSignInCompletion = completion

            authorizationController.performRequests()
        }
    }
    #elseif os(macOS)
    public func signInWithApple(
        completion: @escaping @Sendable (_ isSuccess: Bool?, _ error: Error?) -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let appleIDProvider = ASAuthorizationAppleIDProvider()
            let request = appleIDProvider.createRequest()
            request.requestedScopes = [.fullName, .email]

            let authorizationController = ASAuthorizationController(authorizationRequests: [request])
            authorizationController.delegate = self
            authorizationController.presentationContextProvider = self

            self.appleSignInCompletion = completion

            authorizationController.performRequests()
        }
    }
    #endif
    
    
    public func handleLogout(completion: (@Sendable ((any VxPurchaseCustomerInfo)?, Bool) -> Void)? = nil) {
        guard let vid = VxHub.shared.deviceInfo?.vid else {
            completion?(nil, false)
            return
        }

        if self.deviceInfo?.thirdPartyInfos?.appsflyerDevKey != nil,
           self.deviceInfo?.thirdPartyInfos?.appsflyerAppId != nil {
            VxProviderRegistry.shared.attributionProvider?.changeVid(customerUserID: vid)
        }

        #if os(iOS)
        if self.deviceInfo?.thirdPartyInfos?.onesignalAppId != nil {
            VxProviderRegistry.shared.pushProvider?.changeVid(for: vid)
            self.deviceInfo?.thirdPartyInfos?.oneSignalPlayerId = VxProviderRegistry.shared.pushProvider?.playerId ?? ""
            self.deviceInfo?.thirdPartyInfos?.oneSignalPlayerToken = VxProviderRegistry.shared.pushProvider?.playerToken ?? ""
        }
        #endif

        if self.deviceInfo?.thirdPartyInfos?.amplitudeApiKey != nil {
            VxProviderRegistry.shared.analyticsProvider?.changeVid(vid: vid)
        }

        guard let purchaseProvider = VxProviderRegistry.shared.purchaseProvider else {
            VxLogger.shared.warning("Purchase provider not registered")
            completion?(nil, false)
            return
        }

        purchaseProvider.logOut { err in
            if let err {
                VxLogger.shared.error("Revenue cat logout error \(err)")
            }
            purchaseProvider.logIn(vid) { info, success, err in
                if let err {
                    VxLogger.shared.error("Revenue cat login error \(err)")
                }
                purchaseProvider.syncPurchases { info, err in
                    completion?(info, success)
                }
            }
        }
    }
    
    //MARK: - Delete Account
    public func deleteAccount(completion: @escaping @Sendable (Bool, String?) -> Void) {
        VxNetworkManager().deleteAccount { [weak self] isSuccess, errorMessage in
            guard self != nil else { return }
            if isSuccess {
                VxHub.shared.start(restoreTransactions: true) { [weak self] isSuccess in
                    guard self != nil else { return }
                    completion(isSuccess, errorMessage)
                }
            } else {
                completion(isSuccess, errorMessage)
                #if os(iOS)
                VxHub.shared.showBanner(errorMessage ?? "", type: .error, font: .custom("Manrope"))
                #endif
            }
        }
    }
    
    //MARK: - QRLogin
    public func validateQrCode(token: String, completion: @escaping @Sendable (Bool, String?) -> Void) {
        let network = VxNetworkManager()
        network.approveQrCode(token: token, completion: { isSuccess, errorMessage in
            completion(isSuccess, errorMessage)
        })
    }
    
    //MARK: - Promo code
    public func usePromoCode(_ code: String, completion: @escaping @Sendable (VxPromoCode) -> Void) {
        VxNetworkManager().validatePromoCode(code: code) { data in
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                completion(data)
            }
        }
    }
    
    //MARK: - Tickets Unseen Status
    public func getTicketsUnseenStatus(completion: @escaping @Sendable (Bool, String?) -> Void) {
        VxNetworkManager().getTicketsUnseenStatus { isSuccess, errorMessage in
            completion(isSuccess, errorMessage)
        }
    }
    
    //MARK: - Claim Retention Coin
    public func claimRetentionCoinGift(completion: @escaping @Sendable (VxClaimRetentionCoinGiftResponse?, String?) -> Void) {
        VxNetworkManager().claimRetentionCoinGift { result in
            switch result {
            case .success(let response):
                completion(response, nil)
            case .failure(let errorResponse):
                completion(nil, errorResponse.message)
            }
        }
    }
    
    // MARK: - Coins

    /// Spends the device's VxHub coins (granted by the hub's register_coin_gift, purchases,
    /// promo codes or the panel). A premium device is never charged. On any answer from the
    /// backend `balance` is updated to what it reported.
    /// - Parameters:
    ///   - amount: coins to spend, 1–100.
    ///   - reason: what they were spent on, e.g. "mig_calculation" (max 64 characters).
    ///   - parameters: optional context stored with nothing else; keep it small.
    public func spendCoins(_ amount: Int = 1, reason: String, parameters: [String: String]? = nil) async -> VxSpendCoinsResult {
        guard (1...100).contains(amount) else { return .failed("amount must be 1...100") }
        guard deviceInfo?.vid != nil else { return .failed("VxHub has not registered this device yet") }
        let result = await VxNetworkManager().spendCoins(amount: amount, reason: reason, parameters: parameters)
        if let newBalance = result.balance {
            balance = newBalance
        }
        return result
    }

    /// Completion-handler form of `spendCoins(_:reason:parameters:)`, called on the main queue.
    public func spendCoins(_ amount: Int = 1, reason: String, parameters: [String: String]? = nil,
                           completion: @escaping @Sendable (VxSpendCoinsResult) -> Void) {
        Task {
            let result = await spendCoins(amount, reason: reason, parameters: parameters)
            await MainActor.run { completion(result) }
        }
    }

    // MARK: - Marks that the Retention Coin has been given to the user.
    public func markRetentionCoinAsGiven() {
        let keychainManager = VxKeychainManager()
        keychainManager.markRetentionCoinGiven()
    }
    
    // MARK: - Checks whether the Retention Coin has already been given to the user.
    public func hasGivenRetentionCoin() -> Bool {
        let keychainManager = VxKeychainManager()
        return keychainManager.hasGivenRetentionCoin()
    }

    //MARK: - Banner
    #if os(iOS)
    public func showBanner(_ message: String, type: VxBannerTypes = .success, font: VxFont, buttonLabel: String? = nil, action: (@Sendable () -> Void)? = nil) {
        DispatchQueue.main.async {
            VxProviderRegistry.shared.bannerProvider?.showBanner(message, type: type, font: font, buttonLabel: buttonLabel, action: action)
        }
    }
    #endif
    
    //MARK: - Device Insets Configuration
    #if canImport(UIKit)
    public func configureDeviceInset() {
        DispatchQueue.main.async {
            self.deviceBottomHeight = UIApplication.shared.keyWindow?.safeAreaInsets.bottom ?? 0.0
        }
    }
    #endif
    
    public func saveNonConsumablePurchase(productIdentifier: String) {
        let manager = VxKeychainManager()
        manager.setNonConsumable(productIdentifier, isActive: true)
        #if DEBUG && os(iOS)
        self.showBanner("\(productIdentifier) Claimed.", font: .rounded)
        #endif
    }
    
    public func getRevenueCatPremiumState(completion: @escaping @Sendable (Bool) -> Void) {
        guard let provider = VxProviderRegistry.shared.purchaseProvider else {
            VxLogger.shared.warning("Purchase provider not registered")
            completion(false)
            return
        }
        provider.getCustomerInfo { info, error in
            if info?.activeSubscriptions.isEmpty == false {
                completion(true)
            } else {
                completion(false)
            }
        }
    }
}

internal extension VxHub {
    func configureRegisterResponse(_ response: DeviceRegisterResponse, _ remoteConfig: [String: Any]) {
        self.deviceInfo = VxDeviceInfo(vid: response.vid,
                                       deviceProfile: response.device,
                                       appConfig: response.config,
                                       thirdPartyInfos: response.thirdParty,
                                       support: response.support,
                                       social: response.social)
        if response.device?.banStatus == true {
            // `start()` does not look at the ban, but the next launch must.
            stateQueue.sync { _lastKnownStateStore }?.clearLaunchStamp()
        }
        VxFirebasePushCoordinator.shared.retry()
        self.remoteConfig = remoteConfig
        self.isPremium = deviceInfo?.deviceProfile?.premiumStatus == true
        self.balance = deviceInfo?.deviceProfile?.balance ?? 0
    }

    // MARK: - Last-known state

    func restoreLastKnownState(for config: VxHubConfig) {
        restoreLastKnownState(from: VxLastKnownStateStore(hubId: config.hubId, environment: config.environment))
    }

    /// Starts writing premium, balance and remote config to `store`, and — unless the
    /// backend already answered in this process — loads what it holds. Runs before any
    /// network call, so offline `isPremium` / `balance` are the last known values
    /// rather than false / 0.
    func restoreLastKnownState(from store: VxLastKnownStateStore, launchStamp: String = VxHub.currentLaunchStamp) {
        let snapshot = store.load()
        let restored: Bool = stateQueue.sync {
            _lastKnownStateStore = store
            _launchStamp = launchStamp
            // A register answer in this process is newer than anything on disk.
            guard _deviceInfo == nil else { return false }
            if let isPremium = snapshot.isPremium { _isPremium = isPremium }
            if let balance = snapshot.balance { _balance = balance }
            if let remoteConfig = snapshot.remoteConfig { _remoteConfig = remoteConfig }
            _hasLastKnownLaunch = snapshot.launchStamp == launchStamp
            return snapshot.isPremium != nil || snapshot.balance != nil || snapshot.remoteConfig != nil
        }
        guard restored else { return }
        VxLogger.shared.info("Restored last-known state: premium=\(snapshot.isPremium.map(String.init) ?? "-"), balance=\(snapshot.balance.map(String.init) ?? "-")")
        NotificationCenter.default.post(name: .vxHubStateDidChange, object: nil)
    }

    /// App version, build and language. Another version may need config keys or strings the stored ones lack, and
    /// the stored strings are of one language, so a change of either waits for the server once.
    static var currentLaunchStamp: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(version) (\(build)) \(VxHub.shared.preferredLanguage ?? "")"
    }

    /// The server let this launch in and its strings are here, so the next one can open without waiting. Products
    /// are not needed for that, and they can take longer than people wait.
    func rememberLaunch(translations urlString: String?) {
        if let urlString, !urlString.isEmpty, !UserDefaults.VxHub_downloadedUrls.contains(urlString) { return }
        stateQueue.sync {
            guard let _launchStamp, _deviceInfo?.deviceProfile?.banStatus != true else { return }
            _lastKnownStateStore?.save(launchStamp: _launchStamp)
        }
    }

    /// Tells the app, once, that it can open with what an earlier launch left. Runs before the first request.
    func announceLastKnownState() {
        let announce: Bool = stateQueue.sync {
            guard _hasLastKnownLaunch, !_didAnnounceLastKnownState else { return false }
            _didAnnounceLastKnownState = true
            return true
        }
        guard announce else { return }
        VxLogger.shared.info("The app can open with the last known state")
        (config?.responseQueue ?? .main).async { [weak self] in
            self?.delegate?.vxHubDidRestoreLastKnownState()
        }
    }

    /// False when the stored strings fit this launch: a newer file then arrives behind the open app.
    var waitsForTranslations: Bool {
        !stateQueue.sync { _hasLastKnownLaunch } || UserDefaults.VxHub_localizeFile.isEmpty
    }

    // MARK: - Cold start state

    var coldStartState: VxColdStartState {
        stateQueue.sync { _coldStartState }
    }

    /// Marks a cold start as running. False when one already is: the caller joins it
    /// instead of registering the device a second time.
    func beginColdStart() -> Bool {
        stateQueue.sync {
            guard _coldStartState != .running else { return false }
            _coldStartState = .running
            _reconnectedDuringColdStart = false
            return true
        }
    }

    /// Records how a cold start ended and answers everyone waiting for it. If the
    /// network came back while a failing attempt was running, one more attempt follows.
    func finishColdStart(_ state: VxColdStartState) {
        let (waiters, retryOnce): ([@Sendable (VxColdStartState) -> Void], Bool) = stateQueue.sync {
            _coldStartState = state
            switch state {
            case .banned, .forceUpdateRequired: _lastKnownStateStore?.clearLaunchStamp()
            case .notStarted, .running, .failed, .succeeded: break
            }
            let waiters = _coldStartWaiters
            _coldStartWaiters = []
            let retryOnce = state == .failed && _reconnectedDuringColdStart
            _reconnectedDuringColdStart = false
            return (waiters, retryOnce)
        }
        waiters.forEach { $0(state) }
        if retryOnce {
            // After the failure callback the caller is about to deliver.
            DispatchQueue.main.async { [weak self] in
                self?.retryFailedColdStart(trigger: "network returned during the last attempt")
            }
        }
    }

    /// Adds a waiter to the running cold start. False when none is running.
    func addColdStartWaiter(_ waiter: @escaping @Sendable (VxColdStartState) -> Void) -> Bool {
        stateQueue.sync {
            guard _coldStartState == .running else { return false }
            _coldStartWaiters.append(waiter)
            return true
        }
    }

    /// Claims a failed cold start for a retry. Only one caller wins; `waiter` (if any)
    /// hears how the retry ends.
    func claimColdStartRetry(waiter: (@Sendable (VxColdStartState) -> Void)? = nil) -> Bool {
        stateQueue.sync {
            guard _coldStartState == .failed else { return false }
            _coldStartState = .running
            _reconnectedDuringColdStart = false
            if let waiter { _coldStartWaiters.append(waiter) }
            return true
        }
    }

    /// Re-runs a cold start that failed (an offline launch). Does nothing unless the last
    /// one failed, so it can never repeat a successful start or run twice at once.
    @discardableResult
    func retryFailedColdStart(trigger: String, waiter: (@Sendable (VxColdStartState) -> Void)? = nil) -> Bool {
        guard claimColdStartRetry(waiter: waiter) else { return false }
        VxLogger.shared.info("Retrying VxHub initialization (\(trigger))")
        if let override = coldStartRegistrationOverride {
            override(true)
        } else if deviceConfig == nil {
            setDeviceConfig { [weak self] in self?.registerForColdStart(isRetry: true) }
        } else {
            DispatchQueue.main.async { [weak self] in self?.registerForColdStart(isRetry: true) }
        }
        return true
    }

    /// Reachability reported a status. A switch from offline to online retries a failed
    /// cold start once; during a running one it arms a single retry should that fail.
    func handleConnectivityChange(isConnected: Bool) {
        let cameBack: Bool = stateQueue.sync {
            let previous = _lastReportedConnectivity
            _lastReportedConnectivity = isConnected
            guard previous == false, isConnected else { return false }
            if _coldStartState == .running { _reconnectedDuringColdStart = true }
            return true
        }
        if cameBack {
            retryFailedColdStart(trigger: "network restored")
        }
    }

    /// Runs `body` (the async cold start) recording how it ended, so `start()` and a
    /// returning network can retry a failure. If a cold start is already running (a
    /// retry, or a second initialize), waits for that one instead of registering twice.
    func runColdStartAsync(_ body: () async throws -> VxHubInitResult) async throws -> VxHubInitResult {
        guard beginColdStart() else {
            return try await awaitRunningColdStart()
        }
        do {
            let result = try await body()
            switch result {
            case .success: finishColdStart(.succeeded)
            case .banned: finishColdStart(.banned)
            case .forceUpdateRequired: finishColdStart(.forceUpdateRequired)
            }
            return result
        } catch {
            finishColdStart(.failed)
            throw error
        }
    }

    private func awaitRunningColdStart() async throws -> VxHubInitResult {
        let state: VxColdStartState = await withCheckedContinuation { continuation in
            let waiting = addColdStartWaiter { state in continuation.resume(returning: state) }
            if !waiting { continuation.resume(returning: coldStartState) }
        }
        switch state {
        case .succeeded: return .success
        case .banned: return .banned
        case .forceUpdateRequired: return .forceUpdateRequired
        case .notStarted, .running, .failed:
            throw VxHubError.unknown("VxHub initialization failed; it is retried on the next start() or when the network returns")
        }
    }
}

/// Where the cold start (`initialize`) is. Lets `start()` and a returning network retry
/// one that failed, and keeps them from repeating one that succeeded.
enum VxColdStartState: Equatable, Sendable {
    case notStarted
    case running
    case failed
    case succeeded
    case banned
    case forceUpdateRequired
}

private extension VxHub {
    #if canImport(UIKit)
    private func configureHub(application: UIApplication? = nil, scene: UIScene? = nil) { // { Cold Start } Only for didFinishLaunchingWithOptions
        // One cold start at a time: a second initialize (or a retry) joins the running one.
        guard beginColdStart() else {
            VxLogger.shared.info("VxHub initialization is already running")
            return
        }
        self.setDeviceConfig { [weak self] in
            guard let self else { return }

            self.setupReachability()
            VxLogger.shared.setLogLevel(config?.logLevel ?? .verbose)
            #if os(iOS)
            if let application {
                VxProviderRegistry.shared.facebookProvider?.setupFacebook(
                    application: application,
                    didFinishLaunching: launchOptions)
            }
            #endif
            self.announceLastKnownState()
            self.registerForColdStart(isRetry: false)
        }
    }
    #else
    private func configureHub() {
        guard beginColdStart() else {
            VxLogger.shared.info("VxHub initialization is already running")
            return
        }
        self.setDeviceConfig { [weak self] in
            guard let self else { return }

            self.setupReachability()
            VxLogger.shared.setLogLevel(config?.logLevel ?? .verbose)
            self.announceLastKnownState()
            self.registerForColdStart(isRetry: false)
        }
    }
    #endif

    /// The network part of a cold start: register, then ban / force-update checks,
    /// third-party setup and assets. Shared by `initialize` and by retries of a cold
    /// start that failed; ends with exactly one `finishColdStart`.
    func registerForColdStart(isRetry: Bool) {
        let networkManager = VxNetworkManager()
        networkManager.registerDevice { response, remoteConfig, error in
            if !isRetry, self._initStartTime > 0 {
                let elapsed = CFAbsoluteTimeGetCurrent() - self._initStartTime
                self.startupTimeMs = Int(elapsed * 1000)
                VxLogger.shared.info("VxHub startup time: \(self.startupTimeMs ?? 0)ms")
            }
            if error != nil {
                VxLogger.shared.error("VxHub failed with error: \(String(describing: error))")
                // Kept retryable: start() or a returning network tries again.
                self.finishColdStart(.failed)
                self.delegate?.vxHubDidFailWithError(error: error)
                return
            }

            if response?.device?.banStatus == true {
                self.finishColdStart(.banned)
                self.delegate?.vxHubDidReceiveBanned()
                return
            }

            self.checkForceUpdate(response: response) { stopProcess in
                if stopProcess {
                    self.finishColdStart(.forceUpdateRequired)
                    return
                } else {
                    self.setFirstLaunch(from: response)
                    #if canImport(UIKit)
                    if self.config?.requestAtt == true {
                        self.requestAtt()
                    }
                    if response?.thirdParty?.appsflyerDevKey != nil,
                       response?.thirdParty?.appsflyerAppId != nil {
                        VxProviderRegistry.shared.attributionProvider?.start()
                    }
                    #endif
                    self.downloadExternalAssets(from: response) {
                        self.finishColdStart(.succeeded)
                    }
                }
            }
        }
    }

    private func checkForceUpdate(response: DeviceRegisterResponse?, completion: @escaping @Sendable (Bool) -> Void) {
        guard let forceUpdate = response?.config?.forceUpdate,
              let serverStoreVersion = response?.config?.storeVersion,
              forceUpdate == true else {
            completion(false)
            return
        }
        let networkManager = VxNetworkManager()
        networkManager.getAppStoreVersion() { [weak self] appStoreVersion in

            guard let self = self,
                  let appStoreVersion = appStoreVersion else {
                completion(false)
                return
            }

            if appStoreVersion == serverStoreVersion {
                self.delegate?.vxHubDidReceiveForceUpdate()
                completion(true)
            } else {
                completion(false)
            }
        }
    }
    
    private func setFirstLaunch(from response: DeviceRegisterResponse?) {
        guard self.isFirstLaunch == true else { return }
        // A cold start that failed after this point (async assets) is retried; the
        // third-party SDKs must still be configured only once.
        let alreadySetUp: Bool = stateQueue.sync {
            defer { _didSetUpThirdParties = true }
            return _didSetUpThirdParties
        }
        guard !alreadySetUp else { return }

        if let appsFlyerDevKey = response?.thirdParty?.appsflyerDevKey,
           let appsFlyerAppId = response?.thirdParty?.appsflyerAppId {
            VxProviderRegistry.shared.attributionProvider?.initialize(
                devKey: appsFlyerDevKey,
                appID: appsFlyerAppId,
                delegate: self,
                customerUserID: deviceInfo?.vid ?? deviceConfig?.UDID ?? "",
                currentDeviceLanguage: deviceConfig?.deviceLang ?? "en")
        }

        #if os(iOS)
        if let fbAppId = response?.thirdParty?.facebookAppId,
           let fcClientToken = response?.thirdParty?.facebookClientToken {
            var appName: String?
            if let appNameResponse = response?.thirdParty?.facebookApplicationName {
                appName = appNameResponse
            } else {
                appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ??
                Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            }
            VxProviderRegistry.shared.facebookProvider?.initSdk(appId: fbAppId, clientToken: fcClientToken, appName: appName)
        }

        if let oneSignalAppId = response?.thirdParty?.onesignalAppId {
            VxProviderRegistry.shared.pushProvider?.initialize(appId: oneSignalAppId, launchOptions: self.launchOptions)
            self.deviceInfo?.thirdPartyInfos?.oneSignalPlayerId = VxProviderRegistry.shared.pushProvider?.playerId ?? ""
            self.deviceInfo?.thirdPartyInfos?.oneSignalPlayerToken = VxProviderRegistry.shared.pushProvider?.playerToken ?? ""
        }
        #endif

        if let amplitudeKey = response?.thirdParty?.amplitudeApiKey {
            let deploymentKey = response?.thirdParty?.amplitudeDeploymentKey ?? ""
            VxProviderRegistry.shared.analyticsProvider?.initialize(
                userId: deviceInfo?.vid ?? deviceConfig?.UDID ?? "",
                apiKey: amplitudeKey,
                deploymentKey: deploymentKey,
                deviceId: deviceConfig?.UDID ?? "",
                isSubscriber: self.deviceInfo?.deviceProfile?.premiumStatus == true)
        }

        if let sentryDsn = response?.thirdParty?.sentryDsn {
            self.startSentry(dsn: sentryDsn)
        }

        if let revenueCatId = response?.thirdParty?.revenueCatId {
            guard let purchaseProvider = VxProviderRegistry.shared.purchaseProvider else {
                VxLogger.shared.warning("RevenueCat key found but VxHubRevenueCat module not registered")
                return
            }
            purchaseProvider.setLogLevel(.warn)
            purchaseProvider.configure(apiKey: revenueCatId, appUserID: deviceInfo?.vid ?? deviceConfig?.UDID ?? "")

            #if os(iOS)
            if let oneSignalId = VxProviderRegistry.shared.pushProvider?.playerId {
                purchaseProvider.setOnesignalID(oneSignalId)
            }
            #endif
            purchaseProvider.setAttributes(["$amplitudeDeviceId": deviceConfig?.UDID ?? ""])
            purchaseProvider.setAttributes(["$amplitudeUserId": "\(deviceInfo?.vid ?? deviceConfig?.UDID ?? "")"])

            #if os(iOS)
            purchaseProvider.setFBAnonymousID(VxProviderRegistry.shared.facebookProvider?.anonymousId ?? "")
            purchaseProvider.setAppsflyerID(VxProviderRegistry.shared.attributionProvider?.attributionUID ?? "")
            #endif
            purchaseProvider.syncAttributesAndOfferingsIfNeeded {}
        }
    }
    
    private func downloadExternalAssets(from response: DeviceRegisterResponse?, completion: (() -> Void)? = nil) {
        let assetGroup = DispatchGroup()
        let waitsForTranslations = self.waitsForTranslations
        if waitsForTranslations { assetGroup.enter() }
        let translations = response?.config?.localizationUrl
        downloadManager.downloadLocalizables(from: translations) { _ in
            self.rememberLaunch(translations: translations)
            if waitsForTranslations { assetGroup.leave() }
        }

        if isFirstLaunch {
            assetGroup.enter()
            downloadManager.downloadGoogleServiceInfoPlist(from: response?.thirdParty?.firebaseConfigUrl ?? "") { url, error in
                defer { assetGroup.leave() }
                self.config?.responseQueue.async { [weak self] in
                    guard self != nil else { return }

                    if let firebaseProvider = VxProviderRegistry.shared.firebaseProvider {
                        if let url {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                firebaseProvider.configure(path: url)
                                VxFirebasePushCoordinator.shared.firebaseConfigured()
                                VxProviderRegistry.shared.purchaseProvider?.setFirebaseAppInstanceID(firebaseProvider.appInstanceId)
                            }
                        } else {
                            let fileName = "GoogleService-Info.plist"
                            let manager = VxFileManager()
                            let savedFileURL = manager.vxHubDirectoryURL(for: .thirdPartyDir).appendingPathComponent(fileName)
                            firebaseProvider.configure(path: savedFileURL)
                            VxFirebasePushCoordinator.shared.firebaseConfigured()
                            VxProviderRegistry.shared.purchaseProvider?.setFirebaseAppInstanceID(firebaseProvider.appInstanceId)
                        }
                    }
                }
            }
        }

        assetGroup.enter()
        if let purchaseProvider = VxProviderRegistry.shared.purchaseProvider, purchaseProvider.isConfigured {
            let productGroup = DispatchGroup()
            let productLock = NSLock()
            nonisolated(unsafe) var rcProducts: [any VxPurchaseProduct] = []
            nonisolated(unsafe) var networkProducts: [VxGetProductsResponse]? = nil

            productGroup.enter()
            purchaseProvider.requestProducts { products in
                productLock.lock()
                rcProducts = products
                productLock.unlock()
                productGroup.leave()
            }

            productGroup.enter()
            VxNetworkManager().getProducts { products in
                productLock.lock()
                networkProducts = products
                productLock.unlock()
                productGroup.leave()
            }

            productGroup.enter()
            purchaseProvider.getCustomerInfo { _, _ in
                productGroup.leave()
            }

            productGroup.notify(queue: self.config?.responseQueue ?? .main) { [weak self] in
                guard let self = self else { return }

                if UserDefaults.lastRestoredDeviceVid != VxHub.shared.deviceInfo?.vid,
                   self.isSimulator() == false {
                    VxLogger.shared.log("Restoring purchases for fresh account", level: .info)
                    UserDefaults.lastRestoredDeviceVid = VxHub.shared.deviceInfo?.vid
                }

                nonisolated(unsafe) var vxProducts = [VxStoreProduct]()
                let vxProductsLock = NSLock()
                let discountGroup = DispatchGroup()
                let keychain = VxKeychainManager()

                for product in rcProducts {
                    if let matchingNetworkProduct = networkProducts?.first(where: { $0.storeIdentifier == product.productIdentifier }) {
                        let productType = VxProductType(rawValue: product.productType.rawValue) ?? .consumable
                        let isNonConsumable = productType == .nonConsumable

                        if isNonConsumable && keychain.isNonConsumableActive(product.productIdentifier) {
                            continue
                        }

                        discountGroup.enter()
                        purchaseProvider.checkTrialOrIntroDiscountEligibility(product: product) { isEligible in
                            let vxProduct = VxStoreProduct(
                                storeProduct: product,
                                isDiscountOrTrialEligible: isEligible,
                                initialBonus: matchingNetworkProduct.initialBonus,
                                renewalBonus: matchingNetworkProduct.renewalBonus,
                                vxProductType: productType
                            )
                            vxProductsLock.lock()
                            vxProducts.append(vxProduct)
                            vxProductsLock.unlock()
                            discountGroup.leave()
                        }
                    }
                }

                discountGroup.notify(queue: self.config?.responseQueue ?? .main) {
                    self.revenueCatProducts = vxProducts
                    assetGroup.leave()
                }
            }
        } else {
            assetGroup.leave()
        }

        assetGroup.notify(queue: self.config?.responseQueue ?? .main) {
            if self.isFirstLaunch {
                self.isFirstLaunch = false
                completion?()
                VxLogger.shared.success("Initialized successfully")
                self.retryPendingPurchaseVerifications()
            } else {
                completion?()
                VxLogger.shared.success("Started successfully")
            }
            self.delegate?.vxHubDidInitialize()
            VxSessionTracker.shared.start()
            // Restores a stored account session and reads which sign-in methods
            // the panel enabled, so the app can render its signed-in state right
            // after initialization rather than waiting for a first auth call.
            self.restoreAuthState()
        }
    }

    private func isProductAlreadyPurchased(productIdentifier: String, customerInfo: (any VxPurchaseCustomerInfo)?, keychainManager: VxKeychainManager) -> Bool {
        guard let customerInfo = customerInfo else { return false }
        let hasPurchased = customerInfo.nonSubscriptionProductIdentifiers.contains(productIdentifier)
        if keychainManager.isNonConsumableActive(productIdentifier) {
            keychainManager.setNonConsumable(productIdentifier, isActive: true)
        }
        return hasPurchased
    }
    
    func checkAppStoreAccess() {
        let payment = SKPayment(product: SKProduct())
        let paymentQueue = SKPaymentQueue.default()
        
        if SKPaymentQueue.canMakePayments() {
            paymentQueue.add(payment) // Test için bir ödeme başlatabilirsiniz
        }
    }
    
    
    func startHub(restoreTransactions: Bool = false, completion: (@Sendable (Bool) -> Void)? = nil) {  // { Warm Start } Only for applicationDidBecomeActive
        // The cold start failed (offline launch): run it again rather than refuse. Its
        // own delegate callbacks report the outcome; `completion` hears it too.
        let retried = retryFailedColdStart(trigger: "start()") { state in
            completion?(state == .succeeded)
        }
        if retried { return }
        // Cold start still running, banned, force update, or never initialized.
        guard isFirstLaunch == false else {
            completion?(false)
            return
        }
        let networkManager = VxNetworkManager()
        networkManager.registerDevice { response, remoteConfig, error in
            if self.deviceInfo?.thirdPartyInfos?.appsflyerDevKey != nil,
               self.deviceInfo?.thirdPartyInfos?.appsflyerAppId != nil {
                VxProviderRegistry.shared.attributionProvider?.start()
            }
            if error != nil {
                self.delegate?.vxHubDidFailWithError(error: error)
                completion?(false)
                return
            }
            self.retryPendingPurchaseVerifications()
            if restoreTransactions {
                self.downloadExternalAssets(from: response) {
                    completion?(true)
                    self.delegate?.vxHubDidStart()
                }
            } else {
                completion?(true)
                self.delegate?.vxHubDidStart()
            }
        }
    }
    
    #if os(iOS)
    private func requestAtt() {
        let manager = VxPermissionManager()
        manager.requestAttPermission { state in
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                VxProviderRegistry.shared.facebookProvider?.setAttFlag()
                switch state {
                case .granted:
                    VxProviderRegistry.shared.purchaseProvider?.collectDeviceIdentifiers()
                default:
                    return
                }
            }
        }
    }
    #endif
    
    #if canImport(UIKit)
    private func setDeviceConfig(completion: @escaping @Sendable() -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard self != nil else { return }
            var keychainManager = VxKeychainManager()
            keychainManager.appleId = (UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString).replacingOccurrences(of: "-", with: "")

            let appNames = ThirdPartyApps.allCases.map { $0.rawValue }
            var installedApps: [String: Bool] = [:]

            for appName in appNames {
                let appScheme = "\(appName)://"


                if let appUrl = URL(string: appScheme) {
                    installedApps[appName] = UIApplication.shared.canOpenURL(appUrl)
                } else {
                    installedApps[appName] = false
                }
            }


            let deviceConfig = VxDeviceConfig(
                carrier_region: "",
                os: UIDevice.current.systemVersion,
                battery: UIDevice.current.batteryLevel * 100,
                deviceOsVersion: UIDevice.current.systemVersion,
                deviceName: UIDevice.current.name.removingWhitespaces(),
                UDID: keychainManager.UDID,
                deviceModel: UIDevice.VxModelName.removingWhitespaces(),
                resolution: UIScreen.main.resolution,
                appleId: (UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString).replacingOccurrences(of: "-", with: ""),
                idfaStatus: VxPermissionManager().getIDFA() ?? "",
                installedApps: installedApps
            )
            self?.deviceConfig = deviceConfig
            completion()
        }
    }
    #elseif os(macOS)
    private func setDeviceConfig(completion: @escaping @Sendable() -> Void) {
        var keychainManager = VxKeychainManager()
        keychainManager.appleId = UUID().uuidString.replacingOccurrences(of: "-", with: "")

        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osVersionString = "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
        let modelName = {
            var size = 0
            sysctlbyname("hw.model", nil, &size, nil, 0)
            var model = [CChar](repeating: 0, count: size)
            sysctlbyname("hw.model", &model, &size, nil, 0)
            return String(cString: model)
        }()
        let resolution = {
            if let screen = NSScreen.main {
                let size = screen.frame.size
                let scale = screen.backingScaleFactor
                return "\(Int(size.width * scale))x\(Int(size.height * scale))"
            }
            return "unknown"
        }()

        let deviceConfig = VxDeviceConfig(
            carrier_region: "",
            os: osVersionString,
            battery: 100,
            deviceOsVersion: osVersionString,
            deviceName: {
                var hostname = [CChar](repeating: 0, count: 256)
                gethostname(&hostname, 256)
                let name = String(cString: hostname)
                return name.isEmpty ? "Mac" : name.removingWhitespaces()
            }(),
            UDID: keychainManager.UDID,
            deviceModel: modelName.removingWhitespaces(),
            resolution: resolution,
            appleId: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
            idfaStatus: "",
            devicePlatform: "MACOS",
            deviceType: "desktop"
        )
        self.deviceConfig = deviceConfig
        completion()
    }
    #endif
    
    
    // MARK: - Private Helper Methods

    private func handlePurchaseResult(_ product: any VxPurchaseProduct, success: Bool, completion: (@Sendable (Bool) -> Void)?) {
        guard success else {
            completion?(false)
            return
        }

        switch product.productType {
        case .autoRenewableSubscription, .nonRenewableSubscription:
            completion?(true)
        case .nonConsumable:
            saveNonConsumablePurchase(productIdentifier: product.productIdentifier)
            completion?(true)
        default:
            completion?(true)
        }
    }
}


//MARK: - Protocols
extension VxHub: VxAttributionDelegate {
    public func onConversionDataSuccess(_ info: [AnyHashable: Any]) {
        self.delegate?.onConversionDataSuccess(info)
    }

    public func onConversionDataFail(_ error: any Error) {
        self.delegate?.onConversionDataFail(error)
    }
}

extension VxHub: VxReachabilityDelegate{
    public func reachabilityStatusChanged(_ userInfo: [String : Any]) {
        guard let isConnected = userInfo["isConnected"] as? Bool
        else {
            VxLogger.shared.error("Reachability status changed with invalid userInfo")
            return
        }
        
        self.isConnectedToInternet = isConnected
        self.delegate?.vxHubDidChangeNetworkStatus(
            isConnected: isConnected,
            connectionType: currentConnectionType
        )
        self.handleConnectivityChange(isConnected: isConnected)
    }
}

extension VxHub: ASAuthorizationControllerDelegate {
    public func authorizationController(controller: ASAuthorizationController,
                                        didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let appleIDCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let identityToken = appleIDCredential.identityToken,
              let token = String(data: identityToken, encoding: .utf8) else {
            appleSignInCompletion?(nil, NSError(domain: "VxHub", code: -1,
                                                userInfo: [NSLocalizedDescriptionKey: "Failed to get identity token"]))
            return
        }
        
        let keychainManager = VxKeychainManager()
        let accountId = appleIDCredential.user
        var displayName: String?
        if let givenName = appleIDCredential.fullName?.givenName,
           let lastName = appleIDCredential.fullName?.familyName {
            displayName = "\(givenName) \(lastName)"
        }else{
            displayName = keychainManager.getAppleLoginFullName()
        }
        
        let appleIdCredentialMail = appleIDCredential.email
        var jwtDecodedMail: String?
        if let identityTokenData = appleIDCredential.identityToken,
           let identityTokenString = String(data: identityTokenData, encoding: .utf8) {
            if let payload = VxHub.decodeJWTPayload(identityTokenString) {
                jwtDecodedMail = payload["email"] as? String ?? keychainManager.getAppleEmail()
            }
        }
        
        let unwrappedMail = appleIdCredentialMail ?? jwtDecodedMail
        let capturedDisplayName = displayName
        Task {
            do {
                let signedIn = try await VxHub.shared.completeSocialSignIn(
                    provider: .apple,
                    token: token,
                    accountId: accountId,
                    name: capturedDisplayName,
                    email: unwrappedMail
                )
                guard signedIn else {
                    throw VxHubError.signInFailed(provider: "Apple", reason: "Sign in failed")
                }
                await MainActor.run {
                    VxKeychainManager().setAppleLoginDatas(capturedDisplayName, unwrappedMail)
                    VxHub.shared.shareSignInWithProviders(name: capturedDisplayName, email: unwrappedMail)
                    VxLogger.shared.success("Sign in with Apple success")
                    VxHub.shared.finishAppleSignIn(true, nil)
                }
            } catch {
                VxLogger.shared.error("Sign in with Apple failed: \(error)")
                await MainActor.run { VxHub.shared.finishAppleSignIn(nil, error) }
            }
        }
    }

    /// Hands the result over once; a later sign-in brings its own completion.
    private func finishAppleSignIn(_ isSuccess: Bool?, _ error: Error?) {
        let completion = appleSignInCompletion
        appleSignInCompletion = nil
        completion?(isSuccess, error)
    }

    public func authorizationController(controller: ASAuthorizationController,
                                        didCompleteWithError error: Error) {
        appleSignInCompletion?(nil, error)
        appleSignInCompletion = nil
    }
}

extension VxHub: ASAuthorizationControllerPresentationContextProviding {
    public func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        #if canImport(UIKit)
        return UIApplication.shared.topViewController()?.view.window ?? UIWindow()
        #elseif os(macOS)
        return NSApplication.shared.keyWindow ?? NSWindow()
        #endif
    }
}

// MARK: - JWT Decode Helper
extension VxHub {
    static func decodeJWTPayload(_ jwt: String) -> [String: Any]? {
        let segments = jwt.split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

public enum VxPaywallPresentationStyle: Int {
    case present
    case push
}

// MARK: - Async/Await Public API
public extension VxHub {

    #if canImport(UIKit)
    func initialize(
        config: VxHubConfig,
        delegate: VxHubDelegate? = nil,
        launchOptions: [UIApplication.LaunchOptionsKey: Any]?,
        application: UIApplication
    ) async throws -> VxHubInitResult {
        VxProviderRegistry.shared.autoRegister()
        self.config = config
        self.restoreLastKnownState(for: config)
        self.delegate = delegate
        self.launchOptions = launchOptions
        return try await runColdStartAsync { try await self.configureHubAsync(application: application) }
    }
    #else
    func initialize(
        config: VxHubConfig,
        delegate: VxHubDelegate? = nil
    ) async throws -> VxHubInitResult {
        VxProviderRegistry.shared.autoRegister()
        self.config = config
        self.restoreLastKnownState(for: config)
        self.delegate = delegate
        return try await runColdStartAsync { try await self.configureHubAsync() }
    }
    #endif

    func start(restoreTransactions: Bool = false) async throws -> Bool {
        return try await withCheckedThrowingContinuation { continuation in
            self.startHub(restoreTransactions: restoreTransactions) { success in
                continuation.resume(returning: success)
            }
        }
    }

    func purchase(_ productToBuy: any VxPurchaseProduct) async -> Bool {
        await withCheckedContinuation { continuation in
            self.purchase(productToBuy) { success in
                continuation.resume(returning: success)
            }
        }
    }

    func restorePurchases() async throws -> (Bool, Bool, String?) {
        try await withCheckedThrowingContinuation { continuation in
            self.restorePurchases { hasActiveSubscription, hasActiveNonConsumable, error in
                continuation.resume(returning: (hasActiveSubscription, hasActiveNonConsumable, error))
            }
        }
    }

    func downloadVideo(from url: String) async throws {
        try await downloadManager.downloadVideo(from: url)
    }

    func downloadImage(from url: String, isLocalized: Bool = false) async throws {
        try await downloadManager.downloadImage(from: url, isLocalized: isLocalized)
    }

    func downloadImages(from urls: [String], isLocalized: Bool = false) async -> [String] {
        await withCheckedContinuation { continuation in
            self.downloadImages(from: urls, isLocalized: isLocalized) { downloadedUrls in
                continuation.resume(returning: downloadedUrls)
            }
        }
    }

    #if canImport(UIKit)
    func getDownloadedImage(from url: String, isLocalized: Bool = false) async -> UIImage? {
        guard let parsedUrl = URL(string: url) else { return nil }
        return await VxFileManager().getUiImage(url: parsedUrl.absoluteString, isLocalized: isLocalized)
    }
    #endif

    func getDownloadedImage(from url: String, isLocalized: Bool = false) async -> Image? {
        guard let parsedUrl = URL(string: url) else { return nil }
        return await VxFileManager().getImage(url: parsedUrl.absoluteString, isLocalized: isLocalized)
    }

    #if canImport(UIKit)
    func getImages(from urls: [String], isLocalized: Bool = false) async -> [UIImage] {
        await withTaskGroup(of: UIImage?.self) { group in
            for url in urls {
                group.addTask {
                    guard let parsedUrl = URL(string: url) else { return nil }
                    return await VxFileManager().getUiImage(url: parsedUrl.absoluteString, isLocalized: isLocalized)
                }
            }
            var images = [UIImage]()
            for await image in group {
                if let image = image {
                    images.append(image)
                }
            }
            return images
        }
    }
    #endif

    func getImages(from urls: [String], isLocalized: Bool) async -> [Image] {
        await withTaskGroup(of: Image?.self) { group in
            for url in urls {
                group.addTask {
                    guard let parsedUrl = URL(string: url) else { return nil }
                    return await VxFileManager().getImage(url: parsedUrl.absoluteString, isLocalized: isLocalized)
                }
            }
            var images = [Image]()
            for await image in group {
                if let image = image {
                    images.append(image)
                }
            }
            return images
        }
    }

    #if canImport(UIKit)
    func signInWithGoogle(
        presenting viewController: UIViewController
    ) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            self.signInWithGoogle(presenting: viewController) { isSuccess, error in
                if let error = error {
                    continuation.resume(throwing: VxHubError.signInFailed(provider: "Google", reason: error.localizedDescription))
                } else {
                    continuation.resume(returning: isSuccess ?? false)
                }
            }
        }
    }
    #endif

    #if canImport(UIKit)
    func signInWithApple(
        presenting viewController: UIViewController
    ) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            self.signInWithApple(presenting: viewController) { isSuccess, error in
                if let error = error {
                    continuation.resume(throwing: VxHubError.signInFailed(provider: "Apple", reason: error.localizedDescription))
                } else {
                    continuation.resume(returning: isSuccess ?? false)
                }
            }
        }
    }
    #elseif os(macOS)
    func signInWithApple() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            self.signInWithApple { isSuccess, error in
                if let error = error {
                    continuation.resume(throwing: VxHubError.signInFailed(provider: "Apple", reason: error.localizedDescription))
                } else {
                    continuation.resume(returning: isSuccess ?? false)
                }
            }
        }
    }
    #endif

    func deleteAccount() async throws -> (Bool, String?) {
        try await withCheckedThrowingContinuation { continuation in
            self.deleteAccount { isSuccess, errorMessage in
                continuation.resume(returning: (isSuccess, errorMessage))
            }
        }
    }

    func handleLogout() async throws -> ((any VxPurchaseCustomerInfo)?, Bool) {
        try await withCheckedThrowingContinuation { continuation in
            self.handleLogout { info, success in
                continuation.resume(returning: (info, success))
            }
        }
    }

    func validateQrCode(token: String) async throws -> (Bool, String?) {
        try await withCheckedThrowingContinuation { continuation in
            self.validateQrCode(token: token) { isSuccess, errorMessage in
                continuation.resume(returning: (isSuccess, errorMessage))
            }
        }
    }

    func usePromoCode(_ code: String) async -> VxPromoCode {
        await withCheckedContinuation { continuation in
            self.usePromoCode(code) { promoCode in
                continuation.resume(returning: promoCode)
            }
        }
    }

    func getTicketsUnseenStatus() async throws -> (Bool, String?) {
        try await withCheckedThrowingContinuation { continuation in
            self.getTicketsUnseenStatus { isSuccess, errorMessage in
                continuation.resume(returning: (isSuccess, errorMessage))
            }
        }
    }

    func claimRetentionCoinGift() async throws -> VxClaimRetentionCoinGiftResponse {
        try await VxNetworkManager().claimRetentionCoinGift()
    }

    func changePreferredLanguage(to languageCode: String) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            self.changePreferredLanguage(to: languageCode) { success in
                continuation.resume(returning: success)
            }
        }
    }

    #if canImport(UIKit)
    func downloadLottieAnimation(from urlString: String?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            guard let provider = VxProviderRegistry.shared.animationProvider else {
                continuation.resume()
                return
            }
            provider.downloadAnimation(from: urlString) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
    #endif

    func getRevenueCatPremiumState() async -> Bool {
        await withCheckedContinuation { continuation in
            self.getRevenueCatPremiumState { isPremium in
                continuation.resume(returning: isPremium)
            }
        }
    }
}

// MARK: - Async Internal Implementation
private extension VxHub {

    #if canImport(UIKit)
    func configureHubAsync(application: UIApplication? = nil) async throws -> VxHubInitResult {
        await setDeviceConfigAsync()

        self.setupReachability()
        VxLogger.shared.setLogLevel(config?.logLevel ?? .verbose)
        #if os(iOS)
        if let application {
            VxProviderRegistry.shared.facebookProvider?.setupFacebook(
                application: application,
                didFinishLaunching: launchOptions)
        }
        #endif

        announceLastKnownState()
        let networkManager = VxNetworkManager()
        let (response, _) = try await networkManager.registerDevice()

        if response.device?.banStatus == true {
            self.delegate?.vxHubDidReceiveBanned()
            return .banned
        }

        let shouldForceUpdate = try await checkForceUpdateAsync(response: response)
        if shouldForceUpdate {
            return .forceUpdateRequired
        }

        self.setFirstLaunch(from: response)
        if self.config?.requestAtt == true {
            self.requestAtt()
        }
        if response.thirdParty?.appsflyerDevKey != nil,
           response.thirdParty?.appsflyerAppId != nil {
            VxProviderRegistry.shared.attributionProvider?.start()
        }
        try await downloadExternalAssetsAsync(from: response)

        VxLogger.shared.success("Initialized successfully")
        self.delegate?.vxHubDidInitialize()
        VxSessionTracker.shared.start()
        return .success
    }
    #else
    func configureHubAsync() async throws -> VxHubInitResult {
        await setDeviceConfigAsync()

        self.setupReachability()
        VxLogger.shared.setLogLevel(config?.logLevel ?? .verbose)

        announceLastKnownState()
        let networkManager = VxNetworkManager()
        let (response, _) = try await networkManager.registerDevice()

        if response.device?.banStatus == true {
            self.delegate?.vxHubDidReceiveBanned()
            return .banned
        }

        let shouldForceUpdate = try await checkForceUpdateAsync(response: response)
        if shouldForceUpdate {
            return .forceUpdateRequired
        }

        self.setFirstLaunch(from: response)
        try await downloadExternalAssetsAsync(from: response)

        VxLogger.shared.success("Initialized successfully")
        self.delegate?.vxHubDidInitialize()
        VxSessionTracker.shared.start()
        return .success
    }
    #endif

    func setDeviceConfigAsync() async {
        await withCheckedContinuation { continuation in
            setDeviceConfig {
                continuation.resume()
            }
        }
    }

    func checkForceUpdateAsync(response: DeviceRegisterResponse?) async throws -> Bool {
        guard let forceUpdate = response?.config?.forceUpdate,
              let serverStoreVersion = response?.config?.storeVersion,
              forceUpdate == true else {
            return false
        }

        let networkManager = VxNetworkManager()
        let appStoreVersion = try await networkManager.getAppStoreVersion()

        guard let appStoreVersion = appStoreVersion else {
            return false
        }

        if appStoreVersion == serverStoreVersion {
            await MainActor.run {
                self.delegate?.vxHubDidReceiveForceUpdate()
            }
            return true
        }

        return false
    }

    func downloadExternalAssetsAsync(from response: DeviceRegisterResponse?) async throws {
        let translations = response?.config?.localizationUrl
        try await withThrowingTaskGroup(of: Void.self) { group in
            // Download localizables
            if waitsForTranslations {
                group.addTask {
                    try await self.downloadManager.downloadLocalizables(from: translations)
                    self.rememberLaunch(translations: translations)
                }
            } else {
                downloadManager.downloadLocalizables(from: translations) { _ in
                    self.rememberLaunch(translations: translations)
                }
            }

            // Download Google Service Info Plist (only first launch)
            if isFirstLaunch {
                group.addTask {
                    let url = try await self.downloadManager.downloadGoogleServiceInfoPlist(from: response?.thirdParty?.firebaseConfigUrl ?? "")

                    await MainActor.run {
                        if let firebaseProvider = VxProviderRegistry.shared.firebaseProvider {
                            if let url {
                                firebaseProvider.configure(path: url)
                                VxFirebasePushCoordinator.shared.firebaseConfigured()
                                VxProviderRegistry.shared.purchaseProvider?.setFirebaseAppInstanceID(firebaseProvider.appInstanceId)
                            } else {
                                let fileName = "GoogleService-Info.plist"
                                let manager = VxFileManager()
                                let savedFileURL = manager.vxHubDirectoryURL(for: .thirdPartyDir).appendingPathComponent(fileName)
                                firebaseProvider.configure(path: savedFileURL)
                                VxFirebasePushCoordinator.shared.firebaseConfigured()
                                VxProviderRegistry.shared.purchaseProvider?.setFirebaseAppInstanceID(firebaseProvider.appInstanceId)
                            }
                        }
                    }
                }
            }

            // Fetch and process products
            group.addTask {
                await self.fetchAndProcessProductsAsync()
            }

            try await group.waitForAll()
        }

        if self.isFirstLaunch {
            self.isFirstLaunch = false
        }
    }

    func fetchAndProcessProductsAsync() async {
        guard let purchaseProvider = VxProviderRegistry.shared.purchaseProvider else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            purchaseProvider.requestProducts { products in
                let networkManager = VxNetworkManager()
                networkManager.getProducts { networkProducts in
                    self.config?.responseQueue.async { [weak self] in
                        guard let self = self else {
                            continuation.resume()
                            return
                        }

                        purchaseProvider.getCustomerInfo { (purchaserInfo, error) in
                            @Sendable func processProducts(with customerInfo: (any VxPurchaseCustomerInfo)?) {
                                nonisolated(unsafe) var vxProducts = [VxStoreProduct]()
                                let vxProductsLock = NSLock()
                                let discountGroup = DispatchGroup()
                                let keychain = VxKeychainManager()
                                for product in products {
                                    if let matchingNetworkProduct = networkProducts?.first(where: { $0.storeIdentifier == product.productIdentifier }) {
                                        let productType = VxProductType(rawValue: product.productType.rawValue) ?? .consumable
                                        let isNonConsumable = productType == .nonConsumable

                                        if isNonConsumable && keychain.isNonConsumableActive(product.productIdentifier) {
                                            continue
                                        }

                                        discountGroup.enter()
                                        purchaseProvider.checkTrialOrIntroDiscountEligibility(product: product) { isEligible in
                                            let vxProduct = VxStoreProduct(
                                                storeProduct: product,
                                                isDiscountOrTrialEligible: isEligible,
                                                initialBonus: matchingNetworkProduct.initialBonus,
                                                renewalBonus: matchingNetworkProduct.renewalBonus,
                                                vxProductType: productType
                                            )
                                            vxProductsLock.lock()
                                            vxProducts.append(vxProduct)
                                            vxProductsLock.unlock()
                                            discountGroup.leave()
                                        }
                                    }
                                }

                                discountGroup.notify(queue: self.config?.responseQueue ?? .main) {
                                    self.revenueCatProducts = vxProducts
                                    continuation.resume()
                                }
                            }

                            if UserDefaults.lastRestoredDeviceVid != VxHub.shared.deviceInfo?.vid,
                               self.isSimulator() == false {
                                VxLogger.shared.log("Restoring purchases for fresh account", level: .info)
                                UserDefaults.lastRestoredDeviceVid = VxHub.shared.deviceInfo?.vid
                                processProducts(with: purchaserInfo)
                            } else {
                                processProducts(with: purchaserInfo)
                            }
                        }
                    }
                }
            }
        }
    }
}

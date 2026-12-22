# VxHub iOS SDK

Server-driven iOS monetization & engagement SDK. Wraps 13+ services (RevenueCat, Amplitude, OneSignal, AppsFlyer, Firebase, Sentry, etc.) under a single API. All 3rd-party API keys come from the backend — the only key you need is `hubId`.

- **Platform:** iOS 16+, Swift 6.0, Swift Package Manager
- **SPM URL:** `https://github.com/ersel95/VxHub-iOS.git`
- **Architecture:** Singleton (`VxHub.shared`) + server-driven config
- **Key concept:** Developer provides `hubId` → backend returns all 3rd-party keys & config at runtime

## This branch: `marketer`

`light-mode` plus AppsFlyer, Facebook, Google Sign-In, SDWebImage, Lottie and the Keychain, for apps that run ads. Not
included: Amplitude (events and experiments), OneSignal, Sentry, NotificationBanner; their calls do nothing.

- Changes for every app go to `light-mode` first, then `git merge origin/light-mode` here. Never merge this branch back.
- Every push here that passes the tests releases a version (`.github/workflows/release.yml`): `feat:` raises the minor,
  `feat!:` or `BREAKING CHANGE:` the major, anything else the patch; `[skip ci]` releases nothing. Apps add the package
  with "Up to Next Major Version". Keep dependencies on versions: SwiftPM refuses a version that needs a branch.
- The providers register themselves; keys come from the panel. The app adds its own Google and Facebook (`fb<app id>`)
  URL schemes, and calls `VxHub.shared.openFbUrlIfNeeded(url:)` from its URL handler.
- `VxKeychainStore` moves what `light-mode` kept in UserDefaults (device id, session) to the Keychain on first use. An
  app that goes back to `light-mode` afterwards loses those values.

## Quick Start (SwiftUI + AppDelegate)

```swift
import SwiftUI
import VxHub

@main
struct MyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let config = VxHubConfig(hubId: "YOUR_HUB_ID", environment: .prod, logLevel: .verbose)
        VxHub.shared.initialize(config: config, delegate: self, launchOptions: launchOptions, application: application)
        return true
    }

    // IMPORTANT: Warm start — call on every foreground return
    func applicationDidBecomeActive(_ application: UIApplication) {
        VxHub.shared.start()
    }
}

extension AppDelegate: VxHubDelegate {
    func vxHubDidInitialize() { /* SDK ready — products, localization, config loaded */ }
    func vxHubDidStart() { }
    func vxHubDidFailWithError(error: String?) { print("VxHub error: \(error ?? "unknown")") }
}
```

## Async/Await Quick Start

```swift
class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Task {
            let config = VxHubConfig(hubId: "YOUR_HUB_ID", environment: .prod)
            let result = try await VxHub.shared.initialize(
                config: config, delegate: self, launchOptions: launchOptions, application: application)
            switch result {
            case .success: print("SDK ready")
            case .banned: print("Device banned")
            case .forceUpdateRequired: print("Update required")
            }
        }
        return true
    }
}
```

## Info.plist Requirements

```xml
<!-- ATT (required if requestAtt: true) -->
<key>NSUserTrackingUsageDescription</key>
<string>We use this to provide personalized ads</string>

<!-- Google Sign-In URL Scheme (REVERSED_CLIENT_ID from GoogleService-Info.plist) -->
<key>CFBundleURLTypes</key>
<array>
    <dict>
        <key>CFBundleURLSchemes</key>
        <array>
            <string>com.googleusercontent.apps.YOUR_ID</string>
        </array>
    </dict>
</array>

<!-- App detection (canOpenURL) -->
<key>LSApplicationQueriesSchemes</key>
<array>
    <string>instagram</string>
    <string>twitter</string>
    <string>tiktok</string>
    <string>snapchat</string>
    <string>whatsapp</string>
    <string>telegram</string>
    <string>fb</string>
    <string>pinterest</string>
</array>
```

## Public API Index

### Initialization & Lifecycle
- `VxHub.shared.initialize(config:delegate:launchOptions:application:)` — cold start
- `VxHub.shared.initialize(config:delegate:sceneOptions:)` — scene-based cold start
- `VxHub.shared.start(restoreTransactions:completion:)` — warm start (call in applicationDidBecomeActive)
- `async initialize(config:delegate:launchOptions:application:) -> VxHubInitResult` — async cold start
- `async start(restoreTransactions:) -> Bool` — async warm start

### Properties
- `isPremium: Bool` — current subscription status
- `balance: Int` — user coin balance
- `revenueCatProducts: [VxStoreProduct]` — available products (populated after init)
- `deviceInfo: VxDeviceInfo?` — server response data
- `remoteConfig: [String: Any]` — remote config dictionary
- `isConnectedToInternet: Bool` — network status
- `preferredLanguage: String?` — current language code
- `supportedLanguages: [String]` — backend-defined languages
- `appStoreId: String` — App Store ID from backend

### Purchases
- `purchase(_ product: StoreProduct, completion:)` — buy a product
- `restorePurchases(completion:)` — restore purchases
- `getRevenueCatPremiumState(completion:)` — check live premium status
- `saveNonConsumablePurchase(productIdentifier:)` — persist non-consumable

### Paywall & Promo
- `showMainPaywall(from:configuration:presentationStyle:completion:onRestoreStateChange:onReedemCodeButtonTapped:)` — show paywall
- `showPromoOffer(from:productIdentifier:productToCompareIdentifier:presentationStyle:type:completion:)` — show promo

### Authentication

**Providers**
- `signInWithGoogle(presenting:completion:)` — Google Sign-In
- `signInWithApple(presenting:completion:)` — Apple Sign-In
- `handleLogout(completion:)` — logout across all services
- `deleteAccount(completion:)` — delete the device's account record

**Accounts (email + password)**

Accounts belong to the *project*, so the iOS, Android and Web builds of one
product share them. Which methods exist is set in the VxHub panel and read from
`authConfig` — switching Google on for a project needs no app release.

- `currentUser: VxUser?` / `isAuthenticated: Bool` / `authConfig: VxAuthConfig?`
- `signUp(email:password:name:)` / `signIn(email:password:)`
- `forgotPassword(email:)` / `resetPassword(email:code:newPassword:)`
- `verifyEmail(code:)` / `resendVerificationCode()`
- `changePassword(current:new:)` / `updateProfile(name:profilePicture:)`
- `refreshCurrentUser()` / `signOut(allDevices:)` / `deleteAuthenticatedAccount()`

Every method has both an `async throws` form and a completion form taking
`Result<T, VxHubError>`. Failures carry the API's code — `INVALID_CREDENTIALS`,
`EMAIL_ALREADY_REGISTERED`, `PASSWORD_TOO_SHORT:10`, `INVALID_CODE`,
`EMAIL_NOT_VERIFIED` — via `VxHubError.authFailed(code:statusCode:)`, so an app
branches on the reason rather than on prose.

**Ready-made screens**
- `showAuth(from:configuration:startingAt:completion:)` — UIKit
- `VxAuthView(configuration:startingAt:onFinish:)` — SwiftUI
- `VxAuthObserver` — observable `user` / `isAuthenticated` / `config`
- `VxAuthConfiguration` — colours, fonts, logo, guest option; all defaulted

The screens draw only the providers the panel enabled, and turn API codes into
sentences a person can act on.

**Sessions**

Tokens live in the Keychain and survive relaunches. The access token is
refreshed silently — including once on a 401, after which the request is
retried. When a session genuinely cannot continue the SDK clears it and calls
`vxHubUserSessionExpired()`, which is the app's cue to show its sign-in screen.

### Support
- `showContactUs(from:configuration:)` — show the support chats (AI assistant and team; set up in the panel)
- `getTicketsUnseenStatus(completion:)` — check unread tickets

### Analytics
- `logAmplitudeEvent(eventName:properties:)` — log Amplitude event
- `logAppsFlyerEvent(eventName:values:)` — log AppsFlyer event
- `getVariantPayload(for:) -> [String: Any]?` — A/B test variant

### Media
- `downloadImage(from:isLocalized:completion:)` — download image
- `getDownloadedImage(from:isLocalized:completion:)` — get cached UIImage or SwiftUI Image
- `downloadVideo(from:completion:)` / `getDownloadedVideoPath(from:) -> URL?`
- `vxSetImage(on:with:...)` — SDWebImage wrapper for UIImageView
- `createAndPlayAnimation(name:in:tag:...)` — Lottie playback
- `downloadLottieAnimation(from:completion:)` — download Lottie JSON
- `compressImage(_:maxDimension:quality:maxSize:) -> UIImage`

### Utility
- `showEula(isFullScreen:showCloseButton:)` / `showPrivacy(...)` — legal pages
- `presentWebUrl(url:isFullScreen:showCloseButton:)` — open URL in-app
- `requestReview()` — smart App Store review prompt
- `changePreferredLanguage(to:completion:)` — switch language
- `showBanner(_:type:font:buttonLabel:action:)` — in-app notification banner
- `requestAttPerm()` — trigger ATT dialog
- `usePromoCode(_:completion:)` — validate promo code
- `validateQrCode(token:completion:)` — QR login
- `claimRetentionCoinGift(completion:)` / `markRetentionCoinAsGiven()` / `hasGivenRetentionCoin()`
- `setupReachability()` / `resetReachability()` / `killReachability()`
- `startSentry(dsn:config:)` / `stopSentry()`
- `configureDeviceInset()`

## Key Types
- `VxHubConfig` — SDK configuration (hubId, environment, logLevel, requestAtt)
- `VxHubDelegate` — callback protocol (required: didInitialize, didStart, didFailWithError)
- `VxHubInitResult` — async init result (.success, .banned, .forceUpdateRequired)
- `VxHubError` — typed errors for async API
- `VxMainPaywallConfiguration` — paywall UI config
- `VxSupportConfiguration` — support UI theme (30+ color params, all with defaults)
- `VxStoreProduct` — product with eligibility & bonus info
- `VxBannerTypes` — .success, .error, .warning, .info, .debug
- `VxFont` — .rounded, .system(name), .custom(name)

## Important Notes
- **Server-driven:** No hardcoded API keys. Backend returns RevenueCat, Amplitude, OneSignal, AppsFlyer, Firebase, Sentry keys based on `hubId`.
- **Warm start required:** Call `VxHub.shared.start()` in `applicationDidBecomeActive` to re-register device.
- **Products available after init:** `revenueCatProducts` is empty until `vxHubDidInitialize()` fires.
- **Support chat code:** `Support/Chat/`: `VxSupportChatModel` (sending, polling, consent; tested against a fake `VxSupportService`), `VxSupportChatView` (SwiftUI), `VxSupportChatController`. New texts need a `defaultValue` and a row in the integration guide's table.
- **Firebase push is part of `VxHub`** (`VxHubFirebase/VxFirebasePushProviderImpl`) and registers itself. It starts once the panel sent a Firebase file and the app called `setAPNsToken(_: Data)`. Messaging subclasses the app delegate; `VxAppDelegateForwarding` keeps a SwiftUI app's own notification methods working.
- **UIKit-based UI:** Paywall and Support are UIKit ViewControllers. Use `UIViewControllerRepresentable` for SwiftUI.
- **GoogleService-Info.plist:** Downloaded automatically from backend — do NOT bundle manually.
- **Offline start:** `isPremium`, `balance` and `remoteConfig` are restored from disk (per hub) at `initialize`, before any network call, so a subscriber who launches offline stays premium. Every later value overwrites them — a server answer of "not premium" clears premium.
- **Fast launch (optional):** implement `vxHubDidRestoreLastKnownState()` to open the app before the network answers. It fires once per process, only when the server let in an earlier launch of the same app version and language (register answered, translations here, no ban or forced update). Premium, balance, remote config and translations are the last known ones; `revenueCatProducts` is empty and `deviceInfo` nil until `vxHubDidInitialize()`. A ban, a forced update or a failure can still arrive after the app opened: show those screens over it, and make paywalls wait for products.
- **Translations do not hold a repeat launch:** with stored strings of the same version and language, a newer file is applied behind `vxHubDidInitialize()`. The two launch files time out after 10 s.
- **Failed cold start is retried:** after `initialize` fails (no network), `start()` retries it, and so does the network coming back (once per offline→online switch). The retry ends like a normal cold start: `vxHubDidInitialize()` on success, `vxHubDidFailWithError` on failure. A successful cold start is never repeated, and attempts never overlap (a second `initialize` joins the running one).

## Detailed Documentation
- [Integration Guide](docs/integration-guide.md) — step-by-step with full code examples
- [API Reference](docs/api-reference.md) — complete method signatures and types
- [Troubleshooting](docs/troubleshooting.md) — common issues and fixes

## SwiftUI Quick Start

For a pure SwiftUI app, use `@UIApplicationDelegateAdaptor` for lifecycle hooks and `VxHubObserver` for reactive state:

```swift
import SwiftUI
import VxHub

@main
struct MyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject var hub = VxHubObserver()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(hub)
        }
    }
}

class AppDelegate: NSObject, UIApplicationDelegate, VxHubDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let config = VxHubConfig(hubId: "YOUR_HUB_ID", environment: .prod, logLevel: .verbose)
        VxHub.shared.initialize(config: config, delegate: self, launchOptions: launchOptions, application: application)
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        VxHub.shared.start()
    }

    func vxHubDidInitialize() { }
    func vxHubDidStart() { }
    func vxHubDidFailWithError(error: String?) { }
}

struct ContentView: View {
    @EnvironmentObject var hub: VxHubObserver
    @State private var showPaywall = false
    @State private var showSupport = false

    var body: some View {
        NavigationStack {
            VStack {
                Text("Premium: \(hub.isPremium ? "Yes" : "No")")
                Text("Balance: \(hub.balance)")

                Button("Show Paywall") { showPaywall = true }
                Button("Contact Support") { showSupport = true }
            }
            .fullScreenCover(isPresented: $showPaywall) {
                VxPaywallView(
                    configuration: VxMainPaywallConfiguration(),
                    onPurchaseSuccess: { productId in showPaywall = false },
                    onDismiss: { showPaywall = false }
                )
            }
            .sheet(isPresented: $showSupport) {
                VxSupportView(configuration: VxSupportConfiguration())
            }
        }
    }
}
```

## SwiftUI Components

VxHub provides UIViewControllerRepresentable wrappers so UIKit-based screens can be used seamlessly in SwiftUI:

### VxPaywallView

Wraps the paywall UIViewController for SwiftUI presentation.

```swift
VxPaywallView(
    configuration: VxMainPaywallConfiguration(),
    onPurchaseSuccess: { productId in
        print("Purchased: \(productId)")
    },
    onDismiss: {
        print("Paywall dismissed")
    }
)
```

### VxAuthView

Wraps the sign-in flow for SwiftUI. It needs no arguments to decide what to
draw: the available methods come from the panel.

```swift
@StateObject private var auth = VxAuthObserver()

// ...
.fullScreenCover(isPresented: $showAuth) {
    VxAuthView(configuration: VxAuthConfiguration(showsGuestOption: true)) { result in
        if case .signedIn(let user) = result {
            print("Signed in as \(user.email ?? user.id)")
        }
        showAuth = false
    }
}
```

### VxSupportView

Wraps the support/contact-us UIViewController for SwiftUI presentation.

```swift
VxSupportView(configuration: VxSupportConfiguration())
// A new chat with the message already written; nothing is sent until the user taps send
VxSupportView(newChatDraft: "I need help with …")
```

### VxPromoOfferView

Wraps the promo offer UIViewController for SwiftUI presentation.

```swift
VxPromoOfferView(
    productIdentifier: "com.app.yearly",
    productToCompareIdentifier: "com.app.monthly",
    type: .discount,
    completion: { success in
        print("Promo result: \(success)")
    }
)
```

### VxHubObserver

An `ObservableObject` that publishes VxHub state changes for SwiftUI views. Inject it via `@EnvironmentObject` or `@StateObject`.

```swift
@StateObject var hub = VxHubObserver()

// Access published properties
hub.isPremium   // Bool
hub.balance     // Int
```

## Gotchas & Common Pitfalls

1. **Warm start is required:** You MUST call `VxHub.shared.start()` in `applicationDidBecomeActive`. Forgetting this will cause the device to not re-register on foreground, leading to stale state.

2. **Products are empty before init:** `VxHub.shared.revenueCatProducts` is an empty array until `vxHubDidInitialize()` fires. Do not attempt to show a paywall before initialization completes.

3. **showContactUs uses the navigation it finds:** pushed inside a UINavigationController, otherwise presented modally. In SwiftUI, use `VxSupportView` instead.

4. **GoogleService-Info.plist is auto-downloaded:** Do NOT manually add GoogleService-Info.plist to your bundle -- VxHub downloads it from the backend during initialization.

5. **Scene lifecycle compatibility:** For SceneDelegate-based apps, call `VxHub.shared.start()` in `sceneDidBecomeActive(_:)` instead of `applicationDidBecomeActive(_:)`.

6. **Thread safety:** All VxHub.shared properties are thread-safe. Completion handlers are always called on the main thread.

7. **ATT permission timing:** If `requestAtt: true` in VxHubConfig, the ATT dialog appears during initialization. Ensure `NSUserTrackingUsageDescription` is in Info.plist.

## Error Handling

### Async API

The async API throws `VxHubError`, a typed error enum with cases such as:

- `.signInFailed` — Google or Apple sign-in failed
- `.purchaseFailed` — RevenueCat purchase did not complete
- `.initializationFailed` — SDK cold start failed
- `.networkError` — transport-level failure

```swift
do {
    let result = try await VxHub.shared.initialize(
        config: config, delegate: self, launchOptions: launchOptions, application: application)
} catch let error as VxHubError {
    // Handle typed error
}
```

### Callback API

The callback-based API uses a `(Bool, String?)` pattern -- `Bool` indicates success, and the optional `String` carries an error message on failure.

```swift
VxHub.shared.purchase(product) { success, errorMessage in
    if success {
        // Purchase completed
    } else {
        print("Purchase failed: \(errorMessage ?? "unknown")")
    }
}
```

### Retry Behavior

- Network failures retry automatically (2 retries with 1-second delay for transport errors).
- A cold start that failed is retried by the next `start()` and when connectivity returns (see Important Notes).
- Silent failures: `downloadImage` / `downloadVideo` call their completion with an error if the URL is nil.
- `showMainPaywall` completion returns `(false, nil)` if the user dismisses without purchasing.

## Testing Integration

```bash
# Run tests
swift test

# Build check
swift build
```

**Note:** Tests that require Keychain access may behave differently in CI environments. The test suite is designed to be resilient to Keychain unavailability.

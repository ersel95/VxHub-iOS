# VxHub iOS SDK

Server-driven iOS engagement SDK. All 3rd-party API keys come from the backend — the only key you need is `hubId`.

## This branch: `light-mode-no-purchases`

`light-mode` for apps that sell nothing. Such an app should not carry a store SDK, an attribution SDK or the
tracking frameworks: they cost size and launch time, and App Review asks what they are for.

- **Gone:** RevenueCat, AppsFlyer, paywalls, store and promo offer screens, everything that buys or restores, the
  ATT prompt and the advertising identifier.
- **Firebase is optional:** its own product `VxHubFirebase` behind the package trait `Firebase`, off by default. The
  core needs none of it; pushes go through APNs. A product without the trait would still make every app download
  Firebase's packages.
- **StoreKit** stays linked for one call, the review prompt in `requestReview()`.
- [README.md](README.md) lists the API that is gone or does nothing. [INTEGRATION.md](INTEGRATION.md) is how to add it.

**Merging `light-mode` into this branch** (never back):
- Files deleted here and changed there: keep them deleted (`git rm`). They are `Sources/VxHubRevenueCat`,
  `Sources/VxHubAppsFlyer`, `Sources/VxHubCore/{Paywalls,Purchases}`, `VxPurchaseProvider`, `VxPermissionManager`,
  `PermissionConstants`, `VxGetProductsResponse`, the `VxPaywallView`/`VxStoreView`/`VxPromoOfferView` wrappers,
  `Media.xcassets/paywall`, their tests and `Package.resolved`.
- Drop new code that uses `purchaseProvider`, products or ATT; the compiler finds it.
- New files in `Sources/VxHubFirebase` that import Firebase go inside `#if Firebase`. The normal build skips them:
  `swift build --traits Firebase` compiles them (delete the `Package.resolved` it writes).
- `VxStartWithoutStoreTests` must pass: a cold start without the keys, and the `device/register` body.
- `device/register` still sends `idfa`, `appsflyer_id` and (without Firebase) `firebase_id` as `""`.

Hooks for modules that light mode does not build either (Amplitude, OneSignal, AppsFlyer events, Sentry, …) are
left as they are there: without a provider they do nothing.

- **Platform:** iOS 16+, Swift 6.0, Swift Package Manager
- **SPM URL:** `https://github.com/ersel95/VxHub-iOS.git`
- **Architecture:** Singleton (`VxHub.shared`) + server-driven config
- **Key concept:** Developer provides `hubId` → backend returns all 3rd-party keys & config at runtime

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
    func vxHubDidInitialize() { /* SDK ready — localization, config loaded */ }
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
- `isPremium: Bool` — what the server says (a promo code or the panel can grant it)
- `balance: Int` — user coin balance
- `deviceInfo: VxDeviceInfo?` — server response data
- `remoteConfig: [String: Any]` — remote config dictionary
- `isConnectedToInternet: Bool` — network status
- `preferredLanguage: String?` — current language code
- `supportedLanguages: [String]` — backend-defined languages
- `appStoreId: String` — App Store ID from backend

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
- `usePromoCode(_:completion:)` — validate promo code
- `validateQrCode(token:completion:)` — QR login
- `claimRetentionCoinGift(completion:)` / `markRetentionCoinAsGiven()` / `hasGivenRetentionCoin()`
- `setupReachability()` / `resetReachability()` / `killReachability()`
- `startSentry(dsn:config:)` / `stopSentry()`
- `configureDeviceInset()`

## Key Types
- `VxHubConfig` — SDK configuration (hubId, environment, logLevel)
- `VxHubDelegate` — callback protocol (required: didInitialize, didStart, didFailWithError)
- `VxHubInitResult` — async init result (.success, .banned, .forceUpdateRequired)
- `VxHubError` — typed errors for async API
- `VxSupportConfiguration` — support UI theme (30+ color params, all with defaults)
- `VxBannerTypes` — .success, .error, .warning, .info, .debug
- `VxFont` — .rounded, .system(name), .custom(name)

## Important Notes
- **Server-driven:** No hardcoded API keys. The backend returns the keys based on `hubId`; one that is missing is not an error.
- **Warm start required:** Call `VxHub.shared.start()` in `applicationDidBecomeActive` to re-register device.
- **Support chat code:** `Support/Chat/`: `VxSupportChatModel` (sending, polling, consent; tested against a fake `VxSupportService`), `VxSupportChatView` (SwiftUI), `VxSupportChatController`. New texts need a `defaultValue` and a row in the integration guide's table.
- **Firebase push** (`VxHubFirebase/VxFirebasePushProviderImpl`, needs the trait) registers itself. It starts once the panel sent a Firebase file and the app called `setAPNsToken(_: Data)`. Messaging subclasses the app delegate; `VxAppDelegateForwarding` keeps a SwiftUI app's own notification methods working.
- **UIKit-based UI:** Support is a UIKit ViewController. Use `VxSupportView` for SwiftUI.
- **GoogleService-Info.plist:** With `VxHubFirebase`, downloaded automatically from backend — do NOT bundle manually.
- **Offline start:** `isPremium`, `balance` and `remoteConfig` are restored from disk (per hub) at `initialize`, before any network call, so a subscriber who launches offline stays premium. Every later value overwrites them — a server answer of "not premium" clears premium.
- **Fast launch (optional):** implement `vxHubDidRestoreLastKnownState()` to open the app before the network answers. It fires once per process, only when the server let in an earlier launch of the same app version and language (register answered, translations here, no ban or forced update). Premium, balance, remote config and translations are the last known ones; `deviceInfo` is nil until `vxHubDidInitialize()`. A ban, a forced update or a failure can still arrive after the app opened: show those screens over it.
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
    @State private var showSupport = false

    var body: some View {
        NavigationStack {
            VStack {
                Text("Premium: \(hub.isPremium ? "Yes" : "No")")
                Text("Balance: \(hub.balance)")

                Button("Contact Support") { showSupport = true }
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

2. **showContactUs uses the navigation it finds:** pushed inside a UINavigationController, otherwise presented modally. In SwiftUI, use `VxSupportView` instead.

3. **GoogleService-Info.plist is auto-downloaded** (with `VxHubFirebase`): Do NOT manually add GoogleService-Info.plist to your bundle -- VxHub downloads it from the backend during initialization.

4. **Scene lifecycle compatibility:** For SceneDelegate-based apps, call `VxHub.shared.start()` in `sceneDidBecomeActive(_:)` instead of `applicationDidBecomeActive(_:)`.

5. **Thread safety:** All VxHub.shared properties are thread-safe. Completion handlers are always called on the main thread.

## Error Handling

### Async API

The async API throws `VxHubError`, a typed error enum with cases such as:

- `.signInFailed` — Google or Apple sign-in failed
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
VxHub.shared.deleteAccount { success, errorMessage in
    if success {
        // Account deleted
    } else {
        print("Failed: \(errorMessage ?? "unknown")")
    }
}
```

### Retry Behavior

- Network failures retry automatically (2 retries with 1-second delay for transport errors).
- A cold start that failed is retried by the next `start()` and when connectivity returns (see Important Notes).
- Silent failures: `downloadImage` / `downloadVideo` call their completion with an error if the URL is nil.

## Testing Integration

```bash
# Run tests
swift test

# Build check
swift build
```

**Note:** Tests that require Keychain access may behave differently in CI environments. The test suite is designed to be resilient to Keychain unavailability.

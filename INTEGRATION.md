# Adding VxHub to an app that sells nothing

iOS 16 or later, Xcode 16.3 or later.

## 1. Package

```swift
.package(url: "https://github.com/ersel95/VxHub-iOS.git", branch: "light-mode-no-purchases")
// target:
.product(name: "VxHub", package: "VxHub-iOS")
```

In Xcode: **Add Package Dependencies**, the same URL, **Branch** `light-mode-no-purchases`, product `VxHub`. No other
package is downloaded.

## 2. Start

The app passes its hub id; the VxHub panel supplies the rest. Leave the RevenueCat and AppsFlyer keys empty there.

```swift
import SwiftUI
import VxHub

@main
struct MyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene { WindowGroup { ContentView() } }
}

final class AppDelegate: NSObject, UIApplicationDelegate, VxHubDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        VxHub.shared.initialize(config: VxHubConfig(hubId: "YOUR_HUB_ID"), delegate: self,
                                launchOptions: launchOptions, application: application)
        return true
    }

    // Registers the device again on every return, and retries a start that failed offline.
    func applicationDidBecomeActive(_ application: UIApplication) { VxHub.shared.start() }

    nonisolated func vxHubDidInitialize() {}
    nonisolated func vxHubDidStart() {}
    nonisolated func vxHubDidFailWithError(error: String?) {}
}
```

`nonisolated` is what the Swift 6 language mode asks for, because the delegate protocol is not bound to the main actor.
Go to the main actor before touching the UI.

Do not hold the app's first screen for `vxHubDidInitialize()` if the app works without the server. Two optional
delegate methods matter then: `vxHubDidRestoreLastKnownState()` (an earlier launch left its state, open now) and
`vxHubDidReceiveForceUpdate()` / `vxHubDidReceiveBanned()`, which can still follow.

## 3. Push (optional)

Without Firebase the backend sends through APNs, with the APNs key set in the panel. The SDK does not ask iOS for the
token by itself then:

```swift
// Once notifications are allowed, on every launch:
UIApplication.shared.registerForRemoteNotifications()

func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    VxHub.shared.setAPNsToken(deviceToken)
}
```

The token travels with the device registration, so one that arrives after it is sent by the next `start()`.

## 4. Firebase (optional)

```swift
.package(url: "https://github.com/ersel95/VxHub-iOS.git", branch: "light-mode-no-purchases", traits: ["Firebase"])
// target:
.product(name: "VxHub", package: "VxHub-iOS"),
.product(name: "VxHubFirebase", package: "VxHub-iOS"),
```

Both are needed: with the product but without the trait, Firebase is not in the app and the log says so. An Xcode
project sets the trait on the package dependency (tried with Xcode 27.3; an older one may
need a local package in between). It registers itself. Panel settings: [integration guide](docs/integration-guide.md#firebase-push-optional).

## 5. Info.plist and App Store Connect

- No `NSUserTrackingUsageDescription`: the SDK never asks.
- `LSApplicationQueriesSchemes` as in the [integration guide](docs/integration-guide.md#2-infoplist-configuration) only
  if the panel should know which social apps are installed.
- App privacy: device ID (app functionality, analytics) and product interaction (analytics), linked to the user, no
  tracking. Add email, name and customer support if the app uses accounts or the support chat; the SDK's manifest does
  not list those.

Everything else (accounts, support, remote config, languages) is in the [integration guide](docs/integration-guide.md).

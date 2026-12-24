# VxHub iOS SDK, without purchases

Branch `light-mode-no-purchases`: VxHub for apps that sell nothing. It is `light-mode` without the store, the
paywalls, attribution and tracking. An app that sells something uses `light-mode`.

**Why it exists.** A free app gains nothing from RevenueCat, AppsFlyer and the tracking frameworks, and pays for them
in size, launch time and App Review questions.

To add it to an app, follow [INTEGRATION.md](INTEGRATION.md). Rules for merging `light-mode` into this branch are in
[CLAUDE.md](CLAUDE.md).

## What is there

Device registration, session analytics, remote config, localization, support chat, push token, accounts (email,
Apple), promo codes, coins, media download, review prompt, legal pages, forced update and ban, start without a
network. The product `VxHub` has no package dependency.

`isPremium` and `balance` are what the server answered last. The server can still grant premium or coins, by promo
code or from the panel; if nothing does, they stay `false` and `0`.

Google Sign-In, banners, Lottie, Amplitude, OneSignal and Sentry calls exist but have no effect, as on `light-mode`: no
module for them is built.

## What is not

| Gone | |
|---|---|
| Buying | `purchase`, `restorePurchases`, `retryPendingPurchaseVerifications`, `hasPendingPurchaseVerifications`, `saveNonConsumablePurchase`, `getRevenueCatPremiumState`, `revenueCatProducts` (also on `VxHubObserver`), `getProducts` |
| Screens | `showMainPaywall`, `showPaywallV3`, `showPaywallV4`, `showStore`, `showPromoOffer`, `VxPaywallView`, `VxPaywallV3View`, `VxStoreView`, `VxPromoOfferView` and their types |
| Delegate | `onPurchaseComplete`, `onRestorePurchases`, `onFetchProducts` |
| Types | `VxPurchase…`, `VxRestoreResult`, `VxStoreProduct` and what they use, `VxProductType`, `VxHubError.purchaseFailed`, non-consumables in `VxKeychainManager`, `validatePurchase` in `VxNetworkManager`, `purchaseProvider` in `VxProviderRegistry` |
| Products | `VxHubRevenueCat`; `import VxHub` no longer brings `VxHubFirebase` along |

| Still compiles, but | |
|---|---|
| `requestAtt:` in `VxHubConfig`, `requestAttPerm()` | never ask |
| `getIDFA()` | always nil |
| `logAppsFlyerEvent` | does nothing, as on `light-mode` |
| `handleLogout` | the first value, once the store's customer info, is always nil |

## Firebase

The core does not need it. It is a product of its own, `VxHubFirebase`, behind the package trait `Firebase`: Analytics
(without the advertising identifier) and push through FCM.

## System frameworks

AdSupport, AppTrackingTransparency and AdServices are not linked. StoreKit is, for the review prompt of
`requestReview()` only. The privacy manifest declares no tracking and no purchase history.

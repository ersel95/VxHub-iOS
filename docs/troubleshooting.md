# VxHub iOS SDK — Troubleshooting

Common integration issues and solutions.

## "VxHub failed with error"

**Cause:** Invalid `hubId` or wrong environment.

**Fix:**
- Verify your `hubId` is correct (UUID format: `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`)
- Check environment matches your backend: `.prod` for production, `.stage` for staging
- Confirm your device has internet connectivity

```swift
let config = VxHubConfig(hubId: "your-correct-hub-id", environment: .prod)
```

## Google Sign-In not working

**Cause:** Missing URL scheme in Info.plist.

**Fix:**
1. The Google client key comes from backend automatically — you don't hardcode it
2. But you still need the URL scheme in Info.plist for the OAuth redirect:

```xml
<key>CFBundleURLTypes</key>
<array>
    <dict>
        <key>CFBundleURLSchemes</key>
        <array>
            <string>com.googleusercontent.apps.YOUR_REVERSED_CLIENT_ID</string>
        </array>
    </dict>
</array>
```

3. Get the `REVERSED_CLIENT_ID` from the GoogleService-Info.plist that the SDK downloads (check app sandbox or logs)

## Warm start issues / stale data

**Cause:** Missing `start()` call in `applicationDidBecomeActive`.

**Fix:** Always call `start()` when app returns to foreground:

```swift
func applicationDidBecomeActive(_ application: UIApplication) {
    VxHub.shared.start()
}
```

Without this, the device won't re-register and data may become stale.

## No notification arrives for a support answer

With `VxHubFirebase` (without it, see the push section of [INTEGRATION.md](../INTEGRATION.md)):

1. The panel's "3rd Parties" page must have the service account, and the Firebase Console the app's APNs key.
2. `setAPNsToken(_:)` must get the `Data` token, not a string.
3. A phone is needed: look for "No FCM token" in the log.

## Swift 6 concurrency warnings

**Cause:** VxHub uses `@unchecked Sendable` for some types. Swift 6 strict concurrency may flag warnings.

**Fix:**
- These are expected — VxHub manages thread safety internally
- The SDK's completion handlers are marked `@Sendable`
- Consider using the async/await API for cleaner concurrency:

```swift
let result = try await VxHub.shared.initialize(config: config, launchOptions: nil, application: app)
```

## mTLS / Certificate errors

**Cause:** Network requests failing with certificate pinning errors.

**Fix:**
- The SDK bundles mTLS certificates internally — no action needed from developer
- If you see certificate errors, ensure you're using the latest SDK version
- Check that your device clock is accurate (expired certs cause failures)
- Verify the environment (`.prod` vs `.stage`) matches your backend

## App crashes on launch

**Cause:** Missing required initialization.

**Fix checklist:**
- Ensure `initialize()` is called in `didFinishLaunchingWithOptions`
- Do NOT call SDK methods before `vxHubDidInitialize()` fires
- Make sure you pass `application` parameter to `initialize()` (required for Facebook SDK setup)
- Check Xcode console for VxHub log messages (set `logLevel: .verbose` for debugging)

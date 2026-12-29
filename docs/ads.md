# Ads (`VxHubAds`)

Rewarded ads from Google AdMob, optional. An app that does not link the product gets no Google ad code.
Interstitial and banner are not built yet.

## Set up an app

1. Link the product `VxHubAds` next to `VxHub`. No import, no start call: it registers itself.
2. `Info.plist`: `GADApplicationIdentifier` (the app's AdMob id, `ca-app-pub-…~…`) and Google's `SKAdNetworkItems`.
   **Without the id the app crashes at launch**, even when ads are off. Keep the id in a build setting
   (`ADMOB_APP_ID`) and add a build phase that refuses a build without it:

   ```sh
   case "$ADMOB_APP_ID" in
     ca-app-pub-3940256099942544~*) [ "$CONFIGURATION" = Debug ] && exit 0 ;;  # Google's sample id
     ca-app-pub-[0-9]*~[0-9]*) exit 0 ;;
   esac
   echo "error: ADMOB_APP_ID is missing or Google's sample id ($CONFIGURATION)."
   exit 1
   ```
3. Panel: client remote config `vx_ads`, type JSON. Missing, unreadable or `enabled: false` means no ads.

   ```json
   {"enabled": true, "placements": [
     {"key": "extra_calculation", "format": "rewarded", "ad_unit_id": "ca-app-pub-…/…", "daily_cap": 2, "min_interval_seconds": 0}
   ]}
   ```
4. Code:

   ```swift
   VxHub.shared.ads.prepare("extra_calculation")            // shortly before the ad is offered; shows nothing
   if VxHub.shared.ads.canOffer("extra_calculation") { … }  // whether to show the button
   if await VxHub.shared.ads.showRewarded("extra_calculation") == .rewarded { /* give the reward */ }
   ```
5. AdMob → Privacy & messaging: create the European regulations message for the app. Without it people in the EU get no ads.
6. Settings: show an "Ad Privacy" row while `ads.isPrivacyOptionsRequired`; it calls `ads.showPrivacyOptions()`.

## What the SDK decides

- Premium users never cause a request, a form or an ad.
- Google's consent form appears when the person picks an ad, not before.
- Debug, simulator and TestFlight builds always load Google's demo ad.
- Events: `ad_shown`, `ad_rewarded`, `ad_failed` (`placement`, `format`, `reason`).

To see the EU consent form from anywhere, set `VX_ADS_EEA=1` in a debug build. To try it without the panel, set the environment variable `VX_ADS_CONFIG` to the JSON above in a debug build.

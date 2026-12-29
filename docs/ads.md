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
     {"key": "extra_calculation", "format": "rewarded", "ad_unit_id": "ca-app-pub-…/…", "daily_cap": 2, "min_interval_seconds": 0, "audience_percent": 100}
   ]}
   ```

   `daily_cap` 0 = no cap. `audience_percent`: how many of 100 devices get the ad (default 100). The others are the control
   group: they never see it, and show what would have happened without ads. A device keeps its group; raising the number only adds devices.
4. Code:

   ```swift
   VxHub.shared.ads.prepare("extra_calculation")            // shortly before the ad is offered; shows nothing
   if VxHub.shared.ads.offer("extra_calculation") { … }     // the moment has come: true = offer the ad. Call it once per moment
   // canOffer("extra_calculation") answers the same without recording it, for a button that is always on screen
   if await VxHub.shared.ads.showRewarded("extra_calculation") == .rewarded { /* give the reward */ }
   ```
5. AdMob → Privacy & messaging: create the European regulations message for the app. Without it people in the EU get no ads.
6. Settings: show an "Ad Privacy" row while `ads.isPrivacyOptionsRequired`; it calls `ads.showPrivacyOptions()`.

7. AdMob → the ad unit → Advanced settings → Server-side verification: `https://<hub>/api/v1/ads/admob/reward`.
   It takes some minutes to work after saving. **Without it no reward is ever given.** Its `ad_unit_id` must also be in the panel's `vx_ads`; the hub ignores every other ad unit.

## How a reward is given

1. The SDK shows the ad with the device's id and a new nonce.
2. Google calls the hub, signed. The hub checks the signature and the ad unit, and stores the reward once.
3. The SDK asks the hub about the nonce for up to 15 seconds. Only a yes makes `showRewarded` return `.rewarded`; otherwise it
   is `.unavailable(.unconfirmed)`. Nothing the app sends can create a reward on the hub.

## What the SDK decides

- Premium users never cause a request, a form or an ad.
- Google's consent form appears when the person picks an ad, not before.
- Debug builds on a device and TestFlight load Google's demo ad. Google confirms those to nobody, so there the device's word counts.
  Simulators load the app's own ad unit, for which Google shows them test ads: there the confirmation can be tried.

## Measuring

Events go to the hub's session analytics by themselves. All carry `placement`, `format`, `group` (`ads` or `control`) and
`is_test` (demo ads and simulators: leave these out).

| Event | When | Also |
|---|---|---|
| `ad_opportunity` | `offer` was called, in both groups; not while ads are off or for premium users | `offered`, `reason` when not |
| `ad_shown` | the ad opens | `nonce` |
| `ad_rewarded` | watched and confirmed | `nonce`, `seconds` |
| `ad_dismissed` | closed early | `nonce`, `seconds` |
| `ad_failed` | chosen, but no ad or no reward | `nonce`, `seconds`, `reason` |

Events come from the device, so use them for the steps in between only. Count confirmed ads in the hub's `ad_reward` (same
`nonce`), ad income in `ad_unit_revenue` (AdMob's own report) and subscriptions in `purchase`.

To see whether ads cost subscriptions, compare the groups by device, from each device's first `ad_opportunity` on. Both groups
must run at the same time (`audience_percent` between 1 and 99).

To see the EU consent form from anywhere, set `VX_ADS_EEA=1` in a debug build. To try it without the panel, set the environment variable `VX_ADS_CONFIG` to the JSON above in a debug build.

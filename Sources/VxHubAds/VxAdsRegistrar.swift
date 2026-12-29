#if os(iOS)
import Foundation
import VxHubCore

@objc(VxAdsRegistrar)
public final class VxAdsRegistrar: NSObject {
    @objc public static func register() {
        VxProviderRegistry.shared.adsProvider = VxAdMobProvider()
    }
}
#endif

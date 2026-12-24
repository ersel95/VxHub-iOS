import Foundation
import VxHubCore

@objc(VxFirebaseRegistrar)
public final class VxFirebaseRegistrar: NSObject {
    @objc public static func register() {
        #if Firebase
        VxProviderRegistry.shared.firebaseProvider = VxFirebaseProviderImpl()
        VxProviderRegistry.shared.firebasePushProvider = VxFirebasePushProviderImpl()
        #else
        VxLogger.shared.warning("VxHubFirebase is linked, but the package trait \"Firebase\" is off, so Firebase is not in the app")
        #endif
    }
}

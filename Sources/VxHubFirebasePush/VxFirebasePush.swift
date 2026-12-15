import Foundation
import VxHubCore
import FirebaseCore
import FirebaseMessaging

/// Firebase push notifications for an app that uses VxHub.
///
/// Call `VxFirebasePush.register()` before `VxHub.shared.initialize` and hand the APNs token to
/// `VxHub.shared.setAPNsToken(_:)` in the app delegate; the SDK does the rest.
public enum VxFirebasePush {
    public static func register() {
        VxProviderRegistry.shared.firebasePushProvider = VxFirebasePushProviderImpl()
    }
}

final class VxFirebasePushProviderImpl: NSObject, VxFirebasePushProvider, MessagingDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var onToken: (@Sendable (String) -> Void)?

    func start(apnsToken: Data, onToken: @escaping @Sendable (String) -> Void) {
        // Without a usable Firebase file nothing was configured, and Messaging would stop the app.
        guard FirebaseApp.app() != nil else { return }
        lock.withLock { self.onToken = onToken }
        let messaging = Messaging.messaging()
        messaging.delegate = self
        messaging.apnsToken = apnsToken
        messaging.token { token, error in
            if let token {
                onToken(token)
            } else {
                VxLogger.shared.warning("No FCM token: \(error?.localizedDescription ?? "unknown")")
            }
        }
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken else { return }
        lock.withLock { onToken }?(fcmToken)
    }
}

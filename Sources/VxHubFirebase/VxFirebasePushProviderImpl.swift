#if Firebase
import Foundation
import VxHubCore
@_implementationOnly import FirebaseCore
import FirebaseMessaging

/// Firebase push notifications. Does nothing until the panel sent a Firebase file and the app handed
/// over its APNs token.
public final class VxFirebasePushProviderImpl: NSObject, VxFirebasePushProvider, MessagingDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var onToken: (@Sendable (String) -> Void)?

    public func start(apnsToken: Data, onToken: @escaping @Sendable (String) -> Void) {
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

    public func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken else { return }
        lock.withLock { onToken }?(fcmToken)
    }
}
#endif

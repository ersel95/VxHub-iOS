import Foundation

public protocol VxFirebasePushProvider: Sendable {
    /// Hands the APNs token to Firebase and reports this device's FCM token, now and whenever it changes.
    /// Called only after Firebase was configured.
    func start(apnsToken: Data, onToken: @escaping @Sendable (String) -> Void)
}

import Foundation
#if canImport(UIKit)
import UIKit
import UserNotifications
#endif

/// Brings together what Firebase push needs, in whatever order it arrives: the APNs token from the
/// app, and Firebase, which is configured only after the backend sent its settings. The resulting
/// token goes to the backend.
final class VxFirebasePushCoordinator: @unchecked Sendable {
    static let shared = VxFirebasePushCoordinator()

    private static let reportedKey = "VxHub_reportedPushToken"

    private let lock = NSLock()
    private var apnsToken: Data?
    private var isFirebaseConfigured = false
    private var fcmToken: String?
    private var isReporting = false

    private let provider: @Sendable () -> (any VxFirebasePushProvider)?
    private let vid: @Sendable () -> String?
    private let send: @Sendable (String) async throws -> Void
    private let register: @Sendable () -> Void
    private let defaults: UserDefaults

    init(
        provider: @escaping @Sendable () -> (any VxFirebasePushProvider)? = { VxProviderRegistry.shared.firebasePushProvider },
        vid: @escaping @Sendable () -> String? = { VxHub.shared.deviceInfo?.vid },
        send: @escaping @Sendable (String) async throws -> Void = { try await VxNetworkManager().setPushToken($0) },
        register: @escaping @Sendable () -> Void = VxFirebasePushCoordinator.registerIfAllowed,
        defaults: UserDefaults = .standard
    ) {
        self.provider = provider
        self.vid = vid
        self.send = send
        self.register = register
        self.defaults = defaults
    }

    func setAPNsToken(_ token: Data) {
        lock.withLock { apnsToken = token }
        startIfReady()
    }

    func firebaseConfigured() {
        lock.withLock { isFirebaseConfigured = true }
        startIfReady()
        if provider() != nil { register() }
    }

    /// Reports the token again if the last attempt failed or the device became another user.
    func retry() {
        guard let token = lock.withLock({ fcmToken }) else { return }
        report(token)
    }

    private func startIfReady() {
        guard let provider = provider(),
              let token = lock.withLock({ isFirebaseConfigured ? apnsToken : nil }) else { return }
        provider.start(apnsToken: token) { [weak self] fcmToken in
            self?.lock.withLock { self?.fcmToken = fcmToken }
            self?.report(fcmToken)
        }
    }

    /// The token belongs to the user it was reported for, so it is remembered together with them.
    private func report(_ token: String) {
        guard let vid = vid() else { return }
        let reported = "\(vid)|\(token)"
        guard defaults.string(forKey: Self.reportedKey) != reported,
              lock.withLock({ () -> Bool in
                  guard !isReporting else { return false }
                  isReporting = true
                  return true
              }) else { return }
        Task {
            do {
                try await send(token)
                defaults.set(reported, forKey: Self.reportedKey)
            } catch {
                VxLogger.shared.warning("The push token could not be reported: \(error.localizedDescription)")
            }
            lock.withLock { isReporting = false }
            // A newer token may have arrived meanwhile.
            if let latest = lock.withLock({ fcmToken }), latest != token { report(latest) }
        }
    }

    /// An APNs token is handed out only after asking for it on every launch.
    @Sendable private static func registerIfAllowed() {
        #if os(iOS)
        Task { @MainActor in
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard [.authorized, .provisional, .ephemeral].contains(status) else { return }
            UIApplication.shared.registerForRemoteNotifications()
        }
        #endif
    }
}

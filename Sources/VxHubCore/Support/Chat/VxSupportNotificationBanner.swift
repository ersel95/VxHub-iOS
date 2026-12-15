#if canImport(UIKit)
import UIKit
import UserNotifications

/// Offers notifications on the chat screen to a user who would otherwise miss an answer.
@MainActor
final class VxSupportNotificationBanner: ObservableObject {

    enum State { case hidden, ask, denied }

    @Published private(set) var state = State.hidden

    private static let dismissedKey = "VxHub_supportNotificationBannerDismissedAt"
    private static let quietPeriod: TimeInterval = 7 * 24 * 60 * 60

    private let defaults: UserDefaults
    private let status: @Sendable () async -> UNAuthorizationStatus
    private let now: () -> Date

    init(
        defaults: UserDefaults = .standard,
        status: @escaping @Sendable () async -> UNAuthorizationStatus = {
            await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        },
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.status = status
        self.now = now
    }

    /// `pushEnabled`: whether this app can send a notification at all.
    func refresh(pushEnabled: Bool) async {
        guard pushEnabled, !isDismissed else { return state = .hidden }
        switch await status() {
        case .notDetermined: state = .ask
        case .denied: state = .denied
        default: state = .hidden
        }
    }

    func act() async {
        switch state {
        case .ask:
            let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            if granted == true { UIApplication.shared.registerForRemoteNotifications() }
            await refresh(pushEnabled: true)
        case .denied:
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            await UIApplication.shared.open(url)
        case .hidden:
            break
        }
    }

    func dismiss() {
        defaults.set(now(), forKey: Self.dismissedKey)
        state = .hidden
    }

    private var isDismissed: Bool {
        guard let date = defaults.object(forKey: Self.dismissedKey) as? Date else { return false }
        return now().timeIntervalSince(date) < Self.quietPeriod
    }
}
#endif

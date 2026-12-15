#if os(iOS)
import AppsFlyerLib
import AppTrackingTransparency
import Foundation

/// Starts AppsFlyer once each time the app comes to the foreground.
///
/// AppsFlyer 7 says when it is ready and leaves the rest to the app. Since it no longer waits for the
/// App Tracking Transparency answer, an install sent before the answer has no advertiser id, so this waits.
@MainActor
final class VxAppsFlyerSession {
    static let shared = VxAppsFlyerSession()

    private let isTrackingUndecided: () -> Bool
    private let startSession: () -> Void
    private let pollInterval: TimeInterval
    private var isListening = false
    private var waiting: Task<Void, Never>?

    init(
        isTrackingUndecided: @escaping () -> Bool = { ATTrackingManager.trackingAuthorizationStatus == .notDetermined },
        startSession: @escaping () -> Void = { AppsFlyerLib.shared().start() },
        pollInterval: TimeInterval = 0.5
    ) {
        self.isTrackingUndecided = isTrackingUndecided
        self.startSession = startSession
        self.pollInterval = pollInterval
    }

    /// Safe to call again: AppsFlyer itself calls the listener on every return to the foreground.
    func listen(attTimeout: TimeInterval) {
        guard !isListening else { return }
        isListening = true
        AppsFlyerLib.shared().registerSessionReadyListener {
            MainActor.assumeIsolated { VxAppsFlyerSession.shared.sessionReady(attTimeout: attTimeout) }
        }
    }

    /// Starts now, or when the user answers the tracking prompt, or after `attTimeout` seconds without an answer.
    func sessionReady(attTimeout: TimeInterval) {
        // A wait left from the previous foreground would start a second session.
        waiting?.cancel()
        waiting = nil
        guard isTrackingUndecided() else { return startSession() }

        let deadline = Date().addingTimeInterval(attTimeout)
        waiting = Task { [weak self, pollInterval] in
            while let self, self.isTrackingUndecided(), Date() < deadline {
                try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
                if Task.isCancelled { return }
            }
            // Also covers a wait cancelled before it began, when the loop may not run at all.
            guard !Task.isCancelled else { return }
            self?.startSession()
        }
    }
}
#endif

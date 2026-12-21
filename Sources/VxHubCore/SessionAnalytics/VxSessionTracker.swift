import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Generic session analytics tracker. Collects screen views and custom events,
/// batches them, and sends to VxHub backend.
internal final class VxSessionTracker: @unchecked Sendable {

    static let shared = VxSessionTracker()

    /// One request to the backend.
    struct Upload: @unchecked Sendable {
        enum Kind { case start, events, end }
        let kind: Kind
        let body: [String: Any]
    }

    enum Outcome: Sendable {
        case delivered
        /// No answer, or the server was busy: the same request can succeed later.
        case retryLater
        /// The server refused the request; sending it again would not help.
        case rejected

        init(status: Int?, error: Error?) {
            guard error == nil, let status else { self = .retryLater; return }
            switch status {
            case 200...299: self = .delivered
            case 429, 500...599: self = .retryLater
            default: self = .rejected
            }
        }
    }

    typealias Send = @Sendable (Upload, @escaping @Sendable (Outcome) -> Void) -> Void

    /// Requests kept while there is no connection; beyond this the oldest is dropped.
    static let maxUnsent = 20

    // MARK: - Session State

    private var sessionId: String = ""
    private var eventIndex: Int = 0
    private var currentScreen: String?
    private var screenEnteredAt: CFAbsoluteTime = 0
    private var pendingEvents: [[String: Any]] = []
    /// Requests to send again with the next flush, oldest first. In memory: they do not survive the app.
    private var unsent: [Upload] = []
    private let queue = DispatchQueue(label: "com.vxhub.session-tracker", qos: .utility)
    private var isStarted = false
    private var flushWorkItem: DispatchWorkItem?

    /// How long the tracker waits for more events before it sends.
    private let flushDelay: TimeInterval
    private let send: Send

    init(flushDelay: TimeInterval = 5, send: @escaping Send = VxSessionTracker.sendToBackend) {
        self.flushDelay = flushDelay
        self.send = send
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        log("✅ Tracker started")
        beginNewSession()

        #if canImport(UIKit) && os(iOS)
        DispatchQueue.main.async {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(self.appDidEnterBackground),
                name: UIApplication.didEnterBackgroundNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(self.appWillEnterForeground),
                name: UIApplication.willEnterForegroundNotification,
                object: nil
            )
            self.log("✅ Background/Foreground observers registered")
        }
        #endif
    }

    // MARK: - Public Tracking API

    func trackScreen(_ name: String) {
        log("📱 trackScreen(\"\(name)\")")
        queue.async { [weak self] in
            guard let self else { return }

            if let prevScreen = self.currentScreen {
                let duration = Int((CFAbsoluteTimeGetCurrent() - self.screenEnteredAt) * 1000)
                self.enqueue(eventName: "screen_exit", screenName: prevScreen, properties: nil, durationMs: duration)
            }

            self.currentScreen = name
            self.screenEnteredAt = CFAbsoluteTimeGetCurrent()
            self.enqueue(eventName: "screen_view", screenName: name, properties: nil, durationMs: nil)
            self.scheduleFlush()
        }
    }

    func trackEvent(_ name: String, properties: [String: Any]? = nil) {
        log("🎯 trackEvent(\"\(name)\", properties: \(properties ?? [:]))")
        queue.async { [weak self] in
            guard let self else { return }
            self.enqueue(eventName: name, screenName: self.currentScreen, properties: properties, durationMs: nil)
            self.scheduleFlush()
        }
    }

    // MARK: - Session Management

    /// The host app's marketing version. This used to send `deviceConfig.os`, so every
    /// session reported the iOS version ("27.0") as the app version.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private func beginNewSession() {
        sessionId = UUID().uuidString
        eventIndex = 0
        currentScreen = nil
        log("🆕 New session: \(sessionId.prefix(8))...")

        let metadata: [String: Any] = [
            "appVersion": Self.appVersion,
            "isPremium": VxHub.shared.isPremium,
            "countryCode": VxHub.shared.deviceConfig?.deviceCountry ?? ""
        ]

        sendSessionStart(metadata: metadata)
        enqueue(eventName: "session_start", screenName: nil, properties: metadata, durationMs: nil)
    }

    @objc private func appDidEnterBackground() {
        log("⏸️ App entered background")
        queue.async { [weak self] in
            guard let self else { return }
            if let screen = self.currentScreen {
                let duration = Int((CFAbsoluteTimeGetCurrent() - self.screenEnteredAt) * 1000)
                self.enqueue(eventName: "screen_exit", screenName: screen, properties: nil, durationMs: duration)
            }
            self.enqueue(eventName: "session_end", screenName: self.currentScreen, properties: nil, durationMs: nil)
            self.flushNow()
            self.sendSessionEnd()
        }
    }

    @objc private func appWillEnterForeground() {
        log("▶️ App entered foreground")
        queue.async { [weak self] in
            self?.beginNewSession()
        }
    }

    // MARK: - Event Queue

    private func enqueue(eventName: String, screenName: String?, properties: [String: Any]?, durationMs: Int?) {
        var event: [String: Any] = [
            "eventName": eventName,
            "eventIndex": eventIndex,
            "timestamp": ISO8601DateFormatter().string(from: Date())
        ]
        if let screenName { event["screenName"] = screenName }
        if let properties { event["properties"] = properties }
        if let durationMs { event["durationMs"] = durationMs }

        pendingEvents.append(event)
        eventIndex += 1
        log("📝 Enqueued: \(eventName) (index: \(eventIndex - 1), pending: \(pendingEvents.count))")
    }

    // MARK: - Flush (debounced 5 seconds, immediate on background)

    private func scheduleFlush() {
        flushWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.flushNow()
        }
        flushWorkItem = work
        queue.asyncAfter(deadline: .now() + flushDelay, execute: work)
        log("⏱️ Flush scheduled in 5s (pending: \(pendingEvents.count) events)")
    }

    private func flushNow() {
        flushWorkItem?.cancel()
        let again = unsent
        unsent = []
        again.forEach(deliver)

        guard !pendingEvents.isEmpty else {
            log("⚠️ Flush skipped - no pending events")
            return
        }
        let events = pendingEvents
        let sid = sessionId
        pendingEvents = []

        let eventCount = events.count
        log("🚀 Flushing \(eventCount) events for session \(sid.prefix(8))...")

        let body: [String: Any] = [
            "sessionId": sid,
            "events": events
        ]

        deliver(Upload(kind: .events, body: body))
    }

    // MARK: - Network

    private func sendSessionStart(metadata: [String: Any]) {
        let body: [String: Any] = [
            "sessionId": sessionId,
            "appVersion": metadata["appVersion"] as? String ?? "",
            "isPremium": metadata["isPremium"] as? Bool ?? false,
            "countryCode": metadata["countryCode"] as? String ?? ""
        ]

        log("🔵 Sending session/start for \(sessionId.prefix(8))...")

        deliver(Upload(kind: .start, body: body))
    }

    private func sendSessionEnd() {
        let body: [String: Any] = [
            "sessionId": sessionId,
            "exitScreen": currentScreen ?? ""
        ]

        log("🔴 Sending session/end for \(sessionId.prefix(8))... (exitScreen: \(currentScreen ?? "none"))")

        // Not kept when it fails: the server ends the session when the request arrives, so a late one
        // would make the session longer than it was.
        send(Upload(kind: .end, body: body)) { _ in }
    }

    /// Sends, and keeps the request for the next flush when it did not get through.
    private func deliver(_ upload: Upload) {
        send(upload) { [weak self] outcome in
            guard outcome == .retryLater, let self else { return }
            self.queue.async {
                self.unsent.append(upload)
                if self.unsent.count > Self.maxUnsent { self.unsent.removeFirst() }
            }
        }
    }

    private func log(_ message: @autoclosure () -> String) {
        #if DEBUG
        VxLogger.shared.debug("[VxSession] " + message())
        #endif
    }

    private static let sendToBackend: Send = { upload, completion in
        VxNetworkManager().sendSession(upload, completion: completion)
    }
}

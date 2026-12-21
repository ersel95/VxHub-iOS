import XCTest
@testable import VxHubCore

final class VxSessionTrackerTests: XCTestCase {
    /// Records what the tracker sends and answers from a list; the last answer repeats.
    private final class Backend: @unchecked Sendable {
        private let lock = NSLock()
        private var outcomes: [VxSessionTracker.Outcome]
        private var sent: [VxSessionTracker.Upload] = []

        init(_ outcomes: VxSessionTracker.Outcome...) { self.outcomes = outcomes }

        var send: VxSessionTracker.Send {
            { upload, completion in
                let outcome: VxSessionTracker.Outcome = self.lock.withLock {
                    self.sent.append(upload)
                    return self.outcomes.count > 1 ? self.outcomes.removeFirst() : self.outcomes[0]
                }
                completion(outcome)
            }
        }

        var starts: Int { lock.withLock { sent.filter { $0.kind == .start }.count } }

        /// Event names per events request.
        var batches: [[String]] {
            lock.withLock {
                sent.filter { $0.kind == .events }.map { upload in
                    (upload.body["events"] as? [[String: Any]] ?? []).compactMap { $0["eventName"] as? String }
                }
            }
        }
    }

    private func wait(_ what: String, until condition: @escaping () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { return XCTFail(what) }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    func testEventsThatCouldNotBeSentGoWithTheNextFlush() {
        let backend = Backend(.retryLater, .delivered)
        let tracker = VxSessionTracker(flushDelay: 0.05, send: backend.send)
        tracker.trackEvent("first")
        wait("first try") { backend.batches.count == 1 }
        tracker.trackEvent("second")
        wait("sent again, oldest first") { backend.batches == [["first"], ["first"], ["second"]] }
    }

    func testDeliveredAndRefusedEventsAreNotSentAgain() {
        for outcome in [VxSessionTracker.Outcome.delivered, .rejected] {
            let backend = Backend(outcome)
            let tracker = VxSessionTracker(flushDelay: 0.05, send: backend.send)
            tracker.trackEvent("first")
            wait("first") { backend.batches.count == 1 }
            tracker.trackEvent("second")
            wait("second") { backend.batches == [["first"], ["second"]] }
        }
    }

    func testASessionStartThatFailedIsSentAgain() {
        let backend = Backend(.retryLater, .delivered)
        let tracker = VxSessionTracker(flushDelay: 0.05, send: backend.send)
        tracker.start()
        wait("first try") { backend.starts == 1 }
        tracker.trackEvent("tap")
        wait("sent again") { backend.starts == 2 }
    }

    func testALongOfflineTimeKeepsOnlyTheNewestRequests() {
        let backend = Backend(.retryLater)
        let tracker = VxSessionTracker(flushDelay: 0, send: backend.send)
        for n in 0..<(VxSessionTracker.maxUnsent + 10) {
            tracker.trackEvent("e\(n)")
            wait("e\(n)") { backend.batches.last == ["e\(n)"] }
        }
        let before = backend.batches.count
        tracker.trackEvent("last")
        wait("last") { backend.batches.last == ["last"] }
        XCTAssertLessThanOrEqual(backend.batches.count - before, VxSessionTracker.maxUnsent + 1)
        XCTAssertFalse(backend.batches[before...].contains(["e0"]))
    }

    func testOnlyAnswersThatCanChangeAreWorthARetry() {
        typealias Outcome = VxSessionTracker.Outcome
        XCTAssertEqual(Outcome(status: 201, error: nil), .delivered)
        XCTAssertEqual(Outcome(status: nil, error: URLError(.notConnectedToInternet)), .retryLater)
        XCTAssertEqual(Outcome(status: 429, error: nil), .retryLater)
        XCTAssertEqual(Outcome(status: 503, error: nil), .retryLater)
        XCTAssertEqual(Outcome(status: 400, error: nil), .rejected)
    }
}

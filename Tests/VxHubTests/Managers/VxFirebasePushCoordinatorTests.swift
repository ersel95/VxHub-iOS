import XCTest
@testable import VxHubCore

final class VxFirebasePushCoordinatorTests: XCTestCase {
    private final class State: VxFirebasePushProvider, @unchecked Sendable {
        var vid: String? = "v1"
        var sent: [String] = []
        var fails = false
        var registrations = 0
        var started: [Data] = []
        var onToken: (@Sendable (String) -> Void)?

        func start(apnsToken: Data, onToken: @escaping @Sendable (String) -> Void) {
            started.append(apnsToken)
            self.onToken = onToken
        }
    }

    private let state = State()

    private func makeCoordinator() -> VxFirebasePushCoordinator {
        let state = state
        return VxFirebasePushCoordinator(
            provider: { state },
            vid: { state.vid },
            send: { token in
                await MainActor.run { state.sent.append(token) }
                if state.fails { throw VxHubError.requestFailed(statusCode: 500) }
            },
            register: { state.registrations += 1 },
            defaults: UserDefaults(suiteName: "VxFirebasePushCoordinatorTests.\(UUID().uuidString)")!
        )
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 100_000_000) }

    func testStartsOnceBothArrivedInEitherOrder() {
        let first = makeCoordinator()
        first.setAPNsToken(Data([1]))
        XCTAssertEqual(state.started, [])
        first.firebaseConfigured()
        XCTAssertEqual(state.started, [Data([1])])
        XCTAssertEqual(state.registrations, 1)

        let second = makeCoordinator()
        second.firebaseConfigured()
        XCTAssertEqual(state.started.count, 1)
        second.setAPNsToken(Data([2]))
        XCTAssertEqual(state.started, [Data([1]), Data([2])])
    }

    func testReportsOncePerUserAndToken() async {
        let coordinator = makeCoordinator()
        coordinator.setAPNsToken(Data([1]))
        coordinator.firebaseConfigured()
        state.onToken?("a")
        await settle()
        state.onToken?("a")
        coordinator.retry()
        await settle()
        XCTAssertEqual(state.sent, ["a"])

        state.vid = "v2"
        coordinator.retry()
        await settle()
        XCTAssertEqual(state.sent, ["a", "a"])
        state.onToken?("b")
        await settle()
        XCTAssertEqual(state.sent, ["a", "a", "b"])
    }

    func testAFailedOrEarlyReportIsRepeated() async {
        state.vid = nil
        let coordinator = makeCoordinator()
        coordinator.setAPNsToken(Data([1]))
        coordinator.firebaseConfigured()
        state.onToken?("a")
        await settle()
        XCTAssertEqual(state.sent, [])

        state.vid = "v1"
        state.fails = true
        coordinator.retry()
        await settle()
        state.fails = false
        coordinator.retry()
        await settle()
        XCTAssertEqual(state.sent, ["a", "a"])
    }
}

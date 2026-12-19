#if canImport(UIKit)
import XCTest
import UserNotifications
@testable import VxHubCore

@MainActor
final class VxSupportChatModelTests: XCTestCase {
    private let service = FakeSupportService()

    private func makeModel(ticketId: String? = nil) -> VxSupportChatModel {
        VxSupportChatModel(ticketId: ticketId, service: service, language: "tr")
    }

    func testFirstMessageCreatesTheChatAndLaterOnesJoinIt() async {
        let model = makeModel()
        model.appear()
        model.send("one")
        model.send("two")
        await until { service.calls.filter { $0 != "config" && !$0.hasPrefix("updates") }.count == 2 }
        XCTAssertEqual(service.calls.filter { $0 != "config" && !$0.hasPrefix("updates") }, ["start:one", "send:t1:two"])
        XCTAssertEqual(model.ticketId, "t1")
        model.disappear()
    }

    func testStarterIsSentWithItsIdAndStartersDisappear() async {
        let model = makeModel()
        model.appear()
        await until { !model.starters.isEmpty }
        model.send("Paid, no premium", starterId: "s1")
        XCTAssertTrue(model.starters.isEmpty)
        await until { service.starterIds == ["s1"] }
        model.disappear()
    }

    func testAPreparedDraftWaitsForSendAndHidesTheStarters() async {
        let model = VxSupportChatModel(ticketId: nil, draft: "Help with X", service: service, language: "tr")
        model.appear()
        await until { model.config != nil }
        XCTAssertTrue(model.starters.isEmpty)
        XCTAssertFalse(service.calls.contains { $0.hasPrefix("start") })

        model.sendDraft()
        await until { service.calls.contains("start:Help with X") }
        XCTAssertEqual(model.draft, "")
        model.disappear()
    }

    func testAFailedMessageIsSentAgainWithTheSameId() async {
        service.sendError = VxHubError.requestFailed(statusCode: 500)
        let model = makeModel()
        model.send("hello")
        await until { model.items.first?.delivery == .failed }
        let id = model.items[0].id

        service.sendError = nil
        model.retry(model.items[0])
        await until { model.items.first?.delivery == .sent }
        XCTAssertEqual(service.clientIds, [id, id])
        XCTAssertEqual(model.items.count, 1)
    }

    func testTooManyMessagesIsSaid() async {
        service.sendError = VxHubError.requestFailed(statusCode: 429)
        let model = makeModel()
        model.send("hello")
        await until { model.isLimited }
        XCTAssertEqual(model.items.first?.delivery, .failed)
    }

    func testServerCopyReplacesTheLocalOneAndOrderFollowsTheServer() async {
        let model = makeModel()
        service.echo = true
        model.appear()
        model.send("hello")
        await until { model.items.count == 2 && model.items.allSatisfy { $0.seq != nil } }
        XCTAssertEqual(model.items.map(\.text), ["hello", "answer"])
        XCTAssertEqual(model.items.map(\.sender), [.user, .ai])
        XCTAssertEqual(model.quickReplies, ["a", "b", "c"], "three answers at most")

        model.send("a")
        XCTAssertTrue(model.quickReplies.isEmpty)
        model.disappear()
    }

    func testOnlyNewMessagesAreAnnounced() async {
        service.updates = [.make([.init(seq: 1, sender: "ai", text: "old")])]
        let model = makeModel(ticketId: "t1")
        var announced: [String] = []
        model.onIncoming = { announced.append($0) }
        model.appear()
        await until { model.phase == .ready }
        XCTAssertEqual(announced, [])

        service.updates = [.make([.init(seq: 2, sender: "agent", text: "new")])]
        model.disappear()
        model.appear()
        await until { model.items.count == 2 }
        XCTAssertEqual(announced, ["new"])
        XCTAssertTrue(service.calls.contains("updates:t1:1"))
        model.disappear()
    }

    func testAChatThatCannotBeLoadedCanBeTriedAgain() async {
        service.updatesError = VxHubError.requestFailed(statusCode: 500)
        let model = makeModel(ticketId: "t1")
        model.appear()
        await until { model.phase == .failed }
        service.updatesError = nil
        model.retryLoading()
        await until { model.phase == .ready }
        model.disappear()
    }

    func testPollingStopsOffScreen() async {
        let model = makeModel(ticketId: "t1")
        model.appear()
        await until { model.phase == .ready }
        model.disappear()
        let count = service.calls.count
        try? await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(service.calls.count, count)
    }

    func testDecodesATicketFromBeforeTheChat() throws {
        let json = #"{"messages":[{"id":"m","seq":627,"sender":"user","text":"Old","suggestions":null,"client_message_id":null,"created_at":"2026-12-15T09:26:15.582Z"}],"typing":false,"mode":"off","status":"OPEN","title":null,"next_poll_ms":4000}"#
        let updates = try JSONDecoder().decode(VxSupportChatUpdates.self, from: Data(json.utf8))
        XCTAssertEqual(updates.messages.first?.seq, 627)
        XCTAssertNotNil(updates.messages.first?.createdAt.vxISODate)
    }

    // MARK: - Consent

    func testSendsWithoutAsking() async {
        for config in [VxSupportChatConfig.make(consent: .unknown), .make(aiEnabled: false, consent: .unknown), nil] {
            let service = FakeSupportService()
            service.config = config
            let model = VxSupportChatModel(ticketId: nil, service: service, language: "tr")
            model.send("hello")
            await until { model.items.first?.delivery == .sent }
            XCTAssertTrue(service.calls.contains("start:hello"))
            XCTAssertFalse(service.calls.contains { $0.hasPrefix("consent") })
        }
    }

    func testTheMenuTurnsTheAIOff() async {
        let model = makeModel()
        model.appear()
        await until { model.config != nil }
        let changed = await model.changeConsent(false)
        XCTAssertTrue(changed)
        XCTAssertEqual(model.config?.consent, .declined)
        XCTAssertTrue(service.calls.contains("consent:false"))
        model.disappear()
    }

    // MARK: - Notification banner

    func testBannerFollowsThePermission() async {
        for (status, expected) in [
            (UNAuthorizationStatus.notDetermined, VxSupportNotificationBanner.State.ask),
            (.denied, .denied), (.authorized, .hidden), (.provisional, .hidden)
        ] {
            let banner = VxSupportNotificationBanner(defaults: makeDefaults(), status: { status })
            await banner.refresh(pushEnabled: true)
            XCTAssertEqual(banner.state, expected)
            await banner.refresh(pushEnabled: false)
            XCTAssertEqual(banner.state, .hidden)
        }
    }

    func testDismissedBannerReturnsAfterAWeek() async {
        var now = Date()
        let banner = VxSupportNotificationBanner(defaults: makeDefaults(), status: { .denied }, now: { now })
        await banner.refresh(pushEnabled: true)
        banner.dismiss()
        now += 6 * 86_400
        await banner.refresh(pushEnabled: true)
        XCTAssertEqual(banner.state, .hidden)
        now += 2 * 86_400
        await banner.refresh(pushEnabled: true)
        XCTAssertEqual(banner.state, .denied)
    }

    // MARK: - Helpers

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "VxSupportChatModelTests.\(UUID().uuidString)")!
    }

    private func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<300 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out", file: file, line: line)
    }
}

/// Runs on the main actor in practice; the tests read it between awaits.
@MainActor
final class FakeSupportService: VxSupportService {
    var config: VxSupportChatConfig? = .make()
    var calls: [String] = []
    var clientIds: [String] = []
    var starterIds: [String] = []
    var sendError: Error?
    var updatesError: Error?
    var updates: [VxSupportChatUpdates] = []
    var list: [VxGetTicketsResponse] = []
    /// Returns each sent message followed by an answer.
    var echo = false

    func tickets() async throws -> [VxGetTicketsResponse] { list }

    func chatConfig(language: String?) async throws -> VxSupportChatConfig {
        calls.append("config")
        guard let config else { throw VxHubError.requestFailed(statusCode: 404) }
        return config
    }

    func setChatConsent(_ granted: Bool) async throws -> VxSupportChatConfig.Consent {
        calls.append("consent:\(granted)")
        return granted ? .granted : .declined
    }

    func startChat(message: String, starterId: String?, language: String?, clientMessageId: String) async throws -> VxSupportChatCreated {
        calls.append("start:\(message)")
        clientIds.append(clientMessageId)
        if let starterId { starterIds.append(starterId) }
        if let sendError { throw sendError }
        if echo {
            updates = [.make([
                .init(seq: 1, sender: "user", text: message, clientId: clientMessageId),
                .init(seq: 2, sender: "ai", text: "answer", suggestions: ["a", "b", "c", "d"])
            ])]
        }
        return VxSupportChatCreated(id: "t1", mode: "ai")
    }

    func sendChatMessage(ticketId: String, message: String, clientMessageId: String) async throws {
        calls.append("send:\(ticketId):\(message)")
        clientIds.append(clientMessageId)
        if let sendError { throw sendError }
    }

    func chatUpdates(ticketId: String, after: Int?) async throws -> VxSupportChatUpdates {
        calls.append("updates:\(ticketId):\(after.map(String.init) ?? "-")")
        if let updatesError { throw updatesError }
        return updates.isEmpty ? .make([]) : updates.removeFirst()
    }
}

extension VxSupportChatConfig {
    static func make(aiEnabled: Bool = true, consent: Consent = .granted) -> Self {
        .init(aiEnabled: aiEnabled, aiProvider: "anthropic", consent: consent, pushEnabled: true,
              assistantName: "Demo", starters: [.init(id: "s1", title: "Paid, no premium")])
    }
}

extension VxSupportChatUpdates {
    struct Stub {
        let seq: Int
        let sender: String
        let text: String
        var suggestions: [String] = []
        var clientId: String?
    }

    static func make(_ stubs: [Stub]) -> Self {
        .init(
            messages: stubs.map {
                .init(id: "m\($0.seq)", seq: $0.seq, sender: $0.sender, text: $0.text, suggestions: $0.suggestions,
                      clientMessageId: $0.clientId, createdAt: "2026-12-15T10:00:00.000Z")
            },
            typing: false, mode: "ai", nextPollMs: 500
        )
    }
}
#endif

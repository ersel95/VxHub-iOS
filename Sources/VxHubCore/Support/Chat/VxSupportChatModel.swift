#if canImport(UIKit)
import Foundation

/// One chat: what is on screen, what still has to be sent, and the loop that asks for news.
@MainActor
final class VxSupportChatModel: ObservableObject {

    enum Sender: String {
        case user, agent, ai, system
    }

    struct Item: Identifiable, Equatable {
        enum Delivery { case sending, sent, failed }

        /// The client message id for what was written here, the server's id for the rest.
        let id: String
        /// The server's order. Missing until the server returned the message.
        var seq: Int?
        let sender: Sender
        let text: String
        var suggestions: [String] = []
        let date: Date
        var delivery = Delivery.sent
        var starterId: String?
    }

    enum Phase { case loading, ready, failed }

    enum ConsentAnswer { case granted, declined, cancelled }

    /// The longest message the server takes.
    static let maxLength = 4000

    @Published private(set) var items: [Item] = []
    @Published private(set) var isTyping = false
    @Published private(set) var phase: Phase
    @Published private(set) var config: VxSupportChatConfig?
    /// True while the AI question is on screen.
    @Published var isAskingConsent = false
    /// The server refused because too much was sent.
    @Published private(set) var isLimited = false
    @Published var draft = ""

    /// New messages from the other side, for VoiceOver.
    var onIncoming: ((String) -> Void)?

    private(set) var ticketId: String?
    private let service: any VxSupportService
    private let language: String?
    private var lastSeq: Int?
    private var outbox: [String] = []
    private var outboxTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var configTask: Task<VxSupportChatConfig?, Never>?
    private var consentContinuation: CheckedContinuation<ConsentAnswer, Never>?
    private var isOnScreen = false

    init(ticketId: String?, service: any VxSupportService, language: String?) {
        self.ticketId = ticketId
        self.service = service
        self.language = language
        phase = ticketId == nil ? .ready : .loading
    }

    /// Sentences to start with; only before the first message.
    var starters: [VxSupportChatConfig.Starter] {
        ticketId == nil && items.isEmpty ? config?.starters ?? [] : []
    }

    /// Answers offered with the last message.
    var quickReplies: [String] {
        guard !isTyping, let last = items.last, last.sender == .ai else { return [] }
        return last.suggestions
    }

    // MARK: - On and off screen

    func appear() {
        isOnScreen = true
        if config == nil { Task { _ = await loadedConfig() } }
        poll()
    }

    /// Asking for news also tells the server that answers are being seen, so it stops with the screen.
    func disappear() {
        isOnScreen = false
        pollTask?.cancel()
        pollTask = nil
    }

    func retryLoading() {
        phase = .loading
        poll()
    }

    // MARK: - Sending

    func sendDraft() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        send(text)
    }

    func send(_ text: String, starterId: String? = nil) {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        guard !text.isEmpty else { return }
        let item = Item(
            id: UUID().uuidString.lowercased(), sender: .user, text: text,
            date: Date(), delivery: .sending, starterId: starterId
        )
        items.append(item)
        enqueue(item.id)
    }

    func retry(_ item: Item) {
        guard item.delivery == .failed else { return }
        update(item.id) { $0.delivery = .sending }
        enqueue(item.id)
    }

    /// One after another: the first message creates the chat the others belong to.
    private func enqueue(_ id: String) {
        isLimited = false
        outbox.append(id)
        guard outboxTask == nil else { return }
        // Keeps itself alive: a message on its way is delivered also when the screen is left.
        outboxTask = Task {
            while let id = outbox.first {
                await deliver(id)
                outbox.removeFirst()
            }
            outboxTask = nil
        }
    }

    private func deliver(_ id: String) async {
        guard let item = items.first(where: { $0.id == id }) else { return }
        do {
            if let ticketId {
                try await service.sendChatMessage(ticketId: ticketId, message: item.text, clientMessageId: id)
            } else {
                guard try await settleConsent() else {
                    items.removeAll { $0.id == id }
                    if item.starterId == nil, draft.isEmpty { draft = item.text }
                    return
                }
                let chat = try await service.startChat(
                    message: item.text, starterId: item.starterId, language: language, clientMessageId: id
                )
                ticketId = chat.id
                // The greeting and the answer follow; no reason to wait for the first update to say so.
                isTyping = chat.mode == "ai"
            }
            update(id) { $0.delivery = .sent }
            poll()
        } catch {
            // An update may have returned it already; then only the answer got lost.
            update(id) { if $0.seq == nil { $0.delivery = .failed } }
            if case VxHubError.requestFailed(statusCode: 429) = error { isLimited = true }
        }
    }

    // MARK: - AI consent

    /// Asks once, before anything of the user could reach the AI provider. False: the user backed out.
    private func settleConsent() async throws -> Bool {
        guard let config = await loadedConfig(), config.aiEnabled, config.consent == .unknown else { return true }
        let answer = await withCheckedContinuation { continuation in
            consentContinuation = continuation
            isAskingConsent = true
        }
        guard answer != .cancelled else { return false }
        self.config?.consent = try await service.setChatConsent(answer == .granted)
        return true
    }

    func answerConsent(_ answer: ConsentAnswer) {
        let continuation = consentContinuation
        consentContinuation = nil
        isAskingConsent = false
        continuation?.resume(returning: answer)
    }

    /// The choice can be changed later from the chat's menu.
    func changeConsent(_ granted: Bool) async -> Bool {
        guard let consent = try? await service.setChatConsent(granted) else { return false }
        config?.consent = consent
        poll()
        return true
    }

    private func loadedConfig() async -> VxSupportChatConfig? {
        if let config { return config }
        let task = configTask ?? Task { [service, language] in try? await service.chatConfig(language: language) }
        configTask = task
        let loaded = await task.value
        configTask = nil
        if config == nil { config = loaded }
        return config
    }

    // MARK: - News

    private func poll() {
        pollTask?.cancel()
        guard isOnScreen, ticketId != nil else { return }
        pollTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let wait = await self?.fetchUpdates(&failures) else { return }
                try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000)
            }
        }
    }

    /// Returns how long to wait before the next request in milliseconds, or nil to stop.
    private func fetchUpdates(_ failures: inout Int) async -> Int? {
        guard let ticketId else { return nil }
        do {
            let updates = try await service.chatUpdates(ticketId: ticketId, after: lastSeq)
            guard !Task.isCancelled else { return nil }
            let isCatchingUp = lastSeq != nil && updates.messages.count >= 50
            apply(updates)
            failures = 0
            return isCatchingUp ? 0 : max(updates.nextPollMs, 500)
        } catch {
            guard !Task.isCancelled else { return nil }
            if phase == .loading {
                phase = .failed
                return nil
            }
            isTyping = false
            // The chat is gone, asking again changes nothing.
            if case VxHubError.requestFailed(statusCode: 404) = error { return nil }
            failures += 1
            return min(4000 * failures, 15_000)
        }
    }

    private func apply(_ updates: VxSupportChatUpdates) {
        let isFirst = lastSeq == nil && phase == .loading
        var incoming: [String] = []
        var merged = items
        for message in updates.messages {
            lastSeq = max(lastSeq ?? 0, message.seq)
            let id = message.clientMessageId?.lowercased() ?? message.id
            if let index = merged.firstIndex(where: { $0.id == id }) {
                merged[index].seq = message.seq
                merged[index].delivery = .sent
                continue
            }
            let item = Item(
                id: id, seq: message.seq, sender: Sender(rawValue: message.sender) ?? .agent,
                text: message.text, suggestions: Array((message.suggestions ?? []).prefix(3)),
                date: message.createdAt.vxISODate ?? Date()
            )
            merged.append(item)
            if item.sender != .user, !isFirst { incoming.append(item.text) }
        }
        // What the server has not returned yet stays last, in the order it was written.
        let known = merged.filter { $0.seq != nil }.sorted { $0.seq! < $1.seq! }
        merged = known + merged.filter { $0.seq == nil }

        if merged != items { items = merged }
        if isTyping != updates.typing { isTyping = updates.typing }
        if phase != .ready { phase = .ready }
        incoming.forEach { onIncoming?($0) }
    }

    private func update(_ id: String, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }
}
#endif

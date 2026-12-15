import Foundation

/// What the app may offer before a chat starts.
struct VxSupportChatConfig: Decodable, Sendable, Equatable {
    struct Starter: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let title: String
    }

    enum Consent: String, Decodable, Sendable {
        case unknown, granted, declined
    }

    let aiEnabled: Bool
    let aiProvider: String?
    var consent: Consent
    let pushEnabled: Bool
    let assistantName: String
    let starters: [Starter]

    enum CodingKeys: String, CodingKey {
        case consent, starters
        case aiEnabled = "ai_enabled"
        case aiProvider = "ai_provider"
        case pushEnabled = "push_enabled"
        case assistantName = "assistant_name"
    }
}

struct VxSupportConsentResponse: Decodable, Sendable {
    let consent: VxSupportChatConfig.Consent
}

struct VxSupportChatCreated: Decodable, Sendable {
    let id: String
    let mode: String
}

struct VxSupportChatUpdates: Decodable, Sendable {
    struct Message: Decodable, Sendable {
        let id: String
        let seq: Int
        let sender: String
        let text: String
        let suggestions: [String]?
        let clientMessageId: String?
        let createdAt: String

        enum CodingKeys: String, CodingKey {
            case id, seq, sender, text, suggestions
            case clientMessageId = "client_message_id"
            case createdAt = "created_at"
        }
    }

    let messages: [Message]
    let typing: Bool
    let mode: String
    let nextPollMs: Int

    enum CodingKeys: String, CodingKey {
        case messages, typing, mode
        case nextPollMs = "next_poll_ms"
    }
}

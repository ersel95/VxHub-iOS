import Foundation

/// The chat's side of the backend. Repeating a message with the same `clientMessageId` adds nothing,
/// so a request whose answer got lost can be sent again.
protocol VxSupportService: Sendable {
    func tickets() async throws -> [VxGetTicketsResponse]
    func chatConfig(language: String?) async throws -> VxSupportChatConfig
    func setChatConsent(_ granted: Bool) async throws -> VxSupportChatConfig.Consent
    func startChat(message: String, starterId: String?, language: String?, clientMessageId: String) async throws -> VxSupportChatCreated
    func sendChatMessage(ticketId: String, message: String, clientMessageId: String) async throws
    func chatUpdates(ticketId: String, after: Int?) async throws -> VxSupportChatUpdates
}

extension VxNetworkManager: VxSupportService {
    func tickets() async throws -> [VxGetTicketsResponse] {
        try await getTickets()
    }

    func chatConfig(language: String?) async throws -> VxSupportChatConfig {
        let (data, response) = try await router.request(.supportChatConfig(language: language))
        return try decodeResponse(VxSupportChatConfig.self, data: data, response: response)
    }

    func setChatConsent(_ granted: Bool) async throws -> VxSupportChatConfig.Consent {
        let (data, response) = try await router.request(.supportChatConsent(granted: granted))
        return try decodeResponse(VxSupportConsentResponse.self, data: data, response: response).consent
    }

    func startChat(message: String, starterId: String?, language: String?, clientMessageId: String) async throws -> VxSupportChatCreated {
        let (data, response) = try await router.request(.startSupportChat(
            message: message, starterId: starterId, language: language, clientMessageId: clientMessageId
        ))
        return try decodeResponse(VxSupportChatCreated.self, data: data, response: response)
    }

    func sendChatMessage(ticketId: String, message: String, clientMessageId: String) async throws {
        let (_, response) = try await router.request(.createNewMessage(
            ticketId: ticketId, message: message, clientMessageId: clientMessageId
        ))
        _ = try validateHTTPResponse(response)
    }

    func chatUpdates(ticketId: String, after: Int?) async throws -> VxSupportChatUpdates {
        // The chat asks again by itself, so a failed request is not repeated here.
        let (data, response) = try await router.request(.supportChatUpdates(ticketId: ticketId, after: after), maxRetries: 0)
        return try decodeResponse(VxSupportChatUpdates.self, data: data, response: response)
    }
}

import XCTest
@testable import VxHub
@testable import VxHubCore

final class VxEndPointTests: XCTestCase {

    func testAppStoreVersionBaseURL() {
        let endpoint = VxHubApi.getAppStoreVersion
        let baseURLString = endpoint.baseURLString
        XCTAssertTrue(baseURLString.contains("itunes.apple.com"), "App Store endpoint should use iTunes URL")
    }

    func testPathGeneration() {
        XCTAssertEqual(VxHubApi.deviceRegister.path, "device/register")
        XCTAssertEqual(VxHubApi.getProducts.path, "product/app")
        XCTAssertEqual(VxHubApi.getTickets.path, "support/tickets")
        XCTAssertEqual(VxHubApi.getTicketsUnseenStatus.path, "support/unseen")
        XCTAssertEqual(VxHubApi.deleteDevice.path, "device")
        XCTAssertEqual(VxHubApi.claimRetentionCoin.path, "device/retention/claim")
        XCTAssertEqual(VxHubApi.getAppStoreVersion.path, "")
    }

    func testSupportChatEndpoints() {
        let updates = VxHubApi.supportChatUpdates(ticketId: "abc123", after: 4)
        XCTAssertEqual(updates.path, "support/tickets/abc123/updates")
        XCTAssertEqual(updates.httpMethod, .get)
        XCTAssertEqual(query(updates)?["after"] as? Int, 4)
        XCTAssertNil(query(.supportChatUpdates(ticketId: "abc123", after: nil)))

        XCTAssertEqual(VxHubApi.supportChatConfig(language: "tr").path, "support/chat/config")
        XCTAssertEqual(query(.supportChatConfig(language: "tr"))?["language"] as? String, "tr")
        XCTAssertEqual(VxHubApi.supportChatConsent(granted: false).path, "support/chat/consent")
        XCTAssertEqual(VxHubApi.supportChatConsent(granted: false).httpMethod, .put)
        XCTAssertEqual(body(.supportChatConsent(granted: false))?["granted"] as? Bool, false)
        XCTAssertEqual(VxHubApi.pushToken("t").path, "device/push-token")
        XCTAssertEqual(VxHubApi.pushToken("t").httpMethod, .put)
        XCTAssertEqual(body(.pushToken("t"))?["fcm_token"] as? String, "t")
    }

    func testStartingAChatLeavesOutWhatIsNotKnown() {
        let full = VxHubApi.startSupportChat(message: "Hi", starterId: "s1", language: "tr", clientMessageId: "c1")
        XCTAssertEqual(full.path, "support/tickets")
        XCTAssertEqual(full.httpMethod, .post)
        XCTAssertEqual(body(full) as? [String: String], [
            "client": "chat", "message": "Hi", "client_message_id": "c1", "starter_id": "s1", "language": "tr"
        ])
        let bare = VxHubApi.startSupportChat(message: "Hi", starterId: nil, language: nil, clientMessageId: "c1")
        XCTAssertEqual(body(bare) as? [String: String], ["client": "chat", "message": "Hi", "client_message_id": "c1"])
    }

    private func query(_ endpoint: VxHubApi) -> Parameters? {
        guard case .requestParametersAndHeaders(_, _, let parameters, _) = endpoint.task else { return nil }
        return parameters
    }

    private func body(_ endpoint: VxHubApi) -> Parameters? {
        guard case .requestParametersAndHeaders(let parameters, _, _, _) = endpoint.task else { return nil }
        return parameters
    }

    func testCreateNewMessagePathContainsTicketId() {
        let ticketId = "xyz456"
        let endpoint = VxHubApi.createNewMessage(ticketId: ticketId, message: "hello", clientMessageId: "c1")
        XCTAssertEqual(endpoint.path, "support/tickets/\(ticketId)/messages")
    }

    func testHTTPMethods() {
        // POST endpoints
        XCTAssertEqual(VxHubApi.deviceRegister.httpMethod, .post)
        XCTAssertEqual(VxHubApi.validatePurchase(transactionId: "t1").httpMethod, .post)
        XCTAssertEqual(VxHubApi.usePromoCode(promoCode: "pc").httpMethod, .post)
        XCTAssertEqual(VxHubApi.claimRetentionCoin.httpMethod, .post)

        // GET endpoints
        XCTAssertEqual(VxHubApi.getProducts.httpMethod, .get)
        XCTAssertEqual(VxHubApi.getTickets.httpMethod, .get)
        XCTAssertEqual(VxHubApi.getAppStoreVersion.httpMethod, .get)

        // DELETE endpoints
        XCTAssertEqual(VxHubApi.deleteDevice.httpMethod, .delete)
    }

    func testAppStoreVersionHeadersAreNil() {
        let endpoint = VxHubApi.getAppStoreVersion
        XCTAssertNil(endpoint.headers, "App Store version endpoint should not have custom headers")
    }

    func testHeadersContainHubIdWhenConfigExists() {
        // When deviceConfig is nil, headers should gracefully handle it
        let endpoint = VxHubApi.getProducts
        let headers = endpoint.headers
        // Should not crash — deviceConfig may be nil
        if let headers = headers {
            XCTAssertNotNil(headers["X-Hub-Id"])
            XCTAssertNotNil(headers["X-Hub-Device-Id"])
        }
    }
}

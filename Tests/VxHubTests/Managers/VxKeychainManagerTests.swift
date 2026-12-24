import XCTest
@testable import VxHub
@testable import VxHubCore

final class VxKeychainManagerTests: XCTestCase {

    var keychainManager: VxKeychainManager!

    override func setUp() {
        super.setUp()
        keychainManager = VxKeychainManager()
    }

    func testUDIDIsNonEmpty() {
        let udid = keychainManager.UDID
        XCTAssertFalse(udid.isEmpty, "UDID should not be empty")
    }

    func testUDIDIsValidUUID() {
        let udid = keychainManager.UDID
        // UDID should be a valid UUID-like string (may or may not have hyphens)
        XCTAssertGreaterThanOrEqual(udid.count, 32, "UDID should be at least 32 characters")
    }

    func testRetentionCoinAPI() {
        // Test that the API doesn't crash
        _ = keychainManager.hasGivenRetentionCoin()
        keychainManager.markRetentionCoinGiven()
        // Should not crash
    }

    func testAppleLoginDataAPI() {
        // Test the API surface doesn't crash
        keychainManager.setAppleLoginDatas("John Doe", "john@test.com")
        _ = keychainManager.getAppleEmail()
        _ = keychainManager.getAppleLoginFullName()
        // Should not crash
    }
}

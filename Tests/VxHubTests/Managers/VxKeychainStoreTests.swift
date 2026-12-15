import XCTest
@testable import VxHubCore

/// Light mode kept these values in UserDefaults. An app that moves from it must not lose its
/// device id or sign people out.
final class VxKeychainStoreTests: XCTestCase {

    private final class FakeKeychain: VxSecureStoring, @unchecked Sendable {
        var values: [String: String] = [:]
        var isAvailable = true

        func read(_ key: String) -> String? { isAvailable ? values[key] : nil }
        func write(_ value: String, for key: String) -> Bool {
            guard isAvailable else { return false }
            values[key] = value
            return true
        }
        func remove(_ key: String) { if isAvailable { values[key] = nil } }
    }

    private let suite = "VxKeychainStoreTests"
    private var defaults: UserDefaults!
    private var keychain: FakeKeychain!
    private var store: VxKeychainStore!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        keychain = FakeKeychain()
        store = VxKeychainStore(keychain: keychain, defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testLightModeValueMovesToTheKeychain() {
        defaults.set("device-1", forKey: "VxHub_DeviceUDID")

        XCTAssertEqual(store.get("DeviceUDID"), "device-1")
        XCTAssertEqual(keychain.values["DeviceUDID"], "device-1")
        XCTAssertNil(defaults.string(forKey: "VxHub_DeviceUDID"), "no readable copy may stay behind")
        XCTAssertEqual(store.get("DeviceUDID"), "device-1")
    }

    func testLightModeValueIsNewerThanAnOldKeychainItem() {
        keychain.values["DeviceUDID"] = "before-light-mode"
        defaults.set("light-mode", forKey: "VxHub_DeviceUDID")

        XCTAssertEqual(store.get("DeviceUDID"), "light-mode")
        XCTAssertEqual(keychain.values["DeviceUDID"], "light-mode")
    }

    func testValueIsKeptWhenTheKeychainRefusesIt() {
        defaults.set("device-1", forKey: "VxHub_DeviceUDID")
        keychain.isAvailable = false

        XCTAssertEqual(store.get("DeviceUDID"), "device-1")
        XCTAssertEqual(defaults.string(forKey: "VxHub_DeviceUDID"), "device-1")

        keychain.isAvailable = true
        XCTAssertEqual(store.get("DeviceUDID"), "device-1")
        XCTAssertNil(defaults.string(forKey: "VxHub_DeviceUDID"))
    }

    func testWriteReplacesTheLightModeValue() {
        defaults.set("old", forKey: "VxHub_UserSession")
        store.set("new", for: "UserSession")

        XCTAssertEqual(store.get("UserSession"), "new")
        XCTAssertNil(defaults.string(forKey: "VxHub_UserSession"))
    }

    func testRefusedWriteDoesNotBringBackTheOldLightModeValue() {
        defaults.set("old", forKey: "VxHub_UserSession")
        keychain.isAvailable = false
        store.set("new", for: "UserSession")

        XCTAssertEqual(store.get("UserSession"), "new")
    }

    func testSecretsNeverStartInUserDefaults() {
        keychain.isAvailable = false
        store.set("token", for: "UserSession")

        XCTAssertNil(defaults.string(forKey: "VxHub_UserSession"))
    }

    func testDeleteRemovesBothCopies() {
        keychain.values["UserSession"] = "a"
        defaults.set("b", forKey: "VxHub_UserSession")
        store.delete("UserSession")

        XCTAssertNil(store.get("UserSession"))
        XCTAssertNil(keychain.values["UserSession"])
    }
}

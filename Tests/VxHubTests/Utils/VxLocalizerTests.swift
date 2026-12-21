import XCTest
@testable import VxHub
@testable import VxHubCore

final class VxLocalizerTests: XCTestCase {

    func testLocalizeReturnsKeyWhenNoTranslation() {
        // When there's no stored localization, .localize() should return the key itself
        let key = "NONEXISTENT_KEY_\(UUID().uuidString)"
        let result = key.localize()
        XCTAssertEqual(result, key, "Localize should return the key when no translation exists")
    }

    func testLocalizeEmptyString() {
        let result = "".localize()
        XCTAssertEqual(result, "", "Empty string localize should return empty string")
    }

    func testLocalizerSharedInstanceExists() {
        // VxLocalizer is a struct with a static shared instance
        let localizer = VxLocalizer.shared
        XCTAssertNotNil(localizer)
    }

    /// Screens localize dozens of strings on the main thread; reading the stored table each time was the cost.
    func testLocalizeDoesNotReadTheStoredTableAgain() {
        let stored = UserDefaults.VxHub_localizeFile
        defer { UserDefaults.VxHub_localizeFile = stored }
        UserDefaults.VxHub_localizeFile = ["Greeting": "Merhaba"]
        XCTAssertEqual("Greeting".localize(), "Merhaba")
        UserDefaults.standard.set(["Greeting": "changed on disk"], forKey: "VxHub_localizeFile")
        XCTAssertEqual("Greeting".localize(), "Merhaba")
    }

    /// UserDefaults raises an exception for a null, which ended the app.
    func testAMissingTranslationIsLeftOut() throws {
        let stored = UserDefaults.VxHub_localizeFile
        defer { UserDefaults.VxHub_localizeFile = stored }
        try VxLocalizer.shared.parseToUserDefaults(Data(#"{"Greeting":"Selam","Empty":null}"#.utf8))
        XCTAssertEqual("Greeting".localize(), "Selam")
        XCTAssertNil("Empty".localizedData())
    }
}

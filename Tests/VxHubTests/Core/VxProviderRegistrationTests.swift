import XCTest
@testable import VxHub
@testable import VxHubCore

/// The SDKs this branch ships must register themselves; a missing one fails silently in an app.
final class VxProviderRegistrationTests: XCTestCase {

    func testAutoRegisterFindsEveryBundledProvider() {
        let registry = VxProviderRegistry.shared
        registry.autoRegister()

        XCTAssertTrue(registry.purchaseProvider is VxRevenueCatProvider)
        XCTAssertNotNil(registry.firebaseProvider)
        XCTAssertNotNil(registry.firebasePushProvider)
        #if os(iOS)
        XCTAssertTrue(registry.attributionProvider is VxAppsFlyerProvider)
        XCTAssertTrue(registry.facebookProvider is VxFacebookProviderImpl)
        XCTAssertTrue(registry.googleSignInProvider is VxGoogleSignInProviderImpl)
        XCTAssertTrue(registry.imageCachingProvider is VxSDWebImageProvider)
        XCTAssertTrue(registry.animationProvider is VxLottieProviderImpl)
        #endif
    }
}

import XCTest
@testable import VxHub
@testable import VxHubCore

/// A sign-in must not report success before the account session exists, and the
/// device flow must not run beside the account flow.
final class VxSocialSignInFlowTests: XCTestCase {

    private actor Steps {
        private(set) var all: [String] = []
        func add(_ step: String) { all.append(step) }
    }

    private func config(auth: Bool = true, google: Bool = true, apple: Bool = true) throws -> VxAuthConfig {
        let json = """
        {"auth_enabled": \(auth), "password_enabled": false, "google_enabled": \(google), "apple_enabled": \(apple),
         "require_email_verification": false, "min_password_length": 8, "require_password_complexity": false,
         "google_client_id": null}
        """
        return try JSONDecoder().decode(VxAuthConfig.self, from: Data(json.utf8))
    }

    private func flow(_ steps: Steps, config: VxAuthConfig? = nil, accountError: VxHubError? = nil,
                      deviceResult: Bool = true) -> VxSocialSignInFlow {
        VxSocialSignInFlow(
            loadConfig: {
                await steps.add("config")
                guard let config else { throw VxHubError.networkUnavailable }
                return config
            },
            accountSignIn: {
                // Slow on purpose: success must wait for it.
                try await Task.sleep(nanoseconds: 50_000_000)
                await steps.add("account")
                if let accountError { throw accountError }
            },
            refreshDevice: { await steps.add("refresh") },
            deviceSignIn: { await steps.add("device"); return deviceResult }
        )
    }

    func testAccountSignInFinishesBeforeSuccessAndSkipsTheDeviceFlow() async throws {
        let steps = Steps()
        let signedIn = try await flow(steps).run(provider: .apple, cachedConfig: config())
        let all = await steps.all
        XCTAssertTrue(signedIn)
        XCTAssertEqual(all, ["account", "refresh"])
    }

    func testAccountRefusalIsReportedAndDoesNotFallBack() async throws {
        let steps = Steps()
        do {
            _ = try await flow(steps, accountError: .authFailed(code: "INVALID_APPLE_TOKEN", statusCode: 400))
                .run(provider: .apple, cachedConfig: config())
            XCTFail("The refusal must reach the app")
        } catch VxHubError.authFailed(let code, _) {
            XCTAssertEqual(code, "INVALID_APPLE_TOKEN")
        }
        let all = await steps.all
        XCTAssertEqual(all, ["account"])
    }

    func testProjectWithoutAccountsKeepsTheDeviceFlow() async throws {
        let steps = Steps()
        let signedIn = try await flow(steps).run(provider: .google, cachedConfig: config(auth: false))
        let all = await steps.all
        XCTAssertTrue(signedIn)
        XCTAssertEqual(all, ["device"])
    }

    func testOnlyTheProviderSwitchedOnUsesAccounts() async throws {
        let steps = Steps()
        _ = try await flow(steps).run(provider: .google, cachedConfig: config(google: false))
        let all = await steps.all
        XCTAssertEqual(all, ["device"])
    }

    func testDeviceFlowRefusalIsNotSuccess() async throws {
        let signedIn = try await flow(Steps(), deviceResult: false).run(provider: .apple, cachedConfig: config(auth: false))
        XCTAssertFalse(signedIn)
    }

    func testMissingConfigIsFetchedBeforeChoosingAFlow() async throws {
        let steps = Steps()
        _ = try await flow(steps, config: config()).run(provider: .apple, cachedConfig: nil)
        let all = await steps.all
        XCTAssertEqual(all, ["config", "account", "refresh"])
    }

    func testConfigThatCannotBeFetchedSignsNobodyIn() async throws {
        let steps = Steps()
        do {
            _ = try await flow(steps).run(provider: .apple, cachedConfig: nil)
            XCTFail("Without the settings no flow may be guessed")
        } catch VxHubError.networkUnavailable {}
        let all = await steps.all
        XCTAssertEqual(all, ["config"])
    }
}

import AuthenticationServices
import XCTest
@testable import VxHub
@testable import VxHubCore

/// Apple wants the authorization revoked with the account, which takes a fresh code from Apple's sheet.
final class VxAccountDeletionTests: XCTestCase {

    private actor Calls {
        private(set) var sheets = 0
        private(set) var deletions: [String?] = []
        func sheet() { sheets += 1 }
        func delete(_ code: String?) { deletions.append(code) }
    }

    private func deletion(_ calls: Calls, code: Result<String?, Error> = .success("code-1")) -> VxAccountDeletion {
        VxAccountDeletion(
            appleCode: { await calls.sheet(); return try code.get() },
            delete: { await calls.delete($0) }
        )
    }

    private func appleError(_ code: ASAuthorizationError.Code) -> NSError {
        NSError(domain: ASAuthorizationErrorDomain, code: code.rawValue)
    }

    func testAppleUserIsAskedAndTheCodeIsSent() async throws {
        let calls = Calls()
        try await deletion(calls).run(providers: { ["google", "apple"] })
        let deletions = await calls.deletions
        XCTAssertEqual(deletions, ["code-1"])
    }

    func testGoogleOnlyUserIsNotAsked() async throws {
        let calls = Calls()
        try await deletion(calls).run(providers: { ["google"] })
        let sheets = await calls.sheets
        let deletions = await calls.deletions
        XCTAssertEqual(sheets, 0)
        XCTAssertEqual(deletions, [nil])
    }

    func testCancellingApplesSheetKeepsTheAccount() async {
        let calls = Calls()
        do {
            try await deletion(calls, code: .failure(appleError(.canceled))).run(providers: { ["apple"] })
            XCTFail("a cancelled sheet must throw")
        } catch {
            XCTAssertEqual((error as NSError).code, ASAuthorizationError.canceled.rawValue)
        }
        let deletions = await calls.deletions
        XCTAssertTrue(deletions.isEmpty)
    }

    /// Say, a phone without an Apple account: the person must still be able to delete theirs.
    func testAnyOtherAppleErrorStillDeletes() async throws {
        let calls = Calls()
        try await deletion(calls, code: .failure(appleError(.unknown))).run(providers: { ["apple"] })
        let deletions = await calls.deletions
        XCTAssertEqual(deletions, [nil])
    }

    /// After an offline launch nobody knows yet how the account signs in: deleting then would skip Apple unnoticed.
    func testNothingIsDeletedWhenTheProvidersCannotBeRead() async {
        let calls = Calls()
        do {
            try await deletion(calls).run(providers: { throw VxHubError.networkUnavailable })
            XCTFail("must throw")
        } catch {}
        let sheets = await calls.sheets
        let deletions = await calls.deletions
        XCTAssertEqual(sheets, 0)
        XCTAssertTrue(deletions.isEmpty)
    }

    /// A second try would meet a deleted account and report a failure that did not happen.
    func testDeletingIsSentOnce() {
        XCTAssertEqual(VxHubApi.authDeleteAccount(appleCode: nil).maxRetries, 0)
        XCTAssertEqual(VxHubApi.authMe.maxRetries, 2)
    }

    func testTheCodeTravelsInTheBody() {
        guard case .requestParametersAndHeaders(let body, _, _, _) = VxHubApi.authDeleteAccount(appleCode: "code-1").task else {
            return XCTFail("unexpected task")
        }
        XCTAssertEqual(body?["apple_authorization_code"] as? String, "code-1")
        guard case .requestParametersAndHeaders(let empty, _, _, _) = VxHubApi.authDeleteAccount(appleCode: nil).task else {
            return XCTFail("unexpected task")
        }
        XCTAssertNil(empty)
    }
}

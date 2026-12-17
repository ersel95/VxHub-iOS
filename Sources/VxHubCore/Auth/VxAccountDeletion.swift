//
//  VxAccountDeletion.swift
//  VxHub
//

import AuthenticationServices
import Foundation

/**
 Deletes the account, and first asks Apple for a one-time code when the person signed in with Apple: the server
 revokes the Apple authorization with it, as Apple asks of every app that has the button. No Apple token is stored.
 */
internal struct VxAccountDeletion: Sendable {
    /// Shows Apple's sheet.
    var appleCode: @Sendable () async throws -> String?
    var delete: @Sendable (_ appleCode: String?) async throws -> Void

    /// `providers` asks the server how the account signs in; when it cannot, nothing is deleted.
    /// Throws Apple's cancel error when the sheet is closed; the account then stays.
    func run(providers: @Sendable () async throws -> [String]) async throws {
        var code: String?
        if try await providers().contains("apple") {
            do {
                code = try await appleCode()
            } catch let error as NSError where error.domain == ASAuthorizationErrorDomain
                && error.code == ASAuthorizationError.canceled.rawValue {
                throw error
            } catch {
                // Without an Apple account on the phone there is no sheet to confirm. The person can still leave.
                VxLogger.shared.warning("No Apple code, deleting without it: \(error)")
            }
        }
        try await delete(code)
    }
}

/// One run of Apple's sheet for its authorization code. Keeps itself alive until Apple answers.
@MainActor
internal final class VxAppleCodeRequest: NSObject, ASAuthorizationControllerDelegate {
    private var continuation: CheckedContinuation<String?, Error>?
    private var keepAlive: VxAppleCodeRequest?

    static func run() async throws -> String? {
        try await VxAppleCodeRequest().start()
    }

    private func start() async throws -> String? {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            keepAlive = self
            let controller = ASAuthorizationController(authorizationRequests: [ASAuthorizationAppleIDProvider().createRequest()])
            controller.delegate = self
            controller.presentationContextProvider = VxHub.shared
            controller.performRequests()
        }
    }

    private func finish(_ result: Result<String?, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        keepAlive = nil
    }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        let code = (authorization.credential as? ASAuthorizationAppleIDCredential)?.authorizationCode
        finish(.success(code.flatMap { String(data: $0, encoding: .utf8) }))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        finish(.failure(error))
    }
}

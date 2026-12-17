//
//  VxHub+Auth.swift
//  VxHub
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/**
 Account authentication.

 Sign-up, sign-in, password reset and email verification for the app's own
 users, on top of the device identity the SDK already maintains. Which methods
 are available is decided in the VxHub panel and delivered in `authConfig`, so
 turning Google off for an app needs no release.

 A signed-in session survives relaunches: tokens live in the Keychain, the
 access token is refreshed silently, and `vxHubUserSessionExpired()` fires only
 when the session genuinely cannot continue.
 */
public extension VxHub {

    // MARK: - State

    /// The signed-in account, or nil when nobody is signed in.
    var currentUser: VxUser? {
        VxAuthStateStore.shared.user
    }

    var isAuthenticated: Bool {
        VxAuthStateStore.shared.session != nil
    }

    /// Which sign-in methods the panel enabled, fetched during initialization.
    var authConfig: VxAuthConfig? {
        VxAuthStateStore.shared.config
    }

    /**
     The account's access token, for calls to the app's own backend.

     Refreshed first when it is about to expire. Nil when nobody is signed in or
     the refresh could not be made. Never store or log it.
     */
    func validAccessToken() async -> String? {
        do {
            try await VxAuthSession.shared.ensureFreshToken()
        } catch {
            return nil
        }
        return await VxAuthSession.shared.currentSession?.accessToken
    }

    /// Bearer token for the current request, if any. Used when building headers.
    internal var currentAccessToken: String? {
        VxAuthStateStore.shared.session?.accessToken
    }

    // MARK: - Lifecycle

    /**
     Restores a stored session and fetches the panel's auth configuration.

     Called during `initialize`. A stored session is trusted until the API says
     otherwise, so the app can render its signed-in state immediately instead of
     waiting on a network round trip; the profile is then refreshed in the
     background and a rejected token signs the person out.
     */
    internal func restoreAuthState() {
        Task {
            // Through the actor, never the Keychain directly: creating it drops a session that
            // outlived a deleted install, and a copy read before that would sign it back in.
            let stored = await VxAuthSession.shared.currentSession

            if let config = try? await VxAuthNetworkManager().config() {
                VxAuthStateStore.shared.config = config
            }

            guard stored != nil else { return }
            do {
                let user = try await VxAuthNetworkManager().me()
                await VxAuthSession.shared.updateUser(user)
            } catch {
                VxLogger.shared.warning("Stored session could not be restored: \(error)")
            }
        }
    }

    // MARK: - Email and password

    func signUp(email: String, password: String, name: String? = nil) async throws -> VxUser {
        let response = try await VxAuthNetworkManager().register(email: email, password: password, name: name)
        return await adopt(response)
    }

    func signIn(email: String, password: String) async throws -> VxUser {
        let response = try await VxAuthNetworkManager().login(email: email, password: password)
        return await adopt(response)
    }

    /**
     Asks for a reset code.

     Always succeeds, whether or not the address has an account — the API will
     not confirm which, and the app should say "check your inbox" either way.
     */
    func forgotPassword(email: String) async throws {
        try await VxAuthNetworkManager().forgotPassword(email: email)
    }

    func resetPassword(email: String, code: String, newPassword: String) async throws {
        try await VxAuthNetworkManager().resetPassword(email: email, code: code, newPassword: newPassword)
    }

    func verifyEmail(code: String) async throws {
        try await VxAuthNetworkManager().verifyEmail(code: code)
        try? await refreshCurrentUser()
    }

    func resendVerificationCode() async throws {
        try await VxAuthNetworkManager().resendVerification()
    }

    func changePassword(current: String, new: String) async throws {
        try await VxAuthNetworkManager().changePassword(current: current, new: new)
        try? await refreshCurrentUser()
    }

    // MARK: - Profile

    @discardableResult
    func updateProfile(name: String? = nil, profilePicture: String? = nil) async throws -> VxUser {
        let user = try await VxAuthNetworkManager().updateProfile(name: name, profilePicture: profilePicture)
        await VxAuthSession.shared.updateUser(user)
        return user
    }

    @discardableResult
    func refreshCurrentUser() async throws -> VxUser {
        let user = try await VxAuthNetworkManager().me()
        await VxAuthSession.shared.updateUser(user)
        return user
    }

    // MARK: - Signing out

    /**
     Signs out.

     The local session is cleared whatever the server says: a network failure
     must not leave someone stuck signed in on a device they are trying to leave.
     */
    func signOut(allDevices: Bool = false) async {
        let session = await VxAuthSession.shared.currentSession
        do {
            if allDevices {
                _ = try? await VxAuthNetworkManager().logout(refreshToken: nil)
            } else {
                try await VxAuthNetworkManager().logout(refreshToken: session?.refreshToken)
            }
        } catch {
            VxLogger.shared.warning("Sign-out call failed, clearing locally anyway: \(error)")
        }
        await VxAuthSession.shared.clear()
        // The device keeps its own identity, so purchases and support carry on.
        // Explicit completion picks the callback overload over the async one.
        handleLogout(completion: nil)
    }

    /// Deletes the account. The device stays, unattached. Someone who signed in with Apple first confirms in Apple's
    /// sheet, so that the authorization can be revoked; closing it throws Apple's cancel error and keeps the account.
    func deleteAuthenticatedAccount() async throws {
        try await VxAccountDeletion(
            appleCode: { try await VxAppleCodeRequest.run() },
            delete: { try await VxAuthNetworkManager().deleteAccount(appleCode: $0) }
        ).run(providers: { try await VxHub.shared.refreshCurrentUser().providers })
        await VxAuthSession.shared.clear()
    }

    // MARK: - Ready-made screens

    #if canImport(UIKit)
    /**
     Presents the built-in sign-in flow.

     Which methods it offers comes from the panel, so an app that calls this
     needs no change when Google is switched on for its project.

     - Parameters:
       - viewController: what to present from.
       - configuration: colours, fonts and whether a guest option is offered.
       - startingStep: usually `.signIn`; pass `.signUp` to open on registration.
       - completion: how the flow ended.
     */
    // @MainActor because it presents a view controller and hands the callback to
    // one; without it Swift 6 flags passing the closure across isolation.
    @MainActor
    func showAuth(
        from viewController: UIViewController,
        configuration: VxAuthConfiguration = VxAuthConfiguration(),
        startingAt startingStep: VxAuthStep = .signIn,
        completion: ((VxAuthResult) -> Void)? = nil
    ) {
        let controller = VxAuthViewController(
            configuration: configuration,
            startingAt: startingStep,
            onFinish: completion
        )
        // Full screen: signing in is the whole task while it is on screen, and a
        // sheet invites a dismiss that leaves the app in a half-signed-in state.
        controller.modalPresentationStyle = .fullScreen
        viewController.present(controller, animated: true)
    }
    #endif

    // MARK: - Social sign-in

    /**
     Signs in with a verified provider token, through whichever backend flow
     applies (see `VxSocialSignInFlow`).

     Returns only when the sign-in is complete: with accounts on, `currentUser`
     is already set. A refusal by the account API is thrown, not hidden.
     */
    internal func completeSocialSignIn(
        provider: VxSignInMethods,
        token: String,
        accountId: String,
        name: String?,
        email: String?
    ) async throws -> Bool {
        let flow = VxSocialSignInFlow(
            loadConfig: {
                let config = try await VxAuthNetworkManager().config()
                VxAuthStateStore.shared.config = config
                return config
            },
            accountSignIn: {
                let response = try await VxAuthNetworkManager().socialLogin(
                    provider: provider.rawValue,
                    token: token,
                    accountId: accountId,
                    name: name,
                    email: email
                )
                _ = await VxHub.shared.adopt(response)
            },
            refreshDevice: {
                await withCheckedContinuation { continuation in
                    VxHub.shared.start { _ in continuation.resume() }
                }
            },
            deviceSignIn: {
                let response = try await VxNetworkManager().signInRequest(
                    provider: provider.rawValue,
                    token: token,
                    accountId: accountId,
                    name: name,
                    email: email
                )
                return response.social?.status == true
            }
        )
        return try await flow.run(provider: provider, cachedConfig: VxAuthStateStore.shared.config)
    }

    // MARK: - Internals

    /// Stores what an auth response returned and publishes it to observers.
    internal func adopt(_ response: VxAuthResponse) async -> VxUser {
        let session = VxUserSession(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresIn: response.expiresIn
        )
        // store() publishes to the mirror as well; doing it here too would make
        // two places responsible for the same invariant.
        await VxAuthSession.shared.store(session: session, user: response.user)
        return response.user
    }
}

// MARK: - Callback API

public extension VxHub {
    func signUp(email: String, password: String, name: String? = nil, completion: @escaping @Sendable (Result<VxUser, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.signUp(email: email, password: password, name: name) } }
    }

    func signIn(email: String, password: String, completion: @escaping @Sendable (Result<VxUser, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.signIn(email: email, password: password) } }
    }

    func forgotPassword(email: String, completion: @escaping @Sendable (Result<Void, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.forgotPassword(email: email) } }
    }

    func resetPassword(email: String, code: String, newPassword: String, completion: @escaping @Sendable (Result<Void, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.resetPassword(email: email, code: code, newPassword: newPassword) } }
    }

    func verifyEmail(code: String, completion: @escaping @Sendable (Result<Void, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.verifyEmail(code: code) } }
    }

    func resendVerificationCode(completion: @escaping @Sendable (Result<Void, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.resendVerificationCode() } }
    }

    func changePassword(current: String, new: String, completion: @escaping @Sendable (Result<Void, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.changePassword(current: current, new: new) } }
    }

    func updateProfile(name: String? = nil, profilePicture: String? = nil, completion: @escaping @Sendable (Result<VxUser, VxHubError>) -> Void) {
        Task { await Self.deliver(completion) { try await self.updateProfile(name: name, profilePicture: profilePicture) } }
    }

    func signOut(allDevices: Bool = false, completion: @escaping @Sendable () -> Void) {
        Task {
            await signOut(allDevices: allDevices)
            await MainActor.run { completion() }
        }
    }

    /// Completion handlers always land on the main thread, as everywhere else in the SDK.
    private static func deliver<T>(
        _ completion: @escaping @Sendable (Result<T, VxHubError>) -> Void,
        _ work: @escaping () async throws -> T
    ) async {
        do {
            let value = try await work()
            await MainActor.run { completion(.success(value)) }
        } catch let error as VxHubError {
            await MainActor.run { completion(.failure(error)) }
        } catch {
            await MainActor.run { completion(.failure(.unknown(error.localizedDescription))) }
        }
    }
}

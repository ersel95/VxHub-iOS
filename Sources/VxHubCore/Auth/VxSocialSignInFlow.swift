//
//  VxSocialSignInFlow.swift
//  VxHub
//

import Foundation

/**
 Decides which backend flow a verified Google or Apple token goes through, and
 reports success only once that flow has finished.

 A project with accounts on uses the account flow alone. The older device flow
 must not run beside it: when the same address is already on another device, it
 answers with that device's vid, so a second phone would take over the first
 one's identity. Projects without accounts keep the device flow unchanged.
 */
internal struct VxSocialSignInFlow: Sendable {
    /// The panel's auth settings, asked for when launch could not fetch them.
    var loadConfig: @Sendable () async throws -> VxAuthConfig
    /// Exchanges the token for a stored account session.
    var accountSignIn: @Sendable () async throws -> Void
    /// Registers the device again, so premium and balance are the account's.
    var refreshDevice: @Sendable () async -> Void
    /// The flow from before accounts existed.
    var deviceSignIn: @Sendable () async throws -> Bool

    func run(provider: VxSignInMethods, cachedConfig: VxAuthConfig?) async throws -> Bool {
        let config: VxAuthConfig
        if let cachedConfig {
            config = cachedConfig
        } else {
            // Guessing here could send the token down the wrong flow, so a
            // failure is reported and the person can try again.
            config = try await loadConfig()
        }

        guard Self.usesAccounts(config, provider: provider) else {
            return try await deviceSignIn()
        }
        try await accountSignIn()
        await refreshDevice()
        return true
    }

    static func usesAccounts(_ config: VxAuthConfig, provider: VxSignInMethods) -> Bool {
        guard config.authEnabled else { return false }
        return provider == .google ? config.googleEnabled : config.appleEnabled
    }
}

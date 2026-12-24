//
//  File.swift
//  VxHub
//
//  Created by furkan on 31.10.2024.
//

import Foundation
#if canImport(KeychainSwift)
import KeychainSwift
#endif

internal struct VxKeychainManager {
    public init() {}

    private static let lock = NSLock()
    #if canImport(KeychainSwift)
    private let keychain = KeychainSwift()
    #endif
    var appleId: String?

    private func set(key: String, value: String) {
        #if canImport(KeychainSwift)
        self.keychain.set(value, forKey: key)
        #else
        UserDefaults.standard.set(value, forKey: "VxHub_\(key)")
        #endif
    }

    private func get(key: String) -> String? {
        #if canImport(KeychainSwift)
        return self.keychain.get(key)
        #else
        return UserDefaults.standard.string(forKey: "VxHub_\(key)")
        #endif
    }

    private func delete(key: String) {
        #if canImport(KeychainSwift)
        keychain.delete(key)
        #else
        UserDefaults.standard.removeObject(forKey: "VxHub_\(key)")
        #endif
    }

    private enum forKey {
        case UDID
        case appleLoginFullName
        case appleLoginEmail
        case retentionCoin
        case userSession // JSON encoded VxUserSession

        var value: String {
            switch self {
            case .UDID: return "DeviceUDID"
            case .appleLoginEmail: return "AppleLoginEmail"
            case .appleLoginFullName: return "AppleLoginFullName"
            case .retentionCoin: return "RetentionCoin"
            case .userSession: return "UserSession"
            }
        }
    }

    public var UDID: String {
        get {
            if let savedUDID = get(key: VxKeychainManager.forKey.UDID.value) {
                return savedUDID
            } else {
                let newUDID = appleId ?? VxHub.shared.deviceConfig?.appleId ?? UUID().uuidString
                set(key: VxKeychainManager.forKey.UDID.value, value: newUDID)
                return newUDID
            }
        }
        set {
            set(key: VxKeychainManager.forKey.UDID.value, value: newValue)
        }
    }

    public func setAppleLoginDatas(_ fullName: String?, _ email: String?) {
        if let email {
            set(key: VxKeychainManager.forKey.appleLoginEmail.value, value: email)
        }
        if let fullName {
            set(key: VxKeychainManager.forKey.appleLoginFullName.value, value: fullName)
        }
    }

    func getAppleEmail() -> String? {
        if let savedEmail = get(key: VxKeychainManager.forKey.appleLoginEmail.value) {
            return savedEmail
        }else{
            return nil
        }
    }

    func getAppleLoginFullName() -> String? {
        if let savedEmail = get(key: VxKeychainManager.forKey.appleLoginFullName.value) {
            return savedEmail
        } else {
            return nil
        }
    }

    func markRetentionCoinGiven() {
        set(key: VxKeychainManager.forKey.retentionCoin.value, value: "true")
    }

    func hasGivenRetentionCoin() -> Bool {
        if let savedRetentionCoin = get(key: VxKeychainManager.forKey.retentionCoin.value) {
            return savedRetentionCoin == "true"
        } else {
            return false
        }
    }

    // MARK: - Signed-in session

    /**
     Stores the tokens for the signed-in account.

     The Keychain rather than UserDefaults: a refresh token is a long-lived
     credential, and it should survive an app update without being readable by
     anything with file access.
     */
    func saveUserSession(_ session: VxUserSession) {
        VxKeychainManager.lock.lock()
        defer { VxKeychainManager.lock.unlock() }
        guard let data = try? JSONEncoder().encode(session),
              let json = String(data: data, encoding: .utf8) else { return }
        set(key: VxKeychainManager.forKey.userSession.value, value: json)
    }

    func getUserSession() -> VxUserSession? {
        guard let json = get(key: VxKeychainManager.forKey.userSession.value),
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(VxUserSession.self, from: data)
    }

    func clearUserSession() {
        VxKeychainManager.lock.lock()
        defer { VxKeychainManager.lock.unlock() }
        delete(key: VxKeychainManager.forKey.userSession.value)
    }
}

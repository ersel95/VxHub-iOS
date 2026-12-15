//
//  VxKeychainStore.swift
//  VxHub
//

import Foundation
import KeychainSwift

/// Where `VxKeychainStore` keeps its values; a fake in tests, which run without a Keychain.
protocol VxSecureStoring: Sendable {
    func read(_ key: String) -> String?
    func write(_ value: String, for key: String) -> Bool
    func remove(_ key: String)
}

private final class VxSystemKeychain: VxSecureStoring, @unchecked Sendable {
    private let keychain = KeychainSwift()

    func read(_ key: String) -> String? { keychain.get(key) }

    /// After first unlock: a push can start the app while the phone is locked, and a device id
    /// that cannot be read then would be replaced by a new one.
    func write(_ value: String, for key: String) -> Bool {
        keychain.set(value, forKey: key, withAccess: .accessibleAfterFirstUnlock)
    }

    func remove(_ key: String) { keychain.delete(key) }
}

/**
 Keychain values, including those an earlier build left in UserDefaults.

 The `light-mode` branch has no Keychain dependency and stores the same keys in UserDefaults. An
 app that moves from it to this branch has its device id and signed-in session there, so a value
 found there is moved on first use. It wins over an older Keychain item: light mode wrote it later.
 */
final class VxKeychainStore: @unchecked Sendable {
    static let shared = VxKeychainStore(keychain: VxSystemKeychain(), defaults: .standard)

    private let keychain: any VxSecureStoring
    private let defaults: UserDefaults
    private let lock = NSLock()

    init(keychain: any VxSecureStoring, defaults: UserDefaults) {
        self.keychain = keychain
        self.defaults = defaults
    }

    func get(_ key: String) -> String? {
        lock.withLock {
            guard let old = defaults.string(forKey: lightModeKey(key)) else { return keychain.read(key) }
            if keychain.write(old, for: key) {
                defaults.removeObject(forKey: lightModeKey(key))
            }
            return old
        }
    }

    func set(_ value: String, for key: String) {
        lock.withLock {
            if keychain.write(value, for: key) {
                defaults.removeObject(forKey: lightModeKey(key))
            } else if defaults.object(forKey: lightModeKey(key)) != nil {
                // Still waiting to be moved: keep it current, or the old value would come back.
                defaults.set(value, forKey: lightModeKey(key))
            } else {
                VxLogger.shared.error("Keychain refused to store \(key)")
            }
        }
    }

    func delete(_ key: String) {
        lock.withLock {
            keychain.remove(key)
            defaults.removeObject(forKey: lightModeKey(key))
        }
    }

    private func lightModeKey(_ key: String) -> String { "VxHub_\(key)" }
}

//
//  VxLastKnownStateStore.swift
//  VxHub
//
//  What VxHub last knew about this device — premium, coin balance and remote
//  config — kept on disk per hub. `initialize` reads it before any network call,
//  so an app that starts offline still treats a subscriber as a subscriber.
//  Every later value overwrites it, including the backend's "not premium".
//

import Foundation

final class VxLastKnownStateStore: @unchecked Sendable {

    struct Snapshot {
        var isPremium: Bool?
        var balance: Int?
        var remoteConfig: [String: Any]?
        /// App version and language of the last launch the server let in; nil after a ban or a forced update.
        var launchStamp: String?
    }

    /// A suite of its own, so the app's standard defaults stay untouched.
    static let suiteName = "com.vxhub.lastKnownState"

    private let defaults: UserDefaults
    private let keyPrefix: String
    /// Serial: writes land in the order they were made, and `load` sees every earlier write.
    private let queue = DispatchQueue(label: "com.vxhub.lastKnownState", qos: .utility)

    init(hubId: String, environment: VxHubEnvironment, defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.suiteName) ?? .standard
        self.keyPrefix = "\(environment.rawValue).\(hubId)."
    }

    func load() -> Snapshot {
        queue.sync {
            Snapshot(
                isPremium: defaults.object(forKey: key(.isPremium)) as? Bool,
                balance: defaults.object(forKey: key(.balance)) as? Int,
                remoteConfig: defaults.data(forKey: key(.remoteConfig))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] },
                launchStamp: defaults.string(forKey: key(.launchStamp))
            )
        }
    }

    func save(isPremium: Bool) { write(isPremium, for: .isPremium) }

    func save(balance: Int) { write(balance, for: .balance) }

    /// Takes the already encoded config (see `encode(remoteConfig:)`), so callers can
    /// encode outside their own locks.
    func save(remoteConfigData data: Data) { write(data, for: .remoteConfig) }

    func save(launchStamp: String) { write(launchStamp, for: .launchStamp) }

    func clearLaunchStamp() {
        let key = key(.launchStamp)
        queue.async { self.defaults.removeObject(forKey: key) }
    }

    func clear() {
        queue.async {
            for field in Field.allCases {
                self.defaults.removeObject(forKey: self.key(field))
            }
        }
    }

    /// Waits for writes already made. Tests use it; the SDK never needs to.
    func flush() {
        queue.sync {}
    }

    /// JSON for the remote config, or nil if it is not JSON (then the last copy is kept).
    static func encode(remoteConfig: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(remoteConfig) else { return nil }
        return try? JSONSerialization.data(withJSONObject: remoteConfig)
    }

    // MARK: - Private

    private enum Field: String, CaseIterable {
        case isPremium, balance, remoteConfig, launchStamp
    }

    private func key(_ field: Field) -> String {
        keyPrefix + field.rawValue
    }

    private func write<Value: Sendable>(_ value: Value, for field: Field) {
        let key = key(field)
        queue.async {
            self.defaults.set(value, forKey: key)
        }
    }
}

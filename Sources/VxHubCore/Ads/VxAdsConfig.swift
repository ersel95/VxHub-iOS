import CryptoKit
import Foundation

public enum VxAdGroup: String, Sendable {
    case ads
    /// Left without this ad on purpose, to see what ads change (`audience_percent`).
    case control
}

/// The client remote config `vx_ads`: which ads an app shows. Anything unreadable means no ads.
///
///     {"enabled": true, "placements": [{"key": "extra_calculation", "format": "rewarded",
///       "ad_unit_id": "ca-app-pub-…/…", "daily_cap": 2, "min_interval_seconds": 0, "audience_percent": 100}]}
struct VxAdsConfig: Decodable, Equatable {
    static let remoteConfigKey = "vx_ads"

    enum Format: String, Decodable { case rewarded, interstitial, banner }

    struct Placement: Decodable, Equatable {
        let key: String
        let format: Format
        let adUnitId: String
        /// 0 = no cap.
        let dailyCap: Int
        let minInterval: TimeInterval
        /// How many of 100 devices get this ad; the others are the control group it is compared with.
        let audiencePercent: Int

        enum CodingKeys: String, CodingKey {
            case key, format
            case adUnitId = "ad_unit_id"
            case dailyCap = "daily_cap"
            case minInterval = "min_interval_seconds"
            case audiencePercent = "audience_percent"
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            key = try values.decode(String.self, forKey: .key)
            format = try values.decode(Format.self, forKey: .format)
            adUnitId = try values.decode(String.self, forKey: .adUnitId)
            dailyCap = max(0, try values.decodeIfPresent(Int.self, forKey: .dailyCap) ?? 0)
            minInterval = max(0, try values.decodeIfPresent(TimeInterval.self, forKey: .minInterval) ?? 0)
            audiencePercent = min(100, max(0, try values.decodeIfPresent(Int.self, forKey: .audiencePercent) ?? 100))
        }

        /// The same device always gets the same answer, and raising the percentage only adds devices.
        func group(vid: String) -> VxAdGroup {
            let hash = SHA256.hash(data: Data("\(vid.lowercased()):\(key)".utf8))
            let number = hash.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            return number % 100 < UInt32(audiencePercent) ? .ads : .control
        }
    }

    /// Skips a placement it cannot read (a format of a later SDK) instead of losing all of them.
    private struct Lenient: Decodable {
        let placement: Placement?
        init(from decoder: any Decoder) throws { placement = try? Placement(from: decoder) }
    }

    let placements: [Placement]

    enum CodingKeys: String, CodingKey { case enabled, placements }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try values.decode(Bool.self, forKey: .enabled)
        placements = enabled ? try values.decode([Lenient].self, forKey: .placements).compactMap(\.placement) : []
    }

    /// The panel stores the value as text; the register answer may hold it as text or as an object.
    init?(remoteConfig: [String: Any]) {
        let data: Data?
        switch remoteConfig[Self.remoteConfigKey] {
        case let text as String: data = Data(text.utf8)
        case let object as [String: Any]: data = try? JSONSerialization.data(withJSONObject: object)
        default: data = nil
        }
        guard let data, let config = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = config
    }

    func placement(_ key: String, format: Format) -> Placement? {
        placements.first { $0.key == key && $0.format == format }
    }
}

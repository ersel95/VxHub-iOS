import Foundation

/// The client remote config `vx_ads`: which ads an app shows. Anything unreadable means no ads.
///
///     {"enabled": true, "placements": [{"key": "extra_calculation", "format": "rewarded",
///       "ad_unit_id": "ca-app-pub-…/…", "daily_cap": 2, "min_interval_seconds": 0}]}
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

        enum CodingKeys: String, CodingKey {
            case key, format
            case adUnitId = "ad_unit_id"
            case dailyCap = "daily_cap"
            case minInterval = "min_interval_seconds"
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            key = try values.decode(String.self, forKey: .key)
            format = try values.decode(Format.self, forKey: .format)
            adUnitId = try values.decode(String.self, forKey: .adUnitId)
            dailyCap = max(0, try values.decodeIfPresent(Int.self, forKey: .dailyCap) ?? 0)
            minInterval = max(0, try values.decodeIfPresent(TimeInterval.self, forKey: .minInterval) ?? 0)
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

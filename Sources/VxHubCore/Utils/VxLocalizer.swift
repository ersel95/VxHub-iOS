//
//  File.swift
//  VxHub
//
//  Created by furkan on 1.11.2024.
//

import Foundation

public struct VxLocalizer: @unchecked Sendable {
    
    public static let shared = VxLocalizer()
    private init() {}
    
//    public func localize(_ key: String) -> String {
//        if let localString = UserDefaults.VxHub_localizeFile[key] as? String {
//            return localString.replacingOccurrences(of: "\\n", with: "\n")
//            
//        } else {
//            return NSLocalizedString(key, comment: "")
//        }
//    }
//    
    /// Replaces the stored translations. Throws, and keeps them, when `data` is no JSON object.
    internal func parseToUserDefaults(_ data: Data) throws {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        // Only strings are ever read, and UserDefaults raises an exception for a null.
        UserDefaults.VxHub_localizeFile = json.compactMapValues { $0 as? String }
    }
}

//
//  File.swift
//  VxHub
//
//  Created by furkan on 1.11.2024.
//

import Foundation

/// The downloaded translations, kept in memory: every label on a screen looks one up, and `UserDefaults`
/// builds the whole dictionary anew on each read.
private final class VxLocalizationTable: @unchecked Sendable {
    static let shared = VxLocalizationTable()
    private let lock = NSLock()
    private var table: [String: Any]?

    func read(orLoad load: () -> [String: Any]) -> [String: Any] {
        lock.withLock {
            if let table { return table }
            let loaded = load()
            table = loaded
            return loaded
        }
    }

    func replace(with new: [String: Any]) {
        lock.withLock { table = new }
    }
}

internal extension UserDefaults {
    
    static var VxHub_localizeFile: Dictionary<String, Any> {
        get {
            return VxLocalizationTable.shared.read { UserDefaults.standard.dictionary(forKey: #function) ?? [:] }
        }
        set(newValue) {
            VxLocalizationTable.shared.replace(with: newValue)
            UserDefaults.standard.set(newValue, forKey: #function)
        }
    }
    
    static var VxHub_prefferedLanguage: String? {
        get {
            return UserDefaults.standard.string(forKey: #function)
        }
        set(languageCode){
            UserDefaults.standard.set(languageCode, forKey: #function)
        }
    }
    
    static var VxHub_downloadedUrls: [String] {
        get {
            return UserDefaults.standard.stringArray(forKey: #function) ?? []
        }
        set(newUrls) {
            UserDefaults.standard.set(newUrls, forKey: #function)
        }
    }
    
    static var VxHub_lastReviewRequestDate: Date? {
        get {
            return UserDefaults.standard.object(forKey: #function) as? Date
        }
        set {
            UserDefaults.standard.set(newValue, forKey: #function)
        }
    }
    
    static var lastRestoredDeviceVid: String? {
        get {
            return UserDefaults.standard.string(forKey: #function)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: #function)
        }
    }
}

extension UserDefaults {
    
    static func appendDownloadedUrl(_ url: String) {
        var currentUrls = VxHub_downloadedUrls
        if !currentUrls.contains(url) {
            currentUrls.append(url)
            VxHub_downloadedUrls = currentUrls
        }
    }
    
    static func removeDownloadedUrl(_ url: String) {
        var currentUrls = VxHub_downloadedUrls
        if let index = currentUrls.firstIndex(of: url) {
            currentUrls.remove(at: index)
            VxHub_downloadedUrls = currentUrls
        }
    }
    
    static func shouldRequestReview() -> Bool {
        let currentDate = Date()
        if let lastRequestDate = VxHub_lastReviewRequestDate {
            let oneMonth: TimeInterval = 30 * 24 * 60 * 60
            return currentDate.timeIntervalSince(lastRequestDate) >= oneMonth
        }
        return true
    }
    
    static func updateLastReviewRequestDate() {
        VxHub_lastReviewRequestDate = Date()
    }
}

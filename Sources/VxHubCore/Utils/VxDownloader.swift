//
//  File.swift
//  VxHub
//
//  Created by furkan on 1.11.2024.
//

import Foundation

public struct VxDownloader {
    public init() {}

    /// The launch waits for its two small files; a silent network must not hold it for the default 60 s.
    static let launchFileTimeout: TimeInterval = 10
    
    /// Downloads data from a URL and handles it generically using a custom processing block.
    /// - Parameters:
    ///   - urlString: The URL string to download from.
    ///   - destinationName: Optional name for the file when saving to disk.
    ///   - process: A closure to handle the downloaded data (e.g., save to disk, parse, etc.).
    ///   - completion: A closure called with an optional URL (for saved files) or error.
    public func download<T>(
        from urlString: String?,
        process: @escaping @Sendable (Data) throws -> T,
        completion: @escaping @Sendable (T?, Error?) -> Void
    ) {
        download(from: urlString, timeout: nil, process: process, completion: completion)
    }

    private func download<T>(
        from urlString: String?,
        timeout: TimeInterval?,
        process: @escaping @Sendable (Data) throws -> T,
        completion: @escaping @Sendable (T?, Error?) -> Void
    ) {
        guard let urlString = urlString, let url = URL(string: urlString) else {
            completion(nil, URLError(.badURL))
            return
        }
        
        download(from: url, timeout: timeout) { data, error, success in
            if let error = error {
                VxLogger.shared.warning("Download failed for URL \(url) with error: \(error)")
                completion(nil, error)
                return
            }
            
//            guard let data = data else {
//                VxLogger.shared.warning("Downloaded data is empty for URL: \(url)")
//                debugPrint("Downloaded data is empty for URL: \(url)")
//                completion(nil, URLError(.badServerResponse))
//                return
//            }
            
            do {
                if let data = data,
                   success == true {
                    let result = try process(data)
                    completion(result, nil)
                }else{
                    completion(.none, nil)
                }
            } catch {
                VxLogger.shared.warning("Processing failed for data from URL \(url): \(error)")
                completion(nil, error)
            }
        }
    }
    
    internal func downloadImage(from urlString: String?, isLocalized: Bool = false, completion: @escaping @Sendable (Error?) -> Void) {
        guard let urlString = urlString, let url = URL(string: urlString) else {
            completion(URLError(.badURL))
            return
        }
        download(from: urlString) { data in
            var fileName: String
            if isLocalized {
               fileName = VxFileManager().localizedKeyForImage(urlString) ?? url.lastPathComponent
            }else{
               fileName = url.lastPathComponent
            }
            VxFileManager().save(data, type: .imagesDir, fileName: fileName, overwrite: true) { _ in }
        } completion: { result, error in
            if let error {
                completion(error)
                return
            }
            
            UserDefaults.appendDownloadedUrl(url.absoluteString)
            completion(nil)
        }
    }
    
    internal func downloadVideo(from urlString: String?, completion: @escaping @Sendable(Error?) ->Void) {
        guard let urlString = urlString, let url = URL(string: urlString) else {
            completion(URLError(.badURL))
            return
        }
        download(from: urlString) { data in
            let fileName = url.lastPathComponent
            VxFileManager().save(data, type: .videoDir, fileName: fileName, overwrite: true) { _ in }
        } completion: { result, error in
            if let error {
                completion(error)
                return
            }
            
            UserDefaults.appendDownloadedUrl(url.absoluteString)
            completion(nil)
        }
    }
    
    /// Downloads the `GoogleService-Info.plist` and saves it to the specified folder.
    internal func downloadGoogleServiceInfoPlist(from urlString: String?, completion: @escaping @Sendable (URL?, Error?) -> Void) {
        let fileName = "GoogleService-Info.plist"
        
        download(from: urlString, timeout: Self.launchFileTimeout) { data in
            let manager = VxFileManager()
            manager.save(data, type: .thirdPartyDir, fileName: fileName, overwrite: true) { _ in }
            let savedFileURL = manager.vxHubDirectoryURL(for: .thirdPartyDir).appendingPathComponent(fileName)
            return savedFileURL
        } completion: { result, error in
            guard error == nil, let url = URL(string: urlString ?? "") else {
                completion(result, error)
                return
            }

            UserDefaults.appendDownloadedUrl(url.absoluteString)
            completion(result, error)
        }
    }
    
    /// Downloads localization data and parses it to user defaults.
    internal func downloadLocalizables(from urlString: String?, completion: @escaping @Sendable (Error?) -> Void) {
        // No localization file configured for this app is normal, not a failure.
        guard let urlString, !urlString.isEmpty, URL(string: urlString) != nil else {
            VxLogger.shared.info("No remote localization file configured; using bundled strings")
            completion(nil)
            return
        }
        download(from: urlString, timeout: Self.launchFileTimeout) { data in
            try VxLocalizer.shared.parseToUserDefaults(data)
        } completion: { _, error in
            if let error {
                VxLogger.shared.error("Could not download localizables from \(urlString): \(error.localizedDescription)")
                completion(error)
                return
            }
            UserDefaults.appendDownloadedUrl(urlString)
            completion(nil)
        }
    }
    
    /// Checks if a file for the given URL already exists on disk in any VxHub subdirectory.
    private func fileExistsOnDisk(for url: URL) -> Bool {
        let fm = VxFileManager()
        let fileName = url.lastPathComponent
        let subdirectories: [SubDirectories] = [.imagesDir, .videoDir, .thirdPartyDir]
        for subdir in subdirectories {
            let filePath = fm.vxHubDirectoryURL(for: subdir).appendingPathComponent(fileName).path
            if FileManager.default.fileExists(atPath: filePath) {
                return true
            }
        }
        return false
    }

    /// General download method that fetches data from a URL.
    private func download(from url: URL, timeout: TimeInterval?, completion: @escaping @Sendable (Data?, Error?, Bool?) -> Void) {
        guard !fileExistsOnDisk(for: url) else {
            completion(nil, nil, true)
            return
        }

        guard !UserDefaults.VxHub_downloadedUrls.contains(url.absoluteString) else {
            completion(nil, nil,true)
            return
        }

        VxLogger.shared.log("Downloading \(url)", level: .info)
        let task = URLSession.shared.downloadTask(with: Self.request(url, timeout: timeout)) { tempLocalUrl, response, error in
            if let error = error {
                DispatchQueue.main.async { completion(nil, error, false) }
                return
            }

            guard let tempLocalUrl = tempLocalUrl, Self.isSuccess(response) else {
                DispatchQueue.main.async { completion(nil, URLError(.badServerResponse), false) }
                return
            }

            do {
                let data = try Data(contentsOf: tempLocalUrl)
                DispatchQueue.main.async { completion(data, nil, true) }
            } catch {
                DispatchQueue.main.async { completion(nil, error, false) }
            }
        }

        task.resume()
    }

    private static func request(_ url: URL, timeout: TimeInterval?) -> URLRequest {
        var request = URLRequest(url: url)
        if let timeout { request.timeoutInterval = timeout }
        return request
    }

    /// An error answer has a body too. Kept as the file, it would stay until the URL changes.
    private static func isSuccess(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse else { return true }
        return (200...299).contains(http.statusCode)
    }

    private static func isUnreadable(_ error: Error) -> Bool {
        (error as? URLError)?.code == .cannotParseResponse || (error as NSError).domain == NSCocoaErrorDomain
    }

    // MARK: - Async Methods

    /// Downloads data from a URL. Returns nil if already cached; throws `.badServerResponse` for an error answer.
    private func download(from url: URL, timeout: TimeInterval? = nil) async throws -> Data? {
        guard !fileExistsOnDisk(for: url) else {
            return nil // already cached on disk
        }

        guard !UserDefaults.VxHub_downloadedUrls.contains(url.absoluteString) else {
            return nil // already cached
        }

        VxLogger.shared.log("Downloading \(url)", level: .info)
        let (tempLocalUrl, response) = try await URLSession.shared.download(for: Self.request(url, timeout: timeout))
        guard Self.isSuccess(response) else { throw URLError(.badServerResponse) }
        let data = try Data(contentsOf: tempLocalUrl)
        return data
    }

    internal func downloadImage(from urlString: String?, isLocalized: Bool = false) async throws {
        guard let urlString = urlString, let url = URL(string: urlString) else {
            return
        }

        let data = try await download(from: url)

        if let data = data {
            var fileName: String
            if isLocalized {
                fileName = VxFileManager().localizedKeyForImage(urlString) ?? url.lastPathComponent
            } else {
                fileName = url.lastPathComponent
            }
            try await VxFileManager().save(data, type: .imagesDir, fileName: fileName, overwrite: true)
        }

        await MainActor.run {
            UserDefaults.appendDownloadedUrl(url.absoluteString)
        }
    }

    internal func downloadVideo(from urlString: String?) async throws {
        guard let urlString = urlString, let url = URL(string: urlString) else {
            return
        }

        let data = try await download(from: url)

        if let data = data {
            let fileName = url.lastPathComponent
            try await VxFileManager().save(data, type: .videoDir, fileName: fileName, overwrite: true)
        }

        await MainActor.run {
            UserDefaults.appendDownloadedUrl(url.absoluteString)
        }
    }

    internal func downloadGoogleServiceInfoPlist(from urlString: String?) async throws -> URL? {
        let fileName = "GoogleService-Info.plist"

        guard let urlString = urlString, let url = URL(string: urlString) else {
            return nil
        }

        let data: Data?
        do {
            data = try await download(from: url, timeout: Self.launchFileTimeout)
        } catch let error as URLError where error.code == .badServerResponse {
            // `try await initialize` fails when this throws; the launch goes on without the file.
            VxLogger.shared.error("Could not download \(fileName) from \(urlString): \(error.localizedDescription)")
            return nil
        }

        let manager = VxFileManager()
        if let data = data {
            try await manager.save(data, type: .thirdPartyDir, fileName: fileName, overwrite: true)
        }

        let savedFileURL = manager.vxHubDirectoryURL(for: .thirdPartyDir).appendingPathComponent(fileName)

        await MainActor.run {
            UserDefaults.appendDownloadedUrl(url.absoluteString)
        }

        return savedFileURL
    }

    internal func downloadLocalizables(from urlString: String?) async throws {
        guard let urlString = urlString, let url = URL(string: urlString) else {
            VxLogger.shared.info("No remote localization file configured; using bundled strings")
            return
        }

        do {
            if let data = try await download(from: url, timeout: Self.launchFileTimeout) {
                try VxLocalizer.shared.parseToUserDefaults(data)
            }
        } catch where (error as? URLError)?.code == .badServerResponse || Self.isUnreadable(error) {
            // `try await initialize` fails when this throws; the launch goes on with the strings it has.
            VxLogger.shared.error("Could not download localizables from \(urlString): \(error.localizedDescription)")
            return
        }

        await MainActor.run {
            UserDefaults.appendDownloadedUrl(url.absoluteString)
        }
    }
}



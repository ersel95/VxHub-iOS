#if Firebase
//
//  VxFirebaseProviderImpl.swift
//  VxHub
//
//  Created by VxHub on 2025.
//

import Foundation
#if os(iOS)
import UIKit
#endif
import VxHubCore
import FirebaseAnalytics
@_implementationOnly import FirebaseCore

public struct VxFirebaseProviderImpl: VxFirebaseProvider, Sendable {

    public init() {}

    // MARK: - VxFirebaseProvider

    public var appInstanceId: String {
        return Analytics.appInstanceID() ?? ""
    }

    public func configure(path: URL) {
        guard FirebaseApp.app() == nil else {
            VxLogger.shared.log("Firebase already configured, skipping", level: .info, type: .info)
            return
        }

        let filePath = path.path

        guard let options = FirebaseOptions(contentsOfFile: filePath) else {
            VxLogger.shared.log("Failed to load Firebase configuration from \(filePath)", level: .error, type: .error)
            return
        }
        keepAppDelegateMethods()
        FirebaseApp.configure(options: options)
    }

    private func keepAppDelegateMethods() {
        #if os(iOS)
        let install: @Sendable () -> Void = {
            MainActor.assumeIsolated {
                guard let delegate = UIApplication.shared.delegate as? NSObject else { return }
                VxAppDelegateForwarding.install(on: delegate)
            }
        }
        if Thread.isMainThread { install() } else { DispatchQueue.main.sync(execute: install) }
        #endif
    }
}
#endif

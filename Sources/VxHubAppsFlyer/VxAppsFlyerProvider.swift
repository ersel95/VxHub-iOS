#if os(iOS)
//
//  VxAppsFlyerProvider.swift
//  VxHub
//
//  Created by VxHub on 2025.
//

import Foundation
import VxHubCore
import AppsFlyerLib

public final class VxAppsFlyerProvider: NSObject, VxAttributionProvider, @unchecked Sendable {

    private weak var vxDelegate: (any VxAttributionDelegate)?

    public override init() {
        super.init()
        // AppsFlyer reads the app state while it creates its shared instance. Apps register providers
        // at launch on the main thread, so it is created here, before a network queue asks for the UID.
        Self.onMain { _ = AppsFlyerLib.shared() }
    }

    // MARK: - VxAttributionProvider

    public var attributionUID: String {
        return AppsFlyerLib.shared().getAppsFlyerUID()
    }

    /// VxHub calls in from its network queues, but AppsFlyer reads `UIApplication.applicationState`,
    /// which UIKit allows only on the main thread. Every call into AppsFlyer goes through here.
    static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            nonisolated(unsafe) let work = work
            DispatchQueue.main.async { work() }
        }
    }

    public func initialize(
        devKey: String,
        appID: String,
        delegate: any VxAttributionDelegate,
        customerUserID: String,
        currentDeviceLanguage: String
    ) {
        self.vxDelegate = delegate
        Self.onMain { [self] in
            AppsFlyerLib.shared().initialize(devKey: devKey, appId: appID)
            AppsFlyerLib.shared().customerUserID = customerUserID
            AppsFlyerLib.shared().shouldCollectDeviceName = true
            AppsFlyerLib.shared().currentDeviceLanguage = currentDeviceLanguage
            AppsFlyerLib.shared().delegate = self
        }
    }

    public func start() {
        Self.onMain { VxAppsFlyerSession.shared.listen(attTimeout: 60) }
    }

    public func logEvent(eventName: String, values: [String: Any]?) {
        nonisolated(unsafe) let values = values
        Self.onMain { AppsFlyerLib.shared().logEvent(eventName, withValues: values) }
    }

    public func changeVid(customerUserID: String) {
        Self.onMain { AppsFlyerLib.shared().customerUserID = customerUserID }
    }
}

// MARK: - AppsFlyerLibDelegate

extension VxAppsFlyerProvider: AppsFlyerLibDelegate {
    public func onConversionDataSuccess(_ conversionInfo: [AnyHashable: Any]) {
        let networkManager = VxNetworkManager()
        networkManager.sendConversationData(conversionInfo)
        self.vxDelegate?.onConversionDataSuccess(conversionInfo)
    }

    public func onConversionDataFail(_ error: any Error) {
        self.vxDelegate?.onConversionDataFail(error)
    }
}
#endif

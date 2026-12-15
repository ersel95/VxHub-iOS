#if os(iOS)
//
//  File.swift
//  VxHub
//
//  Created by furkan on 1.11.2024.
//

import Foundation
import VxHubCore
import AppsFlyerLib

public protocol VxAppsFlyerDelegate : Sendable, AnyObject {
    func onConversionDataSuccess(_ info: [AnyHashable: Any])
    func onConversionDataFail(_ error: any Error)
}

open class VxAppsFlyerManager: NSObject, @unchecked Sendable {
    
    public static let shared = VxAppsFlyerManager()
    weak var vxAppsFlyerDelegate: VxAppsFlyerDelegate?
    private var attTimeout: TimeInterval = 60
    
    public var appsflyerUID: String {
        return AppsFlyerLib.shared().getAppsFlyerUID()
    }
    
    public func start() {
        let attTimeout = attTimeout
        Task { @MainActor in VxAppsFlyerSession.shared.listen(attTimeout: attTimeout) }
    }
    
    public func logAppsFlyerEvent(eventName: String, values: [String: Any]?) {
        AppsFlyerLib.shared().logEvent(eventName, withValues: values)
    }
    
    open func initialize(
        appsFlyerDevKey: String,
        appleAppID: String,
        delegate: VxAppsFlyerDelegate,
        timeoutInterval: TimeInterval = 60,
        customerUserID: String,
        shouldCollectDeviceName: Bool = true,
        currentDeviceLanguage: String
    ) {
        self.vxAppsFlyerDelegate = delegate
        self.attTimeout = timeoutInterval
        AppsFlyerLib.shared().initialize(devKey: appsFlyerDevKey, appId: appleAppID)
        AppsFlyerLib.shared().customerUserID = customerUserID
        AppsFlyerLib.shared().shouldCollectDeviceName = shouldCollectDeviceName
        AppsFlyerLib.shared().currentDeviceLanguage = currentDeviceLanguage
        AppsFlyerLib.shared().delegate = self
    }
    
    open func changeVid(customerUserID: String) {
        AppsFlyerLib.shared().customerUserID = customerUserID
    }
}

extension VxAppsFlyerManager : AppsFlyerLibDelegate {
    public func onConversionDataSuccess(_ conversionInfo: [AnyHashable : Any]) {
        let networkManager = VxNetworkManager()
        networkManager.sendConversationData(conversionInfo)
        self.vxAppsFlyerDelegate?.onConversionDataSuccess(conversionInfo)
    }
    
    public func onConversionDataFail(_ error: any Error) {
        self.vxAppsFlyerDelegate?.onConversionDataFail(error)
    }
}
#endif

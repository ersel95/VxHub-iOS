#if os(iOS)
import UIKit
import XCTest
@testable import VxHubFirebase

@MainActor
final class VxAppDelegateForwardingTests: XCTestCase {
    private final class AppOwn: NSObject, UIApplicationDelegate {
        var token: Data?
        var fetched = false
        func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) { token = deviceToken }
        func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                         fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
            fetched = userInfo["type"] as? String == "support"
            completionHandler(.newData)
        }
    }

    /// Like SwiftUI's: implements nothing, forwards everything.
    private final class Forwarding: NSObject, UIApplicationDelegate {
        let own = AppOwn()
        override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || own.responds(to: selector) }
        override func forwardingTarget(for selector: Selector!) -> Any? { own.responds(to: selector) ? own : nil }
    }

    func testForwardingDelegateGetsRealMethodsThatReachTheApp() {
        let delegate = Forwarding()
        XCTAssertNil(class_getInstanceMethod(Forwarding.self, VxAppDelegateForwarding.didRegister))

        VxAppDelegateForwarding.install(on: delegate)

        XCTAssertNotNil(class_getInstanceMethod(Forwarding.self, VxAppDelegateForwarding.didRegister))
        XCTAssertNil(class_getInstanceMethod(Forwarding.self, VxAppDelegateForwarding.didFail), "The app has no such method")
        let asDelegate: UIApplicationDelegate = delegate
        asDelegate.application?(.shared, didRegisterForRemoteNotificationsWithDeviceToken: Data([1, 2]))
        XCTAssertEqual(delegate.own.token, Data([1, 2]))
        var result: UIBackgroundFetchResult?
        asDelegate.application?(.shared, didReceiveRemoteNotification: ["type": "support"]) { result = $0 }
        XCTAssertTrue(delegate.own.fetched)
        XCTAssertEqual(result, .newData)
    }

    func testDelegateWithItsOwnMethodsIsLeftAlone() {
        let before = class_getMethodImplementation(AppOwn.self, VxAppDelegateForwarding.didRegister)
        VxAppDelegateForwarding.install(on: AppOwn())
        XCTAssertEqual(before, class_getMethodImplementation(AppOwn.self, VxAppDelegateForwarding.didRegister))
    }
}
#endif

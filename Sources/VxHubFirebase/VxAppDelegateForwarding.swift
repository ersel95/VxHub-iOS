#if os(iOS)
import UIKit
import ObjectiveC

/// Keeps the app's own notification methods working in a SwiftUI app once Firebase is configured.
///
/// Firebase Messaging subclasses the app delegate and then calls only the methods the delegate's class
/// has itself. SwiftUI's delegate has none: it forwards to the app's `@UIApplicationDelegateAdaptor`, so
/// `didRegisterForRemoteNotificationsWithDeviceToken` would no longer reach the app. This gives the class
/// real methods that do the forwarding. Call it before Firebase is configured.
enum VxAppDelegateForwarding {
    static let didRegister = NSSelectorFromString("application:didRegisterForRemoteNotificationsWithDeviceToken:")
    static let didFail = NSSelectorFromString("application:didFailToRegisterForRemoteNotificationsWithError:")
    static let didReceive = NSSelectorFromString("application:didReceiveRemoteNotification:fetchCompletionHandler:")

    static func install(on delegate: NSObject) {
        addForwarder(for: didRegister, on: delegate)
        addForwarder(for: didFail, on: delegate)
        addForwarder(for: didReceive, on: delegate)
    }

    private static func addForwarder(for selector: Selector, on delegate: NSObject) {
        // `class` names the original class even when another hook already subclassed the delegate.
        guard let target = delegate.forwardingTarget(for: selector) as? NSObject, target !== delegate,
              target.responds(to: selector),
              let delegateClass = delegate.perform(NSSelectorFromString("class"))?.takeUnretainedValue() as? AnyClass,
              class_getInstanceMethod(delegateClass, selector) == nil else { return }

        if selector == didReceive {
            typealias Method = @convention(c) (NSObject, Selector, AnyObject, AnyObject, AnyObject) -> Void
            let forward: @convention(block) (NSObject, AnyObject, AnyObject, AnyObject) -> Void = { delegate, application, userInfo, completion in
                guard let target = delegate.forwardingTarget(for: selector) as? NSObject else { return }
                unsafeBitCast(target.method(for: selector), to: Method.self)(target, selector, application, userInfo, completion)
            }
            class_addMethod(delegateClass, selector, imp_implementationWithBlock(forward), "v@:@@@?")
        } else {
            let forward: @convention(block) (NSObject, AnyObject, AnyObject) -> Void = { delegate, application, value in
                guard let target = delegate.forwardingTarget(for: selector) as? NSObject else { return }
                _ = target.perform(selector, with: application, with: value)
            }
            class_addMethod(delegateClass, selector, imp_implementationWithBlock(forward), "v@:@@")
        }
    }
}
#endif

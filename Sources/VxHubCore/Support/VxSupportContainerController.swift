#if canImport(UIKit)
//
//  VxSupportContainerController.swift
//  VxHub
//

import UIKit

/// Hosts the support screen inside SwiftUI with exactly one navigation bar.
///
/// Pushed onto the app's navigation it embeds the screen as is, so the app's bar stays the only
/// one. Without any navigation around it (a sheet, a cover) it brings its own.
final class VxSupportContainerController: UIViewController {

    private let configuration: VxSupportConfiguration
    private let newChatDraft: String?
    private var supportController: VxSupportViewController?

    /// Set only when there was no navigation controller to use.
    private(set) var ownNavigationController: UINavigationController?

    init(configuration: VxSupportConfiguration, newChatDraft: String? = nil) {
        self.configuration = configuration
        self.newChatDraft = newChatDraft
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = configuration.backgroundColor
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Only here is it known whether SwiftUI placed this inside a navigation stack.
        embedSupportIfNeeded()
    }

    func startNewChat() {
        supportController?.startNewChat()
    }

    private func embedSupportIfNeeded() {
        guard supportController == nil else { return }

        let controller = VxSupportViewController(
            viewModel: VxSupportViewModel(configuration: configuration)
        )
        controller.newChatDraft = newChatDraft
        supportController = controller

        if let navigationController {
            controller.stylesNavigationBar = false
            // SwiftUI's `navigationTitle` in here would win over the app's, so fill only a gap.
            if let item = navigationController.topViewController?.navigationItem, (item.title ?? "").isEmpty {
                item.title = VxLocalizables.Support.navigationTitle
            }
            embed(controller)
        } else {
            controller.showsCloseButton = presentingViewController != nil
            let navigation = UINavigationController(rootViewController: controller)
            ownNavigationController = navigation
            embed(navigation)
        }
    }

    private func embed(_ child: UIViewController) {
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)
    }
}
#endif

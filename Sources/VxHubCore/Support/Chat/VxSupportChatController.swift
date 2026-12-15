#if canImport(UIKit)
import UIKit
import SwiftUI
import Combine

/// One support chat, on whichever navigation the support screen is on.
final class VxSupportChatController: UIViewController {

    /// See `VxSupportViewController.stylesNavigationBar`.
    var stylesNavigationBar = true

    let model: VxSupportChatModel
    private let configuration: VxSupportConfiguration
    private let banner = VxSupportNotificationBanner()
    private var disposeBag = Set<AnyCancellable>()
    private var isVisible = false

    init(ticketId: String?, configuration: VxSupportConfiguration, service: any VxSupportService) {
        self.configuration = configuration
        model = VxSupportChatModel(
            ticketId: ticketId, service: service, language: VxHub.shared.preferredLanguage
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = configuration.backgroundColor
        setupNavigation()
        embedChat()

        model.onIncoming = { UIAccessibility.post(notification: .announcement, argument: $0) }
        model.$config
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateMenu()
                self?.refreshBanner()
            }
            .store(in: &disposeBag)

        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.model.disappear() }
            .store(in: &disposeBag)
        center.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                guard let self, self.isVisible else { return }
                self.model.appear()
                // Back from Settings, the answer may be another one.
                self.refreshBanner()
            }
            .store(in: &disposeBag)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        model.appear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isVisible = false
        model.disappear()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        // Left with the AI question open: nothing was allowed.
        if parent == nil { model.answerConsent(.cancelled) }
    }

    private func embedChat() {
        let host = UIHostingController(rootView: VxSupportChatView(model: model, banner: banner, configuration: configuration))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func refreshBanner() {
        Task { await banner.refresh(pushEnabled: model.config?.pushEnabled ?? false) }
    }

    private func setupNavigation() {
        title = VxLocalizables.Support.navigationTitle
        navigationItem.largeTitleDisplayMode = .never
        if stylesNavigationBar {
            navigationController?.navigationBar.tintColor = configuration.navigationTintColor
            navigationController?.navigationBar.titleTextAttributes = [
                .foregroundColor: configuration.navigationTintColor,
                .font: UIFont.systemFont(ofSize: 16, weight: .bold)
            ]
        }
    }

    /// The answer to the AI question can be taken back here, once there is one.
    private func updateMenu() {
        guard let config = model.config, config.aiEnabled, config.consent != .unknown else {
            navigationItem.rightBarButtonItem = nil
            return
        }
        let isGranted = config.consent == .granted
        let action = UIAction(
            title: isGranted ? VxLocalizables.Support.stopAI : VxLocalizables.Support.useAI,
            image: UIImage(systemName: isGranted ? "hand.raised" : "sparkles")
        ) { [weak self] _ in
            guard let self else { return }
            Task {
                guard await self.model.changeConsent(!isGranted) == false else { return }
                let alert = UIAlertController(
                    title: nil, message: VxLocalizables.Support.notChanged, preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: VxLocalizables.Support.ok, style: .default))
                self.present(alert, animated: true)
            }
        }
        let button = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [action]))
        button.accessibilityLabel = VxLocalizables.Support.menu
        navigationItem.rightBarButtonItem = button
    }
}
#endif

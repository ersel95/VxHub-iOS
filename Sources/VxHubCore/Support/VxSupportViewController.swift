#if canImport(UIKit)
//
//  VxSupportViewController.swift
//  VxHub
//
//  Created by Habip Yesilyurt on 4.02.2025.
//

import UIKit
import Combine

final public class VxSupportViewController: VxNiblessViewController {
    private let viewModel: VxSupportViewModel
    private var rootView: VxSupportRootView!
    private var disposeBag = Set<AnyCancellable>()

    /// Off when the bar belongs to the app's SwiftUI navigation, whose look is the app's own.
    var stylesNavigationBar = true
    /// For a screen presented without anything else to leave it with.
    var showsCloseButton = false
    
    public init(viewModel: VxSupportViewModel) {
        self.viewModel = viewModel
        super.init()
    }
    
    public override func loadView() {
        rootView = VxSupportRootView(viewModel: viewModel)
        rootView.delegate = self
        self.view = rootView
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        setupNavigation()
        observeLoadingState()
        openFirstChatWhenEmpty()
    }
    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        viewModel.fetchTickets()
    }
    
    private func setupNavigation() {
        title = VxLocalizables.Support.navigationTitle
        if stylesNavigationBar {
            navigationController?.navigationBar.tintColor = viewModel.configuration.navigationTintColor
            navigationController?.navigationBar.titleTextAttributes = [
                .foregroundColor: viewModel.configuration.navigationTintColor,
                .font: UIFont.systemFont(ofSize: 16, weight: .bold)
            ]
        }
        
        let newTicketButton = UIBarButtonItem(
            image: UIImage(named: "new_chat_icon", in: .module, compatibleWith: nil),
            style: .plain,
            target: self,
            action: #selector(newTicketButtonTapped)
        )
        newTicketButton.accessibilityLabel = VxLocalizables.Support.newChatButtonText
        navigationItem.rightBarButtonItem = newTicketButton
        if showsCloseButton {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .close,
                primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
            )
        }
        navigationItem.backBarButtonItem = UIBarButtonItem(title: "", style: .plain, target: nil, action: nil)
    }
    
    @objc private func newTicketButtonTapped() {
        startNewChat()
    }

    /// With no chats to list, the first thing to see is a new one. Once: going back shows the list.
    private func openFirstChatWhenEmpty() {
        viewModel.$hasLoaded
            .first { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.viewModel.tickets.isEmpty else { return }
                self.startNewChat(animated: false)
            }
            .store(in: &disposeBag)
    }
    
    private func observeLoadingState() {
        viewModel.loadingStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isLoading in
                self?.navigationItem.rightBarButtonItem?.isEnabled = !isLoading
            }
            .store(in: &disposeBag)
    }
}

extension VxSupportViewController: @preconcurrency VxSupportRootViewDelegate {
    func startNewChat() {
        startNewChat(animated: true)
    }

    func didSelectTicket(_ ticket: VxGetTicketsResponse) {
        open(ticketId: ticket.id, animated: true)
    }

    private func startNewChat(animated: Bool) {
        open(ticketId: nil, animated: animated)
    }

    private func open(ticketId: String?, animated: Bool) {
        // Already on its way to a chat: a second quick tap must not open another one.
        guard let navigationController,
              let top = navigationController.topViewController,
              sequence(first: self as UIViewController, next: \.parent).contains(where: { $0 === top })
        else { return }
        let chat = VxSupportChatController(
            ticketId: ticketId,
            configuration: viewModel.configuration,
            service: viewModel.service
        )
        chat.stylesNavigationBar = stylesNavigationBar
        chat.hidesBottomBarWhenPushed = true
        navigationController.pushViewController(chat, animated: animated)
    }
}
#endif

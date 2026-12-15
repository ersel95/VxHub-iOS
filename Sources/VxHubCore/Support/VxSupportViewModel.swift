#if canImport(UIKit)
//
//  VxSupportViewModel.swift
//  VxHub
//
//  Created by Habip Yesilyurt on 4.02.2025.
//

import UIKit
import Combine

public final class VxSupportViewModel: @unchecked Sendable {
    let configuration: VxSupportConfiguration
    let service: any VxSupportService
    let loadingStatePublisher = CurrentValueSubject<Bool, Never>(false)
    let isPullToRefreshLoading = CurrentValueSubject<Bool, Never>(false)

    @Published private(set) var tickets: [VxGetTicketsResponse] = []
    /// Until the list was loaded once, an empty list says nothing.
    @Published private(set) var hasLoaded = false
    @Published private(set) var loadFailed = false

    /// `appController` is not used any more: chats open on the support screen's own navigation.
    public convenience init(
        appController: UIViewController,
        configuration: VxSupportConfiguration
    ) {
        self.init(configuration: configuration)
    }

    init(configuration: VxSupportConfiguration, service: any VxSupportService = VxNetworkManager()) {
        self.configuration = configuration
        self.service = service
    }

    public func fetchTickets(isPullToRefresh: Bool = false) {
        if isPullToRefresh {
            isPullToRefreshLoading.send(true)
        } else if !hasLoaded {
            loadingStatePublisher.send(true)
        }
        Task { @MainActor in
            do {
                tickets = try await service.tickets()
                loadFailed = false
                hasLoaded = true
            } catch {
                VxLogger.shared.warning("Support chats could not be loaded: \(error.localizedDescription)")
                loadFailed = true
            }
            isPullToRefreshLoading.send(false)
            loadingStatePublisher.send(false)
        }
    }
}
#endif

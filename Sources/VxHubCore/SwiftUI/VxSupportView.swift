#if canImport(UIKit)
//
//  VxSupportView.swift
//  VxHub
//
//  Created by VxHub
//

import SwiftUI
import UIKit

/// The VxHub customer support screen.
///
/// Push it onto the app's navigation or present it on its own; there is one navigation bar either
/// way. Pushed, it uses the app's bar with the app's colors and title, and names itself only if the
/// app sets no title. Presented without a navigation stack, it brings its own bar with a close
/// button.
///
/// Usage:
/// ```swift
/// NavigationLink("Contact Us") {
///     VxSupportView(configuration: VxSupportConfiguration())
/// }
///
/// // Or as a sheet:
/// .sheet(isPresented: $showSupport) {
///     VxSupportView()
/// }
/// ```
@available(iOS 16.0, *)
public struct VxSupportView: View {

    private let configuration: VxSupportConfiguration
    private let newChatDraft: String?
    @StateObject private var actions = VxSupportActions()

    /// - Parameter configuration: The support UI configuration (colors, fonts, images).
    ///   Uses default values if not provided.
    /// - Parameter newChatDraft: Opens a new chat with this text in the message field, also when there are
    ///   chats already. Nothing is sent until the user taps send. Going back shows the list.
    public init(configuration: VxSupportConfiguration = VxSupportConfiguration(), newChatDraft: String? = nil) {
        self.configuration = configuration
        self.newChatDraft = newChatDraft
    }

    public var body: some View {
        VxSupportContainerView(configuration: configuration, newChatDraft: newChatDraft, actions: actions)
            .ignoresSafeArea()
            // Shows in the app's bar; without one around, the support screen's own bar has the button.
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        actions.container?.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel(VxLocalizables.Support.newChatButtonText)
                }
            }
    }
}

/// Lets the SwiftUI toolbar reach the controller behind the screen.
@available(iOS 16.0, *)
@MainActor
private final class VxSupportActions: ObservableObject {
    weak var container: VxSupportContainerController?
}

@available(iOS 16.0, *)
private struct VxSupportContainerView: UIViewControllerRepresentable {
    let configuration: VxSupportConfiguration
    let newChatDraft: String?
    let actions: VxSupportActions

    func makeUIViewController(context: Context) -> VxSupportContainerController {
        let container = VxSupportContainerController(configuration: configuration, newChatDraft: newChatDraft)
        actions.container = container
        return container
    }

    func updateUIViewController(_ uiViewController: VxSupportContainerController, context: Context) {
        // Configuration is immutable after creation; no updates needed.
    }
}
#endif

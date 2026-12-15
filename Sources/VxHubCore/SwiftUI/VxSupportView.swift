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
    @StateObject private var actions = VxSupportActions()

    /// - Parameter configuration: The support UI configuration (colors, fonts, images).
    ///   Uses default values if not provided.
    public init(configuration: VxSupportConfiguration = VxSupportConfiguration()) {
        self.configuration = configuration
    }

    public var body: some View {
        VxSupportContainerView(configuration: configuration, actions: actions)
            .ignoresSafeArea()
            // Shows in the app's bar; without one around, the support screen's own bar has the button.
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        actions.container?.startNewChat()
                    } label: {
                        Image("new_chat_icon", bundle: .module).renderingMode(.template)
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
    let actions: VxSupportActions

    func makeUIViewController(context: Context) -> VxSupportContainerController {
        let container = VxSupportContainerController(configuration: configuration)
        actions.container = container
        return container
    }

    func updateUIViewController(_ uiViewController: VxSupportContainerController, context: Context) {
        // Configuration is immutable after creation; no updates needed.
    }
}
#endif

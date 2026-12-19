#if os(iOS)
import XCTest
import UIKit
@testable import VxHubCore

@MainActor
final class VxSupportNavigationTests: XCTestCase {

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    // MARK: - Opening a chat

    func testSelectingTicketPushesOntoOwnNavigationController() {
        let controller = makeSupportController()
        let navigation = UINavigationController(rootViewController: controller)
        show(navigation)

        controller.didSelectTicket(ticket)

        XCTAssertEqual(navigation.viewControllers.count, 2)
        XCTAssertTrue(navigation.viewControllers.last is VxSupportChatController)
    }

    func testSelectingTicketTwicePushesOnce() {
        let controller = makeSupportController()
        let navigation = UINavigationController(rootViewController: controller)
        show(navigation)

        controller.didSelectTicket(ticket)
        controller.didSelectTicket(ticket)

        XCTAssertEqual(navigation.viewControllers.count, 2)
    }

    func testWithoutChatsANewOneOpensOnce() {
        let controller = makeSupportController(tickets: [])
        let navigation = UINavigationController(rootViewController: controller)
        show(navigation)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertEqual(navigation.viewControllers.count, 2)
        XCTAssertNil((navigation.viewControllers.last as? VxSupportChatController)?.model.ticketId)

        navigation.popViewController(animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(navigation.viewControllers.count, 1)
    }

    func testWithChatsTheListStays() {
        let navigation = UINavigationController(rootViewController: makeSupportController())
        show(navigation)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(navigation.viewControllers.count, 1)
    }

    func testADraftOpensANewChatOnceAlsoWithChats() {
        for tickets in [nil, []] as [[VxGetTicketsResponse]?] {
            let controller = makeSupportController(tickets: tickets)
            controller.newChatDraft = "Help with X"
            let navigation = UINavigationController(rootViewController: controller)
            show(navigation)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))

            XCTAssertEqual(navigation.viewControllers.count, 2)
            let chat = navigation.viewControllers.last as? VxSupportChatController
            XCTAssertNil(chat?.model.ticketId)
            XCTAssertEqual(chat?.model.draft, "Help with X")
            XCTAssertEqual(chat?.model.items.count, 0, "nothing is sent by itself")

            navigation.popViewController(animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(navigation.viewControllers.count, 1)
        }
    }

    func testTheContainerHandsTheDraftOn() {
        let container = VxSupportContainerController(configuration: VxSupportConfiguration(), newChatDraft: "Help with X")
        let navigation = UINavigationController(rootViewController: host(container))
        show(navigation)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertEqual((navigation.viewControllers.last as? VxSupportChatController)?.model.draft, "Help with X")
    }

    func testCloseButtonOnlyWhenRequested() {
        let plain = makeSupportController()
        plain.loadViewIfNeeded()
        XCTAssertNil(plain.navigationItem.leftBarButtonItem)

        let closable = makeSupportController()
        closable.showsCloseButton = true
        closable.loadViewIfNeeded()
        XCTAssertNotNil(closable.navigationItem.leftBarButtonItem)
    }

    // MARK: - One navigation bar

    func testUsesTheAppsNavigationController() {
        let container = VxSupportContainerController(configuration: VxSupportConfiguration())
        let navigation = UINavigationController(rootViewController: host(container))
        let tint = navigation.navigationBar.tintColor
        show(navigation)

        XCTAssertNil(container.ownNavigationController)
        XCTAssertEqual(navigationControllers(under: navigation).count, 1)
        XCTAssertEqual(navigation.navigationBar.tintColor, tint)
        XCTAssertNil(navigation.navigationBar.titleTextAttributes)
    }

    func testNamesTheScreenOnlyWhenTheAppDoesNot() {
        let untitled = host(VxSupportContainerController(configuration: VxSupportConfiguration()))
        show(UINavigationController(rootViewController: untitled))
        XCTAssertEqual(untitled.navigationItem.title, VxLocalizables.Support.navigationTitle)

        let titled = host(VxSupportContainerController(configuration: VxSupportConfiguration()))
        titled.navigationItem.title = "Contact us"
        show(UINavigationController(rootViewController: titled))
        XCTAssertEqual(titled.navigationItem.title, "Contact us")
    }

    func testTheAppsHiddenBarStillCounts() {
        let container = VxSupportContainerController(configuration: VxSupportConfiguration())
        let navigation = UINavigationController(rootViewController: host(container))
        navigation.setNavigationBarHidden(true, animated: false)
        show(navigation)

        XCTAssertNil(container.ownNavigationController)
    }

    func testBringsItsOwnNavigationControllerWithoutOne() {
        let container = VxSupportContainerController(configuration: VxSupportConfiguration())
        show(host(container))

        XCTAssertNotNil(container.ownNavigationController)
        XCTAssertEqual(container.children.count, 1)
    }

    func testReappearingKeepsTheSameScreen() {
        let container = VxSupportContainerController(configuration: VxSupportConfiguration())
        let navigation = UINavigationController(rootViewController: host(container))
        show(navigation)
        let first = container.children.first

        navigation.pushViewController(UIViewController(), animated: false)
        navigation.view.layoutIfNeeded()
        navigation.popViewController(animated: false)
        navigation.view.layoutIfNeeded()

        XCTAssertEqual(container.children.count, 1)
        XCTAssertTrue(container.children.first === first)
    }

    // MARK: - Helpers

    private let ticket = VxGetTicketsResponse(
        id: "1", category: "OTHER", status: "OPEN", state: "NEW", lastMessage: "Hi",
        lastMessageCreatedAt: nil, createdAt: "2026-12-15T10:00:00.000Z", isSeen: true
    )

    private let service = FakeSupportService()

    /// Lists one chat unless told otherwise; an empty list opens a new chat by itself.
    private func makeSupportController(tickets: [VxGetTicketsResponse]? = nil) -> VxSupportViewController {
        service.list = tickets ?? [ticket]
        // The notification permission cannot be read without a host app.
        service.config = nil
        return VxSupportViewController(
            viewModel: VxSupportViewModel(configuration: VxSupportConfiguration(), service: service)
        )
    }

    /// Stands in for the hosting controller SwiftUI puts around a representable.
    private func host(_ child: UIViewController) -> UIViewController {
        let parent = UIViewController()
        parent.addChild(child)
        parent.view.addSubview(child.view)
        child.didMove(toParent: parent)
        return parent
    }

    private func show(_ controller: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        self.window = window
    }

    private func navigationControllers(under controller: UIViewController) -> [UINavigationController] {
        ([controller as? UINavigationController].compactMap { $0 })
            + controller.children.flatMap { navigationControllers(under: $0) }
    }
}
#endif

#if os(iOS)
import XCTest
import UIKit
@testable import VxHubCore

final class VxSupportConfigurationTests: XCTestCase {

    func testTheAccentColorsWhatHasNoColorOfItsOwn() {
        let configuration = VxSupportConfiguration(detailUserTicketBackgroundColor: .brown, accentColor: .purple)
        XCTAssertEqual(configuration.accentColor, .purple)
        XCTAssertEqual(configuration.listingActionColor, .purple)
        XCTAssertEqual(configuration.listingUnreadColor, .purple)
        XCTAssertEqual(configuration.detailUserTicketBackgroundColor, .brown)
    }

    func testTextOnTheAccentCanBeRead() {
        func text(on color: UIColor, _ style: UIUserInterfaceStyle = .light) -> UIColor {
            color.vxReadableText.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        }
        XCTAssertEqual(text(on: .systemBlue), .white)
        XCTAssertEqual(text(on: .yellow), .black)
        let dynamic = UIColor.dynamicColor(light: .black, dark: .white)
        XCTAssertEqual(text(on: dynamic, .light), .white)
        XCTAssertEqual(text(on: dynamic, .dark), .black)
    }
}
#endif

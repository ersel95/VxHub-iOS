#if canImport(UIKit)
//
//  VxSupportConfiguration.swift
//  VxHub
//
//  Created by Habip Yesilyurt on 4.02.2025.
//

import UIKit

public struct VxSupportConfiguration: @unchecked Sendable {
    let font: VxFont
    let backgroundColor: UIColor
    let navigationTintColor: UIColor
    let listingActionColor: UIColor
    let listingActionTextColor: UIColor
    let listingItemTitleColor: UIColor
    let listingDescriptionColor: UIColor
    let listingDateColor: UIColor
    let listingUnreadColor: UIColor
    let detailAdminTicketBorderColor: UIColor
    let detailAdminTicketBackgroundColor: UIColor
    let detailAdminTicketMessageColor: UIColor
    let detailAdminTicketDateColor: UIColor
    let detailUserTicketBackgroundColor: UIColor
    let detailUserTicketMessageColor: UIColor
    let detailUserTicketDateColor: UIColor
    let detailSendButtonActiveImage: UIImage?
    let detailPlaceholderColor: UIColor
    let detailHelpImage: UIImage?
    let detailHelpColor: UIColor
    let ticketSheetBackgroundColor: UIColor
    let ticketSheetTextColor: UIColor
    let ticketSheetLineColor: UIColor
    let ticketSheetShadowColor: UIColor
    let messageTextFieldBackgroundColor: UIColor
    let messageTextFieldTextColor: UIColor
    let headerLineViewColor: UIColor
    let bottomLineViewColor: UIColor
    let messageBarBackgroundColor: UIColor
    let accentColor: UIColor
    let listingCardColor: UIColor

    /// - Parameters:
    ///   - font: The system font when left out.
    ///   - accentColor: The user's messages, buttons and the unread dot, where no color of their own is
    ///     given. Left out, it is the app's `AccentColor` asset, then the system blue.
    ///   - listingCardColor: Behind each chat in the list.
    public init(
        font: VxFont? = nil,
        backgroundColor: UIColor = .dynamicColor(light: UIColor.colorConverter("F2F2F7"), dark: .black),
        navigationTintColor: UIColor = .dynamicColor(light: .black, dark: .white),
        listingActionColor: UIColor? = nil,
        listingActionTextColor: UIColor? = nil,
        listingItemTitleColor: UIColor = .dynamicColor(light: .black, dark: .white),
        listingDescriptionColor: UIColor = .dynamicColor(light: UIColor.colorConverter("636366"), dark: UIColor.colorConverter("98989F")),
        listingDateColor: UIColor = .dynamicColor(light: UIColor.colorConverter("636366"), dark: UIColor.colorConverter("98989F")),
        listingUnreadColor: UIColor? = nil,
        detailAdminTicketBorderColor: UIColor = .clear,
        detailAdminTicketBackgroundColor: UIColor = .dynamicColor(light: .white, dark: UIColor.colorConverter("1C1C1E")),
        detailAdminTicketMessageColor: UIColor = .dynamicColor(light: .black, dark: .white),
        detailAdminTicketDateColor: UIColor = .dynamicColor(light: UIColor.colorConverter("9E9E9E"), dark: UIColor.colorConverter("808080")),
        detailUserTicketBackgroundColor: UIColor? = nil,
        detailUserTicketMessageColor: UIColor? = nil,
        detailUserTicketDateColor: UIColor = .dynamicColor(light: UIColor.colorConverter("FFD8F0"), dark: UIColor.colorConverter("808080")),
        detailSendButtonActiveImage: UIImage? = nil,
        detailPlaceholderColor: UIColor = .dynamicColor(light: UIColor.colorConverter("636366"), dark: UIColor.colorConverter("98989F")),
        detailHelpImage: UIImage? = nil,
        detailHelpColor: UIColor = .dynamicColor(light: UIColor.colorConverter("636366"), dark: UIColor.colorConverter("98989F")),
        ticketSheetBackgroundColor: UIColor = .dynamicColor(light: UIColor.colorConverter("E9EBF0"), dark: UIColor.colorConverter("111111")),
        ticketSheetTextColor: UIColor = .dynamicColor(light: .black, dark: .white),
        ticketSheetLineColor: UIColor = .dynamicColor(light: UIColor.colorConverter("E9EBF0"), dark: UIColor.colorConverter("1C1C1C")),
        ticketSheetShadowColor: UIColor = .dynamicColor(light: UIColor.colorConverter("636973"), dark: UIColor.colorConverter("838383")),
        messageTextFieldBackgroundColor: UIColor = .dynamicColor(light: .white, dark: UIColor.colorConverter("1C1C1E")),
        messageTextFieldTextColor: UIColor = .dynamicColor(light: .black, dark: .white),
        headerLineViewColor: UIColor = .clear,
        bottomLineViewColor: UIColor = .clear,
        messageBarBackgroundColor: UIColor = .dynamicColor(light: UIColor.colorConverter("F2F2F7"), dark: .black),
        accentColor: UIColor? = nil,
        listingCardColor: UIColor = .dynamicColor(light: .white, dark: UIColor.colorConverter("1C1C1E"))
    ) {
        let accent = accentColor ?? UIColor(named: "AccentColor") ?? .systemBlue
        self.accentColor = accent
        self.listingCardColor = listingCardColor
        // A name that no font has gives the system font in the wanted weight.
        self.font = font ?? .custom("")
        self.backgroundColor = backgroundColor
        self.navigationTintColor = navigationTintColor
        self.listingActionColor = listingActionColor ?? accent
        self.listingActionTextColor = listingActionTextColor ?? accent.vxReadableText
        self.listingItemTitleColor = listingItemTitleColor
        self.listingDescriptionColor = listingDescriptionColor
        self.listingDateColor = listingDateColor
        self.listingUnreadColor = listingUnreadColor ?? accent
        self.detailAdminTicketBorderColor = detailAdminTicketBorderColor
        self.detailAdminTicketBackgroundColor = detailAdminTicketBackgroundColor
        self.detailAdminTicketMessageColor = detailAdminTicketMessageColor
        self.detailAdminTicketDateColor = detailAdminTicketDateColor
        self.detailUserTicketBackgroundColor = detailUserTicketBackgroundColor ?? accent
        self.detailUserTicketMessageColor = detailUserTicketMessageColor ?? accent.vxReadableText
        self.detailUserTicketDateColor = detailUserTicketDateColor
        self.detailSendButtonActiveImage = detailSendButtonActiveImage
        self.detailPlaceholderColor = detailPlaceholderColor
        self.detailHelpImage = detailHelpImage
        self.detailHelpColor = detailHelpColor
        self.ticketSheetBackgroundColor = ticketSheetBackgroundColor
        self.ticketSheetTextColor = ticketSheetTextColor
        self.ticketSheetLineColor = ticketSheetLineColor
        self.ticketSheetShadowColor = ticketSheetShadowColor
        self.messageTextFieldBackgroundColor = messageTextFieldBackgroundColor
        self.messageTextFieldTextColor = messageTextFieldTextColor
        self.headerLineViewColor = headerLineViewColor
        self.bottomLineViewColor = bottomLineViewColor
        self.messageBarBackgroundColor = messageBarBackgroundColor
    }
}

extension UIColor {
    /// White or black, whichever can be read on this color.
    var vxReadableText: UIColor {
        UIColor { traits in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            self.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: nil)
            func linear(_ value: CGFloat) -> CGFloat {
                value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
            // White down to a contrast of about 2.6, as on the system's own colored buttons.
            return luminance > 0.35 ? .black : .white
        }
    }
}

extension UIImage {
    /// The icon the app has on the home screen.
    static var vxAppIcon: UIImage? {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        return (primary?["CFBundleIconFiles"] as? [String])?.last.flatMap { UIImage(named: $0) }
    }
}
#endif

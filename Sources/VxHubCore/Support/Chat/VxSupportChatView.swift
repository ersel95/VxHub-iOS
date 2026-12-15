#if canImport(UIKit)
import SwiftUI
import UIKit

struct VxSupportChatView: View {
    @ObservedObject var model: VxSupportChatModel
    @ObservedObject var banner: VxSupportNotificationBanner
    let configuration: VxSupportConfiguration

    @State private var isAtBottom = true
    @State private var ownMessages = 0
    @FocusState private var isWriting: Bool

    private static let bottom = "bottom"

    var body: some View {
        VStack(spacing: 0) {
            if banner.state != .hidden { NotificationBanner(banner: banner, configuration: configuration) }
            content
            if model.isLimited {
                Text(VxLocalizables.Support.limited)
                    .supportFont(configuration, 13)
                    .foregroundColor(Color(configuration.listingDescriptionColor))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            inputBar
        }
        .background(Color(configuration.backgroundColor).ignoresSafeArea())
        .sheet(isPresented: $model.isAskingConsent, onDismiss: { model.answerConsent(.cancelled) }) {
            ConsentView(provider: model.config?.aiProvider, configuration: configuration, answer: model.answerConsent)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .tint(Color(configuration.navigationTintColor))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            VStack(spacing: 16) {
                Text(VxLocalizables.Support.loadFailed)
                    .foregroundColor(Color(configuration.listingDescriptionColor))
                Button(VxLocalizables.Support.retry, action: model.retryLoading)
                    .foregroundColor(Color(configuration.navigationTintColor))
            }
            .supportFont(configuration, 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            conversation
        }
    }

    private var conversation: some View {
        GeometryReader { geometry in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        if model.items.isEmpty { welcome }
                        Spacer(minLength: 0)
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            MessageRow(
                                item: item,
                                senderName: senderName(at: index),
                                configuration: configuration,
                                retry: { model.retry(item) }
                            )
                        }
                        if model.isTyping { TypingRow(configuration: configuration) }
                        SentenceList(sentences: sentences, configuration: configuration)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: geometry.size.height)
                    .background(alignment: .bottom) {
                        GeometryReader { content in
                            Color.clear.preference(
                                key: BottomDistance.self,
                                value: content.frame(in: .named(Self.bottom)).maxY - geometry.size.height
                            )
                        }
                    }
                    .id(Self.bottom)
                }
                .coordinateSpace(name: Self.bottom)
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(BottomDistance.self) { distance in
                    isAtBottom = distance < 80
                }
                .onAppear { scroll.scrollTo(Self.bottom, anchor: .bottom) }
                .onChange(of: model.items) { items in
                    // Somebody reading older messages stays there, unless they just wrote one.
                    let own = items.filter { $0.sender == .user }.count
                    let wrote = own > ownMessages
                    ownMessages = own
                    if wrote || isAtBottom { scrollToBottom(scroll) }
                }
                .onChange(of: model.isTyping) { _ in if isAtBottom { scrollToBottom(scroll) } }
                .onChange(of: geometry.size.height) { _ in if isAtBottom { scrollToBottom(scroll) } }
            }
        }
    }

    private func scrollToBottom(_ scroll: ScrollViewProxy) {
        // After the new content is laid out.
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(Self.bottom, anchor: .bottom) }
        }
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            Image(uiImage: configuration.detailHelpImage).accessibilityHidden(true)
            Text(VxLocalizables.Support.helpTitleLabel)
                .supportFont(configuration, 16, .semibold)
                .multilineTextAlignment(.center)
                .foregroundColor(Color(configuration.detailHelpColor))
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    /// What can be sent with one tap: sentences to start with, or answers to the last message.
    private var sentences: [SentenceList.Sentence] {
        let starters = model.starters.map { starter in
            SentenceList.Sentence(id: starter.id, text: starter.title) { model.send(starter.title, starterId: starter.id) }
        }
        return starters + model.quickReplies.map { reply in
            SentenceList.Sentence(id: reply, text: reply) { model.send(reply) }
        }
    }

    /// Named once per run of messages.
    private func senderName(at index: Int) -> String? {
        func name(_ sender: VxSupportChatModel.Sender) -> String? {
            switch sender {
            case .user: return nil
            case .agent: return VxLocalizables.Support.teamName
            case .ai, .system: return VxLocalizables.Support.assistantName(model.config?.assistantName ?? "").trimmingCharacters(in: .whitespaces)
            }
        }
        let current = name(model.items[index].sender)
        return index > 0 && name(model.items[index - 1].sender) == current ? nil : current
    }

    private var inputBar: some View {
        let isEmpty = model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 12) {
            TextField(
                VxLocalizables.Support.textFieldPlaceholder,
                text: $model.draft,
                prompt: Text(VxLocalizables.Support.textFieldPlaceholder).foregroundColor(Color(configuration.detailPlaceholderColor)),
                axis: .vertical
            )
            .lineLimit(1...5)
            .focused($isWriting)
            .supportFont(configuration, 15)
            .foregroundColor(Color(configuration.messageTextFieldTextColor))
            .tint(Color(configuration.messageTextFieldTextColor))
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(Color(configuration.messageTextFieldBackgroundColor), in: RoundedRectangle(cornerRadius: 21))
            .onChange(of: model.draft) { text in
                if text.count > VxSupportChatModel.maxLength { model.draft = String(text.prefix(VxSupportChatModel.maxLength)) }
            }

            Button(action: model.sendDraft) {
                Image(uiImage: configuration.detailSendButtonActiveImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(isEmpty)
            .opacity(isEmpty ? 0.35 : 1)
            .accessibilityLabel(VxLocalizables.Support.send)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(Color(configuration.messageBarBackgroundColor).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Color(configuration.bottomLineViewColor).frame(height: 1) }
    }
}

private struct BottomDistance: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - Messages

private struct MessageRow: View {
    let item: VxSupportChatModel.Item
    let senderName: String?
    let configuration: VxSupportConfiguration
    let retry: () -> Void

    private var isOwn: Bool { item.sender == .user }

    var body: some View {
        HStack(spacing: 0) {
            if isOwn { Spacer(minLength: 48) }
            VStack(alignment: isOwn ? .trailing : .leading, spacing: 4) {
                if let senderName {
                    Text(senderName)
                        .supportFont(configuration, 12, .semibold)
                        .foregroundColor(Color(configuration.listingDescriptionColor))
                        .padding(.top, 8)
                }
                bubble
                footer
            }
            if !isOwn { Spacer(minLength: 48) }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAction { if item.delivery == .failed { retry() } }
    }

    private var bubble: some View {
        Text(item.text)
            .supportFont(configuration, 15, .medium)
            .textSelection(.enabled)
            .foregroundColor(Color(isOwn ? configuration.detailUserTicketMessageColor : configuration.detailAdminTicketMessageColor))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background {
                let shape = BubbleShape(isOwn: isOwn)
                ZStack {
                    if isOwn {
                        shape.fill(Color(configuration.detailUserTicketBackgroundColor))
                    } else {
                        shape.fill(Color(configuration.detailAdminTicketBackgroundColor))
                        shape.stroke(Color(configuration.detailAdminTicketBorderColor), lineWidth: 1)
                    }
                }
                .flipsForRightToLeftLayoutDirection(true)
            }
            .opacity(item.delivery == .sent ? 1 : 0.6)
    }

    @ViewBuilder private var footer: some View {
        if item.delivery == .failed {
            Button(action: retry) {
                Label(VxLocalizables.Support.notSent, systemImage: "exclamationmark.circle")
                    .supportFont(configuration, 12, .medium)
                    .foregroundColor(.red)
                    .padding(.vertical, 6)
            }
        } else {
            Text(item.date, style: .time)
                .supportFont(configuration, 11)
                .foregroundColor(Color(configuration.listingDateColor))
        }
    }
}

/// A rounded bubble with one square corner on its sender's side.
private struct BubbleShape: Shape {
    let isOwn: Bool

    func path(in rect: CGRect) -> Path {
        let corners: UIRectCorner = isOwn
            ? [.topLeft, .topRight, .bottomLeft]
            : [.topRight, .bottomLeft, .bottomRight]
        return Path(UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: 16, height: 16)).cgPath)
    }
}

private struct TypingRow: View {
    let configuration: VxSupportConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        let lift = reduceMotion ? 0.5 : max(0, sin(time * 5 - Double(index) * 0.8))
                        Circle()
                            .fill(Color(configuration.listingDescriptionColor))
                            .frame(width: 8, height: 8)
                            .opacity(0.35 + 0.65 * lift)
                            .offset(y: reduceMotion ? 0 : -4 * lift)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background {
                ZStack {
                    BubbleShape(isOwn: false).fill(Color(configuration.detailAdminTicketBackgroundColor))
                    BubbleShape(isOwn: false).stroke(Color(configuration.detailAdminTicketBorderColor), lineWidth: 1)
                }
                .flipsForRightToLeftLayoutDirection(true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(VxLocalizables.Support.typing)
    }
}

/// Sentences on the user's side, in the shape of the message a tap sends.
private struct SentenceList: View {
    struct Sentence: Identifiable {
        let id: String
        let text: String
        let send: () -> Void
    }

    let sentences: [Sentence]
    let configuration: VxSupportConfiguration

    var body: some View {
        if !sentences.isEmpty {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(sentences) { sentence in
                    Button(action: sentence.send) {
                        Text(sentence.text)
                            .supportFont(configuration, 15, .medium)
                            .multilineTextAlignment(.leading)
                            .foregroundColor(Color(configuration.listingItemTitleColor))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background {
                                let color = Color(configuration.detailUserTicketBackgroundColor)
                                ZStack {
                                    BubbleShape(isOwn: true).fill(color.opacity(0.12))
                                    BubbleShape(isOwn: true).stroke(color.opacity(0.6), lineWidth: 1)
                                }
                                .flipsForRightToLeftLayoutDirection(true)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)
            .padding(.top, 12)
        }
    }
}

// MARK: - Notifications

private struct NotificationBanner: View {
    @ObservedObject var banner: VxSupportNotificationBanner
    let configuration: VxSupportConfiguration

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: banner.state == .denied ? "bell.slash" : "bell")
                .foregroundColor(Color(configuration.listingItemTitleColor))
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(banner.state == .denied ? VxLocalizables.Support.bannerDenied : VxLocalizables.Support.bannerAsk)
                    .supportFont(configuration, 14, .medium)
                    .foregroundColor(Color(configuration.listingItemTitleColor))
                Button {
                    Task { await banner.act() }
                } label: {
                    Text(banner.state == .denied ? VxLocalizables.Support.bannerDeniedAction : VxLocalizables.Support.bannerAskAction)
                        .supportFont(configuration, 14, .bold)
                        .underline()
                        .multilineTextAlignment(.leading)
                        .foregroundColor(Color(configuration.listingItemTitleColor))
                        .padding(.vertical, 6)
                }
            }
            Spacer(minLength: 0)
            Button(action: banner.dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 17))
                    .foregroundColor(Color(configuration.listingDescriptionColor))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(VxLocalizables.Support.dismiss)
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background(Color(configuration.messageTextFieldBackgroundColor))
    }
}

// MARK: - AI consent

private struct ConsentView: View {
    let provider: String?
    let configuration: VxSupportConfiguration
    let answer: (VxSupportChatModel.ConsentAnswer) -> Void

    private var providerName: String {
        switch provider {
        case "openai": return "OpenAI"
        default: return "Anthropic (Claude)"
        }
    }

    private var privacyURL: URL? {
        VxHub.shared.deviceInfo?.appConfig?.privacyUrl.flatMap(URL.init(string:))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundColor(Color(configuration.listingItemTitleColor))
                    .accessibilityHidden(true)
                Text(VxLocalizables.Support.consentTitle)
                    .supportFont(configuration, 20, .bold)
                    .multilineTextAlignment(.center)
                    .foregroundColor(Color(configuration.listingItemTitleColor))
                    .accessibilityAddTraits(.isHeader)
                Text(VxLocalizables.Support.consentBody(providerName))
                    .supportFont(configuration, 15)
                    .multilineTextAlignment(.center)
                    .foregroundColor(Color(configuration.listingDescriptionColor))
                if let privacyURL {
                    Link(destination: privacyURL) {
                        Text(VxLocalizables.Support.privacyPolicy).underline().padding(.vertical, 6)
                    }
                    .supportFont(configuration, 14, .medium)
                    .foregroundColor(Color(configuration.listingItemTitleColor))
                }
                Button { answer(.granted) } label: {
                    Text(VxLocalizables.Support.consentAccept)
                        .supportFont(configuration, 16, .bold)
                        .foregroundColor(Color(configuration.listingActionTextColor))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color(configuration.listingActionColor), in: RoundedRectangle(cornerRadius: 12))
                }
                // As easy to choose as the other one.
                Button { answer(.declined) } label: {
                    Text(VxLocalizables.Support.consentDecline)
                        .supportFont(configuration, 16, .bold)
                        .foregroundColor(Color(configuration.listingItemTitleColor))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(configuration.listingActionColor), lineWidth: 1))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
        }
        .background(Color(configuration.backgroundColor).ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Fonts

private struct SupportFont: ViewModifier {
    let configuration: VxSupportConfiguration
    let size: CGFloat
    let weight: VxFontWeight
    /// Read so that the text follows a change of the system's text size.
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(textSize))
        let font = UIFont.custom(configuration.font, size: size, weight: weight)
        content.font(Font(UIFontMetrics.default.scaledFont(for: font, compatibleWith: traits)))
    }
}

private extension View {
    func supportFont(_ configuration: VxSupportConfiguration, _ size: CGFloat, _ weight: VxFontWeight = .regular) -> some View {
        modifier(SupportFont(configuration: configuration, size: size, weight: weight))
    }
}
#endif

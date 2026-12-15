#if canImport(UIKit)
//
//  TicketListCell.swift
//  VxHub
//
//  Created by Habip Yesilyurt on 5.02.2025.
//

import UIKit

final class TicketListCell: UITableViewCell {
    static let identifier = "ChatListCell"
    
    private lazy var mainStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.distribution = .fill
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.layoutMargins = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.isLayoutMarginsRelativeArrangement = true
        return stack
    }()
    
    private lazy var leftContentStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()
    
    private lazy var cardView: UIView = {
        let view = UIView()
        view.layer.cornerRadius = 16
        view.layer.cornerCurve = .continuous
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    
    private lazy var unreadIndicatorView: UIView = {
        let view = UIView()
        view.layer.cornerRadius = 4
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    
    /// As high as the title's first line, with the dot in its middle.
    private lazy var unreadContainerView: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var contentStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 4
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()
    
    private lazy var titleLabel: VxLabel = {
        let label = VxLabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    private lazy var descriptionLabel: VxLabel = {
        let label = VxLabel()
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    private lazy var dateLabel: VxLabel = {
        let label = VxLabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupUI() {
        contentView.addSubview(cardView)
        cardView.addSubview(mainStackView)
        
        unreadContainerView.addSubview(unreadIndicatorView)
        leftContentStack.addArrangedSubview(unreadContainerView)
        leftContentStack.addArrangedSubview(contentStackView)
        
        contentStackView.addArrangedSubview(titleLabel)
        contentStackView.addArrangedSubview(descriptionLabel)
        
        mainStackView.addArrangedSubview(leftContentStack)
        mainStackView.addArrangedSubview(dateLabel)
        
        dateLabel.setContentHuggingPriority(.required, for: .horizontal)
        
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),

            mainStackView.topAnchor.constraint(equalTo: cardView.topAnchor),
            mainStackView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            mainStackView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            mainStackView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            
            unreadIndicatorView.widthAnchor.constraint(equalToConstant: 8),
            unreadIndicatorView.heightAnchor.constraint(equalToConstant: 8),
            unreadIndicatorView.centerXAnchor.constraint(equalTo: unreadContainerView.centerXAnchor),
            unreadIndicatorView.centerYAnchor.constraint(equalTo: unreadContainerView.centerYAnchor),
            unreadContainerView.widthAnchor.constraint(equalToConstant: 8),
            unreadContainerView.heightAnchor.constraint(equalToConstant: 20),
            dateLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor)
        ])
    }
    
    /// The time today, the day before that.
    private static func dateText(_ date: Date) -> String {
        let isToday = Calendar.current.isDateInToday(date)
        return DateFormatter.localizedString(from: date, dateStyle: isToday ? .none : .short, timeStyle: isToday ? .short : .none)
    }

    func configure(with ticket: VxGetTicketsResponse, configuration: VxSupportConfiguration) {
        titleLabel.text = ticket.title.flatMap { $0.isEmpty ? nil : $0 } ?? ticket.category.localize()
        titleLabel.textColor = configuration.listingItemTitleColor
        titleLabel.setFont(configuration.font, size: 16, weight: .semibold)
        
        descriptionLabel.text = ticket.lastMessage
        descriptionLabel.textColor = configuration.listingDescriptionColor
        descriptionLabel.setFont(configuration.font, size: 14, weight: .regular)

        dateLabel.text = ticket.lastMessageCreatedAt?.vxISODate.map(Self.dateText)
        dateLabel.textColor = configuration.listingDateColor
        dateLabel.setFont(configuration.font, size: 12, weight: .regular)
        
        cardView.backgroundColor = configuration.listingCardColor
        unreadIndicatorView.backgroundColor = configuration.listingUnreadColor
        unreadContainerView.isHidden = ticket.isSeen ?? false
    }
}
#endif

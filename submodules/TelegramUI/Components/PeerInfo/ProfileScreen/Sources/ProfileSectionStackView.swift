import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import TextFormat

/// The cards after the info card (slice 4a; today's sections after `peerInfo`, `PeerInfoProfileItems.swift:41-55`): per
/// section a card of rows and a comment under it, in today's order. The page frames the stack from its anchor, the bottom
/// of the card above it; the stack lays its sections out against its bounds. One view, so edit mode hides it, the
/// expansion carries it and the page re-samples it as one.
final class ProfileSectionStackView: UIView {
    struct Section {
        /// Stable across updates (views are keyed by it).
        var id: String
        /// Over the card (today's `PeerInfoScreenHeaderItem`: the permissions').
        var header: String?
        /// Empty for a section that is only its footer (a contact's verification, a bot's footer under the info card).
        var rows: [ProfileInfoCardView.Row]
        var footer: Footer?
    }

    enum Footer {
        /// Today's verification comment (item 9004).
        case verification(PeerVerification)
        /// Today's `PeerInfoScreenCommentItem`: its text with its links, an icon before it (the managed bot's).
        case comment(NSAttributedString, icon: UIImage?)
    }

    struct FooterStyle {
        var color: UIColor
        var fontSize: CGFloat
        var linkHighlightColor: UIColor
    }

    private final class SectionViews {
        let card = ProfileInfoCardView()
        var header: ProfileTintText?
        var verification: ProfileVerificationFooterView?
        var comment: ProfileCommentFooterView?
        var headerFrame: CGRect?
        var cardFrame: CGRect?
        var footerFrame: CGRect?

        var footerView: UIView? {
            return self.verification ?? self.comment
        }
    }

    var onTap: ((String, UIView) -> Void)?
    var onMenu: ((String, ContextExtractedContentContainingView, ContextGesture?) -> Void)?
    var onIcon: ((String) -> Void)?
    var onMenuExtraction: ((String, Bool) -> Void)?
    var onLink: ((String, TextLinkItemActionType, TextLinkItem, Bool, UIView?, CGRect?) -> Void)?
    var onExpand: ((String) -> Void)?
    var onButton: ((String) -> Void)?
    var onVerificationLink: ((String) -> Void)?
    /// A link in a section's comment: the section's id and the URL.
    var onFooterLink: ((String, String) -> Void)?

    private var sectionViews: [String: SectionViews] = [:]
    private var order: [String] = []

    /// The cards, for the page's lookups of a row's view.
    var cards: [ProfileInfoCardView] {
        return self.order.compactMap { self.sectionViews[$0]?.card }
    }

    /// Lays the sections out for `width` and returns the stack's height from its anchor. The first section stands
    /// `firstCardGap` below the anchor, each next one `cardSpacing` below the one above; a header sits over its card
    /// (13 pt, 7 pt above and below the text); a footer sits at its card's bottom (at the anchor for a section of only a
    /// footer), and its bottom inset is the next section's room.
    func measure(sections: [Section], width: CGFloat, firstCardGap: CGFloat, cardSpacing: CGFloat, context: AccountContext, theme: PresentationTheme, footerStyle: FooterStyle, colors: ProfileInfoCardView.Colors, transition: ComponentTransition) -> CGFloat {
        let ids = Set(sections.map(\.id))
        for (id, views) in self.sectionViews where !ids.contains(id) {
            views.card.removeFromSuperview()
            views.header?.removeFromSuperview()
            views.footerView?.removeFromSuperview()
            self.sectionViews[id] = nil
        }
        self.order = sections.map(\.id)

        let inset = ProfileInfoCardView.horizontalInset
        let verticalInset = ProfileVerificationFooterView.verticalInset
        var cursor: CGFloat = 0.0
        for (index, section) in sections.enumerated() {
            let views = self.sectionViews[section.id] ?? self.makeSectionViews(id: section.id)
            var sectionTop = index == 0 ? firstCardGap : cursor + cardSpacing

            if let header = section.header {
                let label = views.header ?? {
                    let label = ProfileTintText()
                    self.addSubview(label)
                    views.header = label
                    return label
                }()
                let headerText = NSAttributedString(string: header, font: Font.regular(13.0), textColor: footerStyle.color)
                let headerWidth = max(1.0, width - inset * 2.0)
                label.update(text: headerText, color: footerStyle.color, transition: transition, maxWidth: headerWidth, maximumNumberOfLines: 0)
                let size = label.drawnLabelSize
                let frame = CGRect(x: inset, y: sectionTop + verticalInset, width: ceil(size.width), height: ceil(size.height))
                views.headerFrame = frame
                sectionTop = frame.maxY + verticalInset
            } else {
                views.header?.removeFromSuperview()
                views.header = nil
                views.headerFrame = nil
            }

            if section.rows.isEmpty {
                views.card.isHidden = true
                views.cardFrame = nil
                if section.header != nil {
                    cursor = sectionTop
                }
            } else {
                let heights = views.card.measure(rows: section.rows, width: width, context: context, theme: theme, colors: colors, transition: transition)
                let frame = CGRect(x: 0.0, y: sectionTop, width: width, height: heights.reduce(0.0, +))
                views.card.isHidden = false
                views.cardFrame = frame
                cursor = frame.maxY
            }

            switch section.footer {
            case let .verification(verification):
                views.comment?.removeFromSuperview()
                views.comment = nil
                let footer = views.verification ?? {
                    let footer = ProfileVerificationFooterView()
                    footer.onLink = { [weak self] url in
                        self?.onVerificationLink?(url)
                    }
                    self.addSubview(footer)
                    views.verification = footer
                    return footer
                }()
                let height = footer.update(verification: verification, width: width, context: context, theme: theme, fontSize: footerStyle.fontSize, color: footerStyle.color, transition: transition)
                let frame = CGRect(x: 0.0, y: cursor, width: width, height: height)
                views.footerFrame = frame
                cursor = frame.maxY - verticalInset
            case let .comment(text, icon):
                views.verification?.removeFromSuperview()
                views.verification = nil
                let sectionId = section.id
                let footer = views.comment ?? {
                    let footer = ProfileCommentFooterView()
                    self.addSubview(footer)
                    views.comment = footer
                    return footer
                }()
                footer.onLink = { [weak self] url in
                    self?.onFooterLink?(sectionId, url)
                }
                let height = footer.update(text: text, icon: icon, width: width, context: context, theme: theme, color: footerStyle.color, linkColor: colors.accentAction, linkHighlightColor: footerStyle.linkHighlightColor, transition: transition)
                let frame = CGRect(x: 0.0, y: cursor, width: width, height: height)
                views.footerFrame = frame
                cursor = frame.maxY - verticalInset
            case .none:
                views.footerView?.removeFromSuperview()
                views.verification = nil
                views.comment = nil
                views.footerFrame = nil
            }
        }
        return cursor
    }

    /// Places what `measure` laid out. `background(y)` is the cards' colour at `y` in the stack's coordinates.
    func update(background: (CGFloat) -> UIColor, colors: ProfileInfoCardView.Colors, transition: ComponentTransition) {
        for id in self.order {
            guard let views = self.sectionViews[id] else {
                continue
            }
            if let header = views.header, let frame = views.headerFrame {
                transition.setFrame(view: header, frame: frame)
            }
            if let frame = views.cardFrame {
                transition.setFrame(view: views.card, frame: frame)
                views.card.update(size: frame.size, background: { background(frame.minY + $0) }, colors: colors, transition: transition)
            }
            if let footer = views.footerView, let frame = views.footerFrame {
                transition.setFrame(view: footer, frame: frame)
            }
        }
    }

    /// Re-samples the cards' colour only (the per-scroll pass). `background(y)` is in the stack's coordinates. A
    /// recording leaves out the cards in `skipping` (`backgroundParts`' ids): their colours are the same at every vertex.
    func updateBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter? = nil, skipping: Set<ObjectIdentifier> = []) {
        for id in self.order {
            guard let views = self.sectionViews[id], let frame = views.cardFrame, !views.card.isHidden else {
                continue
            }
            if !skipping.isEmpty, skipping.contains(ObjectIdentifier(views.card)) {
                continue
            }
            views.card.updateBackground({ background(frame.minY + $0) }, writer: writer)
        }
    }

    /// The visible cards and their tops in the stack, as `updateBackground` samples them.
    var backgroundParts: [(id: ObjectIdentifier, minY: CGFloat)] {
        return self.order.compactMap { id in
            guard let views = self.sectionViews[id], let frame = views.cardFrame, !views.card.isHidden else {
                return nil
            }
            return (ObjectIdentifier(views.card), frame.minY)
        }
    }

    /// Its cards' and comments' hits only: the room between them falls through to the page, as it did between separate
    /// cards.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.isHidden || !self.isUserInteractionEnabled || self.alpha < 0.01 {
            return nil
        }
        for subview in self.subviews.reversed() {
            if let result = subview.hitTest(self.convert(point, to: subview), with: event) {
                return result
            }
        }
        return nil
    }

    private func makeSectionViews(id: String) -> SectionViews {
        let views = SectionViews()
        let card = views.card
        card.onTap = { [weak self] id, view in
            self?.onTap?(id, view)
        }
        card.onMenu = { [weak self] id, extracted, gesture in
            self?.onMenu?(id, extracted, gesture)
        }
        card.onIcon = { [weak self] id in
            self?.onIcon?(id)
        }
        card.onMenuExtraction = { [weak self] id, isExtracted in
            self?.onMenuExtraction?(id, isExtracted)
        }
        card.onLink = { [weak self] id, action, item, isExtra, sourceView, sourceRect in
            self?.onLink?(id, action, item, isExtra, sourceView, sourceRect)
        }
        card.onExpand = { [weak self] id in
            self?.onExpand?(id)
        }
        card.onButton = { [weak self] id in
            self?.onButton?(id)
        }
        self.addSubview(card)
        self.sectionViews[id] = views
        return views
    }
}

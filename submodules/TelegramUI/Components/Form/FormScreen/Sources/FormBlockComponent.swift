import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramUIPreferences
import Markdown
import MultilineTextComponent
import ListSectionComponent
import FormLayout

/// The colour a row's highlight takes: a touch, or the flash of a focus request (Settings search), which ItemList
/// draws in the search colour (`ItemListDisclosureItem.swift:646-647`).
enum FormHighlightStyle {
    case press
    case focus
}

/// What a block reports to the list, which runs the latest content's closure for it: a row's by its id, a footer's by its
/// section's id.
enum FormBlockEvent: Equatable {
    /// A row's tap.
    case tap
    /// A row's switch.
    case toggle(Bool)
    /// An info row's close button.
    case close
    /// A footer link, with its target (`""` for `[text]()`).
    case link(String)
    /// A slider's new value.
    case slider(FormSlider.Value)
}

/// The attribute that marks a footer's links when its section has a link action; its value is the link's target.
private let formFooterLinkAttribute = NSAttributedString.Key(rawValue: "FormFooterLink")

/// A footer's text: bold and links as ItemList's footers, links in the accent colour. With `hasLinkAction` its links
/// carry their target, which `formFooterLinkTarget` reads.
func formFooterText(_ text: FormText, hasLinkAction: Bool, theme: PresentationTheme, fontSize: PresentationFontSize) -> NSAttributedString {
    let size = formHeaderFontSize(fontSize)
    let textColor = theme.list.freeTextColor
    switch text {
    case let .plain(string):
        return NSAttributedString(string: string, font: Font.regular(size), textColor: textColor)
    case let .markdown(string):
        return parseMarkdownIntoAttributedString(string, attributes: MarkdownAttributes(
            body: MarkdownAttributeSet(font: Font.regular(size), textColor: textColor),
            bold: MarkdownAttributeSet(font: Font.semibold(size), textColor: textColor),
            link: MarkdownAttributeSet(font: Font.regular(size), textColor: theme.list.itemAccentColor),
            linkAttribute: { contents in
                return hasLinkAction ? (formFooterLinkAttribute.rawValue, contents) : nil
            }
        ))
    }
}

/// A link's target in a run's attributes: `""` for `[text]()`, nil where there is no link. A link is told by its
/// attribute, never by a non-empty target. The tap and VoiceOver both look links up here.
func formFooterLinkTarget(_ attributes: [NSAttributedString.Key: Any]) -> String? {
    return attributes[formFooterLinkAttribute] as? String
}

/// One block of the form list: a section header, a section footer, or one row with its slice of the card (its
/// corners, its background, its highlight and the separator under it). The list stacks blocks with no gaps; each
/// block carries the empty space above and below it.
final class FormBlockComponent: Component {
    enum Content: Equatable {
        case header(String)
        case row(FormRow, FormCardPosition)
        /// With `hasLinkAction` the footer's links take taps and VoiceOver can open the first one.
        case footer(FormText, hasLinkAction: Bool)
    }

    let content: Content
    let spacingAbove: CGFloat
    let spacingBelow: CGFloat
    /// Left and right: where the card starts and ends.
    let sideInsets: UIEdgeInsets
    let theme: PresentationTheme
    let fontSize: PresentationFontSize
    /// A touch went down on the row (true) or ended (false). The list shows the highlight, since it also hides the
    /// separator of the row above.
    let highlightChanged: (Bool) -> Void
    /// A row was tapped, its switch flipped or its close pressed, or a footer link was tapped. Bound to the block's
    /// identity by the list, which runs the latest content's closures: this component may be an earlier one, equal but
    /// for its closures.
    let event: (FormBlockEvent) -> Void

    init(content: Content, spacingAbove: CGFloat, spacingBelow: CGFloat, sideInsets: UIEdgeInsets, theme: PresentationTheme, fontSize: PresentationFontSize, highlightChanged: @escaping (Bool) -> Void, event: @escaping (FormBlockEvent) -> Void) {
        self.content = content
        self.spacingAbove = spacingAbove
        self.spacingBelow = spacingBelow
        self.sideInsets = sideInsets
        self.theme = theme
        self.fontSize = fontSize
        self.highlightChanged = highlightChanged
        self.event = event
    }

    static func ==(lhs: FormBlockComponent, rhs: FormBlockComponent) -> Bool {
        if lhs.content != rhs.content {
            return false
        }
        if lhs.spacingAbove != rhs.spacingAbove || lhs.spacingBelow != rhs.spacingBelow {
            return false
        }
        if lhs.sideInsets != rhs.sideInsets {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.fontSize != rhs.fontSize {
            return false
        }
        return true
    }

    final class View: UIView {
        let cardView: UIView
        private let highlightView: UIView
        private let separatorView: UIView
        private var row: ComponentView<Empty>?
        private var rowComponentType: ObjectIdentifier?
        private var text: ComponentView<Empty>?
        private var component: FormBlockComponent?
        /// The first link of a footer whose links take taps: what VoiceOver's activation opens.
        private var footerLinkTarget: String?

        private(set) var isHighlightShown: Bool = false
        private var highlightStyle: FormHighlightStyle = .press
        private(set) var isSeparatorHidden: Bool = false

        var highlightLayer: CALayer {
            return self.highlightView.layer
        }

        var separatorLayer: CALayer {
            return self.separatorView.layer
        }

        /// The row's component view.
        var rowView: UIView? {
            return self.row?.view
        }

        /// The row's value text (drawn by the row's `FormTitleComponent`).
        var valueView: UIView? {
            guard let rowView = self.rowView else {
                return nil
            }
            return Self.firstSubview(of: FormTitleComponent.View.self, in: rowView)?.valueView
        }

        /// What a menu of this row opens from, and dims while it is open: a disclosure's value; a switch row's subtitle,
        /// or its switch when it has none (Reactions' categories); nothing for other kinds.
        var menuAnchorView: UIView? {
            guard let component = self.component, case let .row(row, _) = component.content, let rowView = self.rowView else {
                return nil
            }
            switch row.kind {
            case .disclosure:
                return self.valueView
            case .toggle:
                if let detailView = Self.firstSubview(of: FormTitleComponent.View.self, in: rowView)?.detailView {
                    return detailView
                }
                return Self.firstSubview(of: UISwitch.self, in: rowView)
            case .action, .checkbox, .info, .slider, .custom:
                return nil
            }
        }

        private static func firstSubview<T: UIView>(of type: T.Type, in view: UIView) -> T? {
            if let view = view as? T {
                return view
            }
            for subview in view.subviews {
                if let result = Self.firstSubview(of: type, in: subview) {
                    return result
                }
            }
            return nil
        }

        /// A header's or footer's text.
        var textView: UIView? {
            return self.text?.view
        }

        override init(frame: CGRect) {
            self.cardView = UIView()
            self.cardView.clipsToBounds = true

            self.highlightView = UIView()
            self.highlightView.isUserInteractionEnabled = false
            self.highlightView.alpha = 0.0

            self.separatorView = UIView()
            self.separatorView.isUserInteractionEnabled = false

            super.init(frame: frame)

            self.addSubview(self.cardView)
            self.cardView.addSubview(self.highlightView)
            self.cardView.addSubview(self.separatorView)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        func setHighlightShown(_ shown: Bool, style: FormHighlightStyle = .press, transition: ComponentTransition) {
            self.isHighlightShown = shown
            if shown {
                self.highlightStyle = style
                self.applyHighlightColor()
            }
            transition.setAlpha(view: self.highlightView, alpha: shown ? 1.0 : 0.0)
        }

        func setSeparatorHidden(_ hidden: Bool, transition: ComponentTransition) {
            self.isSeparatorHidden = hidden
            transition.setAlpha(view: self.separatorView, alpha: hidden ? 0.0 : 1.0)
        }

        private func applyHighlightColor() {
            guard let theme = self.component?.theme else {
                return
            }
            switch self.highlightStyle {
            case .press:
                self.highlightView.backgroundColor = theme.list.itemHighlightedBackgroundColor
            case .focus:
                self.highlightView.backgroundColor = theme.list.itemSearchHighlightColor
            }
        }

        func update(component: FormBlockComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component

            let width = availableSize.width
            let cardWidth = max(0.0, width - component.sideInsets.left - component.sideInsets.right)

            switch component.content {
            case let .row(row, position):
                self.removeText()
                self.isAccessibilityElement = false
                self.accessibilityLabel = nil
                self.accessibilityTraits = []

                self.footerLinkTarget = nil

                let rowComponent = formRowComponent(row.kind, theme: component.theme, fontSize: component.fontSize, event: { [weak self] event in
                    self?.component?.event(event)
                })
                // A component's view is only ever updated by its own type: a row of another component (a custom row under
                // an id that had another kind, or this view moved to another row) gets a new view.
                let rowComponentType = formComponentType(rowComponent)
                if self.rowComponentType != rowComponentType {
                    self.removeRow()
                    self.rowComponentType = rowComponentType
                }
                let rowHost: ComponentView<Empty>
                if let current = self.row {
                    rowHost = current
                } else {
                    rowHost = ComponentView<Empty>()
                    self.row = rowHost
                }
                let rowSize = rowHost.update(
                    transition: transition,
                    component: rowComponent,
                    environment: {},
                    containerSize: CGSize(width: cardWidth, height: 10000.0)
                )
                let rowHeight = rowSize.height
                var separatorInset: CGFloat = 16.0
                if let rowView = rowHost.view {
                    if rowView.superview == nil {
                        self.cardView.insertSubview(rowView, aboveSubview: self.highlightView)
                    }
                    if let childView = rowView as? ListSectionComponentChildView {
                        childView.customUpdateIsHighlighted = { [weak self] isHighlighted in
                            self?.component?.highlightChanged(isHighlighted)
                        }
                        separatorInset = childView.separatorInset
                    }
                    transition.setFrame(view: rowView, frame: CGRect(origin: CGPoint(), size: CGSize(width: cardWidth, height: rowHeight)))
                }

                self.cardView.isHidden = false
                self.cardView.backgroundColor = component.theme.list.itemBlocksBackgroundColor
                switch position {
                case .single:
                    self.cardView.layer.cornerRadius = 26.0
                    self.cardView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                case .top:
                    self.cardView.layer.cornerRadius = 26.0
                    self.cardView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                case .bottom:
                    self.cardView.layer.cornerRadius = 26.0
                    self.cardView.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                case .middle:
                    self.cardView.layer.cornerRadius = 0.0
                    self.cardView.layer.maskedCorners = []
                }
                let cardFrame = CGRect(x: component.sideInsets.left, y: component.spacingAbove, width: cardWidth, height: rowHeight)
                transition.setFrame(view: self.cardView, frame: cardFrame)
                transition.setFrame(view: self.highlightView, frame: CGRect(origin: CGPoint(), size: cardFrame.size))
                self.applyHighlightColor()

                self.separatorView.backgroundColor = component.theme.list.itemBlocksSeparatorColor
                switch position {
                case .top, .middle:
                    self.separatorView.isHidden = false
                case .bottom, .single:
                    self.separatorView.isHidden = true
                }
                transition.setFrame(view: self.separatorView, frame: CGRect(
                    x: separatorInset,
                    y: rowHeight - UIScreenPixel,
                    width: max(0.0, cardWidth - separatorInset - 16.0),
                    height: UIScreenPixel
                ))

                return CGSize(width: width, height: component.spacingAbove + rowHeight + component.spacingBelow)
            case .header, .footer:
                self.removeRow()
                self.cardView.isHidden = true

                let fontSize = formHeaderFontSize(component.fontSize)
                let attributedText: NSAttributedString
                let maximumNumberOfLines: Int
                // The text's room is ItemList's: a header's `ItemListSectionHeaderItem` takes the card's width less 20, a
                // footer's `ItemListTextItem` less 30, so a header or line that fit there fits here.
                let textWidth: CGFloat
                var traits: UIAccessibilityTraits
                var linkTarget: String?
                var takesLinkTaps = false
                switch component.content {
                case let .header(text):
                    attributedText = NSAttributedString(string: text, font: Font.regular(fontSize), textColor: component.theme.list.sectionHeaderTextColor)
                    maximumNumberOfLines = 1
                    textWidth = cardWidth - 20.0
                    traits = [.staticText, .header]
                case let .footer(text, hasLinkAction):
                    attributedText = formFooterText(text, hasLinkAction: hasLinkAction, theme: component.theme, fontSize: component.fontSize)
                    maximumNumberOfLines = 0
                    textWidth = cardWidth - 30.0
                    traits = .staticText
                    if hasLinkAction {
                        attributedText.enumerateAttributes(in: NSRange(location: 0, length: attributedText.length), options: []) { attributes, _, stop in
                            if let target = formFooterLinkTarget(attributes) {
                                linkTarget = target
                                stop.pointee = true
                            }
                        }
                        // A footer whose text has no link stays plain text, even when its section has an action.
                        if linkTarget != nil {
                            takesLinkTaps = true
                            traits.insert(.link)
                        }
                    }
                case .row:
                    preconditionFailure()
                }

                let textHost: ComponentView<Empty>
                if let current = self.text {
                    textHost = current
                } else {
                    textHost = ComponentView<Empty>()
                    self.text = textHost
                }
                // Only a footer whose links take taps gets the text's link handling; elsewhere touches pass through.
                let textComponent: MultilineTextComponent
                if takesLinkTaps {
                    textComponent = MultilineTextComponent(
                        text: .plain(attributedText),
                        maximumNumberOfLines: maximumNumberOfLines,
                        highlightColor: component.theme.list.itemAccentColor.withAlphaComponent(0.2),
                        highlightAction: { attributes in
                            return formFooterLinkTarget(attributes) != nil ? formFooterLinkAttribute : nil
                        },
                        tapAction: { [weak self] attributes, _ in
                            guard let self, let target = formFooterLinkTarget(attributes) else {
                                return
                            }
                            self.component?.event(.link(target))
                        }
                    )
                } else {
                    textComponent = MultilineTextComponent(text: .plain(attributedText), maximumNumberOfLines: maximumNumberOfLines)
                }
                let textSize = textHost.update(
                    transition: .immediate,
                    component: AnyComponent(textComponent),
                    environment: {},
                    containerSize: CGSize(width: max(1.0, textWidth), height: 10000.0)
                )
                if let textView = textHost.view {
                    if textView.superview == nil {
                        self.addSubview(textView)
                    }
                    // A text's size is never animated: the new bounds apply at once, only the position moves.
                    let textFrame = CGRect(origin: CGPoint(x: component.sideInsets.left + 16.0, y: component.spacingAbove), size: textSize)
                    textView.bounds = CGRect(origin: CGPoint(), size: textFrame.size)
                    transition.setPosition(view: textView, position: CGPoint(x: textFrame.midX, y: textFrame.midY))
                }

                self.isAccessibilityElement = true
                self.accessibilityLabel = attributedText.string
                self.accessibilityTraits = traits
                self.footerLinkTarget = takesLinkTaps ? linkTarget : nil

                return CGSize(width: width, height: component.spacingAbove + textSize.height + component.spacingBelow)
            }
        }

        /// VoiceOver's double tap on a footer whose links take taps opens its first link (ItemList's footer could not be
        /// activated).
        override func accessibilityActivate() -> Bool {
            guard let target = self.footerLinkTarget, let component = self.component else {
                return false
            }
            component.event(.link(target))
            return true
        }

        private func removeRow() {
            self.rowComponentType = nil
            if let row = self.row {
                self.row = nil
                row.view?.removeFromSuperview()
            }
        }

        private func removeText() {
            if let text = self.text {
                self.text = nil
                text.view?.removeFromSuperview()
            }
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// The type of the component an `AnyComponent` draws, through any nesting of `AnyComponent`s: what its view must have been
/// made by.
private func formComponentType(_ component: AnyComponent<Empty>) -> ObjectIdentifier {
    var wrapped: _TypeErasedComponent = component.wrapped
    while let inner = wrapped as? AnyComponent<Empty> {
        wrapped = inner.wrapped
    }
    return ObjectIdentifier(type(of: wrapped))
}

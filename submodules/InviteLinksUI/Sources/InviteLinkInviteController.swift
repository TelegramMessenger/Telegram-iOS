import Foundation
import UIKit
import SwiftSignalKit
import TelegramPresentationData
import AppBundle
import TelegramCore
import Display
import AccountContext
import ContextUI
import PresentationDataUtils
import UndoUI
import QrCodeUI
import ComponentFlow
import ViewControllerComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import BundleIconComponent
import ButtonComponent
import MultilineTextComponent
import Markdown
import TextFormat
import ShimmerEffect

private func moreButtonImage(color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 24.0, height: 24.0), contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))

        context.setFillColor(color.cgColor)
        context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))

        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(origin: CGPoint(x: 4.0, y: 10.0), size: CGSize(width: 4.0, height: 4.0)))
        context.fillEllipse(in: CGRect(origin: CGPoint(x: 10.0, y: 10.0), size: CGSize(width: 4.0, height: 4.0)))
        context.fillEllipse(in: CGRect(origin: CGPoint(x: 16.0, y: 10.0), size: CGSize(width: 4.0, height: 4.0)))
    })
}

private final class InviteLinkInviteContextReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView

    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// The footer under a just-created call's buttons ("Be the first to join the call… Open Call >"), measured by the
/// content (to reserve the sheet's bottom item's height) and drawn by the bottom item, so both lay it out alike.
private func inviteLinkInviteCallFooterTextComponent(theme: PresentationTheme, strings: PresentationStrings) -> MultilineTextComponent {
    let textFont = Font.regular(15.0)
    let boldTextFont = Font.semibold(15.0)
    let textColor = theme.list.itemPrimaryTextColor
    let accentColor = theme.list.itemAccentColor
    let markdownAttributes = MarkdownAttributes(
        body: MarkdownAttributeSet(font: textFont, textColor: textColor),
        bold: MarkdownAttributeSet(font: boldTextFont, textColor: textColor),
        link: MarkdownAttributeSet(font: textFont, textColor: accentColor),
        linkAttribute: { contents in
            return (TelegramTextAttributes.URL, contents)
        }
    )
    let attributedString = parseMarkdownIntoAttributedString(strings.InviteLink_CreatedGroupCallFooter, attributes: markdownAttributes, textAlignment: .center).mutableCopy() as! NSMutableAttributedString
    if let range = attributedString.string.range(of: ">"), let chevronImage = generateTintedImage(image: UIImage(bundleImageName: "Contact List/SubtitleArrow"), color: accentColor) {
        attributedString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: attributedString.string))
    }
    return MultilineTextComponent(
        text: .plain(attributedString),
        horizontalAlignment: .center,
        maximumNumberOfLines: 0,
        lineSpacing: 0.28
    )
}

private let inviteLinkInviteButtonHeight: CGFloat = 52.0
private let inviteLinkInviteButtonSpacing: CGFloat = 8.0
private let inviteLinkInviteCallSeparatorSpacing: CGFloat = 16.0
private let inviteLinkInviteCallFooterSpacing: CGFloat = 45.0

/// The sheet's bottom item: the share button (or Copy | Share for a call link), then "Manage Invite Links" for a
/// group or channel, or the "or" separator and the open-call footer for a just-created call.
private final class InviteLinkInviteActionsComponent: Component {
    let theme: PresentationTheme
    let strings: PresentationStrings
    let separateButtons: Bool
    let shareTitle: String
    let isEnabled: Bool
    let manageTitle: String?
    let displayCallFooter: Bool
    let copyAction: () -> Void
    let shareAction: () -> Void
    let manageAction: () -> Void
    let openCallAction: () -> Void

    init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        separateButtons: Bool,
        shareTitle: String,
        isEnabled: Bool,
        manageTitle: String?,
        displayCallFooter: Bool,
        copyAction: @escaping () -> Void,
        shareAction: @escaping () -> Void,
        manageAction: @escaping () -> Void,
        openCallAction: @escaping () -> Void
    ) {
        self.theme = theme
        self.strings = strings
        self.separateButtons = separateButtons
        self.shareTitle = shareTitle
        self.isEnabled = isEnabled
        self.manageTitle = manageTitle
        self.displayCallFooter = displayCallFooter
        self.copyAction = copyAction
        self.shareAction = shareAction
        self.manageAction = manageAction
        self.openCallAction = openCallAction
    }

    static func ==(lhs: InviteLinkInviteActionsComponent, rhs: InviteLinkInviteActionsComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.separateButtons != rhs.separateButtons {
            return false
        }
        if lhs.shareTitle != rhs.shareTitle {
            return false
        }
        if lhs.isEnabled != rhs.isEnabled {
            return false
        }
        if lhs.manageTitle != rhs.manageTitle {
            return false
        }
        if lhs.displayCallFooter != rhs.displayCallFooter {
            return false
        }
        return true
    }

    /// The item's height for the given footer height (nil: no footer).
    static func height(hasManageButton: Bool, callFooterHeight: CGFloat?) -> CGFloat {
        var height = inviteLinkInviteButtonHeight
        if hasManageButton {
            height += inviteLinkInviteButtonSpacing + inviteLinkInviteButtonHeight
        }
        if let callFooterHeight {
            height += inviteLinkInviteCallFooterSpacing + callFooterHeight
        }
        return height
    }

    final class View: UIView {
        private let copyButton = ComponentView<Empty>()
        private let shareButton = ComponentView<Empty>()
        private var manageButton: ComponentView<Empty>?

        private var callSeparatorText: ComponentView<Empty>?
        private var callLeftSeparatorLayer: SimpleLayer?
        private var callRightSeparatorLayer: SimpleLayer?
        private var callFooterContainer: UIView?
        private var callFooterText: ComponentView<Empty>?

        private var component: InviteLinkInviteActionsComponent?

        override init(frame: CGRect) {
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func callFooterTap(_ recognizer: UITapGestureRecognizer) {
            if case .ended = recognizer.state {
                self.component?.openCallAction()
            }
        }

        func update(component: InviteLinkInviteActionsComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component

            let theme = component.theme
            let width = availableSize.width

            let primaryBackground = ButtonComponent.Background(
                style: .glass,
                color: theme.list.itemCheckColors.fillColor,
                foreground: theme.list.itemCheckColors.foregroundColor,
                pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
            )

            var buttonWidth = width
            var shareButtonOriginX: CGFloat = 0.0
            if component.separateButtons {
                buttonWidth = floorToScreenPixels((width - inviteLinkInviteButtonSpacing) / 2.0)
                shareButtonOriginX = width - buttonWidth
            }

            let copyTitle = component.strings.InviteLink_CopyShort
            let copyButtonSize = self.copyButton.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: primaryBackground,
                    content: AnyComponentWithIdentity(id: AnyHashable(copyTitle), component: AnyComponent(ButtonTextContentComponent(
                        text: copyTitle,
                        badge: 0,
                        textColor: theme.list.itemCheckColors.foregroundColor,
                        badgeBackground: theme.list.itemCheckColors.foregroundColor,
                        badgeForeground: theme.list.itemCheckColors.fillColor
                    ))),
                    isEnabled: component.isEnabled,
                    tintWhenDisabled: false,
                    action: { [weak self] in
                        self?.component?.copyAction()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: buttonWidth, height: inviteLinkInviteButtonHeight)
            )
            if let copyButtonView = self.copyButton.view {
                if copyButtonView.superview == nil {
                    self.addSubview(copyButtonView)
                }
                transition.setFrame(view: copyButtonView, frame: CGRect(origin: CGPoint(), size: copyButtonSize))
                copyButtonView.isHidden = !component.separateButtons
                copyButtonView.alpha = component.isEnabled ? 1.0 : 0.4
                copyButtonView.isAccessibilityElement = true
                copyButtonView.accessibilityLabel = copyTitle
                copyButtonView.accessibilityTraits = component.isEnabled ? [.button] : [.button, .notEnabled]
            }

            let shareButtonSize = self.shareButton.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: primaryBackground,
                    content: AnyComponentWithIdentity(id: AnyHashable(component.shareTitle), component: AnyComponent(ButtonTextContentComponent(
                        text: component.shareTitle,
                        badge: 0,
                        textColor: theme.list.itemCheckColors.foregroundColor,
                        badgeBackground: theme.list.itemCheckColors.foregroundColor,
                        badgeForeground: theme.list.itemCheckColors.fillColor
                    ))),
                    isEnabled: component.isEnabled,
                    tintWhenDisabled: false,
                    action: { [weak self] in
                        self?.component?.shareAction()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: buttonWidth, height: inviteLinkInviteButtonHeight)
            )
            if let shareButtonView = self.shareButton.view {
                if shareButtonView.superview == nil {
                    self.addSubview(shareButtonView)
                }
                transition.setFrame(view: shareButtonView, frame: CGRect(origin: CGPoint(x: shareButtonOriginX, y: 0.0), size: shareButtonSize))
                shareButtonView.alpha = component.isEnabled ? 1.0 : 0.4
                shareButtonView.isAccessibilityElement = true
                shareButtonView.accessibilityLabel = component.shareTitle
                shareButtonView.accessibilityTraits = component.isEnabled ? [.button] : [.button, .notEnabled]
            }

            var height = inviteLinkInviteButtonHeight

            if let manageTitle = component.manageTitle {
                let manageButton: ComponentView<Empty>
                if let current = self.manageButton {
                    manageButton = current
                } else {
                    manageButton = ComponentView()
                    self.manageButton = manageButton
                }
                height += inviteLinkInviteButtonSpacing
                let manageButtonSize = manageButton.update(
                    transition: transition,
                    component: AnyComponent(ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: theme.list.itemAccentColor.withMultipliedAlpha(0.1),
                            foreground: theme.list.itemAccentColor,
                            pressedColor: theme.list.itemAccentColor.withMultipliedAlpha(0.8)
                        ),
                        content: AnyComponentWithIdentity(id: AnyHashable(manageTitle), component: AnyComponent(ButtonTextContentComponent(
                            text: manageTitle,
                            badge: 0,
                            textColor: theme.list.itemAccentColor,
                            badgeBackground: theme.list.itemAccentColor,
                            badgeForeground: theme.list.itemCheckColors.foregroundColor
                        ))),
                        isEnabled: true,
                        action: { [weak self] in
                            self?.component?.manageAction()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: width, height: inviteLinkInviteButtonHeight)
                )
                if let manageButtonView = manageButton.view {
                    if manageButtonView.superview == nil {
                        self.addSubview(manageButtonView)
                    }
                    transition.setFrame(view: manageButtonView, frame: CGRect(origin: CGPoint(x: 0.0, y: height), size: manageButtonSize))
                    manageButtonView.isAccessibilityElement = true
                    manageButtonView.accessibilityLabel = manageTitle
                    manageButtonView.accessibilityTraits = [.button]
                }
                height += manageButtonSize.height
            } else if let manageButton = self.manageButton {
                self.manageButton = nil
                manageButton.view?.removeFromSuperview()
            }

            if component.displayCallFooter {
                let buttonMaxY = height

                let callSeparatorText: ComponentView<Empty>
                if let current = self.callSeparatorText {
                    callSeparatorText = current
                } else {
                    callSeparatorText = ComponentView()
                    self.callSeparatorText = callSeparatorText
                }
                let callLeftSeparatorLayer: SimpleLayer
                if let current = self.callLeftSeparatorLayer {
                    callLeftSeparatorLayer = current
                } else {
                    callLeftSeparatorLayer = SimpleLayer()
                    self.callLeftSeparatorLayer = callLeftSeparatorLayer
                    self.layer.addSublayer(callLeftSeparatorLayer)
                }
                let callRightSeparatorLayer: SimpleLayer
                if let current = self.callRightSeparatorLayer {
                    callRightSeparatorLayer = current
                } else {
                    callRightSeparatorLayer = SimpleLayer()
                    self.callRightSeparatorLayer = callRightSeparatorLayer
                    self.layer.addSublayer(callRightSeparatorLayer)
                }
                callLeftSeparatorLayer.backgroundColor = theme.list.itemPlainSeparatorColor.cgColor
                callRightSeparatorLayer.backgroundColor = theme.list.itemPlainSeparatorColor.cgColor

                let callSeparatorTextSize = callSeparatorText.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: component.strings.SendInviteLink_PremiumOrSendSectionSeparator, font: Font.regular(15.0), textColor: theme.list.itemSecondaryTextColor))
                    )),
                    environment: {},
                    containerSize: CGSize(width: width, height: 100.0)
                )
                let callSeparatorTextFrame = CGRect(origin: CGPoint(x: floor((width - callSeparatorTextSize.width) * 0.5), y: buttonMaxY + inviteLinkInviteCallSeparatorSpacing), size: callSeparatorTextSize)
                if let callSeparatorTextView = callSeparatorText.view {
                    if callSeparatorTextView.superview == nil {
                        self.addSubview(callSeparatorTextView)
                    }
                    callSeparatorTextView.frame = callSeparatorTextFrame
                }

                let separatorWidth: CGFloat = 72.0
                let separatorSpacing: CGFloat = 10.0
                callLeftSeparatorLayer.frame = CGRect(origin: CGPoint(x: callSeparatorTextFrame.minX - separatorSpacing - separatorWidth, y: callSeparatorTextFrame.midY + 1.0), size: CGSize(width: separatorWidth, height: UIScreenPixel))
                callRightSeparatorLayer.frame = CGRect(origin: CGPoint(x: callSeparatorTextFrame.maxX + separatorSpacing, y: callSeparatorTextFrame.midY + 1.0), size: CGSize(width: separatorWidth, height: UIScreenPixel))

                let callFooterContainer: UIView
                if let current = self.callFooterContainer {
                    callFooterContainer = current
                } else {
                    callFooterContainer = UIView()
                    callFooterContainer.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.callFooterTap(_:))))
                    self.callFooterContainer = callFooterContainer
                    self.addSubview(callFooterContainer)
                }
                let callFooterText: ComponentView<Empty>
                if let current = self.callFooterText {
                    callFooterText = current
                } else {
                    callFooterText = ComponentView()
                    self.callFooterText = callFooterText
                }
                let callFooterTextSize = callFooterText.update(
                    transition: .immediate,
                    component: AnyComponent(inviteLinkInviteCallFooterTextComponent(theme: theme, strings: component.strings)),
                    environment: {},
                    containerSize: CGSize(width: width, height: 1000.0)
                )
                let callFooterFrame = CGRect(origin: CGPoint(x: floor((width - callFooterTextSize.width) * 0.5), y: buttonMaxY + inviteLinkInviteCallFooterSpacing), size: callFooterTextSize)
                callFooterContainer.frame = callFooterFrame
                if let callFooterTextView = callFooterText.view {
                    if callFooterTextView.superview == nil {
                        callFooterTextView.isUserInteractionEnabled = false
                        callFooterContainer.addSubview(callFooterTextView)
                    }
                    callFooterTextView.frame = CGRect(origin: CGPoint(), size: callFooterTextSize)
                }
                height = callFooterFrame.maxY
            } else {
                self.callSeparatorText?.view?.removeFromSuperview()
                self.callSeparatorText = nil
                self.callLeftSeparatorLayer?.removeFromSuperlayer()
                self.callLeftSeparatorLayer = nil
                self.callRightSeparatorLayer?.removeFromSuperlayer()
                self.callRightSeparatorLayer = nil
                self.callFooterContainer?.removeFromSuperview()
                self.callFooterContainer = nil
                self.callFooterText = nil
            }

            return CGSize(width: width, height: height)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// The sheet's content: the link icon, title, help text and the link field with its "…" menu button; it reserves
/// room at its end for the sheet's bottom item (`InviteLinkInviteActionsComponent`).
private final class InviteLinkInviteContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let title: String
    let text: String
    let invite: ExportedInvitation?
    let baseFontSize: CGFloat
    let hasManageButton: Bool
    let displayCallFooter: Bool
    let copyLink: () -> Void
    let contextAction: (UIView, ContextGesture?) -> Void

    init(
        title: String,
        text: String,
        invite: ExportedInvitation?,
        baseFontSize: CGFloat,
        hasManageButton: Bool,
        displayCallFooter: Bool,
        copyLink: @escaping () -> Void,
        contextAction: @escaping (UIView, ContextGesture?) -> Void
    ) {
        self.title = title
        self.text = text
        self.invite = invite
        self.baseFontSize = baseFontSize
        self.hasManageButton = hasManageButton
        self.displayCallFooter = displayCallFooter
        self.copyLink = copyLink
        self.contextAction = contextAction
    }

    static func ==(lhs: InviteLinkInviteContentComponent, rhs: InviteLinkInviteContentComponent) -> Bool {
        if lhs.title != rhs.title {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.invite != rhs.invite {
            return false
        }
        if lhs.baseFontSize != rhs.baseFontSize {
            return false
        }
        if lhs.hasManageButton != rhs.hasManageButton {
            return false
        }
        if lhs.displayCallFooter != rhs.displayCallFooter {
            return false
        }
        return true
    }

    final class View: UIView {
        private let iconBackgroundView = UIImageView()
        private let iconView = UIImageView()
        private let title = ComponentView<Empty>()
        private let text = ComponentView<Empty>()

        private let fieldBackgroundView = UIView()
        private let fieldButton = HighlightTrackingButton()
        private let linkText = ComponentView<Empty>()
        private var linkShimmerNode: ShimmerEffectNode?

        private let moreContainerView = ContextControllerSourceView()
        private let moreReferenceView = UIView()
        private let moreButton = HighlightTrackingButton()
        private let moreIconView = UIImageView()

        /// Measures the call footer as the bottom item lays it out, for the room reserved for it.
        private let callFooterMeasure = ComponentView<Empty>()

        private var component: InviteLinkInviteContentComponent?
        private var currentTheme: PresentationTheme?

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.iconView.contentMode = .center

            self.addSubview(self.iconBackgroundView)
            self.addSubview(self.iconView)

            self.fieldBackgroundView.clipsToBounds = true
            self.addSubview(self.fieldBackgroundView)
            self.addSubview(self.fieldButton)

            self.moreContainerView.animateScale = false
            self.moreIconView.contentMode = .center
            self.moreContainerView.addSubview(self.moreReferenceView)
            self.moreReferenceView.addSubview(self.moreIconView)
            self.moreReferenceView.addSubview(self.moreButton)
            self.addSubview(self.moreContainerView)

            self.moreContainerView.activated = { [weak self] gesture, _ in
                guard let self, let component = self.component else {
                    return
                }
                component.contextAction(self.moreReferenceView, gesture)
            }

            self.fieldButton.highligthedChanged = { [weak self] highlighted in
                guard let self, let linkTextView = self.linkText.view else {
                    return
                }
                if highlighted {
                    linkTextView.layer.removeAnimation(forKey: "opacity")
                    linkTextView.alpha = 0.4
                } else {
                    linkTextView.alpha = 1.0
                    linkTextView.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                }
            }
            self.fieldButton.addTarget(self, action: #selector(self.fieldButtonPressed), for: .touchUpInside)

            self.moreButton.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                if highlighted {
                    self.moreIconView.layer.removeAnimation(forKey: "opacity")
                    self.moreIconView.alpha = 0.4
                } else {
                    self.moreIconView.alpha = 1.0
                    self.moreIconView.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                }
            }
            self.moreButton.addTarget(self, action: #selector(self.moreButtonPressed), for: .touchUpInside)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func fieldButtonPressed() {
            self.component?.copyLink()
        }

        @objc private func moreButtonPressed() {
            self.component?.contextAction(self.moreReferenceView, nil)
        }

        func update(component: InviteLinkInviteContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            let theme = environment.theme
            let themeUpdated = self.currentTheme !== theme
            self.currentTheme = theme
            self.component = component

            // iPhone Duo: one side's safe inset is the side strip; the right margin is its own and centered
            // content is centered in the band between the insets. With equal insets these are the old values.
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            let rightSideInset: CGFloat = 16.0 + environment.safeInsets.right
            let bandWidth: CGFloat = availableSize.width - environment.safeInsets.left - environment.safeInsets.right
            let bandCenterX: CGFloat = environment.safeInsets.left + bandWidth / 2.0

            var contentHeight: CGFloat = 31.0

            if themeUpdated {
                self.iconBackgroundView.image = generateFilledCircleImage(diameter: 92.0, color: theme.actionSheet.controlAccentColor)
                self.iconView.image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Links/LargeLink"), color: theme.list.itemCheckColors.foregroundColor)
                self.fieldBackgroundView.backgroundColor = theme.list.itemInputField.backgroundColor
                self.moreIconView.image = moreButtonImage(color: theme.list.itemInputField.controlColor)
            }

            let iconSize = CGSize(width: 92.0, height: 92.0)
            let iconFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - iconSize.width * 0.5), y: contentHeight), size: iconSize)
            transition.setFrame(view: self.iconBackgroundView, frame: iconFrame)
            transition.setFrame(view: self.iconView, frame: iconFrame.insetBy(dx: 8.0, dy: 8.0))
            contentHeight += iconSize.height + 21.0

            let textConstrainedWidth = bandWidth - 40.0 * 2.0

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.title, font: Font.bold(24.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: textConstrainedWidth, height: 1000.0)
            )
            let titleFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - titleSize.width * 0.5), y: contentHeight), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                titleView.accessibilityTraits = [.staticText, .header]
                transition.setPosition(view: titleView, position: titleFrame.center)
                titleView.bounds = CGRect(origin: CGPoint(), size: titleFrame.size)
            }
            contentHeight += titleSize.height + 10.0

            let textSize = self.text.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.text, font: Font.regular(15.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: textConstrainedWidth, height: 1000.0)
            )
            let textFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - textSize.width * 0.5), y: contentHeight), size: textSize)
            if let textView = self.text.view {
                if textView.superview == nil {
                    self.addSubview(textView)
                }
                transition.setPosition(view: textView, position: textFrame.center)
                textView.bounds = CGRect(origin: CGPoint(), size: textFrame.size)
            }
            contentHeight += textSize.height + 29.0

            // The link field: a capsule, the link centered (or leading for a "joinchat" link) and the "…" menu
            // button at its trailing end.
            let fieldHeight: CGFloat = 52.0
            let fieldFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: CGSize(width: availableSize.width - sideInset - rightSideInset, height: fieldHeight))
            transition.setFrame(view: self.fieldBackgroundView, frame: fieldFrame)
            self.fieldBackgroundView.layer.cornerRadius = fieldHeight * 0.5
            transition.setFrame(view: self.fieldButton, frame: fieldFrame)

            let linkString = component.invite.flatMap({ $0.link?.replacingOccurrences(of: "https://", with: "") }) ?? ""
            let alignCentrally = !(component.invite?.link?.contains("joinchat") ?? true)
            let linkFont = Font.regular(!alignCentrally && availableSize.width == 320.0 ? floor(component.baseFontSize * 15.0 / 17.0) : component.baseFontSize)
            let linkConstrainedWidth = alignCentrally ? fieldFrame.width - 90.0 : fieldFrame.width - 60.0
            let linkTextSize = self.linkText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: linkString, font: linkFont, textColor: theme.list.itemInputField.primaryColor)),
                    truncationType: .middle,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, linkConstrainedWidth), height: 100.0)
            )
            let linkTextFrame = CGRect(origin: CGPoint(x: fieldFrame.minX + (alignCentrally ? floorToScreenPixels((fieldFrame.width - linkTextSize.width) / 2.0) : 20.0), y: fieldFrame.minY + floorToScreenPixels((fieldFrame.height - linkTextSize.height) / 2.0)), size: linkTextSize)
            if let linkTextView = self.linkText.view {
                if linkTextView.superview == nil {
                    linkTextView.isUserInteractionEnabled = false
                    self.insertSubview(linkTextView, aboveSubview: self.fieldBackgroundView)
                }
                transition.setFrame(view: linkTextView, frame: linkTextFrame)
            }

            let moreFrame = CGRect(origin: CGPoint(x: fieldFrame.maxX - 52.0, y: fieldFrame.minY), size: CGSize(width: 52.0, height: 52.0))
            transition.setFrame(view: self.moreContainerView, frame: moreFrame)
            self.moreReferenceView.frame = CGRect(origin: CGPoint(), size: moreFrame.size)
            self.moreButton.frame = CGRect(origin: CGPoint(), size: moreFrame.size)
            self.moreIconView.frame = CGRect(origin: CGPoint(), size: moreFrame.size)

            let hasInvite = component.invite != nil
            self.fieldButton.isUserInteractionEnabled = hasInvite
            self.moreButton.isUserInteractionEnabled = hasInvite
            self.moreContainerView.isGestureEnabled = hasInvite
            self.moreIconView.alpha = hasInvite ? 1.0 : 0.0

            // VoiceOver: the field (tap copies the link) and "More" for its menu.
            self.fieldButton.accessibilityLabel = linkString
            self.fieldButton.accessibilityTraits = hasInvite ? .button : [.button, .notEnabled]
            self.moreButton.accessibilityLabel = environment.strings.Common_More
            self.moreButton.accessibilityTraits = hasInvite ? .button : [.button, .notEnabled]

            if !hasInvite {
                let linkShimmerNode: ShimmerEffectNode
                if let current = self.linkShimmerNode {
                    linkShimmerNode = current
                } else {
                    linkShimmerNode = ShimmerEffectNode()
                    linkShimmerNode.isUserInteractionEnabled = false
                    self.linkShimmerNode = linkShimmerNode
                    self.insertSubview(linkShimmerNode.view, aboveSubview: self.fieldBackgroundView)
                }
                let shimmerFrame = fieldFrame.insetBy(dx: 18.0, dy: 0.0)
                linkShimmerNode.frame = shimmerFrame
                linkShimmerNode.updateAbsoluteRect(CGRect(origin: CGPoint(), size: shimmerFrame.size), within: shimmerFrame.size)

                let lineDiameter: CGFloat = 12.0
                let lineWidth: CGFloat = fieldFrame.width - 100.0
                linkShimmerNode.update(
                    backgroundColor: theme.list.itemInputField.backgroundColor,
                    foregroundColor: theme.list.itemInputField.controlColor.mixedWith(theme.list.itemInputField.backgroundColor, alpha: 0.7),
                    shimmeringColor: theme.list.itemBlocksBackgroundColor.withAlphaComponent(0.4),
                    shapes: [.roundedRectLine(startPoint: CGPoint(x: floor(shimmerFrame.width / 2.0 - lineWidth / 2.0), y: 16.0 + floor((22.0 - lineDiameter) / 2.0)), width: lineWidth, diameter: lineDiameter)],
                    size: shimmerFrame.size
                )
            } else if let linkShimmerNode = self.linkShimmerNode {
                self.linkShimmerNode = nil
                linkShimmerNode.view.removeFromSuperview()
            }

            contentHeight += fieldHeight

            // The sheet's bottom item (the buttons) is laid over the end of the content.
            var callFooterHeight: CGFloat?
            if component.displayCallFooter {
                let callFooterSize = self.callFooterMeasure.update(
                    transition: .immediate,
                    component: AnyComponent(inviteLinkInviteCallFooterTextComponent(theme: theme, strings: environment.strings)),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - ResizableSheetComponent<ViewControllerComponentContainer.Environment>.bottomItemSideInset(inputHeight: 0.0) * 2.0, height: 1000.0)
                )
                callFooterHeight = callFooterSize.height
            }
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            contentHeight += 24.0
            contentHeight += InviteLinkInviteActionsComponent.height(hasManageButton: component.hasManageButton, callFooterHeight: callFooterHeight)
            contentHeight += buttonInsets.bottom

            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class InviteLinkInviteSheetComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let mode: InviteLinkInviteController.Mode
    let initialInvite: ExportedInvitation?
    let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)

    init(
        context: AccountContext,
        mode: InviteLinkInviteController.Mode,
        initialInvite: ExportedInvitation?,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)
    ) {
        self.context = context
        self.mode = mode
        self.initialInvite = initialInvite
        self.updatedPresentationData = updatedPresentationData
    }

    static func ==(lhs: InviteLinkInviteSheetComponent, rhs: InviteLinkInviteSheetComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        return true
    }

    final class View: UIView {
        private let sheet = ComponentView<(EnvironmentType, ResizableSheetComponentEnvironment)>()
        private let sheetAnimateOut = ActionSlot<Action<()>>()

        private var component: InviteLinkInviteSheetComponent?
        private weak var state: EmptyComponentState?
        private var environment: ViewControllerComponentContainer.Environment?
        private var isUpdating: Bool = false

        private var presentationData: PresentationData?
        private var presentationDataDisposable: Disposable?

        private let mainInvitePromise = ValuePromise<ExportedInvitation?>(nil)
        private var groupOrChannelInvitesContext: PeerExportedInvitationsContext?
        private var dataDisposable: Disposable?

        private var isChannel: Bool = false
        private var mainInvite: ExportedInvitation?

        override init(frame: CGRect) {
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.presentationDataDisposable?.dispose()
            self.dataDisposable?.dispose()
        }

        func animateOut(completion: @escaping () -> Void) {
            self.sheetAnimateOut.invoke(Action { _ in
                completion()
            })
        }

        private var controller: InviteLinkInviteController? {
            return self.environment?.controller() as? InviteLinkInviteController
        }

        private var currentPresentationData: PresentationData {
            if let presentationData = self.presentationData {
                return presentationData
            }
            return self.component!.updatedPresentationData.initial
        }

        private var currentUpdatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) {
            return (self.currentPresentationData, self.component!.updatedPresentationData.signal)
        }

        private func stateUpdated() {
            if !self.isUpdating {
                self.state?.updated(transition: .immediate)
            }
        }

        private func setupData(component: InviteLinkInviteSheetComponent) {
            let context = component.context

            self.presentationData = component.updatedPresentationData.initial
            self.presentationDataDisposable = (component.updatedPresentationData.signal
            |> deliverOnMainQueue).start(next: { [weak self] presentationData in
                self?.presentationData = presentationData
            })

            self.mainInvitePromise.set(component.initialInvite)

            switch component.mode {
            case let .groupOrChannel(peerId):
                self.groupOrChannelInvitesContext = context.engine.peers.peerExportedInvitations(peerId: peerId, adminId: nil, revoked: false, forceUpdate: false)

                let peerView = context.account.postbox.peerView(id: peerId)
                self.dataDisposable = (combineLatest(peerView, self.mainInvitePromise.get())
                |> deliverOnMainQueue).start(next: { [weak self] view, interactiveMainInvite in
                    guard let self else {
                        return
                    }
                    if let peer = peerViewMainPeer(view) as? TelegramChannel, case .broadcast = peer.info {
                        self.isChannel = true
                    } else {
                        self.isChannel = false
                    }

                    let mainInvite: ExportedInvitation?
                    if let invite = interactiveMainInvite {
                        mainInvite = invite
                    } else if let cachedData = view.cachedData as? CachedGroupData, let invite = cachedData.exportedInvitation {
                        mainInvite = invite
                    } else if let cachedData = view.cachedData as? CachedChannelData, let invite = cachedData.exportedInvitation {
                        mainInvite = invite
                    } else {
                        mainInvite = nil
                    }
                    self.mainInvite = mainInvite
                    self.stateUpdated()
                })
            case .groupCall:
                self.dataDisposable = (self.mainInvitePromise.get()
                |> deliverOnMainQueue).start(next: { [weak self] mainInvite in
                    guard let self else {
                        return
                    }
                    self.mainInvite = .link(link: mainInvite?.link ?? "", title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: context.account.peerId, date: 0, startDate: nil, expireDate: nil, usageLimit: nil, count: nil, requestedCount: nil, pricing: nil)
                    self.stateUpdated()
                })
            }
        }

        // MARK: - Actions

        private func mainLinkContextAction(invite: ExportedInvitation?, sourceView: UIView, gesture: ContextGesture?) {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            let context = component.context
            let mode = component.mode
            let presentationData = self.currentPresentationData
            let mainInvitePromise = self.mainInvitePromise

            var items: [ContextMenuItem] = []

            items.append(.action(ContextMenuActionItem(text: presentationData.strings.InviteLink_ContextCopy, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
            }, action: { [weak controller] _, f in
                f(.dismissWithoutContent)

                if let invite = invite {
                    UIPasteboard.general.string = invite.link

                    controller?.dismissAllTooltips()

                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.InviteLink_InviteLinkCopiedText), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                }
            })))

            items.append(.action(ContextMenuActionItem(text: presentationData.strings.InviteLink_ContextGetQRCode, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Settings/QrIcon"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.dismissWithoutContent)

                guard let self else {
                    return
                }

                if let invite {
                    if case let .groupOrChannel(peerId) = mode {
                        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                        |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                            if let peer {
                                return .single(peer)
                            } else {
                                return .never()
                            }
                        }
                        |> deliverOnMainQueue).start(next: { [weak self] peer in
                            guard let self else {
                                return
                            }
                            let isGroup: Bool
                            if case let .channel(channel) = peer, case .broadcast = channel.info {
                                isGroup = false
                            } else {
                                isGroup = true
                            }
                            let controller = QrCodeScreen(context: context, updatedPresentationData: self.currentUpdatedPresentationData, subject: .invite(invite: invite, type: isGroup ? .group : .channel))
                            self.controller?.present(controller, in: .window(.root))
                        })
                    } else if case .groupCall = mode {
                        let controller = QrCodeScreen(context: context, updatedPresentationData: self.currentUpdatedPresentationData, subject: .invite(invite: invite, type: .groupCall))
                        self.controller?.present(controller, in: .window(.root))
                    }
                }
            })))

            if case let .groupOrChannel(peerId) = mode {
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.InviteLink_ContextRevoke, textColor: .destructive, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.actionSheet.destructiveActionTextColor)
                }, action: { [weak self] _, f in
                    f(.dismissWithoutContent)

                    guard let self else {
                        return
                    }

                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                        if let peer {
                            return .single(peer)
                        } else {
                            return .never()
                        }
                    }
                    |> deliverOnMainQueue).start(next: { [weak self] peer in
                        let isGroup: Bool
                        if case let .channel(channel) = peer, case .broadcast = channel.info {
                            isGroup = false
                        } else {
                            isGroup = true
                        }
                        let controller = ActionSheetController(presentationData: presentationData)
                        let dismissAction: () -> Void = { [weak controller] in
                            controller?.dismissAnimated()
                        }
                        controller.setItemGroups([
                            ActionSheetItemGroup(items: [
                                ActionSheetTextItem(title: isGroup ? presentationData.strings.GroupInfo_InviteLink_RevokeAlert_Text : presentationData.strings.ChannelInfo_InviteLink_RevokeAlert_Text),
                                ActionSheetButtonItem(title: presentationData.strings.GroupInfo_InviteLink_RevokeLink, color: .destructive, action: {
                                    dismissAction()

                                    if let inviteLink = invite?.link {
                                        let _ = (context.engine.peers.revokePeerExportedInvitation(peerId: peerId, link: inviteLink) |> deliverOnMainQueue).start(next: { result in
                                            if let result = result, case let .replace(_, invite) = result {
                                                mainInvitePromise.set(invite)
                                            }
                                        })

                                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                        self?.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkRevoked(text: presentationData.strings.InviteLink_InviteLinkRevoked), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                                    }
                                })
                            ]),
                            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { dismissAction() })])
                        ])
                        self?.controller?.present(controller, in: .window(.root))
                    })
                })))
            } else if case let .groupCall(groupCall) = mode, groupCall.canRevoke {
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.InviteLink_ContextRevoke, textColor: .destructive, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.actionSheet.destructiveActionTextColor)
                }, action: { [weak self] _, f in
                    f(.dismissWithoutContent)

                    guard let self else {
                        return
                    }

                    let controller = ActionSheetController(presentationData: presentationData)
                    let dismissAction: () -> Void = { [weak controller] in
                        controller?.dismissAnimated()
                    }
                    controller.setItemGroups([
                        ActionSheetItemGroup(items: [
                            ActionSheetTextItem(title: presentationData.strings.GroupCall_RevokeLinkText),
                            ActionSheetButtonItem(title: presentationData.strings.GroupInfo_InviteLink_RevokeLink, color: .destructive, action: { [weak self] in
                                dismissAction()

                                guard let self else {
                                    return
                                }

                                if let inviteLink = invite?.link {
                                    let _ = (context.engine.calls.revokeConferenceInviteLink(reference: .id(id: groupCall.callId, accessHash: groupCall.accessHash), link: inviteLink) |> deliverOnMainQueue).start(next: { result in
                                        mainInvitePromise.set(.link(link: result.listenerLink, title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: context.account.peerId, date: 0, startDate: nil, expireDate: nil, usageLimit: nil, count: nil, requestedCount: nil, pricing: nil))
                                    })

                                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                    self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkRevoked(text: presentationData.strings.InviteLink_InviteLinkRevoked), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                                }
                            })
                        ]),
                        ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { dismissAction() })])
                    ])
                    self.controller?.present(controller, in: .window(.root))
                })))
            }

            let contextController = makeContextController(presentationData: presentationData, source: .reference(InviteLinkInviteContextReferenceContentSource(controller: controller, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            controller.presentInGlobalOverlay(contextController)
        }

        private func copyLink(invite: ExportedInvitation) {
            UIPasteboard.general.string = invite.link

            guard let component = self.component, let controller = self.controller else {
                return
            }
            controller.dismissAllTooltips()

            if let completed = controller.completed {
                controller.dismiss()
                completed(.linkCopied)
            } else {
                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                controller.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.InviteLink_InviteLinkCopiedText), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
            }
        }

        private func shareLink(invite: ExportedInvitation) {
            guard let component = self.component, let inviteLink = invite.link else {
                return
            }
            let context = component.context
            let shareController = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .url(inviteLink), updatedPresentationData: self.currentUpdatedPresentationData, actionCompleted: { [weak self] in
                if let self {
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                }
            }, completed: { [weak self] peerIds in
                if self != nil {
                    let _ = (context.engine.data.get(
                        EngineDataList(
                            peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)
                        )
                    )
                    |> deliverOnMainQueue).start(next: { [weak self] peerList in
                        guard let self else {
                            return
                        }
                        let peers = peerList.compactMap { $0 }
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }

                        let text: String
                        var savedMessages = false
                        if peerIds.count == 1, let peerId = peerIds.first, peerId == context.account.peerId {
                            text = presentationData.strings.InviteLink_InviteLinkForwardTooltip_SavedMessages_One
                            savedMessages = true
                        } else {
                            if peers.count == 1, let peer = peers.first {
                                let peerName = peer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                text = presentationData.strings.InviteLink_InviteLinkForwardTooltip_Chat_One(peerName).string
                            } else if peers.count == 2, let firstPeer = peers.first, let secondPeer = peers.last {
                                let firstPeerName = firstPeer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : firstPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                let secondPeerName = secondPeer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : secondPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                text = presentationData.strings.InviteLink_InviteLinkForwardTooltip_TwoChats_One(firstPeerName, secondPeerName).string
                            } else if let peer = peers.first {
                                let peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                text = presentationData.strings.InviteLink_InviteLinkForwardTooltip_ManyChats_One(peerName, "\(peers.count - 1)").string
                            } else {
                                text = ""
                            }
                        }

                        self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: savedMessages, text: text), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] action in
                            if savedMessages, self != nil, action == .info {
                                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                                |> deliverOnMainQueue).start(next: { [weak self] peer in
                                    guard let self, let peer else {
                                        return
                                    }
                                    guard let navigationController = self.controller?.navigationController as? NavigationController else {
                                        return
                                    }
                                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), forceOpenChat: true))
                                })
                            }
                            return false
                        }), in: .window(.root))

                        self.controller?.dismiss()
                    })
                }
            }))
            self.controller?.present(shareController, in: .window(.root))
        }

        private func manageLinks() {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            if case let .groupOrChannel(peerId) = component.mode {
                let listController = inviteLinkListController(context: component.context, updatedPresentationData: self.currentUpdatedPresentationData, peerId: peerId, admin: nil)
                controller.parentNavigationController?.pushViewController(listController)
                controller.dismiss()
            }
        }

        private func openCall() {
            guard let controller = self.controller else {
                return
            }
            controller.completed?(.openCall)
            controller.dismiss()
        }

        // MARK: - Layout

        func update(component: InviteLinkInviteSheetComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }

            let environment = environment[ViewControllerComponentContainer.Environment.self].value

            let isFirstUpdate = self.component == nil
            self.component = component
            self.state = state
            self.environment = environment

            if isFirstUpdate {
                self.setupData(component: component)
            }

            let theme = environment.theme
            let strings = environment.strings
            let backgroundColor = theme.list.modalPlainBackgroundColor
            let invite = self.mainInvite

            let title: String
            let text: String
            let separateButtons: Bool
            let manageTitle: String?
            let displayCallFooter: Bool
            switch component.mode {
            case .groupOrChannel:
                title = strings.InviteLink_InviteLink
                text = self.isChannel ? strings.InviteLink_CreatePrivateLinkHelpChannel : strings.InviteLink_CreatePrivateLinkHelp
                separateButtons = false
                manageTitle = strings.InviteLink_Manage
                displayCallFooter = false
            case let .groupCall(groupCall):
                title = strings.InviteLink_CallLinkTitle
                text = strings.InviteLink_GroupCallLinkHelp
                separateButtons = true
                manageTitle = nil
                displayCallFooter = groupCall.isRecentlyCreated
            }

            var effectiveSeparateButtons = separateButtons
            let shareTitle: String
            if let invite, invitationAvailability(invite).isZero {
                effectiveSeparateButtons = false
                shareTitle = strings.InviteLink_ReactivateLink
            } else {
                shareTitle = effectiveSeparateButtons ? strings.InviteLink_ShareShort : strings.InviteLink_Share
            }

            let baseFontSize = self.currentPresentationData.listsFontSize.itemListBaseFontSize

            let sheetSize = self.sheet.update(
                transition: transition,
                component: AnyComponent(ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(InviteLinkInviteContentComponent(
                        title: title,
                        text: text,
                        invite: invite,
                        baseFontSize: baseFontSize,
                        hasManageButton: manageTitle != nil,
                        displayCallFooter: displayCallFooter,
                        copyLink: { [weak self] in
                            guard let self, let invite = self.mainInvite else {
                                return
                            }
                            self.copyLink(invite: invite)
                        },
                        contextAction: { [weak self] sourceView, gesture in
                            guard let self else {
                                return
                            }
                            self.mainLinkContextAction(invite: self.mainInvite, sourceView: sourceView, gesture: gesture)
                        }
                    )),
                    titleItem: nil,
                    leftItem: AnyComponent(
                        GlassBarButtonComponent(
                            size: CGSize(width: 44.0, height: 44.0),
                            backgroundColor: nil,
                            isDark: theme.overallDarkAppearance,
                            state: .glass,
                            component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                                BundleIconComponent(
                                    name: "Navigation/Close",
                                    tintColor: theme.chat.inputPanel.panelControlColor
                                )
                            )),
                            action: { [weak self] _ in
                                self?.environment?.controller()?.dismiss()
                            }
                        )
                    ),
                    rightItem: nil,
                    bottomItem: AnyComponent(InviteLinkInviteActionsComponent(
                        theme: theme,
                        strings: strings,
                        separateButtons: effectiveSeparateButtons,
                        shareTitle: shareTitle,
                        isEnabled: invite != nil,
                        manageTitle: manageTitle,
                        displayCallFooter: displayCallFooter,
                        copyAction: { [weak self] in
                            guard let self, let invite = self.mainInvite else {
                                return
                            }
                            self.copyLink(invite: invite)
                        },
                        shareAction: { [weak self] in
                            guard let self, let invite = self.mainInvite else {
                                return
                            }
                            self.shareLink(invite: invite)
                        },
                        manageAction: { [weak self] in
                            self?.manageLinks()
                        },
                        openCallAction: { [weak self] in
                            self?.openCall()
                        }
                    )),
                    backgroundColor: .color(backgroundColor),
                    isFullscreen: false,
                    animateOut: self.sheetAnimateOut
                )),
                environment: {
                    environment
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environment.statusBarHeight,
                        safeInsets: environment.safeInsets,
                        inputHeight: environment.inputHeight,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        screenSize: availableSize,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { [weak self] animated in
                            guard let controller = self?.environment?.controller() as? InviteLinkInviteController else {
                                return
                            }
                            if animated {
                                controller.dismiss()
                            } else {
                                controller.dismissWithoutAnimation()
                            }
                        }
                    )
                },
                containerSize: availableSize
            )
            if let sheetView = self.sheet.view {
                if sheetView.superview == nil {
                    self.addSubview(sheetView)
                }
                transition.setFrame(view: sheetView, frame: CGRect(origin: CGPoint(), size: sheetSize))
            }

            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public final class InviteLinkInviteController: ViewControllerComponentContainer {
    public enum Mode {
        public struct GroupCall {
            public let callId: Int64
            public let accessHash: Int64
            public let isRecentlyCreated: Bool
            public let canRevoke: Bool

            public init(callId: Int64, accessHash: Int64, isRecentlyCreated: Bool, canRevoke: Bool) {
                self.callId = callId
                self.accessHash = accessHash
                self.isRecentlyCreated = isRecentlyCreated
                self.canRevoke = canRevoke
            }
        }

        case groupOrChannel(peerId: EnginePeer.Id)
        case groupCall(GroupCall)
    }

    public enum CompletionResult {
        case linkCopied
        case openCall
    }

    private let context: AccountContext
    fileprivate weak var parentNavigationController: NavigationController?
    fileprivate let completed: ((CompletionResult?) -> Void)?

    private var isDismissed: Bool = false

    public init(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil, mode: Mode, initialInvite: ExportedInvitation?, parentNavigationController: NavigationController?, completed: ((CompletionResult?) -> Void)? = nil) {
        self.context = context
        self.parentNavigationController = parentNavigationController
        self.completed = completed

        let effectiveUpdatedPresentationData = updatedPresentationData ?? (initial: context.sharedContext.currentPresentationData.with { $0 }, signal: context.sharedContext.presentationData)

        super.init(context: context, component: InviteLinkInviteSheetComponent(
            context: context,
            mode: mode,
            initialInvite: initialInvite,
            updatedPresentationData: effectiveUpdatedPresentationData
        ), navigationBarAppearance: .none, theme: .default, updatedPresentationData: effectiveUpdatedPresentationData)

        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func viewDidLoad() {
        super.viewDidLoad()

        self.view.disablesInteractiveTransitionGestureRecognizer = true
        self.view.disablesInteractiveModalDismiss = true
    }

    /// After the sheet has already animated itself out (an interactive dismissal).
    fileprivate func dismissWithoutAnimation() {
        if !self.isDismissed {
            self.isDismissed = true
            self.dismissAllTooltips()
            self.dismiss(animated: false)
        }
    }

    override public func dismiss(completion: (() -> Void)? = nil) {
        if !self.isDismissed {
            self.isDismissed = true

            self.dismissAllTooltips()

            if let componentView = self.node.hostView.componentView as? InviteLinkInviteSheetComponent.View {
                componentView.animateOut(completion: { [weak self] in
                    completion?()
                    self?.dismiss(animated: false)
                })
            } else {
                self.dismiss(animated: false)
                completion?()
            }
        }
    }

    fileprivate func dismissAllTooltips() {
        self.window?.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitAction()
            }
        })
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitAction()
            }
            return true
        })
    }
}

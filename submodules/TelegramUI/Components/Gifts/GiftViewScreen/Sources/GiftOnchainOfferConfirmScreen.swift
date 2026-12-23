import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import ComponentFlow
import AccountContext
import ViewControllerComponent
import MultilineTextComponent
import BalancedTextComponent
import ButtonComponent
import Markdown
import TelegramStringFormatting
import TableComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import BundleIconComponent
import GiftItemComponent

/// The "Confirm Sale" / "Confirm Offer" sheet of a direct on-chain gift offer: the gift, a title and a text, a table,
/// an optional note and the network fee, with a secondary and a primary button side by side.
final class GiftOnchainOfferConfirmScreen: ViewControllerComponentContainer {
    struct Content {
        var tableItems: [TableComponent.Item]
        /// Markdown, under the table.
        var note: String?
        var networkFee: Int64?
        var isActionEnabled: Bool
    }

    private let progressPromise: ValuePromise<Bool>
    private var didCallDismissed = false
    var dismissed: (() -> Void)?

    init(
        context: AccountContext,
        gift: StarGift.UniqueGift,
        title: String,
        text: String,
        content: Signal<Content, NoError>,
        secondaryTitle: String,
        actionTitle: String,
        secondaryAction: @escaping () -> Void,
        action: @escaping () -> Void
    ) {
        let progressPromise = ValuePromise<Bool>(false)
        self.progressPromise = progressPromise
        let progress = progressPromise.get()
        super.init(context: context, component: GiftOnchainOfferConfirmSheetComponent(
            context: context,
            gift: gift,
            title: title,
            text: text,
            content: content,
            progress: progress,
            secondaryTitle: secondaryTitle,
            actionTitle: actionTitle,
            secondaryAction: secondaryAction,
            action: action
        ), navigationBarAppearance: .none, theme: .default)

        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setInProgress(_ value: Bool) {
        self.progressPromise.set(value)
    }

    override func dismiss(completion: (() -> Void)? = nil) {
        if !self.didCallDismissed {
            self.didCallDismissed = true
            self.dismissed?()
        }
        super.dismiss(completion: completion)
    }

    /// Dismisses with the sheet's own animation.
    func dismissAnimated() {
        if let view = self.node.hostView.findTaggedView(tag: ResizableSheetComponent<ViewControllerComponentContainer.Environment>.View.Tag()) as? ResizableSheetComponent<ViewControllerComponentContainer.Environment>.View {
            view.dismissAnimated()
        } else {
            self.dismiss(completion: nil)
        }
    }
}

private final class GiftOnchainOfferConfirmContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let gift: StarGift.UniqueGift
    let title: String
    let text: String
    let content: GiftOnchainOfferConfirmScreen.Content?
    let contentRevision: Int

    init(context: AccountContext, gift: StarGift.UniqueGift, title: String, text: String, content: GiftOnchainOfferConfirmScreen.Content?, contentRevision: Int) {
        self.context = context
        self.gift = gift
        self.title = title
        self.text = text
        self.content = content
        self.contentRevision = contentRevision
    }

    static func ==(lhs: GiftOnchainOfferConfirmContentComponent, rhs: GiftOnchainOfferConfirmContentComponent) -> Bool {
        return lhs.gift == rhs.gift && lhs.title == rhs.title && lhs.text == rhs.text && lhs.contentRevision == rhs.contentRevision
    }

    final class View: UIView {
        private let icon = ComponentView<Empty>()
        private let title = ComponentView<Empty>()
        private let text = ComponentView<Empty>()
        private let table = ComponentView<Empty>()
        private let note = ComponentView<Empty>()
        private let fee = ComponentView<Empty>()

        func update(component: GiftOnchainOfferConfirmContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let environment = environment[EnvironmentType.self].value
            let theme = environment.theme

            // iPhone Duo: content keeps to the band between the side insets; equal insets give the plain layout.
            let leftInset = environment.safeInsets.left
            let rightInset = environment.safeInsets.right
            let bandWidth = max(1.0, availableSize.width - leftInset - rightInset)
            let centerX = leftInset + bandWidth / 2.0
            let sideInset: CGFloat = 16.0
            let textWidth = max(1.0, bandWidth - 32.0 * 2.0)

            var contentHeight: CGFloat = 32.0

            var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
            for attribute in component.gift.attributes {
                if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                    ribbonColor = .custom(outerColor, innerColor)
                    break
                }
            }
            let iconSize = CGSize(width: 116.0, height: 116.0)
            let _ = self.icon.update(
                transition: .immediate,
                component: AnyComponent(GiftItemComponent(
                    context: component.context,
                    theme: theme,
                    strings: environment.strings,
                    peer: nil,
                    subject: .uniqueGift(gift: component.gift, price: nil),
                    ribbon: GiftItemComponent.Ribbon(text: "#\(formatCollectibleNumber(component.gift.number, dateTimeFormat: environment.dateTimeFormat))", font: .monospaced, color: ribbonColor),
                    mode: .thumbnail
                )),
                environment: {},
                containerSize: iconSize
            )
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    self.addSubview(iconView)
                }
                transition.setFrame(view: iconView, frame: CGRect(origin: CGPoint(x: floor(centerX - iconSize.width / 2.0), y: contentHeight), size: iconSize))
            }
            contentHeight += iconSize.height + 18.0

            let titleSize = self.title.update(
                transition: .immediate,
                // Not balanced: balancing narrows the lines as long as their count holds, which splits a long word in two
                // ("Подтверждени / е предложения") once the width drops below it.
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(NSAttributedString(string: component.title, font: Font.bold(24.0), textColor: theme.list.itemPrimaryTextColor)),
                    balanced: false,
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: .greatestFiniteMagnitude)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: floor(centerX - titleSize.width / 2.0), y: contentHeight), size: titleSize))
            }
            contentHeight += titleSize.height + 10.0

            let markdownAttributes: (CGFloat, UIColor) -> MarkdownAttributes = { size, color in
                return MarkdownAttributes(
                    body: MarkdownAttributeSet(font: Font.regular(size), textColor: color),
                    bold: MarkdownAttributeSet(font: Font.semibold(size), textColor: color),
                    link: MarkdownAttributeSet(font: Font.regular(size), textColor: color),
                    linkAttribute: { _ in return nil }
                )
            }
            let textSize = self.text.update(
                transition: .immediate,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(parseMarkdownIntoAttributedString(component.text, attributes: markdownAttributes(17.0, theme.list.itemPrimaryTextColor), textAlignment: .center)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.1
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: .greatestFiniteMagnitude)
            )
            if let textView = self.text.view {
                if textView.superview == nil {
                    self.addSubview(textView)
                }
                transition.setFrame(view: textView, frame: CGRect(origin: CGPoint(x: floor(centerX - textSize.width / 2.0), y: contentHeight), size: textSize))
            }
            contentHeight += textSize.height + 24.0

            if let content = component.content {
                let tableSize = self.table.update(
                    transition: transition,
                    component: AnyComponent(TableComponent(
                        theme: theme,
                        items: content.tableItems
                    )),
                    environment: {},
                    containerSize: CGSize(width: bandWidth - sideInset * 2.0, height: .greatestFiniteMagnitude)
                )
                if let tableView = self.table.view {
                    let tableFrame = CGRect(origin: CGPoint(x: leftInset + sideInset, y: contentHeight), size: tableSize)
                    if tableView.superview == nil {
                        self.addSubview(tableView)
                        tableView.frame = tableFrame
                    } else {
                        transition.setFrame(view: tableView, frame: tableFrame)
                    }
                }
                contentHeight += tableSize.height

                if let note = content.note {
                    contentHeight += 16.0
                    let noteSize = self.note.update(
                        transition: .immediate,
                        component: AnyComponent(BalancedTextComponent(
                            text: .plain(parseMarkdownIntoAttributedString(note, attributes: markdownAttributes(15.0, theme.list.itemPrimaryTextColor), textAlignment: .center)),
                            horizontalAlignment: .center,
                            maximumNumberOfLines: 0,
                            lineSpacing: 0.1
                        )),
                        environment: {},
                        containerSize: CGSize(width: bandWidth - sideInset * 2.0, height: .greatestFiniteMagnitude)
                    )
                    if let noteView = self.note.view {
                        let noteFrame = CGRect(origin: CGPoint(x: floor(centerX - noteSize.width / 2.0), y: contentHeight), size: noteSize)
                        if noteView.superview == nil || noteView.isHidden {
                            // Appears once the operation is prepared: in place, fading in, not flying in from the origin.
                            if noteView.superview == nil {
                                self.addSubview(noteView)
                            }
                            noteView.isHidden = false
                            noteView.frame = noteFrame
                            if !transition.animation.isImmediate {
                                noteView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                            }
                        } else {
                            transition.setFrame(view: noteView, frame: noteFrame)
                        }
                    }
                    contentHeight += noteSize.height
                } else {
                    self.note.view?.isHidden = true
                }

                if let networkFee = content.networkFee {
                    contentHeight += 16.0
                    let feeText = environment.strings.Wallet_Send_NetworkFee + " " + formatTonAmountText(networkFee, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: 5, formatString: environment.strings.Currency_Grams)
                    let feeSize = self.fee.update(
                        transition: .immediate,
                        component: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: feeText, font: Font.regular(15.0), textColor: theme.list.itemSecondaryTextColor)),
                            horizontalAlignment: .center,
                            maximumNumberOfLines: 0
                        )),
                        environment: {},
                        containerSize: CGSize(width: bandWidth - sideInset * 2.0, height: .greatestFiniteMagnitude)
                    )
                    if let feeView = self.fee.view {
                        let feeFrame = CGRect(origin: CGPoint(x: floor(centerX - feeSize.width / 2.0), y: contentHeight), size: feeSize)
                        if feeView.superview == nil || feeView.isHidden {
                            // Appears once the operation is prepared: in place, fading in, not flying in from the origin.
                            if feeView.superview == nil {
                                self.addSubview(feeView)
                            }
                            feeView.isHidden = false
                            feeView.frame = feeFrame
                            if !transition.animation.isImmediate {
                                feeView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                            }
                        } else {
                            transition.setFrame(view: feeView, frame: feeFrame)
                        }
                    }
                    contentHeight += feeSize.height
                } else {
                    self.fee.view?.isHidden = true
                }
            }

            contentHeight += 24.0
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            contentHeight += 52.0 + buttonInsets.bottom

            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The two buttons side by side: the secondary one (Cancel, Decline) and the primary one (Sell, Confirm).
private final class GiftOnchainOfferConfirmActionsComponent: Component {
    let theme: PresentationTheme
    let secondaryTitle: String
    let actionTitle: String
    let isActionEnabled: Bool
    let isInProgress: Bool
    let secondaryAction: () -> Void
    let action: () -> Void

    init(theme: PresentationTheme, secondaryTitle: String, actionTitle: String, isActionEnabled: Bool, isInProgress: Bool, secondaryAction: @escaping () -> Void, action: @escaping () -> Void) {
        self.theme = theme
        self.secondaryTitle = secondaryTitle
        self.actionTitle = actionTitle
        self.isActionEnabled = isActionEnabled
        self.isInProgress = isInProgress
        self.secondaryAction = secondaryAction
        self.action = action
    }

    static func ==(lhs: GiftOnchainOfferConfirmActionsComponent, rhs: GiftOnchainOfferConfirmActionsComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.secondaryTitle == rhs.secondaryTitle && lhs.actionTitle == rhs.actionTitle && lhs.isActionEnabled == rhs.isActionEnabled && lhs.isInProgress == rhs.isInProgress
    }

    final class View: UIView {
        private let secondaryButton = ComponentView<Empty>()
        private let actionButton = ComponentView<Empty>()

        func update(component: GiftOnchainOfferConfirmActionsComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let spacing: CGFloat = 10.0
            let height = min(52.0, availableSize.height)
            let secondaryWidth = floorToScreenPixels((availableSize.width - spacing) / 2.0)
            let actionWidth = availableSize.width - spacing - secondaryWidth

            let secondarySize = self.secondaryButton.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: component.theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.1),
                        foreground: component.theme.list.itemPrimaryTextColor,
                        pressedColor: component.theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.16),
                        cornerRadius: 26.0
                    ),
                    content: AnyComponentWithIdentity(id: "secondary", component: AnyComponent(Text(text: component.secondaryTitle, font: Font.semibold(17.0), color: component.theme.list.itemPrimaryTextColor))),
                    isEnabled: !component.isInProgress,
                    action: { [weak self] in
                        self?.component?.secondaryAction()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: secondaryWidth, height: height)
            )
            if let view = self.secondaryButton.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: CGRect(origin: .zero, size: secondarySize))
            }

            let actionSize = self.actionButton.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: component.theme.list.itemCheckColors.fillColor,
                        foreground: component.theme.list.itemCheckColors.foregroundColor,
                        pressedColor: component.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9),
                        cornerRadius: 26.0
                    ),
                    content: AnyComponentWithIdentity(id: "action", component: AnyComponent(Text(text: component.actionTitle, font: Font.semibold(17.0), color: component.theme.list.itemCheckColors.foregroundColor))),
                    isEnabled: component.isActionEnabled && !component.isInProgress,
                    displaysProgress: component.isInProgress,
                    action: { [weak self] in
                        self?.component?.action()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: actionWidth, height: height)
            )
            if let view = self.actionButton.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: secondaryWidth + spacing, y: 0.0), size: actionSize))
            }

            self.component = component
            return CGSize(width: availableSize.width, height: height)
        }

        private var component: GiftOnchainOfferConfirmActionsComponent?
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

private final class GiftOnchainOfferConfirmSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let gift: StarGift.UniqueGift
    let title: String
    let text: String
    let content: Signal<GiftOnchainOfferConfirmScreen.Content, NoError>
    let progress: Signal<Bool, NoError>
    let secondaryTitle: String
    let actionTitle: String
    let secondaryAction: () -> Void
    let action: () -> Void

    init(context: AccountContext, gift: StarGift.UniqueGift, title: String, text: String, content: Signal<GiftOnchainOfferConfirmScreen.Content, NoError>, progress: Signal<Bool, NoError>, secondaryTitle: String, actionTitle: String, secondaryAction: @escaping () -> Void, action: @escaping () -> Void) {
        self.context = context
        self.gift = gift
        self.title = title
        self.text = text
        self.content = content
        self.progress = progress
        self.secondaryTitle = secondaryTitle
        self.actionTitle = actionTitle
        self.secondaryAction = secondaryAction
        self.action = action
    }

    static func ==(lhs: GiftOnchainOfferConfirmSheetComponent, rhs: GiftOnchainOfferConfirmSheetComponent) -> Bool {
        return lhs.context === rhs.context && lhs.gift == rhs.gift && lhs.title == rhs.title && lhs.text == rhs.text
    }

    final class State: ComponentState {
        var content: GiftOnchainOfferConfirmScreen.Content?
        var contentRevision: Int = 0
        var isInProgress = false
        private var disposables = DisposableSet()

        init(content: Signal<GiftOnchainOfferConfirmScreen.Content, NoError>, progress: Signal<Bool, NoError>) {
            super.init()

            self.disposables.add((content
            |> deliverOnMainQueue).startStrict(next: { [weak self] content in
                guard let self else {
                    return
                }
                self.content = content
                self.contentRevision += 1
                self.updated(transition: .easeInOut(duration: 0.25))
            }))
            self.disposables.add((progress
            |> deliverOnMainQueue).startStrict(next: { [weak self] value in
                guard let self, self.isInProgress != value else {
                    return
                }
                self.isInProgress = value
                self.updated(transition: .easeInOut(duration: 0.2))
            }))
        }

        deinit {
            self.disposables.dispose()
        }
    }

    func makeState() -> State {
        return State(content: self.content, progress: self.progress)
    }

    static var body: Body {
        let sheet = Child(ResizableSheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)

        return { context in
            let component = context.component
            let state = context.state
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller
            let theme = environment.theme

            let dismiss: (Bool) -> Void = { animated in
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }

            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(GiftOnchainOfferConfirmContentComponent(
                        context: component.context,
                        gift: component.gift,
                        title: component.title,
                        text: component.text,
                        content: state.content,
                        contentRevision: state.contentRevision
                    )),
                    titleItem: nil,
                    leftItem: AnyComponent(GlassBarButtonComponent(
                        size: CGSize(width: 44.0, height: 44.0),
                        backgroundColor: nil,
                        isDark: theme.overallDarkAppearance,
                        state: .glass,
                        component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(
                            name: "Navigation/Close",
                            tintColor: theme.chat.inputPanel.panelControlColor
                        ))),
                        action: { _ in
                            if !state.isInProgress {
                                dismiss(true)
                            }
                        }
                    )),
                    rightItem: nil,
                    hasTopEdgeEffect: false,
                    bottomItem: AnyComponent(GiftOnchainOfferConfirmActionsComponent(
                        theme: theme,
                        secondaryTitle: component.secondaryTitle,
                        actionTitle: component.actionTitle,
                        isActionEnabled: state.content?.isActionEnabled ?? false,
                        isInProgress: state.isInProgress,
                        secondaryAction: {
                            component.secondaryAction()
                        },
                        action: {
                            component.action()
                        }
                    )),
                    backgroundColor: .color(theme.list.modalPlainBackgroundColor),
                    isFullscreen: false,
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environment.statusBarHeight,
                        safeInsets: environment.safeInsets,
                        inputHeight: 0.0,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        screenSize: context.availableSize,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            if !state.isInProgress {
                                dismiss(animated)
                            }
                        }
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )

            return context.availableSize
        }
    }
}

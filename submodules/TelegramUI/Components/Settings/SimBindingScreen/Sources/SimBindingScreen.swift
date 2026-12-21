import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ViewControllerComponent
import MultilineTextComponent
import BalancedTextComponent
import ButtonComponent
import PhoneNumberFormat
import SimBindingModel
import SimBindingCore

/// The frozen screen's content: a SIM card, where to confirm it, Verify SIM Card or Make This iPhone the Main Device where
/// this iPhone can (Part 3, J), and the three ways out (Devices, Switch Account, Log Out). Nothing of the account's own
/// content: no avatar, no chats, no counters.
final class SimBindingScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let openVerification: () -> Void
    let openDevices: () -> Void
    let switchAccount: () -> Void
    let logOut: () -> Void

    init(
        context: AccountContext,
        openVerification: @escaping () -> Void,
        openDevices: @escaping () -> Void,
        switchAccount: @escaping () -> Void,
        logOut: @escaping () -> Void
    ) {
        self.context = context
        self.openVerification = openVerification
        self.openDevices = openDevices
        self.switchAccount = switchAccount
        self.logOut = logOut
    }

    static func ==(lhs: SimBindingScreenComponent, rhs: SimBindingScreenComponent) -> Bool {
        return lhs.context === rhs.context
    }

    /// What the texts depend on besides the language.
    private struct Content: Equatable {
        var phoneNumber: String
        var bound: Bool
        var primary: Bool
        var mainDeviceName: String?
        var uiEnabled: Bool
    }

    final class View: UIView {
        private let scrollView: UIScrollView
        private let icon = ComponentView<Empty>()
        private let title = ComponentView<Empty>()
        private let text = ComponentView<Empty>()
        private let footer = ComponentView<Empty>()
        private let verifyButton = ComponentView<Empty>()
        private let devicesButton = ComponentView<Empty>()
        private let switchAccountButton = ComponentView<Empty>()
        private let logOutButton = ComponentView<Empty>()
        #if DEBUG
        private let stopSimulatingButton = ComponentView<Empty>()
        #endif

        private let canConfirmHere: Bool
        private let iconImage: UIImage?

        private var component: SimBindingScreenComponent?
        private weak var state: EmptyComponentState?
        private var content: Content?
        private var hasOtherAccounts = false
        /// While `update` runs: a value that arrives meanwhile (the account list answers at once, during the first update)
        /// is only stored, since that update reads it; asking for another update from inside one traps the host.
        private var isUpdating = false
        private var activeSessionsContext: ActiveSessionsContext?
        private let disposables = DisposableSet()

        override init(frame: CGRect) {
            self.canConfirmHere = simBindingCanConfirm()
            self.iconImage = UIImage(systemName: "simcard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 64.0, weight: .regular))?.withRenderingMode(.alwaysTemplate)

            self.scrollView = UIScrollView()
            self.scrollView.showsVerticalScrollIndicator = false
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.contentInsetAdjustmentBehavior = .never
            self.scrollView.alwaysBounceVertical = false

            super.init(frame: frame)

            self.addSubview(self.scrollView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.disposables.dispose()
        }

        /// The account's number, its state and the main device's name (Active Sessions, asked once; the text names no
        /// device until it answers), and whether other accounts are logged in.
        private func loadContent(context: AccountContext) {
            let activeSessionsContext = context.engine.privacy.activeSessions()
            self.activeSessionsContext = activeSessionsContext
            let mainDeviceName: Signal<String?, NoError> = activeSessionsContext.state
            |> map { state -> String? in
                return state.sessions.first(where: { $0.flags.contains(.simBindPrimary) })?.deviceModel
            }
            |> distinctUntilChanged
            let phoneNumber: Signal<String, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> map { peer -> String in
                guard case let .user(user) = peer, let phone = user.phone, !phone.isEmpty else {
                    return ""
                }
                // The number keeps to one line.
                return formatPhoneNumber(context: context, number: phone).replacingOccurrences(of: " ", with: "\u{00A0}")
            }
            |> distinctUntilChanged

            let uiEnabled: Signal<Bool, NoError> = context.engine.accountData.simBindSwitches()
            |> map { $0.uiEnabled }
            |> distinctUntilChanged

            self.disposables.add((combineLatest(queue: .mainQueue(), context.engine.accountData.simBindState(), phoneNumber, mainDeviceName, uiEnabled)
            |> deliverOnMainQueue).startStrict(next: { [weak self] state, phoneNumber, mainDeviceName, uiEnabled in
                guard let self else {
                    return
                }
                self.content = Content(phoneNumber: phoneNumber, bound: state?.bound ?? false, primary: state?.primary ?? false, mainDeviceName: mainDeviceName, uiEnabled: uiEnabled)
                if !self.isUpdating {
                    self.state?.updated(transition: .immediate)
                }
            }))

            let accountId = context.account.id
            self.disposables.add((context.sharedContext.activeAccountsWithInfo
            |> map { accounts -> Bool in
                return accounts.accounts.contains(where: { $0.account.id != accountId })
            }
            |> distinctUntilChanged
            |> deliverOnMainQueue).startStrict(next: { [weak self] hasOtherAccounts in
                guard let self else {
                    return
                }
                self.hasOtherAccounts = hasOtherAccounts
                if !self.isUpdating {
                    self.state?.updated(transition: .immediate)
                }
            }))
        }

        func update(component: SimBindingScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }

            let environment = environment[EnvironmentType.self].value
            let isFirstUpdate = self.component == nil
            self.component = component
            self.state = state
            if isFirstUpdate {
                self.loadContent(context: component.context)
            }

            let theme = environment.theme
            let texts = SimBindingTexts(strings: environment.strings)
            self.backgroundColor = theme.list.plainBackgroundColor

            // The buttons span the bottom edge's strip; the text keeps to the band (iPhone Duo; root guide).
            let buttonHeight: CGFloat = 52.0
            let buttonSpacing: CGFloat = 8.0
            let buttonEdgeInsets = bottomEdgeSideInsets(safeInsets: environment.safeInsets, reservedCorners: environment.reservedCorners)
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: buttonHeight, sideInset: 30.0)
            let buttonAreaWidth = availableSize.width - buttonEdgeInsets.left - buttonEdgeInsets.right
            let buttonWidth = min(420.0, buttonAreaWidth - buttonInsets.left - buttonInsets.right)
            let buttonX = buttonEdgeInsets.left + floor((buttonAreaWidth - buttonWidth) / 2.0)

            let currentVariant = self.content.flatMap { content in
                simBindingVariant(bound: content.bound, primary: content.primary, canConfirmHere: self.canConfirmHere, mainDeviceName: content.mainDeviceName)
            }
            let frozenButton = currentVariant.flatMap { variant in
                simBindingFrozenButton(variant: variant, uiEnabled: self.content?.uiEnabled ?? false, canConfirm: self.canConfirmHere)
            }

            var buttons: [(view: ComponentView<Empty>, title: String, style: ButtonStyle, action: () -> Void)] = []
            if let frozenButton {
                let title: String
                switch frozenButton {
                case .verify:
                    title = texts.string(.actionVerifySimCard)
                case .makeMainDevice:
                    title = texts.string(.actionMakeMainDevice)
                }
                buttons.append((self.verifyButton, title, .filled, { [weak self] in
                    self?.component?.openVerification()
                }))
            } else if let view = self.verifyButton.view {
                view.removeFromSuperview()
            }
            buttons.append((self.devicesButton, texts.string(.devices), frozenButton == nil ? .filled : .tinted, { [weak self] in
                self?.component?.openDevices()
            }))
            if self.hasOtherAccounts {
                buttons.append((self.switchAccountButton, texts.string(.switchAccount), .tinted, { [weak self] in
                    self?.component?.switchAccount()
                }))
            } else if let view = self.switchAccountButton.view {
                view.removeFromSuperview()
            }
            buttons.append((self.logOutButton, texts.string(.logOut), .destructive, { [weak self] in
                self?.component?.logOut()
            }))
            #if DEBUG
            // A simulated freeze covers Debug Settings too: this is its way out (the state that follows lifts the screen).
            if SimBindDebug.simulatesFreeze {
                buttons.append((self.stopSimulatingButton, "Stop Simulating (Debug)", .tinted, {
                    SimBindDebug.simulatesFreeze = false
                }))
            } else if let view = self.stopSimulatingButton.view {
                view.removeFromSuperview()
            }
            #endif

            var buttonY = availableSize.height - buttonInsets.bottom - CGFloat(buttons.count) * buttonHeight - CGFloat(buttons.count - 1) * buttonSpacing
            let buttonsTop = buttonY
            for button in buttons {
                let fillColor: UIColor
                let textColor: UIColor
                let font: UIFont
                switch button.style {
                case .filled:
                    fillColor = theme.list.itemCheckColors.fillColor
                    textColor = theme.list.itemCheckColors.foregroundColor
                    font = Font.semibold(17.0)
                case .tinted:
                    fillColor = theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.1)
                    textColor = theme.list.itemCheckColors.fillColor
                    font = Font.regular(17.0)
                case .destructive:
                    fillColor = theme.list.itemDestructiveColor.withMultipliedAlpha(0.1)
                    textColor = theme.list.itemDestructiveColor
                    font = Font.regular(17.0)
                }
                let size = button.view.update(
                    transition: transition,
                    component: AnyComponent(ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: fillColor,
                            foreground: textColor,
                            pressedColor: fillColor.withMultipliedAlpha(0.8)
                        ),
                        content: AnyComponentWithIdentity(
                            id: AnyHashable(button.title),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: button.title, font: font, textColor: textColor, paragraphAlignment: .center))))
                        ),
                        isEnabled: true,
                        displaysProgress: false,
                        action: button.action
                    )),
                    environment: {},
                    containerSize: CGSize(width: buttonWidth, height: buttonHeight)
                )
                if let view = button.view.view {
                    if view.superview == nil {
                        self.addSubview(view)
                    }
                    transition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: buttonX, y: buttonY), size: size))
                }
                buttonY += size.height + buttonSpacing
            }

            let topInset = environment.fullStatusBarHeight + 16.0
            let scrollFrame = CGRect(origin: .zero, size: CGSize(width: availableSize.width, height: max(0.0, buttonsTop - 16.0)))
            transition.setFrame(view: self.scrollView, frame: scrollFrame)

            guard let content = self.content else {
                // Until the account's number and state are read (a moment, from the local database): only the buttons.
                return availableSize
            }

            let variant = simBindingVariant(bound: content.bound, primary: content.primary, canConfirmHere: self.canConfirmHere, mainDeviceName: content.mainDeviceName)
            let titleString: String
            let textString: String
            switch variant {
            case .thisPhone:
                titleString = texts.string(.thisPhoneTitle)
                textString = texts.string(.thisPhoneText, content.phoneNumber)
            case let .mainDevice(name):
                titleString = texts.string(.mainDeviceTitle)
                if let name, !name.isEmpty {
                    textString = texts.string(.mainDeviceTextNamed, name, content.phoneNumber)
                } else {
                    textString = texts.string(.mainDeviceText, content.phoneNumber)
                }
            case .yourPhone:
                titleString = texts.string(.yourPhoneTitle)
                textString = texts.string(.yourPhoneText, content.phoneNumber)
            }

            let contentAreaWidth = availableSize.width - environment.safeInsets.left - environment.safeInsets.right
            let contentWidth = min(440.0, contentAreaWidth - 32.0 * 2.0)
            let contentX = environment.safeInsets.left + floor((contentAreaWidth - contentWidth) / 2.0)

            let iconSize = self.icon.update(
                transition: transition,
                component: AnyComponent(Image(image: self.iconImage, tintColor: theme.list.itemAccentColor, size: self.iconImage?.size)),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 100.0)
            )
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(NSAttributedString(string: titleString, font: Font.semibold(24.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.1
                )),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 1000.0)
            )
            let textSize = self.text.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: textString, font: Font.regular(17.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.15
                )),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 1000.0)
            )
            let footerSize = self.footer.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: texts.string(.footer), font: Font.regular(13.0), textColor: theme.list.itemSecondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.1
                )),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 1000.0)
            )

            let contentHeight = iconSize.height + 24.0 + titleSize.height + 12.0 + textSize.height + 16.0 + footerSize.height
            let areaHeight = scrollFrame.height - topInset
            var y = topInset + max(0.0, floor((areaHeight - contentHeight) / 2.0))
            let items: [(ComponentView<Empty>, CGSize, CGFloat)] = [
                (self.icon, iconSize, 24.0),
                (self.title, titleSize, 12.0),
                (self.text, textSize, 16.0),
                (self.footer, footerSize, 0.0)
            ]
            for (item, size, spacing) in items {
                if let view = item.view {
                    if view.superview == nil {
                        self.scrollView.addSubview(view)
                    }
                    transition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: contentX + floor((contentWidth - size.width) / 2.0), y: y), size: size))
                }
                y += size.height + spacing
            }
            let contentSize = CGSize(width: availableSize.width, height: max(scrollFrame.height, y + 16.0))
            if self.scrollView.contentSize != contentSize {
                self.scrollView.contentSize = contentSize
            }

            return availableSize
        }
    }

    fileprivate enum ButtonStyle {
        case filled
        case tinted
        case destructive
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The frozen screen: the block's root. Full-screen; no close button, no swipe-down, no back.
public final class SimBindingScreen: ViewControllerComponentContainer {
    init(
        context: AccountContext,
        openVerification: @escaping () -> Void,
        openDevices: @escaping () -> Void,
        switchAccount: @escaping () -> Void,
        logOut: @escaping () -> Void
    ) {
        super.init(
            context: context,
            component: SimBindingScreenComponent(
                context: context,
                openVerification: openVerification,
                openDevices: openDevices,
                switchAccount: switchAccount,
                logOut: logOut
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .default,
            theme: .default
        )
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func viewDidLoad() {
        super.viewDidLoad()

        self.view.disablesInteractiveModalDismiss = true
    }
}

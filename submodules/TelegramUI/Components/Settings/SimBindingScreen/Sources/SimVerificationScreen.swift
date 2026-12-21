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
import ListSectionComponent
import ListActionItemComponent
import PhoneNumberFormat
import PresentationDataUtils
import AuthorizationUI
import UndoUI
import SimBindRules
import SimBindingModel
import SimBindingCore

/// The SIM Verification screen (docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md, H), pushed on the root
/// navigation or inside the frozen block's. `startsMainAction`: the main action starts once, on first appearance (a tap
/// on the sheet, the notice or the toast opened it).
public func makeSimVerificationScreen(context: AccountContext, startsMainAction: Bool) -> ViewController {
    return SimVerificationScreen(context: context, startsMainAction: startsMainAction)
}

/// The account's SIM status, what this iPhone can do, and the flow's progress in place of the button while one runs.
/// The status follows the server's state only (role, prompt, restricted, limited), never the local check; flows are
/// TelegramCore's, so the screen picks up one started elsewhere.
final class SimVerificationScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let startsMainAction: Bool

    init(context: AccountContext, startsMainAction: Bool) {
        self.context = context
        self.startsMainAction = startsMainAction
    }

    static func ==(lhs: SimVerificationScreenComponent, rhs: SimVerificationScreenComponent) -> Bool {
        return lhs.context === rhs.context && lhs.startsMainAction == rhs.startsMainAction
    }

    private struct Content: Equatable {
        var phoneNumber: String
        var state: EngineSimBindState?
        var switches: SimBindSwitches
        var progress: EngineSimBindProgress
    }

    /// What a button started, for Try Again.
    private enum StartedAction: Equatable {
        case report(allow: Bool)
        case way(SimBindWay, fallBackToSms: Bool)
    }

    private struct ButtonItem {
        var view: ComponentView<Empty>
        var title: String
        var isFilled: Bool
        var displaysProgress: Bool
        var action: () -> Void
    }

    final class View: UIView {
        private let scrollView: UIScrollView
        private let icon = ComponentView<Empty>()
        private let title = ComponentView<Empty>()
        private let escalation = ComponentView<Empty>()
        private let text = ComponentView<Empty>()
        private let status = ComponentView<Empty>()
        private let otherWays = ComponentView<Empty>()
        private let footer = ComponentView<Empty>()
        private let mainButton = ComponentView<Empty>()
        private let secondaryButton = ComponentView<Empty>()

        private let iconImage: UIImage?

        private var component: SimVerificationScreenComponent?
        private weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        private var content: Content?
        private var mainDeviceName: String?
        /// While `update` runs: a value that arrives meanwhile is only stored (asking for an update from inside one traps
        /// the host).
        private var isUpdating = false
        private let disposables = DisposableSet()
        private let mainDeviceDisposable = MetaDisposable()
        private var activeSessionsContext: ActiveSessionsContext?

        private var didStartMainAction = false
        private var lastStarted: StartedAction?
        private var previousFlow: EngineSimBindFlowState?
        private var countdownTimer: SwiftSignalKit.Timer?
        private weak var codeController: AuthorizationSequenceCodeEntryController?
        private var shownCode: EngineSimBindCode?

        override init(frame: CGRect) {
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
            self.mainDeviceDisposable.dispose()
            self.countdownTimer?.invalidate()
        }

        private func requestUpdate() {
            if !self.isUpdating {
                self.state?.updated(transition: .immediate)
            }
        }

        private func loadContent(context: AccountContext) {
            let phoneNumber: Signal<String, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> map { peer -> String in
                guard case let .user(user) = peer, let phone = user.phone, !phone.isEmpty else {
                    return ""
                }
                // The number keeps to one line.
                return formatPhoneNumber(context: context, number: phone).replacingOccurrences(of: " ", with: "\u{00A0}")
            }
            |> distinctUntilChanged

            self.disposables.add((combineLatest(queue: .mainQueue(),
                phoneNumber,
                context.engine.accountData.simBindState(),
                context.engine.accountData.simBindSwitches(),
                context.engine.accountData.simBindProgress()
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] phoneNumber, state, switches, progress in
                guard let self else {
                    return
                }
                let content = Content(phoneNumber: phoneNumber, state: state, switches: switches, progress: progress)
                let isFirst = self.content == nil
                self.content = content
                self.flowChanged(progress.flow)
                if isFirst {
                    self.startMainActionIfRequested()
                }
                self.requestUpdate()
            }))

            self.reloadMainDevice()
        }

        /// The main device's name, from Active Sessions' `sim_bind_primary` session: asked on every appearance, since the
        /// main device can change.
        func reloadMainDevice() {
            guard let component = self.component else {
                return
            }
            let activeSessionsContext = component.context.engine.privacy.activeSessions()
            self.activeSessionsContext = activeSessionsContext
            self.mainDeviceDisposable.set((activeSessionsContext.state
            |> map { state -> String? in
                return state.sessions.first(where: { $0.flags.contains(.simBindPrimary) })?.deviceModel
            }
            |> distinctUntilChanged
            |> deliverOnMainQueue).startStrict(next: { [weak self] name in
                guard let self else {
                    return
                }
                self.mainDeviceName = name
                self.requestUpdate()
            }))
        }

        private func capabilityAndActions(_ content: Content) -> (capability: SimDeviceCapability, role: SimDeviceRole, actions: SimVerificationActions) {
            let capability = simBindingDeviceCapability(switches: content.switches, progress: content.progress)
            let role = simDeviceRole(bound: content.state?.bound ?? false, primary: content.state?.primary ?? false)
            let actions = simVerificationActions(SimVerificationInput(
                capability: capability,
                uiEnabled: content.switches.uiEnabled,
                role: role,
                prompt: content.state?.prompt,
                escalated: content.progress.escalated,
                unavailableWays: content.progress.unavailableWays,
                notInScope: content.progress.notInScope
            ))
            return (capability, role, actions)
        }

        private func startedAction(_ main: SimVerificationMainAction) -> StartedAction? {
            switch main {
            case .none, .notNeeded:
                return nil
            case .verifyNow:
                return .report(allow: false)
            case .allowSimCheck:
                return .report(allow: true)
            case let .confirmSimCard(way):
                return .way(way, fallBackToSms: false)
            case let .makeMainDevice(way), let .confirmAgain(way):
                return .way(way, fallBackToSms: true)
            }
        }

        private func start(_ action: StartedAction) {
            guard let component = self.component else {
                return
            }
            self.lastStarted = action
            let accountData = component.context.engine.accountData
            switch action {
            case let .report(allow):
                accountData.startSimBindReport(allow: allow)
            case let .way(way, fallBackToSms):
                switch way {
                case .native:
                    accountData.startSimBindNative(fallBackToSms: fallBackToSms)
                case .sms:
                    accountData.startSimBindOutbound()
                case .code:
                    accountData.requestSimBindCode()
                }
            }
        }

        private func startMainActionIfRequested() {
            guard let component = self.component, component.startsMainAction, !self.didStartMainAction, let content = self.content else {
                return
            }
            self.didStartMainAction = true
            switch content.progress.flow {
            case .checking, .waitingForSms, .codeSent:
                // A flow already runs: the screen shows it.
                return
            case .idle, .done, .failed:
                break
            }
            if let action = self.startedAction(self.capabilityAndActions(content).actions.main) {
                self.start(action)
            }
        }

        private func retry() {
            guard let content = self.content else {
                return
            }
            if let action = self.lastStarted ?? self.startedAction(self.capabilityAndActions(content).actions.main) {
                self.start(action)
            }
        }

        // MARK: The flow's side effects: the toast, the code screen, the countdown.

        private func flowChanged(_ flow: EngineSimBindFlowState) {
            let previous = self.previousFlow
            self.previousFlow = flow
            if previous == flow {
                return
            }

            if case .waitingForSms = flow {
                if self.countdownTimer == nil {
                    let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: { [weak self] in
                        self?.requestUpdate()
                    }, queue: Queue.mainQueue())
                    self.countdownTimer = timer
                    timer.start()
                }
            } else if let timer = self.countdownTimer {
                self.countdownTimer = nil
                timer.invalidate()
            }

            self.updateCodeController(flow: flow, previous: previous)

            // Only a flow that ends while the screen shows it: an outcome from before it opened is no news.
            if let previous, case let .done(outcome) = flow {
                if case .done = previous {
                } else {
                    self.presentOutcomeToast(outcome)
                }
            }
        }

        private func presentOutcomeToast(_ outcome: SimBindFlowOutcome) {
            guard let component = self.component, let controller = self.environment?.controller() else {
                return
            }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let texts = SimBindingTexts(strings: presentationData.strings)
            let text: String
            switch outcome {
            case .thisIsMainDevice:
                text = texts.string(.doneMainDevice)
            case .verified:
                text = texts.string(.doneVerified)
            case .anotherIsMainDevice:
                text = texts.string(.doneAnother)
            case .needsMore:
                return
            }
            controller.present(UndoOverlayController(presentationData: presentationData, content: .succeed(text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in
                return false
            }), in: .current)
        }

        /// Flow A's code screen, as Change Phone Number shows it: pushed on `codeSent`, popped when the flow leaves the
        /// code (done, cancelled, another failure).
        private func updateCodeController(flow: EngineSimBindFlowState, previous: EngineSimBindFlowState?) {
            guard let component = self.component else {
                return
            }
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            switch flow {
            case let .codeSent(code):
                let codeController: AuthorizationSequenceCodeEntryController
                if let current = self.codeController {
                    codeController = current
                } else {
                    codeController = AuthorizationSequenceCodeEntryController(sharedContext: context.sharedContext, presentationData: presentationData, back: { [weak self] in
                        self?.codeScreenBack()
                    })
                    codeController.loginWithCode = { code in
                        context.engine.accountData.confirmSimBindCode(code)
                    }
                    codeController.requestNextOption = {
                        context.engine.accountData.requestSimBindCode()
                    }
                    self.codeController = codeController
                    self.environment?.controller()?.push(codeController)
                }
                codeController.inProgress = false
                if self.shownCode != code {
                    self.shownCode = code
                    let phoneNumber = self.content?.phoneNumber.replacingOccurrences(of: "\u{00A0}", with: " ") ?? ""
                    codeController.updateData(number: phoneNumber, email: nil, codeType: code.type, nextType: code.nextType, timeout: code.timeout, termsOfService: nil, previousCodeType: nil, isPrevious: false)
                }
            case .checking:
                self.codeController?.inProgress = true
            case .failed(.invalidCode):
                if let codeController = self.codeController {
                    codeController.inProgress = false
                    codeController.animateError(text: presentationData.strings.Login_WrongCodeError)
                }
            case .failed(.codeExpired):
                if let codeController = self.codeController {
                    codeController.inProgress = false
                    codeController.resetCode()
                    codeController.present(textAlertController(context: context, title: nil, text: presentationData.strings.Login_CodeExpiredError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                }
            case .idle, .waitingForSms, .done, .failed:
                self.popCodeController()
            }
        }

        private func codeScreenBack() {
            self.popCodeController()
            self.component?.context.engine.accountData.cancelSimBindFlow()
        }

        private func popCodeController() {
            guard let codeController = self.codeController else {
                return
            }
            self.codeController = nil
            self.shownCode = nil
            if let navigationController = codeController.navigationController as? NavigationController {
                navigationController.setViewControllers(navigationController.viewControllers.filter { $0 !== codeController }, animated: true)
            }
        }

        // MARK: Layout

        private func timeLeftString(_ challenge: EngineSimBindSmsChallenge) -> String {
            guard let component = self.component else {
                return ""
            }
            let now = component.context.account.network.getApproximateRemoteTimestamp()
            let left = max(0, challenge.expires - now)
            return String(format: "%d:%02d", Int(left / 60), Int(left % 60))
        }

        func update(component: SimVerificationScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }

            let environment = environment[EnvironmentType.self].value
            let isFirstUpdate = self.component == nil
            self.component = component
            self.state = state
            self.environment = environment
            if isFirstUpdate {
                self.loadContent(context: component.context)
            }

            let theme = environment.theme
            let texts = SimBindingTexts(strings: environment.strings)
            self.backgroundColor = theme.list.plainBackgroundColor

            guard let content = self.content else {
                // Until the account's number and state are read (a moment, from the local database).
                return availableSize
            }

            let (capability, role, actions) = self.capabilityAndActions(content)
            let phoneNumber = content.phoneNumber
            let mainDeviceName = self.mainDeviceName.flatMap { $0.isEmpty ? nil : $0 }

            // The status: the server's state only.
            let titleString: String
            let textString: String
            if content.progress.notInScope {
                titleString = texts.string(.verificationTitle)
                textString = texts.string(.verificationNotNeeded)
            } else if role == .mainDevice {
                titleString = texts.string(.verificationMainTitle)
                textString = texts.string(.verificationMainText, phoneNumber)
            } else if !(content.switches.uiEnabled && capability.canConfirm) {
                titleString = texts.string(.verificationPassiveTitle)
                if let mainDeviceName {
                    textString = texts.string(.verificationPassiveTextNamed, mainDeviceName, phoneNumber)
                } else {
                    textString = texts.string(.verificationPassiveText, phoneNumber)
                }
            } else if role == .anotherDevice {
                if let mainDeviceName {
                    titleString = texts.string(.verificationAnotherTitleNamed, mainDeviceName)
                } else {
                    titleString = texts.string(.verificationAnotherTitle)
                }
                textString = texts.string(.verificationAnotherText, phoneNumber)
            } else {
                titleString = texts.string(.verificationNoneTitle)
                textString = texts.string(.verificationNoneText, phoneNumber)
            }
            let escalationString: String? = (content.progress.escalated && role == .mainDevice) ? texts.string(.verificationEscalation) : nil

            let mainTitle = simVerificationMainActionTitle(actions.main, texts: texts)
            let mainAction = self.startedAction(actions.main)

            // The flow in place of the button.
            var statusString: String?
            var statusIsError = false
            var showsOtherWays = false
            var buttons: [ButtonItem] = []
            let accountData = component.context.engine.accountData
            let tryAgain = ButtonItem(view: self.mainButton, title: texts.string(.flowTryAgain), isFilled: true, displaysProgress: false, action: { [weak self] in
                self?.retry()
            })
            let sendSmsAction: () -> Void = { [weak self] in
                self?.start(.way(.sms, fallBackToSms: false))
            }
            let sendSmsFilled = ButtonItem(view: self.mainButton, title: texts.string(.actionSendSms), isFilled: true, displaysProgress: false, action: sendSmsAction)
            let sendSmsSecondary = ButtonItem(view: self.secondaryButton, title: texts.string(.actionSendSms), isFilled: false, displaysProgress: false, action: sendSmsAction)
            switch content.progress.flow {
            case .idle, .done, .failed(.notInScope):
                if let mainTitle, let mainAction {
                    buttons.append(ButtonItem(view: self.mainButton, title: mainTitle, isFilled: true, displaysProgress: false, action: { [weak self] in
                        self?.start(mainAction)
                    }))
                }
                showsOtherWays = true
            case .checking, .codeSent:
                if case .checking = content.progress.flow {
                    statusString = texts.string(.flowChecking)
                }
                buttons.append(ButtonItem(view: self.mainButton, title: mainTitle ?? texts.string(.flowChecking), isFilled: true, displaysProgress: true, action: {}))
            case let .waitingForSms(challenge):
                statusString = texts.string(.flowWaiting) + "\n" + texts.string(.flowTimeLeft, self.timeLeftString(challenge))
                buttons.append(ButtonItem(view: self.mainButton, title: texts.string(.flowOpenMessagesAgain), isFilled: true, displaysProgress: false, action: {
                    accountData.reopenSimBindComposer()
                }))
                buttons.append(ButtonItem(view: self.secondaryButton, title: texts.string(.cancel), isFilled: false, displaysProgress: false, action: {
                    accountData.cancelSimBindFlow()
                }))
            case let .failed(failure):
                statusIsError = true
                showsOtherWays = true
                switch failure {
                case .notInScope:
                    break
                case .senderMismatch:
                    statusString = texts.string(.errorSenderMismatch, phoneNumber)
                    buttons.append(ButtonItem(view: self.mainButton, title: texts.string(.flowSendAgain), isFilled: true, displaysProgress: false, action: {
                        accountData.reopenSimBindComposer()
                    }))
                case .unsupportedHere, .strongPrimaryExists:
                    // The text says to send an SMS: that is the first button.
                    statusString = texts.string(failure == .unsupportedHere ? .errorUnsupported : .errorStrongPrimary)
                    buttons.append(sendSmsFilled)
                    var secondary = tryAgain
                    secondary.view = self.secondaryButton
                    secondary.isFilled = false
                    buttons.append(secondary)
                case .permissionDenied:
                    statusString = texts.string(.errorPermission)
                    buttons.append(tryAgain)
                    buttons.append(sendSmsSecondary)
                case .smsExpired:
                    statusString = texts.string(.errorSmsExpired)
                    buttons.append(ButtonItem(view: self.mainButton, title: texts.string(.flowTryAgain), isFilled: true, displaysProgress: false, action: { [weak self] in
                        self?.start(.way(.sms, fallBackToSms: false))
                    }))
                case .invalidCode, .codeExpired:
                    statusString = texts.string(.errorFailed)
                    buttons.append(ButtonItem(view: self.mainButton, title: texts.string(.flowTryAgain), isFilled: true, displaysProgress: false, action: { [weak self] in
                        self?.start(.way(.code, fallBackToSms: false))
                    }))
                case let .tooManyAttempts(seconds):
                    statusString = texts.string(.errorTooMany, timeIntervalString(strings: environment.strings, value: max(1, seconds)))
                    buttons.append(tryAgain)
                case .failed:
                    statusString = texts.string(.errorFailed)
                    buttons.append(tryAgain)
                }
            }
            let otherWays = showsOtherWays ? actions.otherWays : []

            // The buttons span the bottom edge's strip; the content keeps to the band (iPhone Duo; root guide).
            let buttonHeight: CGFloat = 52.0
            let buttonSpacing: CGFloat = 8.0
            let buttonEdgeInsets = bottomEdgeSideInsets(safeInsets: environment.safeInsets, reservedCorners: environment.reservedCorners)
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: buttonHeight, sideInset: 30.0)
            let buttonAreaWidth = availableSize.width - buttonEdgeInsets.left - buttonEdgeInsets.right
            let buttonWidth = min(420.0, buttonAreaWidth - buttonInsets.left - buttonInsets.right)
            let buttonX = buttonEdgeInsets.left + floor((buttonAreaWidth - buttonWidth) / 2.0)

            var buttonY = availableSize.height - buttonInsets.bottom - CGFloat(buttons.count) * buttonHeight - CGFloat(max(0, buttons.count - 1)) * buttonSpacing
            let buttonsTop = buttons.isEmpty ? availableSize.height - environment.safeInsets.bottom : buttonY
            var usedButtonViews: [ComponentView<Empty>] = []
            for button in buttons {
                usedButtonViews.append(button.view)
                let fillColor: UIColor
                let textColor: UIColor
                let font: UIFont
                if button.isFilled {
                    fillColor = theme.list.itemCheckColors.fillColor
                    textColor = theme.list.itemCheckColors.foregroundColor
                    font = Font.semibold(17.0)
                } else {
                    fillColor = theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.1)
                    textColor = theme.list.itemCheckColors.fillColor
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
                        isEnabled: !button.displaysProgress,
                        displaysProgress: button.displaysProgress,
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
            for view in [self.mainButton, self.secondaryButton] where !usedButtonViews.contains(where: { $0 === view }) {
                view.view?.removeFromSuperview()
            }

            let topInset = environment.navigationHeight + 16.0
            let scrollFrame = CGRect(origin: .zero, size: CGSize(width: availableSize.width, height: max(0.0, buttonsTop - 16.0)))
            transition.setFrame(view: self.scrollView, frame: scrollFrame)

            let contentAreaWidth = availableSize.width - environment.safeInsets.left - environment.safeInsets.right
            let contentWidth = min(440.0, contentAreaWidth - 32.0 * 2.0)
            let contentX = environment.safeInsets.left + floor((contentAreaWidth - contentWidth) / 2.0)
            let listWidth = min(480.0, contentAreaWidth - 16.0 * 2.0)
            let listX = environment.safeInsets.left + floor((contentAreaWidth - listWidth) / 2.0)

            var items: [(view: ComponentView<Empty>, size: CGSize, x: CGFloat, spacing: CGFloat)] = []

            let iconSize = self.icon.update(
                transition: transition,
                component: AnyComponent(Image(image: self.iconImage, tintColor: theme.list.itemAccentColor, size: self.iconImage?.size)),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 100.0)
            )
            items.append((self.icon, iconSize, contentX + floor((contentWidth - iconSize.width) / 2.0), 24.0))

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
            items.append((self.title, titleSize, contentX + floor((contentWidth - titleSize.width) / 2.0), 12.0))

            if let escalationString {
                let size = self.escalation.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: escalationString, font: Font.semibold(15.0), textColor: theme.list.itemDestructiveColor)),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.1
                    )),
                    environment: {},
                    containerSize: CGSize(width: contentWidth, height: 1000.0)
                )
                items.append((self.escalation, size, contentX + floor((contentWidth - size.width) / 2.0), 12.0))
            } else {
                self.escalation.view?.removeFromSuperview()
            }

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
            items.append((self.text, textSize, contentX + floor((contentWidth - textSize.width) / 2.0), 16.0))

            if let statusString {
                let size = self.status.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: statusString, font: Font.regular(15.0), textColor: statusIsError ? theme.list.itemDestructiveColor : theme.list.itemSecondaryTextColor)),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.15
                    )),
                    environment: {},
                    containerSize: CGSize(width: contentWidth, height: 1000.0)
                )
                items.append((self.status, size, contentX + floor((contentWidth - size.width) / 2.0), 16.0))
            } else {
                self.status.view?.removeFromSuperview()
            }

            if !otherWays.isEmpty {
                var rows: [AnyComponentWithIdentity<Empty>] = []
                for way in otherWays {
                    let rowTitle: String
                    switch way {
                    case .native:
                        rowTitle = texts.string(.actionConfirmSimCard)
                    case .sms:
                        rowTitle = texts.string(.otherWaysSms)
                    case .code:
                        rowTitle = texts.string(.otherWaysCode)
                    }
                    let fallBackToSms: Bool
                    switch actions.main {
                    case .makeMainDevice, .confirmAgain:
                        fallBackToSms = true
                    default:
                        fallBackToSms = false
                    }
                    rows.append(AnyComponentWithIdentity(id: AnyHashable("\(way)"), component: AnyComponent(ListActionItemComponent(
                        theme: theme,
                        style: .glass,
                        title: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: rowTitle, font: Font.regular(17.0), textColor: theme.list.itemAccentColor)),
                            maximumNumberOfLines: 0
                        )),
                        accessory: .arrow,
                        action: { [weak self] _ in
                            self?.start(.way(way, fallBackToSms: fallBackToSms))
                        }
                    ))))
                }
                let size = self.otherWays.update(
                    transition: transition,
                    component: AnyComponent(ListSectionComponent(
                        theme: theme,
                        style: .glass,
                        header: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: texts.string(.otherWaysHeader), font: Font.regular(13.0), textColor: theme.list.freeTextColor)),
                            maximumNumberOfLines: 0
                        )),
                        footer: nil,
                        items: rows
                    )),
                    environment: {},
                    containerSize: CGSize(width: listWidth, height: 10000.0)
                )
                items.append((self.otherWays, size, listX, 16.0))
            } else {
                self.otherWays.view?.removeFromSuperview()
            }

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
            items.append((self.footer, footerSize, contentX + floor((contentWidth - footerSize.width) / 2.0), 0.0))

            var contentHeight: CGFloat = 0.0
            for item in items {
                contentHeight += item.size.height + item.spacing
            }
            let areaHeight = scrollFrame.height - topInset
            var y = topInset + max(0.0, floor((areaHeight - contentHeight) / 2.0))
            for item in items {
                if let view = item.view.view {
                    if view.superview == nil {
                        self.scrollView.addSubview(view)
                    }
                    transition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: item.x, y: y), size: item.size))
                }
                y += item.size.height + item.spacing
            }
            let contentSize = CGSize(width: availableSize.width, height: max(scrollFrame.height, y + 16.0))
            if self.scrollView.contentSize != contentSize {
                self.scrollView.contentSize = contentSize
            }

            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The SIM Verification screen's controller: a pushed screen with a back button.
public final class SimVerificationScreen: ViewControllerComponentContainer {
    private var appearedOnce = false

    public init(context: AccountContext, startsMainAction: Bool) {
        super.init(
            context: context,
            component: SimVerificationScreenComponent(context: context, startsMainAction: startsMainAction),
            navigationBarAppearance: .default,
            theme: .default
        )
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.title = SimBindingTexts(strings: presentationData.strings).string(.verificationTitle)
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // The main device can change while the screen is covered (Active Sessions, another device): ask again.
        if self.appearedOnce {
            (self.node.hostView.componentView as? SimVerificationScreenComponent.View)?.reloadMainDevice()
        }
        self.appearedOnce = true
    }
}

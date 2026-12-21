import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import PresentationDataUtils
import TelegramStringFormatting
import ComponentFlow
import ViewControllerComponent
import BundleIconComponent
import MultilineTextComponent
import ButtonComponent
import GlassControls
import PlainButtonComponent
import PremiumDiamondComponent
import WalletContext
import WalletAuthorizationUI
import WalletSendKeyboardComponent
import WalletStakingScreen

public enum WalletStakingAmountMode: Equatable {
    case stake
    case unstake
}

/// What "Stake All" leaves in the wallet on top of the deposit's own reserve (the server's number): the fees of the
/// deposit and of taking everything out again.
private let walletStakingFeeReserve: Int64 = 60_000_000

private final class WalletStakingAmountScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)
    let walletContext: WalletContext
    let mode: WalletStakingAmountMode
    let transferAnimation: WalletSendTransferAnimation?
    let completed: () -> Void

    init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>),
        walletContext: WalletContext,
        mode: WalletStakingAmountMode,
        transferAnimation: WalletSendTransferAnimation?,
        completed: @escaping () -> Void
    ) {
        self.context = context
        self.updatedPresentationData = updatedPresentationData
        self.walletContext = walletContext
        self.mode = mode
        self.transferAnimation = transferAnimation
        self.completed = completed
    }

    static func ==(lhs: WalletStakingAmountScreenComponent, rhs: WalletStakingAmountScreenComponent) -> Bool {
        return lhs.context === rhs.context && lhs.walletContext === rhs.walletContext && lhs.mode == rhs.mode
    }

    final class View: UIView {
        private let controlButtons = ComponentView<Empty>()
        private let sideColumnCloseButton = ComponentView<Empty>()
        private let title = ComponentView<Empty>()
        private let bannerBackgroundView = UIView()
        private let bannerIconView = UIImageView()
        private let bannerTextContainer = UIView()
        private var bannerHasAmount: Bool?
        private let bannerTitle = ComponentView<Empty>()
        private let bannerLines: [ComponentView<Empty>] = [ComponentView<Empty>(), ComponentView<Empty>()]
        private let bannerLineIcons: [UIImageView] = [UIImageView(), UIImageView()]
        private let helpButton = ComponentView<Empty>()
        private let amountField: WalletSendAmountField = WalletSendAnimatedAmountField()
        private let rateButton = WalletSendAnimatedRateButton()
        private let warningText = ComponentView<Empty>()
        private let allButton = ComponentView<Empty>()
        private let balanceText = ComponentView<Empty>()
        private let actionButton = ComponentView<Empty>()
        private let keyboard = ComponentView<Empty>()

        private var component: WalletStakingAmountScreenComponent?
        private var environment: EnvironmentType?
        private weak var componentState: EmptyComponentState?
        private var isUpdating = false

        private let stateDisposable = MetaDisposable()
        private let updatesDisposable = MetaDisposable()
        private let accessDisposable = MetaDisposable()
        private let operationDisposable = MetaDisposable()
        private var timer: SwiftSignalKit.Timer?

        private var inputMode: WalletSendInputMode = .gram
        private var amount: Int64 = 0
        private var isAll = false
        /// The field keeps what is typed in it while it has the focus: an amount set from outside is written explicitly.
        private var needsFieldAmount = false
        private var latestState: (state: WalletContext.State, info: WalletStakingInfo?)?
        private var balance: Int64?
        private var info: WalletStakingInfo?
        private var fiatCurrency: WalletContext.FiatCurrency = .usd
        private var rate: Double?
        private var lastRateText = ""
        private var lastRateDisplaysGramIcon = false
        private var isInProgress = false
        private var isClosing = false
        private var bannerIcon: WalletStakingAmountMode?
        private var bannerLineIconsColor: UIColor?
        private var hasActivatedInput = false
        private var lastActionAmount: Int64 = 0

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.addSubview(self.bannerBackgroundView)
            self.bannerBackgroundView.addSubview(self.bannerIconView)
            self.bannerTextContainer.isUserInteractionEnabled = false
            self.bannerBackgroundView.addSubview(self.bannerTextContainer)
            for view in self.bannerLineIcons {
                self.bannerTextContainer.addSubview(view)
            }
            self.addSubview(self.amountField)
            self.addSubview(self.rateButton)

            self.rateButton.action = { [weak self] in
                self?.toggleInputMode()
            }
            self.amountField.amountUpdated = { [weak self] amount in
                guard let self, !self.isInProgress else {
                    return
                }
                self.amount = amount
                self.isAll = false
                self.requestUpdate(transition: .immediate)
            }
            self.amountField.focusUpdated = { [weak self] focused in
                guard let self else {
                    return
                }
                if !focused {
                    (self.keyboard.view as? WalletSendKeyboardComponent.View)?.cancelKeyPresses()
                }
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.stateDisposable.dispose()
            self.updatesDisposable.dispose()
            self.accessDisposable.dispose()
            self.operationDisposable.dispose()
            self.timer?.invalidate()
        }

        private func requestUpdate(transition: ComponentTransition) {
            if !self.isUpdating {
                self.componentState?.updated(transition: transition)
            }
        }

        func viewDidAppear() {
            guard !self.hasActivatedInput, !self.isInProgress else {
                return
            }
            self.hasActivatedInput = true
            self.amountField.activateInput()
        }

        private func currentPresentationData(for component: WalletStakingAmountScreenComponent) -> (initial: PresentationData, signal: Signal<PresentationData, NoError>) {
            let presentationData = component.updatedPresentationData.initial
            return (
                initial: presentationData.withUpdated(theme: self.environment?.theme ?? presentationData.theme),
                signal: component.updatedPresentationData.signal
            )
        }

        private func toggleInputMode() {
            guard self.rate != nil, !self.isInProgress else {
                return
            }
            Haptics.hit(0.4)
            switch self.inputMode {
            case .gram:
                self.inputMode = .fiat
            case .fiat:
                self.inputMode = .gram
            }
            self.requestUpdate(transition: .easeInOut(duration: 0.25))
        }

        /// The most the form accepts, nil until it is known.
        private func maximumAmount(mode: WalletStakingAmountMode) -> Int64? {
            switch mode {
            case .stake:
                return self.balance.map { max(0, $0 - WalletContext.stakingDepositReserve - walletStakingFeeReserve) }
            case .unstake:
                return self.info?.staked
            }
        }

        private func setAll() {
            guard let component = self.component, !self.isInProgress, let maximum = self.maximumAmount(mode: component.mode), maximum > 0 else {
                return
            }
            Haptics.hit(0.4)
            self.inputMode = .gram
            self.amount = maximum
            self.isAll = true
            self.needsFieldAmount = true
            self.requestUpdate(transition: .easeInOut(duration: 0.2))
        }

        private func openInfo() {
            guard let component = self.component, let controller = self.environment?.controller() else {
                return
            }
            controller.push(WalletStakingScreen(
                context: component.context,
                updatedPresentationData: self.currentPresentationData(for: component),
                walletContext: component.walletContext,
                mode: .info
            ))
        }

        private func dismiss() {
            guard !self.isInProgress else {
                return
            }
            self.environment?.controller()?.dismiss()
        }

        private func performAction() {
            guard let component = self.component, let controller = self.environment?.controller(), !self.isInProgress else {
                return
            }
            self.setInProgress(true)
            self.accessDisposable.set(requestWalletSigningAccess(
                context: component.context,
                walletContext: component.walletContext,
                updatedPresentationData: self.currentPresentationData(for: component),
                present: { [weak controller] alert in
                    controller?.present(alert, in: .window(.root))
                },
                push: { [weak self, weak controller] screen in
                    // The recovery phrase import takes over the screen; the form waits under it.
                    self?.setInProgress(false)
                    controller?.push(screen)
                },
                completion: { [weak self] granted in
                    guard let self else {
                        return
                    }
                    if granted {
                        self.submit(component: component)
                    } else {
                        self.setInProgress(false)
                    }
                }
            ))
        }

        private func submit(component: WalletStakingAmountScreenComponent) {
            self.setInProgress(true)
            let walletContext = component.walletContext
            let prepare: Signal<WalletContext.PreparedTransfer, WalletContext.StakingOperationError>
            switch component.mode {
            case .stake:
                prepare = walletContext.prepareStake(amount: self.amount, stakeAll: self.isAll)
            case .unstake:
                prepare = walletContext.prepareUnstake(amount: self.amount, withdrawAll: self.isAll)
            }
            self.operationDisposable.set((prepare
            |> mapToSignal { prepared -> Signal<WalletContext.PendingTransfer, WalletContext.StakingOperationError> in
                return walletContext.submitTransfer(prepared)
                |> mapError { WalletContext.StakingOperationError.wallet($0) }
            }
            |> deliverOnMainQueue).start(next: { [weak self] pending in
                walletContext.staking.operationSent(pending)
                self?.closeAfterSubmission(transferId: pending.id, component: component)
            }, error: { [weak self] error in
                guard let self else {
                    return
                }
                self.setInProgress(false)
                self.present(error: error)
            }))
        }

        /// Closes the form; a deposit's diamond flies from the amount to its row in the history, as a sent transfer's does.
        private func closeAfterSubmission(transferId: String, component: WalletStakingAmountScreenComponent) {
            guard !self.isClosing else {
                return
            }
            self.isClosing = true
            let close: () -> Void = { [weak self] in
                component.completed()
                self?.environment?.controller()?.dismiss()
            }
            let canAnimate: () -> Bool = { [weak self] in
                return self?.environment?.isVisible == true && UIApplication.shared.applicationState == .active && !UIAccessibility.isReduceMotionEnabled
            }
            guard case .stake = component.mode, let transferAnimation = component.transferAnimation else {
                close()
                return
            }
            let presentationId = "pending:\(transferId)"
            var spinStartedAt: CFTimeInterval?
            let launch: () -> Void = { [weak self] in
                guard let self else {
                    return
                }
                let source = canAnimate() ? (self.amountField as? WalletSendAnimatedAmountField)?.takeTransferDiamond(spinStartedAt: spinStartedAt) : nil
                if !transferAnimation(presentationId, source) {
                    source?.diamond.isRenderingEnabled = false
                    source?.diamond.removeFromSuperview()
                }
                close()
            }
            guard canAnimate() else {
                launch()
                return
            }
            let switchedFromFiat = self.inputMode == .fiat
            if switchedFromFiat {
                // The diamond is the Gram amount's icon.
                self.inputMode = .gram
                self.requestUpdate(transition: .easeInOut(duration: 0.25))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (switchedFromFiat ? 0.54 : 0.0)) { [weak self] in
                guard let self, canAnimate() else {
                    launch()
                    return
                }
                spinStartedAt = CACurrentMediaTime()
                (self.amountField as? WalletSendAnimatedAmountField)?.spinForTransfer()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: launch)
            }
        }

        private func applyLatestState() {
            guard let (state, info) = self.latestState else {
                return
            }
            self.balance = state.balance.currentValue
            self.info = info
            self.fiatCurrency = state.fiat.selectedCurrency
            if let rate = state.fiat.selectedRate, rate.unitsPerGram.isFinite, rate.unitsPerGram > 0.0 {
                self.rate = rate.unitsPerGram
            } else {
                self.rate = nil
                self.inputMode = .gram
            }
            if self.isAll, let component = self.component, let maximum = self.maximumAmount(mode: component.mode), maximum > 0, self.amount != maximum {
                self.amount = maximum
                self.needsFieldAmount = true
            }
        }

        /// The form keeps the balance it was submitted with: the operation's own effect on it arrives before the form closes.
        private func setInProgress(_ value: Bool) {
            guard self.isInProgress != value else {
                return
            }
            self.isInProgress = value
            if !value {
                self.applyLatestState()
            }
            self.requestUpdate(transition: .easeInOut(duration: 0.2))
        }

        private func present(error: WalletContext.StakingOperationError) {
            guard let component = self.component, let controller = self.environment?.controller() else {
                return
            }
            let presentationData = self.currentPresentationData(for: component)
            let strings = presentationData.initial.strings
            let dateTimeFormat = presentationData.initial.dateTimeFormat
            let text: String
            switch error {
            case .wallet(.authorizationCancelled):
                return
            case let .wallet(.insufficientBalance(required)):
                text = strings.Wallet_Staking_ErrorInsufficientFunds(walletStakingGramsText(required, strings: strings, dateTimeFormat: dateTimeFormat)).string
            case .wallet(.walletKeyMismatch):
                text = strings.Wallet_Transfer_KeyChangedText
            case .wallet:
                text = strings.Wallet_Transfer_ErrorText
            case let .staking(error):
                switch error {
                case .amountTooSmall:
                    text = strings.Wallet_Staking_ErrorAmountTooSmall
                case .depositsClosed:
                    text = strings.Wallet_Staking_ErrorDepositsClosed
                case .halted, .disabled, .unavailable:
                    text = strings.Wallet_Staking_ErrorHalted
                case .nothingStaked:
                    text = strings.Wallet_Staking_ErrorNothingStaked
                case .unreachable:
                    text = strings.Wallet_Staking_ErrorUnreachable
                case .network, .generic:
                    text = strings.Wallet_NetworkError
                }
                component.walletContext.staking.refresh()
            }
            controller.present(textAlertController(
                context: component.context,
                updatedPresentationData: presentationData,
                title: strings.Wallet_Staking_ErrorTitle,
                text: text,
                actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {
                })]
            ), in: .window(.root))
        }

        private func bannerContent(
            mode: WalletStakingAmountMode,
            strings: PresentationStrings,
            dateTimeFormat: PresentationDateTimeFormat
        ) -> (title: String, lines: [String], numbered: Bool) {
            func grams(_ amount: Int64) -> String {
                return walletStakingGramsText(amount, strings: strings, dateTimeFormat: dateTimeFormat)
            }
            switch mode {
            case .stake:
                let apr = self.info?.apr ?? 0.0
                let percent = walletStakingPercentText(apr: apr, dateTimeFormat: dateTimeFormat)
                if self.amount == 0 {
                    // Nothing entered: what the whole balance would earn, or just the rate when that comes to nothing.
                    let reward = WalletContext.stakingYearlyReward(amount: self.maximumAmount(mode: mode) ?? 0, apr: apr)
                    if reward >= 10_000_000 {
                        let text = strings.Wallet_Staking_StakeAllRewardInfo(percent).string
                        return (strings.Wallet_Staking_StakeAllReward(grams(reward)).string, text.components(separatedBy: "\n"), false)
                    } else {
                        return (strings.Wallet_Staking_EarnPerYear(percent).string, [strings.Wallet_Staking_WithdrawAnyTime], false)
                    }
                }
                let reward = WalletContext.stakingYearlyReward(amount: self.amount, apr: apr)
                let text = strings.Wallet_Staking_StakeReward(percent).string
                return ("~" + grams(reward), text.components(separatedBy: "\n"), false)
            case .unstake:
                guard let info = self.info, self.amount > 0 else {
                    return (strings.Wallet_Staking_WithdrawAnyTime, [], false)
                }
                let split = WalletContext.stakingWithdrawalSplit(amount: self.amount, info: info)
                let remaining = max(0, info.roundClosesAt - walletStakingCurrentTimestamp())
                let later = timeIntervalString(strings: strings, value: max(60, remaining))
                if split.deferred == 0 {
                    return (strings.Wallet_Staking_ReturnedNow, [strings.Wallet_Staking_PartNow(grams(split.immediate)).string], false)
                } else if split.immediate == 0 {
                    return (strings.Wallet_Staking_ReturnedLater, [strings.Wallet_Staking_PartLater(grams(split.deferred), later).string], false)
                } else {
                    return (strings.Wallet_Staking_ReturnedInParts, [
                        strings.Wallet_Staking_PartNow(grams(split.immediate)).string,
                        strings.Wallet_Staking_PartLater(grams(split.deferred), later).string
                    ], true)
                }
            }
        }

        func update(
            component: WalletStakingAmountScreenComponent,
            availableSize: CGSize,
            state: EmptyComponentState,
            environment: Environment<EnvironmentType>,
            transition: ComponentTransition
        ) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }

            let environment = environment[EnvironmentType.self].value
            let isFirstUpdate = self.component == nil
            self.component = component
            self.environment = environment
            self.componentState = state

            if isFirstUpdate {
                let walletContext = component.walletContext
                self.updatesDisposable.set(walletContext.staking.beginUpdates())
                self.stateDisposable.set((combineLatest(queue: .mainQueue(), walletContext.state, walletContext.staking.info)
                |> deliverOnMainQueue).start(next: { [weak self] state, info in
                    guard let self else {
                        return
                    }
                    self.latestState = (state, info)
                    guard !self.isInProgress else {
                        return
                    }
                    self.applyLatestState()
                    self.requestUpdate(transition: .easeInOut(duration: 0.2))
                }))
                if case .unstake = component.mode {
                    // The time left to the round's end is part of the form.
                    let timer = SwiftSignalKit.Timer(timeout: 30.0, repeat: true, completion: { [weak self] in
                        self?.requestUpdate(transition: .immediate)
                    }, queue: Queue.mainQueue())
                    self.timer = timer
                    timer.start()
                }
            }

            let theme = environment.theme
            let strings = environment.strings
            let dateTimeFormat = environment.dateTimeFormat
            let isEnabled = !self.isInProgress
            let isLandscape = availableSize.width > availableSize.height && environment.metrics.widthClass == .compact
            self.backgroundColor = theme.list.modalPlainBackgroundColor
            self.amountField.isUserInteractionEnabled = isEnabled

            let sideInset: CGFloat = environment.safeInsets.left + 16.0
            let contentWidth = max(1.0, availableSize.width - environment.safeInsets.left - environment.safeInsets.right - 32.0)
            let contentMidX = sideInset + contentWidth * 0.5
            let headerOriginY = environment.safeInsets.top + 16.0
            let headerHeight: CGFloat = 44.0

            // iPhone Duo: with a side strip Close leaves the header row for the strip, like the send form's.
            let sideColumnCloseFrame = environment.sideColumnNavigationButtonFrame
            let closeItem = GlassControlPanelComponent.Item(
                items: [
                    GlassControlGroupComponent.Item(
                        id: AnyHashable("close"),
                        content: .icon("Navigation/Close"),
                        action: { [weak self] in
                            Haptics.hit(0.4)
                            self?.dismiss()
                        }
                    )
                ],
                background: .panel
            )
            let controlButtonsSize = self.controlButtons.update(
                transition: transition,
                component: AnyComponent(GlassControlPanelComponent(
                    theme: theme,
                    leftItem: sideColumnCloseFrame == nil ? closeItem : nil,
                    centralItem: nil,
                    rightItem: nil,
                    centerAlignmentIfPossible: true,
                    isDark: theme.overallDarkAppearance
                )),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: headerHeight)
            )
            if let controlButtonsView = self.controlButtons.view {
                if controlButtonsView.superview == nil {
                    self.addSubview(controlButtonsView)
                }
                transition.setFrame(view: controlButtonsView, frame: CGRect(origin: CGPoint(x: sideInset, y: headerOriginY), size: controlButtonsSize))
            }
            if let sideColumnCloseFrame {
                let sideColumnCloseSize = self.sideColumnCloseButton.update(
                    transition: transition,
                    component: AnyComponent(GlassControlPanelComponent(
                        theme: theme,
                        leftItem: closeItem,
                        centralItem: nil,
                        rightItem: nil,
                        isDark: theme.overallDarkAppearance
                    )),
                    environment: {},
                    containerSize: CGSize(width: headerHeight, height: headerHeight)
                )
                if let sideColumnCloseView = self.sideColumnCloseButton.view {
                    if sideColumnCloseView.superview == nil {
                        self.addSubview(sideColumnCloseView)
                    }
                    transition.setFrame(view: sideColumnCloseView, frame: CGRect(
                        origin: CGPoint(
                            x: floorToScreenPixels(sideColumnCloseFrame.midX - sideColumnCloseSize.width * 0.5),
                            y: floorToScreenPixels(sideColumnCloseFrame.midY - sideColumnCloseSize.height * 0.5)
                        ),
                        size: sideColumnCloseSize
                    ))
                }
            } else if let sideColumnCloseView = self.sideColumnCloseButton.view, sideColumnCloseView.superview != nil {
                sideColumnCloseView.removeFromSuperview()
            }

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(
                        string: component.mode == .stake ? strings.Wallet_Staking_StakeGrams : strings.Wallet_Staking_UnstakeGrams,
                        font: Font.semibold(17.0),
                        textColor: theme.list.itemPrimaryTextColor
                    )),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, contentWidth - 112.0), height: headerHeight)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(
                    x: floorToScreenPixels(contentMidX - titleSize.width * 0.5),
                    y: headerOriginY + floorToScreenPixels((headerHeight - titleSize.height) * 0.5),
                    width: titleSize.width,
                    height: titleSize.height
                ))
            }

            // Banner
            let showBanner = !isLandscape
            let bannerMinHeight: CGFloat = 66.0
            transition.setAlpha(view: self.bannerBackgroundView, alpha: showBanner ? 1.0 : 0.0)
            self.bannerBackgroundView.isUserInteractionEnabled = showBanner
            self.bannerBackgroundView.layer.cornerRadius = bannerMinHeight * 0.5
            self.bannerBackgroundView.backgroundColor = theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.045)
            if self.bannerIcon != component.mode {
                self.bannerIcon = component.mode
                self.bannerIconView.image = generateWalletStakingIcon(component.mode == .stake ? .earnings : .clock, size: CGSize(width: 35.0, height: 35.0))
            }

            let bannerContent = self.bannerContent(mode: component.mode, strings: strings, dateTimeFormat: dateTimeFormat)
            // Entering the first digit turns one text into another: they crossfade.
            let bannerHasAmount = self.amount > 0
            if let previous = self.bannerHasAmount, previous != bannerHasAmount, environment.isVisible, let snapshotView = self.bannerTextContainer.snapshotView(afterScreenUpdates: false) {
                snapshotView.frame = self.bannerTextContainer.frame
                self.bannerBackgroundView.addSubview(snapshotView)
                let crossfade: ComponentTransition = .easeInOut(duration: 0.2)
                crossfade.setAlpha(view: snapshotView, alpha: 0.0, completion: { [weak snapshotView] _ in
                    snapshotView?.removeFromSuperview()
                })
                crossfade.animateAlpha(view: self.bannerTextContainer, from: 0.0, to: 1.0)
            }
            self.bannerHasAmount = bannerHasAmount

            let bannerTextX: CGFloat = 63.0
            let helpSide: CGFloat = 44.0
            let bannerTextWidth = max(1.0, contentWidth - bannerTextX - (component.mode == .stake ? helpSide + 4.0 : 20.0))
            let bannerTitleSize = self.bannerTitle.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: bannerContent.title, font: Font.medium(16.0), textColor: theme.list.itemPrimaryTextColor)),
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: bannerTextWidth, height: 100.0)
            )
            if self.bannerLineIconsColor != theme.list.itemSecondaryTextColor {
                self.bannerLineIconsColor = theme.list.itemSecondaryTextColor
                for index in 0 ..< self.bannerLineIcons.count {
                    self.bannerLineIcons[index].image = generateWalletStakingPartIcon(index + 1, color: theme.list.itemSecondaryTextColor)
                }
            }
            let lineTextOffset: CGFloat = bannerContent.numbered ? 20.0 : 0.0
            var lineSizes: [CGSize] = []
            // One size for all lines: the largest at which the longest fits. A line that still does not fit at the
            // smallest size (a long translation) wraps, and the banner grows to hold it.
            let lineWidth = max(1.0, bannerTextWidth - lineTextOffset)
            func linesFit(_ fontSize: CGFloat) -> Bool {
                return !bannerContent.lines.contains(where: { ceil(($0 as NSString).size(withAttributes: [.font: Font.regular(fontSize)]).width) > lineWidth })
            }
            var lineFontSize: CGFloat = 15.0
            while lineFontSize > 12.0, !linesFit(lineFontSize) {
                lineFontSize -= 0.5
            }
            if !linesFit(lineFontSize) {
                lineFontSize = 15.0
            }
            for index in 0 ..< self.bannerLines.count {
                guard index < bannerContent.lines.count else {
                    break
                }
                lineSizes.append(self.bannerLines[index].update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: bannerContent.lines[index], font: Font.regular(lineFontSize), textColor: theme.list.itemSecondaryTextColor)),
                        maximumNumberOfLines: 3
                    )),
                    environment: {},
                    containerSize: CGSize(width: lineWidth, height: 100.0)
                ))
            }
            let bannerContentHeight = bannerTitleSize.height + lineSizes.reduce(0.0, { $0 + $1.height })
            let bannerHeight = max(bannerMinHeight, ceil(bannerContentHeight) + 20.0)
            let bannerFrame = CGRect(x: sideInset, y: headerOriginY + headerHeight + 14.0, width: contentWidth, height: bannerHeight)
            transition.setFrame(view: self.bannerBackgroundView, frame: bannerFrame)
            self.bannerIconView.frame = CGRect(x: 16.0, y: floorToScreenPixels((bannerHeight - 35.0) * 0.5), width: 35.0, height: 35.0)
            self.bannerTextContainer.frame = CGRect(origin: .zero, size: bannerFrame.size)
            var bannerY = floorToScreenPixels((bannerHeight - bannerContentHeight) * 0.5)
            if let bannerTitleView = self.bannerTitle.view {
                if bannerTitleView.superview == nil {
                    self.bannerTextContainer.addSubview(bannerTitleView)
                }
                bannerTitleView.frame = CGRect(origin: CGPoint(x: bannerTextX, y: bannerY), size: bannerTitleSize)
            }
            bannerY += bannerTitleSize.height
            for index in 0 ..< self.bannerLines.count {
                let iconView = self.bannerLineIcons[index]
                guard index < lineSizes.count else {
                    self.bannerLines[index].view?.isHidden = true
                    iconView.isHidden = true
                    continue
                }
                let lineSize = lineSizes[index]
                if let lineView = self.bannerLines[index].view {
                    if lineView.superview == nil {
                        self.bannerTextContainer.addSubview(lineView)
                    }
                    lineView.isHidden = false
                    lineView.frame = CGRect(origin: CGPoint(x: bannerTextX + lineTextOffset, y: bannerY), size: lineSize)
                }
                iconView.isHidden = !bannerContent.numbered
                iconView.frame = CGRect(x: bannerTextX, y: bannerY + floorToScreenPixels((lineSize.height - 15.0) * 0.5), width: 15.0, height: 15.0)
                bannerY += lineSize.height
            }
            if case .stake = component.mode {
                let helpSize = self.helpButton.update(
                    transition: .immediate,
                    component: AnyComponent(PlainButtonComponent(
                        content: AnyComponent(BundleIconComponent(
                            name: "Chat/Context Menu/Help",
                            tintColor: theme.list.itemAccentColor
                        )),
                        minSize: CGSize(width: helpSide, height: helpSide),
                        action: { [weak self] in
                            self?.openInfo()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: helpSide, height: helpSide)
                )
                if let helpView = self.helpButton.view {
                    if helpView.superview == nil {
                        self.bannerBackgroundView.addSubview(helpView)
                    }
                    helpView.accessibilityLabel = strings.Wallet_Staking_Title
                    helpView.frame = CGRect(x: contentWidth - helpSize.width - 5.0, y: floorToScreenPixels((bannerHeight - helpSize.height) * 0.5), width: helpSize.width, height: helpSize.height)
                }
            }

            // Keyboard
            var keyboardSafeInsets = environment.safeInsets
            if !isLandscape {
                let keyboardSideInsets = environment.bottomEdgeSideInsets()
                keyboardSafeInsets.left = keyboardSideInsets.left
                keyboardSafeInsets.right = keyboardSideInsets.right
            }
            let keyboardSize = self.keyboard.update(
                transition: transition,
                component: AnyComponent(WalletSendKeyboardComponent(
                    theme: theme,
                    safeInsets: keyboardSafeInsets,
                    isLandscape: isLandscape,
                    mode: .decimal(separator: dateTimeFormat.decimalSeparator),
                    deleteTitle: strings.Common_Delete,
                    isEnabled: isEnabled && environment.isVisible,
                    action: { [weak self] action in
                        guard let self, !self.isInProgress else {
                            return
                        }
                        switch action {
                        case let .insertText(text):
                            if self.amountField.insertText(text) {
                                Haptics.hit()
                            }
                        case .deleteBackward:
                            if self.amountField.deleteBackward() {
                                Haptics.hit(0.4)
                            }
                        }
                    }
                )),
                environment: {},
                containerSize: availableSize
            )
            let keyboardFrame = CGRect(
                x: 0.0,
                y: availableSize.height - environment.additionalInsets.bottom - keyboardSize.height,
                width: keyboardSize.width,
                height: keyboardSize.height
            )
            if let keyboardView = self.keyboard.view {
                if keyboardView.superview == nil {
                    self.addSubview(keyboardView)
                }
                keyboardView.isUserInteractionEnabled = isEnabled
                transition.setFrame(view: keyboardView, frame: keyboardFrame)
            }

            // Action
            let hasAmount = self.amount > 0
            let maximum = self.maximumAmount(mode: component.mode)
            let exceedsMaximum = hasAmount && maximum.map { self.amount > $0 } == true
            let isOperationAllowed: Bool
            switch component.mode {
            case .stake:
                isOperationAllowed = self.info?.canStake ?? false
            case .unstake:
                isOperationAllowed = self.info.map { !$0.isHalted } ?? false
            }
            let actionButtonY = keyboardFrame.minY - 68.0
            let actionButtonInsets = environment.bottomEdgeSideInsets()
            let actionButtonWidth = isLandscape ? 350.0 : max(1.0, availableSize.width - actionButtonInsets.left - actionButtonInsets.right - 32.0)
            let buttonForeground = theme.list.itemCheckColors.foregroundColor
            var actionItems: [AnyComponentWithIdentity<Empty>] = [
                AnyComponentWithIdentity(id: "title", component: AnyComponent(Text(
                    text: component.mode == .stake ? strings.Wallet_Staking_Stake : strings.Wallet_Staking_Unstake,
                    font: Font.semibold(17.0),
                    color: buttonForeground
                )))
            ]
            if hasAmount {
                actionItems.append(AnyComponentWithIdentity(id: "amount", component: AnyComponent(HStack([
                    AnyComponentWithIdentity(id: "icon", component: AnyComponent(BundleIconComponent(
                        name: "Ads/TonAbout",
                        tintColor: buttonForeground,
                        maxSize: CGSize(width: 18.0, height: 18.0)
                    ))),
                    AnyComponentWithIdentity(id: "text", component: AnyComponent(Text(
                        text: formatTonAmountText(self.amount, dateTimeFormat: dateTimeFormat, maxDecimalPositions: self.inputMode == .fiat ? 2 : 9),
                        font: Font.semibold(17.0),
                        color: buttonForeground
                    )))
                ], spacing: 2.0))))
            }
            // A changed amount is not animated: a text never animates its size.
            let actionButtonTransition: ComponentTransition = self.lastActionAmount == self.amount ? transition : .immediate
            self.lastActionAmount = self.amount
            let actionButtonSize = self.actionButton.update(
                transition: actionButtonTransition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: buttonForeground,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                    ),
                    content: AnyComponentWithIdentity(id: "action", component: AnyComponent(HStack(actionItems, spacing: 6.0))),
                    isEnabled: hasAmount && maximum != nil && !exceedsMaximum && isOperationAllowed && isEnabled,
                    displaysProgress: self.isInProgress,
                    action: { [weak self] in
                        self?.performAction()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: actionButtonWidth, height: 52.0)
            )
            if let actionButtonView = self.actionButton.view {
                if actionButtonView.superview == nil {
                    self.addSubview(actionButtonView)
                }
                transition.setFrame(view: actionButtonView, frame: CGRect(
                    x: isLandscape ? floorToScreenPixels(contentMidX - actionButtonSize.width * 0.5) : actionButtonInsets.left + 16.0,
                    y: actionButtonY,
                    width: actionButtonSize.width,
                    height: actionButtonSize.height
                ))
            }

            // Balance and "All"
            let totalText = { (amount: Int64?) -> String in
                return amount.map { walletStakingGramsText($0, strings: strings, dateTimeFormat: dateTimeFormat) } ?? "–"
            }
            let balanceString: String
            switch component.mode {
            case .stake:
                balanceString = strings.Wallet_Send_Balance(totalText(self.balance)).string
            case .unstake:
                balanceString = strings.Wallet_Staking_StakedBalance(totalText(self.info?.staked)).string
            }
            let balanceSize = self.balanceText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: balanceString, font: Font.regular(14.0), textColor: theme.list.itemSecondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 24.0)
            )
            let balanceFrame = CGRect(
                x: floorToScreenPixels(contentMidX - balanceSize.width * 0.5),
                y: actionButtonY - 24.0 - floorToScreenPixels(balanceSize.height * 0.5),
                width: balanceSize.width,
                height: balanceSize.height
            )
            if let balanceView = self.balanceText.view {
                if balanceView.superview == nil {
                    self.addSubview(balanceView)
                }
                transition.setPosition(view: balanceView, position: balanceFrame.center)
                balanceView.bounds = CGRect(origin: .zero, size: balanceFrame.size)
            }
            let showAll = !isLandscape && maximum.map { $0 > 0 } == true
            let allSize = self.allButton.update(
                transition: .immediate,
                component: AnyComponent(PlainButtonComponent(
                    content: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: component.mode == .stake ? strings.Wallet_Staking_StakeAll : strings.Wallet_Staking_UnstakeAll,
                            font: Font.regular(14.0),
                            textColor: theme.list.itemAccentColor
                        )),
                        maximumNumberOfLines: 1
                    )),
                    minSize: CGSize(width: 0.0, height: 32.0),
                    action: { [weak self] in
                        self?.setAll()
                    },
                    isEnabled: showAll && isEnabled,
                    animateScale: false
                )),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 32.0)
            )
            let allFrame = CGRect(
                x: floorToScreenPixels(contentMidX - allSize.width * 0.5),
                y: balanceFrame.midY - 25.0 - floorToScreenPixels(allSize.height * 0.5),
                width: allSize.width,
                height: allSize.height
            )
            if let allView = self.allButton.view {
                if allView.superview == nil {
                    self.addSubview(allView)
                }
                transition.setFrame(view: allView, frame: allFrame)
                transition.setAlpha(view: allView, alpha: showAll ? 1.0 : 0.0)
                allView.isUserInteractionEnabled = showAll
            }

            // Amount
            var rateText = ""
            if hasAmount, let rate = self.rate {
                switch self.inputMode {
                case .gram:
                    rateText = "~" + formatTonFiatValue(self.amount, divide: true, rate: rate, currencySymbol: "", dateTimeFormat: dateTimeFormat) + " \(self.fiatCurrency.code)"
                case .fiat:
                    rateText = formatTonAmountText(self.amount, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 2)
                }
            }
            let showRate = !isLandscape && !rateText.isEmpty
            if showRate {
                self.lastRateText = rateText
                self.lastRateDisplaysGramIcon = self.inputMode == .fiat
            }
            let amountHeight: CGFloat = 74.0
            let topEdge = showBanner ? bannerFrame.maxY : headerOriginY + headerHeight
            let bottomEdge = showAll ? allFrame.minY : balanceFrame.minY
            let rateHeight: CGFloat = 25.0
            let centralHeight = amountHeight + (isLandscape ? 0.0 : rateHeight)
            let amountY = floorToScreenPixels(topEdge + max(0.0, (bottomEdge - topEdge - centralHeight) * 0.5))
            transition.setFrame(view: self.amountField, frame: CGRect(x: sideInset, y: amountY, width: contentWidth, height: amountHeight))
            self.amountField.update(
                mode: self.inputMode,
                amount: self.amount,
                rate: self.rate,
                fiatCurrency: self.fiatCurrency,
                dateTimeFormat: dateTimeFormat,
                theme: theme,
                isVisible: environment.isVisible,
                transition: transition
            )
            if self.needsFieldAmount {
                self.needsFieldAmount = false
                self.amountField.setAmount(self.amount)
            }
            let rateSize = self.rateButton.update(
                text: self.lastRateText,
                displaysGramIcon: self.lastRateDisplaysGramIcon,
                mode: self.inputMode,
                dateTimeFormat: dateTimeFormat,
                theme: theme,
                isVisible: environment.isVisible && showRate,
                isEnabled: showRate && isEnabled,
                timing: (self.amountField as? WalletSendAnimatedAmountField)?.motionTiming,
                maxWidth: contentWidth - 64.0
            )
            self.rateButton.bounds = CGRect(origin: .zero, size: rateSize)
            transition.setPosition(view: self.rateButton, position: CGPoint(x: contentMidX, y: amountY + amountHeight - 1.0 + rateSize.height * 0.5))
            let visibilityTransition: ComponentTransition = isFirstUpdate ? .immediate : .easeInOut(duration: 0.2)
            visibilityTransition.setAlpha(view: self.rateButton, alpha: showRate ? 1.0 : 0.0)
            visibilityTransition.setScale(view: self.rateButton, scale: showRate ? 1.0 : 0.01)

            let warningString: String
            if case .stake = component.mode, exceedsMaximum, let maximum, maximum > 0, let balance = self.balance, self.amount <= balance {
                // The balance would do, but not together with the reserve the deposit carries.
                warningString = strings.Wallet_Staking_StakeMaximum(walletStakingGramsText(maximum, strings: strings, dateTimeFormat: dateTimeFormat)).string
            } else {
                warningString = strings.Wallet_Send_InsufficientFunds
            }
            let warningSize = self.warningText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: warningString, font: Font.regular(14.0), textColor: theme.list.itemDestructiveColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 2
                )),
                environment: {},
                containerSize: CGSize(width: contentWidth, height: 50.0)
            )
            if let warningView = self.warningText.view {
                if warningView.superview == nil {
                    warningView.isUserInteractionEnabled = false
                    self.addSubview(warningView)
                }
                warningView.bounds = CGRect(origin: .zero, size: warningSize)
                let warningTop = amountY + amountHeight + (isLandscape ? 4.0 : rateSize.height + 8.0)
                transition.setPosition(view: warningView, position: CGPoint(x: contentMidX, y: warningTop + warningSize.height * 0.5))
                visibilityTransition.setAlpha(view: warningView, alpha: exceedsMaximum ? 1.0 : 0.0)
            }

            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The amount to stake or unstake.
public final class WalletStakingAmountScreen: ViewControllerComponentContainer {
    private let walletContext: WalletContext
    private var balanceRefreshDisposable: Disposable?

    public init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
        walletContext: WalletContext,
        mode: WalletStakingAmountMode,
        transferAnimation: WalletSendTransferAnimation? = nil,
        completed: @escaping () -> Void = {}
    ) {
        self.walletContext = walletContext
        let updatedPresentationData = presentationDataWithDefaultAccent(updatedPresentationData ?? (
            initial: context.sharedContext.currentPresentationData.with { $0 },
            signal: context.sharedContext.presentationData
        ))
        super.init(
            context: context,
            component: WalletStakingAmountScreenComponent(
                context: context,
                updatedPresentationData: updatedPresentationData,
                walletContext: walletContext,
                mode: mode,
                transferAnimation: transferAnimation,
                completed: completed
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default,
            updatedPresentationData: updatedPresentationData
        )

        self.navigationPresentation = .modal
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(customView: UIView())
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.balanceRefreshDisposable?.dispose()
    }

    override public func preferredContentSizeForLayout(_ layout: ContainerViewLayout) -> CGSize? {
        guard layout.metrics.widthClass == .regular else {
            return nil
        }
        return CGSize(
            width: min(480.0, layout.size.width - 20.0),
            height: min(layout.size.width, layout.size.height) - 88.0
        )
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        if self.balanceRefreshDisposable == nil {
            self.balanceRefreshDisposable = self.walletContext.refreshBalance()
        }
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        (self.node.hostView.componentView as? WalletStakingAmountScreenComponent.View)?.viewDidAppear()
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        self.balanceRefreshDisposable?.dispose()
        self.balanceRefreshDisposable = nil
    }
}

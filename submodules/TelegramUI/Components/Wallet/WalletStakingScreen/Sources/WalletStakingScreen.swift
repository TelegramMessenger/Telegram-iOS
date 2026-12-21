import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import WalletContext
import TelegramPresentationData
import TelegramStringFormatting
import ComponentFlow
import ViewControllerComponent
import SheetComponent
import BalancedTextComponent
import BundleIconComponent
import MultilineTextComponent
import LottieComponent
import PremiumDiamondComponent
import GlassBarButtonComponent
import ButtonComponent
import InfoParagraphComponent
import TableComponent

public enum WalletStakingScreenMode: Equatable {
    /// What staking is, with a button that starts it.
    case intro
    /// What staking is, from the form: the button only closes the sheet.
    case info
    /// What is staked, with Unstake and Stake More.
    case position
    /// A withdrawal that waits for the round to end; `closesAt` nil is one already paid.
    case withdrawal(amount: Int64?, closesAt: Int32?)
}

private final class WalletStakingSheetContent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let walletContext: WalletContext
    let mode: WalletStakingScreenMode
    let stake: () -> Void
    let unstake: () -> Void
    let animateOut: ActionSlot<Action<()>>
    let getController: () -> ViewController?

    init(
        walletContext: WalletContext,
        mode: WalletStakingScreenMode,
        stake: @escaping () -> Void,
        unstake: @escaping () -> Void,
        animateOut: ActionSlot<Action<()>>,
        getController: @escaping () -> ViewController?
    ) {
        self.walletContext = walletContext
        self.mode = mode
        self.stake = stake
        self.unstake = unstake
        self.animateOut = animateOut
        self.getController = getController
    }

    static func ==(lhs: WalletStakingSheetContent, rhs: WalletStakingSheetContent) -> Bool {
        if lhs.walletContext !== rhs.walletContext {
            return false
        }
        if lhs.mode != rhs.mode {
            return false
        }
        return true
    }

    final class State: ComponentState {
        private let animateOut: ActionSlot<Action<()>>
        private let getController: () -> ViewController?
        fileprivate let playButtonAnimation = ActionSlot<Void>()
        private var didPlayButtonAnimation = false
        fileprivate var info: WalletStakingInfo?
        fileprivate var fiat: WalletContext.FiatState
        private var disposable: Disposable?
        private var updatesDisposable: Disposable?
        private var timer: SwiftSignalKit.Timer?

        init(
            walletContext: WalletContext,
            mode: WalletStakingScreenMode,
            animateOut: ActionSlot<Action<()>>,
            getController: @escaping () -> ViewController?
        ) {
            self.animateOut = animateOut
            self.getController = getController
            self.info = walletContext.staking.infoValue
            self.fiat = walletContext.stateValue.fiat

            super.init()

            self.updatesDisposable = walletContext.staking.beginUpdates()
            self.disposable = (combineLatest(walletContext.staking.info, walletContext.state |> map { $0.fiat } |> distinctUntilChanged)
            |> deliverOnMainQueue).start(next: { [weak self] info, fiat in
                guard let self, self.info != info || self.fiat != fiat else {
                    return
                }
                self.info = info
                self.fiat = fiat
                self.updated(transition: .immediate)
            })
            if case .withdrawal(_, .some) = mode {
                let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: { [weak self] in
                    self?.updated(transition: .immediate)
                }, queue: Queue.mainQueue())
                self.timer = timer
                timer.start()
            }
        }

        deinit {
            self.disposable?.dispose()
            self.updatesDisposable?.dispose()
            self.timer?.invalidate()
        }

        private var buttonIcons: [WalletStakingButtonIcon: (image: UIImage?, color: UIColor)] = [:]
        fileprivate func buttonIcon(_ icon: WalletStakingButtonIcon, color: UIColor) -> UIImage? {
            if let current = self.buttonIcons[icon], current.color == color {
                return current.image
            }
            let image = generateWalletStakingButtonIcon(icon, color: color)
            self.buttonIcons[icon] = (image, color)
            return image
        }

        func playButtonAnimationIfNeeded() {
            guard !self.didPlayButtonAnimation else {
                return
            }
            self.didPlayButtonAnimation = true
            self.playButtonAnimation.invoke(Void())
        }

        func dismiss(completion: (() -> Void)? = nil) {
            guard let controller = self.getController() as? WalletStakingScreen else {
                return
            }
            self.animateOut.invoke(Action { [weak controller] _ in
                controller?.dismiss(completion: nil)
                completion?()
            })
        }
    }

    func makeState() -> State {
        return State(walletContext: self.walletContext, mode: self.mode, animateOut: self.animateOut, getController: self.getController)
    }

    private static func amountText(_ text: String, color: UIColor, accentColor: UIColor, maxWidth: CGFloat) -> NSAttributedString {
        func make(scale: CGFloat) -> NSAttributedString {
            let result = NSMutableAttributedString(string: text, font: Font.with(size: floor(48.0 * scale), design: .round, weight: .bold), textColor: color)
            result.append(NSAttributedString(string: " GRAM", font: Font.with(size: floor(30.0 * scale), design: .round, weight: .bold), textColor: accentColor))
            return result
        }
        let result = make(scale: 1.0)
        let width = result.size().width
        if width > maxWidth, width > 0.0 {
            return make(scale: max(0.3, maxWidth / width))
        }
        return result
    }

    static var body: Body {
        let closeButton = Child(GlassBarButtonComponent.self)
        let diamond = Child(PremiumDiamondComponent.self)
        let title = Child(MultilineTextComponent.self)
        let subtitle = Child(MultilineTextComponent.self)
        let list = Child(List<Empty>.self)
        let table = Child(TableComponent.self)
        let primaryButton = Child(ButtonComponent.self)
        let secondaryButton = Child(ButtonComponent.self)

        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            let component = context.component
            let state = context.state
            let theme = environment.theme
            let strings = environment.strings
            let dateTimeFormat = environment.dateTimeFormat

            let sideInset: CGFloat = 30.0 + environment.safeInsets.left
            let textColor = theme.actionSheet.primaryTextColor
            let secondaryTextColor = theme.list.itemSecondaryTextColor
            let contentWidth = context.availableSize.width - sideInset * 2.0

            var contentSize = CGSize(width: context.availableSize.width, height: 10.0)

            let diamond = diamond.update(
                component: PremiumDiamondComponent(theme: theme),
                availableSize: CGSize(width: context.availableSize.width, height: 164.0),
                transition: context.transition
            )
            context.add(diamond
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + 59.0 + 8.0))
            )
            contentSize.height += 118.0 + 8.0

            let titleText: NSAttributedString
            var subtitleText: String?
            switch component.mode {
            case .intro, .info:
                titleText = NSAttributedString(string: strings.Wallet_Staking_Title, font: Font.bold(24.0), textColor: textColor)
            case .position:
                titleText = NSAttributedString(string: strings.Wallet_Staking_YourStake, font: Font.bold(24.0), textColor: textColor)
            case let .withdrawal(amount, _):
                if let amount {
                    titleText = Self.amountText(
                        formatTonAmountText(amount, dateTimeFormat: dateTimeFormat, showPlus: true, maxDecimalPositions: 2),
                        color: theme.list.itemDisclosureActions.constructive.fillColor, accentColor: theme.list.itemAccentColor, maxWidth: contentWidth
                    )
                    if let rate = state.fiat.selectedRate, rate.unitsPerGram.isFinite, rate.unitsPerGram > 0.0 {
                        subtitleText = formatTonFiatValue(amount, rate: rate.unitsPerGram, currencySymbol: state.fiat.selectedCurrency.symbol, dateTimeFormat: dateTimeFormat)
                    }
                } else {
                    titleText = NSAttributedString(string: strings.Wallet_Staking_WithdrawalReason, font: Font.bold(24.0), textColor: textColor)
                }
            }
            let title = title.update(
                component: MultilineTextComponent(
                    text: .plain(titleText),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 1
                ),
                availableSize: CGSize(width: contentWidth, height: context.availableSize.height),
                transition: .immediate
            )
            context.add(title
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + title.size.height / 2.0))
            )
            contentSize.height += title.size.height

            if let subtitleText {
                contentSize.height += 2.0
                let subtitle = subtitle.update(
                    component: MultilineTextComponent(
                        text: .plain(NSAttributedString(string: subtitleText, font: Font.regular(15.0), textColor: secondaryTextColor)),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 1
                    ),
                    availableSize: CGSize(width: contentWidth, height: context.availableSize.height),
                    transition: .immediate
                )
                context.add(subtitle
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + subtitle.size.height / 2.0))
                )
                contentSize.height += subtitle.size.height
            }

            func valueText(_ text: String, font: UIFont = Font.regular(15.0), color: UIColor? = nil) -> AnyComponent<Empty> {
                return AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: text, font: font, textColor: color ?? textColor)),
                    maximumNumberOfLines: 1
                ))
            }
            let gramIcon = AnyComponent<Empty>(BundleIconComponent(name: "Wallet/TransactionGram", tintColor: nil, maxSize: CGSize(width: 20.0, height: 20.0)))
            let tableWidth = context.availableSize.width - 32.0 - environment.safeInsets.left * 2.0

            switch component.mode {
            case .position:
                contentSize.height += 28.0
                func amountValue(_ amount: Int64, maxDecimalPositions: Int) -> AnyComponent<Empty> {
                    var items: [AnyComponentWithIdentity<Empty>] = [
                        AnyComponentWithIdentity(id: "icon", component: gramIcon),
                        AnyComponentWithIdentity(id: "amount", component: valueText(formatTonAmountText(amount, dateTimeFormat: dateTimeFormat, maxDecimalPositions: maxDecimalPositions), font: Font.semibold(15.0)))
                    ]
                    if let rate = state.fiat.selectedRate, rate.unitsPerGram.isFinite, rate.unitsPerGram > 0.0 {
                        let fiatText = formatTonFiatValue(amount, rate: rate.unitsPerGram, currencySymbol: state.fiat.selectedCurrency.symbol, dateTimeFormat: dateTimeFormat)
                        items.append(AnyComponentWithIdentity(id: "fiat", component: valueText("≈ \(fiatText)", color: secondaryTextColor)))
                    }
                    return AnyComponent(HStack(items, spacing: 3.0))
                }
                let percent = walletStakingPercentText(apr: state.info?.apr ?? 0.0, dateTimeFormat: dateTimeFormat)
                let rateString = strings.Wallet_Staking_RatePerYear(percent)
                let rateText = NSMutableAttributedString(string: rateString.string, font: Font.regular(15.0), textColor: textColor)
                for range in rateString.ranges {
                    rateText.addAttribute(.font, value: Font.semibold(15.0), range: range.range)
                }
                var tableItems: [TableComponent.Item] = [
                    TableComponent.Item(id: "staked", title: strings.Wallet_Staking_Staked, component: amountValue(state.info?.staked ?? 0, maxDecimalPositions: 2)),
                    TableComponent.Item(id: "rate", title: strings.Wallet_Staking_Rate, component: AnyComponent(MultilineTextComponent(text: .plain(rateText), maximumNumberOfLines: 1)))
                ]
                // Income, in the history's colour for money coming in, without a fiat value: two decimals from a
                // hundredth of a Gram up, four below.
                func profitValue(_ amount: Int64) -> AnyComponent<Empty> {
                    let maxDecimalPositions = amount.magnitude >= 10_000_000 ? 2 : 4
                    return AnyComponent(HStack([
                        AnyComponentWithIdentity(id: "icon", component: gramIcon),
                        AnyComponentWithIdentity(id: "amount", component: valueText(formatTonAmountText(amount, dateTimeFormat: dateTimeFormat, showPlus: amount > 0, maxDecimalPositions: maxDecimalPositions), font: Font.semibold(15.0), color: amount > 0 ? theme.list.itemDisclosureActions.constructive.fillColor : nil))
                    ], spacing: 3.0))
                }
                // A forecast under a thousandth of a Gram says nothing: its row is left out.
                func addForecast(id: String, title: String, amount: Int64?) {
                    if let amount, amount >= 1_000_000 {
                        tableItems.append(TableComponent.Item(id: id, title: title, component: profitValue(amount)))
                    }
                }
                addForecast(id: "daily", title: strings.Wallet_Staking_DailyProfit, amount: state.info?.dailyProfit)
                addForecast(id: "monthly", title: strings.Wallet_Staking_MonthlyProfit, amount: state.info?.monthlyProfit)
                // The server sends no yearly forecast: the stake at the current rate, as the banner's "per year".
                addForecast(id: "yearly", title: strings.Wallet_Staking_YearlyProfit, amount: state.info.map { WalletContext.stakingYearlyReward(amount: $0.staked, apr: $0.apr) })
                if let earnedTotal = state.info?.earnedTotal {
                    tableItems.append(TableComponent.Item(id: "earned", title: strings.Wallet_Staking_LifetimeEarnings, component: profitValue(earnedTotal)))
                }
                let table = table.update(
                    component: TableComponent(theme: theme, items: tableItems),
                    availableSize: CGSize(width: tableWidth, height: .greatestFiniteMagnitude),
                    transition: .immediate
                )
                context.add(table
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + table.size.height / 2.0))
                )
                contentSize.height += table.size.height + 24.0
            case .intro, .info:
                contentSize.height += subtitleText == nil ? 28.0 : 20.0
                let percent = walletStakingPercentText(apr: state.info?.apr ?? 0.0, dateTimeFormat: dateTimeFormat)
                let items: [AnyComponentWithIdentity<Empty>] = [
                    AnyComponentWithIdentity(id: "earn", component: AnyComponent(InfoParagraphComponent(
                        title: strings.Wallet_Staking_EarnTitle,
                        titleColor: textColor,
                        text: strings.Wallet_Staking_EarnText(percent).string,
                        textColor: secondaryTextColor,
                        accentColor: theme.list.itemAccentColor,
                        iconName: "Wallet/InfoStore",
                        iconColor: theme.list.itemAccentColor
                    ))),
                    AnyComponentWithIdentity(id: "withdraw", component: AnyComponent(InfoParagraphComponent(
                        title: strings.Wallet_Staking_WithdrawTitle,
                        titleColor: textColor,
                        text: strings.Wallet_Staking_WithdrawText,
                        textColor: secondaryTextColor,
                        accentColor: theme.list.itemAccentColor,
                        iconName: "Ads/Withdrawal",
                        iconColor: theme.list.itemAccentColor
                    )))
                ]
                let list = list.update(
                    component: List(items),
                    availableSize: CGSize(width: context.availableSize.width - sideInset - 6.0, height: 10000.0),
                    transition: context.transition
                )
                context.add(list
                    .position(CGPoint(x: context.availableSize.width / 2.0 + 12.0, y: contentSize.height + list.size.height / 2.0))
                )
                contentSize.height += list.size.height + 24.0
            case let .withdrawal(_, closesAt):
                contentSize.height += 20.0
                let now = walletStakingCurrentTimestamp()
                let statusText: String
                if let closesAt, closesAt > now {
                    statusText = strings.Wallet_Staking_StatusUnlocksIn(walletStakingCountdownText(until: closesAt, now: now)).string
                } else {
                    statusText = strings.Wallet_Staking_StatusCompleted
                }
                func value(_ text: String) -> AnyComponent<Empty> {
                    return AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: text, font: Font.with(size: 15.0, traits: .monospacedNumbers), textColor: textColor)),
                        maximumNumberOfLines: 1
                    ))
                }
                let table = table.update(
                    component: TableComponent(theme: theme, items: [
                        TableComponent.Item(id: "reason", title: strings.Wallet_Staking_Reason, component: value(strings.Wallet_Staking_WithdrawalReason)),
                        TableComponent.Item(id: "status", title: strings.Wallet_Staking_Status, component: value(statusText))
                    ]),
                    availableSize: CGSize(width: tableWidth, height: .greatestFiniteMagnitude),
                    transition: .immediate
                )
                context.add(table
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + table.size.height / 2.0))
                )
                contentSize.height += table.size.height + 24.0
            }

            let closeButton = closeButton.update(
                component: GlassBarButtonComponent(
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
                    action: { [weak state] _ in
                        state?.dismiss()
                    }
                ),
                availableSize: CGSize(width: 44.0, height: 44.0),
                transition: .immediate
            )
            context.add(closeButton
                .position(CGPoint(x: 16.0 + closeButton.size.width / 2.0, y: 16.0 + closeButton.size.height / 2.0))
            )

            let buttonBackground = ButtonComponent.Background(
                style: .glass,
                color: theme.list.itemCheckColors.fillColor,
                foreground: theme.list.itemCheckColors.foregroundColor,
                pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
            )
            func buttonTitle(_ text: String, icon: WalletStakingButtonIcon? = nil, color: UIColor? = nil) -> AnyComponentWithIdentity<Empty> {
                let color = color ?? theme.list.itemCheckColors.foregroundColor
                let title = AnyComponent<Empty>(Text(text: text, font: Font.semibold(17.0), color: color))
                guard let icon else {
                    return AnyComponentWithIdentity(id: AnyHashable(text), component: title)
                }
                return AnyComponentWithIdentity(id: AnyHashable(text), component: AnyComponent(HStack([
                    AnyComponentWithIdentity(id: "icon", component: AnyComponent(Image(image: state.buttonIcon(icon, color: color), size: CGSize(width: 16.0, height: 16.0)))),
                    AnyComponentWithIdentity(id: "title", component: title)
                ], spacing: 8.0)))
            }

            let info = state.info
            if case .position = component.mode {
                let spacing: CGFloat = 10.0
                let buttonSize = CGSize(width: floorToScreenPixels((contentWidth - spacing) * 0.5), height: 52.0)
                let secondaryButton = secondaryButton.update(
                    component: ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: theme.list.itemDestructiveColor,
                            foreground: .white,
                            pressedColor: theme.list.itemDestructiveColor.withMultipliedAlpha(0.9)
                        ),
                        content: buttonTitle(strings.Wallet_Staking_Unstake, icon: .minus, color: .white),
                        isEnabled: info.map { !$0.isHalted && $0.staked > 0 } ?? false,
                        action: { [weak state] in
                            state?.dismiss(completion: component.unstake)
                        }
                    ),
                    availableSize: buttonSize,
                    transition: .immediate
                )
                context.add(secondaryButton
                    .position(CGPoint(x: sideInset + buttonSize.width * 0.5, y: contentSize.height + secondaryButton.size.height / 2.0))
                )
                let primaryButton = primaryButton.update(
                    component: ButtonComponent(
                        background: buttonBackground,
                        content: buttonTitle(strings.Wallet_Staking_StakeMore, icon: .plus),
                        isEnabled: info?.canStake ?? false,
                        action: { [weak state] in
                            state?.dismiss(completion: component.stake)
                        }
                    ),
                    availableSize: buttonSize,
                    transition: .immediate
                )
                context.add(primaryButton
                    .position(CGPoint(x: context.availableSize.width - sideInset - buttonSize.width * 0.5, y: contentSize.height + primaryButton.size.height / 2.0))
                )
                contentSize.height += primaryButton.size.height
            } else {
                let content: AnyComponentWithIdentity<Empty>
                var isEnabled = true
                var completion: (() -> Void)?
                switch component.mode {
                case .intro:
                    content = buttonTitle(strings.Wallet_Staking_StakeGrams)
                    isEnabled = info?.canStake ?? false
                    completion = component.stake
                case .withdrawal, .position:
                    content = buttonTitle(strings.Common_OK)
                case .info:
                    content = AnyComponentWithIdentity(id: "understood", component: AnyComponent(HStack([
                        AnyComponentWithIdentity(id: "icon", component: AnyComponent(LottieComponent(
                            content: LottieComponent.AppBundleContent(name: "anim_ok"),
                            color: theme.list.itemCheckColors.foregroundColor,
                            startingPosition: .begin,
                            size: CGSize(width: 28.0, height: 28.0),
                            playOnce: state.playButtonAnimation
                        ))),
                        AnyComponentWithIdentity(id: "title", component: AnyComponent(Text(
                            text: strings.Wallet_Staking_Understood,
                            font: Font.semibold(17.0),
                            color: theme.list.itemCheckColors.foregroundColor
                        )))
                    ], spacing: 2.0)))
                }
                let primaryButton = primaryButton.update(
                    component: ButtonComponent(
                        background: buttonBackground,
                        content: content,
                        isEnabled: isEnabled,
                        action: { [weak state] in
                            state?.dismiss(completion: completion)
                        }
                    ),
                    availableSize: CGSize(width: contentWidth, height: 52.0),
                    transition: .immediate
                )
                context.add(primaryButton
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + primaryButton.size.height / 2.0))
                )
                contentSize.height += primaryButton.size.height
                if case .info = component.mode {
                    state.playButtonAnimationIfNeeded()
                }
            }
            contentSize.height += 30.0

            return contentSize
        }
    }
}

private final class WalletStakingSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let walletContext: WalletContext
    let mode: WalletStakingScreenMode
    let stake: () -> Void
    let unstake: () -> Void

    init(walletContext: WalletContext, mode: WalletStakingScreenMode, stake: @escaping () -> Void, unstake: @escaping () -> Void) {
        self.walletContext = walletContext
        self.mode = mode
        self.stake = stake
        self.unstake = unstake
    }

    static func ==(lhs: WalletStakingSheetComponent, rhs: WalletStakingSheetComponent) -> Bool {
        return lhs.walletContext === rhs.walletContext && lhs.mode == rhs.mode
    }

    static var body: Body {
        let sheet = Child(SheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller

            let sheet = sheet.update(
                component: SheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(WalletStakingSheetContent(
                        walletContext: context.component.walletContext,
                        mode: context.component.mode,
                        stake: context.component.stake,
                        unstake: context.component.unstake,
                        animateOut: animateOut,
                        getController: controller
                    )),
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    followContentSizeChanges: true,
                    clipsContent: true,
                    autoAnimateOut: false,
                    animateOut: animateOut,
                    onPan: {
                    },
                    willDismiss: {
                    }
                ),
                environment: {
                    environment
                    SheetComponentEnvironment(
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        hasInputHeight: !environment.inputHeight.isZero,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            if animated {
                                if let controller = controller() as? WalletStakingScreen {
                                    animateOut.invoke(Action { _ in
                                        controller.dismiss(completion: nil)
                                    })
                                }
                            } else {
                                if let controller = controller() as? WalletStakingScreen {
                                    controller.dismiss(completion: nil)
                                }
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

public final class WalletStakingScreen: ViewControllerComponentContainer {
    public init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
        walletContext: WalletContext,
        mode: WalletStakingScreenMode,
        stake: @escaping () -> Void = {},
        unstake: @escaping () -> Void = {}
    ) {
        super.init(
            context: context,
            component: WalletStakingSheetComponent(
                walletContext: walletContext,
                mode: mode,
                stake: stake,
                unstake: unstake
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default,
            updatedPresentationData: updatedPresentationData
        )

        self.navigationPresentation = .flatModal
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.view.disablesInteractiveModalDismiss = true
    }
}

import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import Markdown
import TextFormat
import TelegramPresentationData
import ViewControllerComponent
import SheetComponent
import BalancedTextComponent
import MultilineTextComponent
import BundleIconComponent
import ButtonComponent
import ItemListUI
import AccountContext
import PresentationDataUtils
import ListSectionComponent
import TelegramStringFormatting
import UndoUI
import ListActionItemComponent
import ChatScheduleTimeController
import TabSelectorComponent
import PresentationDataUtils
import BalanceNeededScreen
import GlassBarButtonComponent
import GlassBackgroundComponent
import WalletContext
import PlainButtonComponent
import PeerWalletScreen

private let amountTag = GenericComponentViewTag()

private final class SheetContent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let mode: StarsWithdrawScreen.Mode
    let controller: () -> ViewController?
    let dismiss: () -> Void
    
    init(
        context: AccountContext,
        mode: StarsWithdrawScreen.Mode,
        controller: @escaping () -> ViewController?,
        dismiss: @escaping () -> Void
    ) {
        self.context = context
        self.mode = mode
        self.controller = controller
        self.dismiss = dismiss
    }
    
    static func ==(lhs: SheetContent, rhs: SheetContent) -> Bool {
        return true
    }
    
    static var body: (CombinedComponentContext<SheetContent>) -> CGSize {
        let closeButton = Child(GlassBarButtonComponent.self)
        let balance = Child(BalanceComponent.self)
        let title = Child(Text.self)
        let currencyToggle = Child(TabSelectorComponent.self)
        let amountSection = Child(ListSectionComponent.self)
        let amountAdditionalLabel = Child(MultilineTextComponent.self)
        let periodSection = Child(ListSectionComponent.self)
        let timestampSection = Child(ListSectionComponent.self)
        let onlyTonSection = Child(ListSectionComponent.self)
        let button = Child(ButtonComponent.self)
        let durationPicker = Child(MenuComponent.self)
        
        let body: (CombinedComponentContext<SheetContent>) -> CGSize = { (context: CombinedComponentContext<SheetContent>) -> CGSize in
            let environment = context.environment[EnvironmentType.self]
            let component = context.component
            let state = context.state
            
            state.component = component
            
            let controller = environment.controller
            if let controller = controller() as? StarsWithdrawScreen {
                controller.updateInProgress = { [weak state] value in
                    guard let state, state.inProgress != value else {
                        return
                    }
                    state.inProgress = value
                    state.updated(transition: .immediate)
                }
            }
            
            let theme = environment.theme.withModalBlocksBackground()
            let strings = environment.strings
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            
            let sideInset: CGFloat = 16.0
            var contentSize = CGSize(width: context.availableSize.width, height: 18.0)
            
            let constrainedTitleWidth = context.availableSize.width - 16.0 * 2.0
                        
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
                    action: { _ in
                        component.dismiss()
                    }
                ),
                availableSize: CGSize(width: 44.0, height: 44.0),
                transition: .immediate
            )
            context.add(closeButton
                .position(CGPoint(x: 16.0 + closeButton.size.width / 2.0, y: 16.0 + closeButton.size.height / 2.0))
            )
            
            let titleString: String
            let amountTitle: String
            let amountPlaceholder: String
            var amountLabel: String?
            var amountRightLabel: String?
            
            let minAmount: StarsAmount?
            var allowZero = false
            let maxAmount: StarsAmount?
            
            let withdrawConfiguration = StarsWithdrawConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
            let resaleConfiguration = StarsSubscriptionConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
            
            switch component.mode {
            case let .withdraw(status, _):
                titleString = environment.strings.Stars_Withdraw_Title
                amountTitle = environment.strings.Stars_Withdraw_AmountTitle
                amountPlaceholder = environment.strings.Stars_Withdraw_AmountPlaceholder
                
                minAmount = withdrawConfiguration.minWithdrawAmount.flatMap { StarsAmount(value: $0, nanos: 0) }
                maxAmount = status.balances.availableBalance.amount
            case .accountWithdraw:
                titleString = environment.strings.Stars_Withdraw_Title
                amountTitle = environment.strings.Stars_Withdraw_AmountTitle
                amountPlaceholder = environment.strings.Stars_Withdraw_AmountPlaceholder
                
                minAmount = withdrawConfiguration.minWithdrawAmount.flatMap { StarsAmount(value: $0, nanos: 0) }
                maxAmount = state.starsBalance
            case .paidMedia:
                titleString = environment.strings.Stars_PaidContent_Title
                amountTitle = environment.strings.Stars_PaidContent_AmountTitle
                amountPlaceholder = environment.strings.Stars_PaidContent_AmountPlaceholder
               
                minAmount = StarsAmount(value: 1, nanos: 0)
                maxAmount = withdrawConfiguration.maxPaidMediaAmount.flatMap { StarsAmount(value: $0, nanos: 0) }
                
                if let usdWithdrawRate = withdrawConfiguration.usdWithdrawRate, let amount = state.amount, amount > StarsAmount.zero {
                    let usdRate = Double(usdWithdrawRate) / 1000.0 / 100.0
                    amountLabel = "~\(formatTonUsdValue(amount.value, divide: false, rate: usdRate, dateTimeFormat: environment.dateTimeFormat))"
                }
            case .reaction:
                titleString = environment.strings.Stars_SendStars_Title
                amountTitle = environment.strings.Stars_SendStars_AmountTitle
                amountPlaceholder = environment.strings.Stars_SendStars_AmountPlaceholder
                
                minAmount = StarsAmount(value: 1, nanos: 0)
                maxAmount = withdrawConfiguration.maxPaidMediaAmount.flatMap { StarsAmount(value: $0, nanos: 0) }
            case let .starGiftResell(_, update, _):
                titleString = update ? environment.strings.Stars_SellGift_EditTitle : environment.strings.Stars_SellGift_Title
                amountPlaceholder = environment.strings.Stars_SellGift_AmountPlaceholder
                
                switch state.currency {
                case .stars:
                    amountTitle = environment.strings.Stars_SellGift_AmountTitle
                    minAmount = StarsAmount(value: resaleConfiguration.starGiftResaleMinStarsAmount, nanos: 0)
                    maxAmount = StarsAmount(value: resaleConfiguration.starGiftResaleMaxStarsAmount, nanos: 0)
                case .ton:
                    amountTitle = environment.strings.Stars_SellGift_TonAmountTitle
                    #if DEBUG
                    minAmount = StarsAmount(value: 48000000000, nanos: 0)
                    #else
                    minAmount = StarsAmount(value: resaleConfiguration.starGiftResaleMinTonAmount, nanos: 0)
                    #endif
                    maxAmount = StarsAmount(value: resaleConfiguration.starGiftResaleMaxTonAmount, nanos: 0)
                }
            case let .paidMessages(_, minAmountValue, _, _, _):
                titleString = environment.strings.Stars_SendMessage_AdjustmentTitle
                amountTitle = environment.strings.Stars_SendMessage_AdjustmentSectionHeader
                amountPlaceholder = environment.strings.Stars_SendMessage_AdjustmentPlaceholder
                
                minAmount = StarsAmount(value: minAmountValue, nanos: 0)
                maxAmount = StarsAmount(value: resaleConfiguration.paidMessageMaxAmount, nanos: 0)
            case let .suggestedPost(mode, _, _, _):
                switch mode {
                case .sender:
                    titleString = environment.strings.Chat_PostSuggestion_Suggest_TitleCreate
                case .admin:
                    titleString = environment.strings.Chat_PostSuggestion_Suggest_TitleEdit
                }
                switch state.currency {
                case .stars:
                    amountTitle = environment.strings.Chat_PostSuggestion_Suggest_PriceSectionStars
                    maxAmount = StarsAmount(value: resaleConfiguration.channelMessageSuggestionMaxStarsAmount, nanos: 0)
                    minAmount = StarsAmount(value: resaleConfiguration.channelMessageSuggestionMinStarsAmount, nanos: 0)
                case .ton:
                    amountTitle = environment.strings.Chat_PostSuggestion_Suggest_PriceSectionTon
                    maxAmount = StarsAmount(value: resaleConfiguration.channelMessageSuggestionMaxTonAmount, nanos: 0)
                    minAmount = StarsAmount(value: 0, nanos: 0)
                }
                amountPlaceholder = environment.strings.Chat_PostSuggestion_Suggest_PricePlaceholder
                allowZero = true
                
                if let usdWithdrawRate = withdrawConfiguration.usdWithdrawRate, let tonUsdRate = withdrawConfiguration.tonUsdRate, let amount = state.amount, amount > StarsAmount.zero {
                    switch state.currency {
                    case .stars:
                        let usdRate = Double(usdWithdrawRate) / 1000.0 / 100.0
                        amountLabel = "~\(formatTonUsdValue(amount.value, divide: false, rate: usdRate, dateTimeFormat: environment.dateTimeFormat))"
                    case .ton:
                        let usdRate = Double(tonUsdRate) / 1000.0 / 1000000.0
                        amountLabel = "~\(formatTonUsdValue(amount.value, divide: false, rate: usdRate, dateTimeFormat: environment.dateTimeFormat))"
                    }
                }
            case let .starGiftOffer(_, gift, _):
                titleString = environment.strings.Gift_Offer_Title
                switch state.currency {
                case .stars:
                    amountTitle = environment.strings.Gift_Offer_PriceSectionStars
                    minAmount = StarsAmount(value: gift.minOfferStars ?? resaleConfiguration.starGiftResaleMinStarsAmount, nanos: 0)
                    maxAmount = StarsAmount(value: resaleConfiguration.starGiftResaleMaxStarsAmount, nanos: 0)
                case .ton:
                    amountTitle = environment.strings.Gift_Offer_PriceSectionTon
                    minAmount = StarsAmount(value: resaleConfiguration.starGiftResaleMinTonAmount, nanos: 0)
                    maxAmount = StarsAmount(value: resaleConfiguration.starGiftResaleMaxTonAmount, nanos: 0)
                }
                
                amountPlaceholder = environment.strings.Gift_Offer_PricePlaceholder
                
                if let usdWithdrawRate = withdrawConfiguration.usdWithdrawRate, let tonUsdRate = withdrawConfiguration.tonUsdRate, let amount = state.amount, amount > StarsAmount.zero {
                    switch state.currency {
                    case .stars:
                        let usdRate = Double(usdWithdrawRate) / 1000.0 / 100.0
                        amountLabel = "~\(formatTonUsdValue(amount.value, divide: false, rate: usdRate, dateTimeFormat: environment.dateTimeFormat))"
                    case .ton:
                        let usdRate = Double(tonUsdRate) / 1000.0 / 1000000.0
                        amountLabel = "~\(formatTonUsdValue(amount.value, divide: false, rate: usdRate, dateTimeFormat: environment.dateTimeFormat))"
                    }
                }
            case let .starGiftOnchainOffer(gift, _):
                titleString = environment.strings.Gift_Offer_Title
                amountTitle = environment.strings.Gift_Offer_PriceSectionTon
                amountPlaceholder = environment.strings.Gift_Offer_PricePlaceholder
                // The gift's own floor (`offer_min_amount`) when the server sets one, never below the general minimum,
                // rounded up to tenths of a Gram (11.89 → 11.9, 11.99 → 12).
                let minOfferStep: Int64 = 100_000_000
                let minOffer = max(starGiftOnchainOfferMinAmount, gift.minOfferNanotons ?? 0)
                minAmount = StarsAmount(value: (minOffer + minOfferStep - 1) / minOfferStep * minOfferStep, nanos: 0)
                maxAmount = StarsAmount(value: starGiftOnchainOfferMaxAmount, nanos: 0)
                
                if let tonUsdRate = withdrawConfiguration.tonUsdRate, let amount = state.amount, amount > StarsAmount.zero {
                    let usdRate = Double(tonUsdRate) / 1000.0 / 1000000.0
                    amountLabel = formatTonUsdValue(amount.value, divide: false, rate: usdRate, dateTimeFormat: environment.dateTimeFormat)
                }
            }
            
            let title = title.update(
                component: Text(text: titleString, font: Font.bold(17.0), color: theme.list.itemPrimaryTextColor),
                availableSize: CGSize(width: constrainedTitleWidth, height: context.availableSize.height),
                transition: .immediate
            )
            context.add(title
                .position(CGPoint(x: context.availableSize.width / 2.0, y: 38.0))
            )
            contentSize.height += title.size.height
            contentSize.height += 56.0
            
            var displayBalance = false
            var currentBalance = state.currency == .stars ? state.starsBalance : state.tonBalance
            switch component.mode {
            case .accountWithdraw, .reaction:
                displayBalance = true
            case let .suggestedPost(mode, _, _, _):
                switch mode {
                case let .sender(_, isFromAdmin):
                    displayBalance = !isFromAdmin
                case .admin:
                    break
                }
            case let .withdraw(starsState, _):
                currentBalance = starsState.balances.availableBalance.amount
                displayBalance = true
            case .starGiftOnchainOffer:
                // The built-in wallet's balance shows as a glass button above the sheet instead.
                break
            default:
                break
            }
          
            if displayBalance {
                let balance = balance.update(
                    component: BalanceComponent(
                        context: component.context,
                        theme: environment.theme,
                        strings: environment.strings,
                        currency: state.currency,
                        balance: currentBalance,
                        alignment: .right
                    ),
                    availableSize: CGSize(width: 200.0, height: 200.0),
                    transition: .immediate
                )
                let balanceFrame = CGRect(origin: CGPoint(x: context.availableSize.width - balance.size.width - 20.0, y: floor((66.0 - balance.size.height) * 0.5)), size: balance.size)
                context.add(balance
                    .anchorPoint(CGPoint(x: 1.0, y: 0.0))
                    .position(CGPoint(x: balanceFrame.maxX, y: balanceFrame.minY))
                )
            }
                
            var tonBalanceValue: StarsAmount = .zero
            if let tonBalance = state.tonBalance {
                tonBalanceValue = tonBalance
            }
            
            let selectedId: AnyHashable = state.currency == .stars ? AnyHashable(0 as Int) : AnyHashable(1 as Int)
            let starsTitle: String
            let tonTitle: String
            var displayCurrencySelector = false
            switch component.mode {
            case let .suggestedPost(mode, _, _, _):
                switch mode {
                case let .sender(_, isFromAdmin):
                    if isFromAdmin {
                        displayCurrencySelector = true
                    } else {
                        if state.currency == .ton || tonBalanceValue > StarsAmount.zero {
                            displayCurrencySelector = true
                        }
                    }
                    starsTitle = environment.strings.Chat_PostSuggestion_Suggest_OfferStars
                    tonTitle = environment.strings.Chat_PostSuggestion_Suggest_OfferTon
                case .admin:
                    displayCurrencySelector = true
                    starsTitle = environment.strings.Chat_PostSuggestion_Suggest_RequestStars
                    tonTitle = environment.strings.Chat_PostSuggestion_Suggest_RequestTon
                }
            case .starGiftOffer:
                displayCurrencySelector = true
                starsTitle = environment.strings.Gift_Offer_OfferStars
                tonTitle = environment.strings.Gift_Offer_OfferTon
            default:
                starsTitle = ""
                tonTitle = ""
            }

            if displayCurrencySelector {
                let currencyToggle = currencyToggle.update(
                    component: TabSelectorComponent(
                        colors: TabSelectorComponent.Colors(
                            foreground: theme.list.itemSecondaryTextColor,
                            selection: theme.list.itemSecondaryTextColor.withMultipliedAlpha(0.15),
                            simple: true
                        ),
                        theme: theme,
                        style: .glass,
                        customLayout: TabSelectorComponent.CustomLayout(
                            font: Font.medium(14.0),
                            spacing: 10.0
                        ),
                        items: [
                            TabSelectorComponent.Item(
                                id: AnyHashable(0),
                                content: .component(AnyComponent(CurrencyTabItemComponent(icon: .stars, title: starsTitle, theme: theme)))
                            ),
                            TabSelectorComponent.Item(
                                id: AnyHashable(1),
                                content: .component(AnyComponent(CurrencyTabItemComponent(icon: .ton, title: tonTitle, theme: theme)))
                            )
                        ],
                        selectedId: selectedId,
                        setSelectedId: { [weak state] id in
                            guard let state else {
                                return
                            }
                            
                            let currency: CurrencyAmount.Currency
                            if id == AnyHashable(0) {
                                currency = .stars
                            } else {
                                currency = .ton
                            }
                            if state.currency != currency {
                                state.currency = currency
                                state.amount = nil
                            }
                            state.updated(transition: .spring(duration: 0.4))
                        }
                    ),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: 100.0),
                    transition: context.transition
                )
                contentSize.height -= 17.0
                let currencyToggleFrame = CGRect(origin: CGPoint(x: floor((context.availableSize.width - currencyToggle.size.width) * 0.5), y: contentSize.height), size: currencyToggle.size)
                context.add(currencyToggle
                    .position(currencyToggle.size.centered(in: currencyToggleFrame).center))
                
                contentSize.height += currencyToggle.size.height + 29.0
            }
            
            let amountFont = Font.regular(13.0)
            let boldAmountFont = Font.semibold(13.0)
            let amountTextColor = theme.list.freeTextColor
            let amountMarkdownAttributes = MarkdownAttributes(
                body: MarkdownAttributeSet(font: amountFont, textColor: amountTextColor),
                bold: MarkdownAttributeSet(font: boldAmountFont, textColor: amountTextColor),
                link: MarkdownAttributeSet(font: amountFont, textColor: theme.list.itemAccentColor),
                linkAttribute: { contents in
                return (TelegramTextAttributes.URL, contents)
                }
            )
            if state.cachedChevronImage == nil || state.cachedChevronImage?.1 !== environment.theme {
                state.cachedChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Contact List/SubtitleArrow"), color: environment.theme.list.itemAccentColor)!, environment.theme)
            }
            var hasInsufficientWalletFunds = false
            if case .starGiftOnchainOffer = component.mode, let walletBalance = state.walletBalance, let amount = state.amount, amount > walletBalance {
                hasInsufficientWalletFunds = true
            }
            
            let amountFooter: AnyComponent<Empty>?
            switch component.mode {
            case .paidMedia:
                let amountInfoString = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_PaidContent_AmountInfo, attributes: amountMarkdownAttributes, textAlignment: .natural))
                if let range = amountInfoString.string.range(of: ">"), let chevronImage = state.cachedChevronImage?.0 {
                    amountInfoString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: amountInfoString.string))
                }
                amountFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(amountInfoString),
                    maximumNumberOfLines: 0,
                    highlightColor: environment.theme.list.itemAccentColor.withAlphaComponent(0.1),
                    highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                    highlightAction: { attributes in
                        if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                            return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                        } else {
                            return nil
                        }
                    },
                    tapAction: { attributes, _ in
                        if let controller = controller() as? StarsWithdrawScreen, let navigationController = controller.navigationController as? NavigationController {
                            component.context.sharedContext.openExternalUrl(context: component.context, urlContext: .generic, url: strings.Stars_PaidContent_AmountInfo_URL, forceExternal: false, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
                        }
                    }
                ))
            case let .reaction(starsToTop, _):
                let amountInfoString = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SendStars_AmountInfo("\(starsToTop ?? 0)").string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                amountFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(amountInfoString),
                    maximumNumberOfLines: 0
                ))
            case let .starGiftResell(gift, _, _) where starGiftResellRequiresTon(component.mode):
                // An on-chain listing: the lot's own fee (`fee_bps`) is taken from the price, not the resale
                // commission of gifts sold inside Telegram.
                let feeBps = starGiftOnchainSaleFeeBps(gift: gift)
                let amountInfoString: NSAttributedString
                if let value = state.amount?.value, value > 0 {
                    let tonValue = starGiftOnchainSaleSellerAmount(price: value, feeBps: feeBps)
                    let tonString = formatTonAmountText(tonValue, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: 3, formatString: presentationData.strings.Currency_Grams)
                    amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SellGift_AmountInfo(tonString).string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                    
                    if let tonUsdRate = withdrawConfiguration.tonUsdRate {
                        amountRightLabel = "~\(formatTonUsdValue(tonValue, divide: true, rate: tonUsdRate, dateTimeFormat: environment.dateTimeFormat))"
                    }
                } else {
                    let percent = Double(10_000 - feeBps) / 100.0
                    let percentString = percent == percent.rounded() ? "\(Int(percent))" : String(format: "%.2f", percent)
                    amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SellGift_AmountInfo("\(percentString)%").string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                }
                amountFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(amountInfoString),
                    maximumNumberOfLines: 0
                ))
            case .starGiftResell:
                let amountInfoString: NSAttributedString
                switch state.currency {
                case .stars:
                    if let value = state.amount?.value, value > 0 {
                        let starsValue = Int32(floor(Float(value) * Float(resaleConfiguration.starGiftCommissionStarsPermille) / 1000.0))
                        let starsString = environment.strings.Stars_SellGift_AmountInfo_Stars(starsValue)
                        amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SellGift_AmountInfo(starsString).string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                        
                        if let usdWithdrawRate = withdrawConfiguration.usdWithdrawRate {
                            let usdRate = Double(usdWithdrawRate) / 1000.0 / 100.0
                            amountRightLabel = "~\(formatTonUsdValue(Int64(starsValue), divide: false, rate: usdRate, dateTimeFormat: environment.dateTimeFormat))"
                        }
                    } else {
                        amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SellGift_AmountInfo("\(resaleConfiguration.starGiftCommissionStarsPermille / 10)%").string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                    }
                case .ton:
                    if let value = state.amount?.value, value > 0 {
                        let tonValue = Int64(Float(value) * Float(resaleConfiguration.starGiftCommissionTonPermille) / 1000.0)
                        let tonString = formatTonAmountText(tonValue, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: 3, formatString: presentationData.strings.Currency_Grams)
                        amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SellGift_AmountInfo(tonString).string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                        
                        if let tonUsdRate = withdrawConfiguration.tonUsdRate {
                            amountRightLabel = "~\(formatTonUsdValue(tonValue, divide: true, rate: tonUsdRate, dateTimeFormat: environment.dateTimeFormat))"
                        }
                    } else {
                        amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SellGift_AmountInfo("\(resaleConfiguration.starGiftCommissionTonPermille / 10)%").string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                    }
                }
                amountFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(amountInfoString),
                    maximumNumberOfLines: 0
                ))
            case let .paidMessages(_, _, fractionAfterCommission, _, _):
                let amountInfoString: NSAttributedString
                if let value = state.amount?.value, value > 0 {
                    let fullValue: Int64 = Int64(value) * 1_000_000_000 * Int64(fractionAfterCommission) / 100
                    let amountValue = StarsAmount(value: fullValue / 1_000_000_000, nanos: Int32(fullValue % 1_000_000_000))
                    amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SendMessage_AdjustmentSectionFooterValue("\(amountValue)").string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                } else {
                    amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SendMessage_AdjustmentSectionFooterEmptyValue("\(fractionAfterCommission)").string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                }
                amountFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(amountInfoString),
                    maximumNumberOfLines: 0
                ))
            case let .suggestedPost(mode, _, _, _):
                switch mode {
                case let .sender(channel, isFromAdmin):
                    let string: String
                    if isFromAdmin {
                        switch state.currency {
                        case .stars:
                            string = environment.strings.Chat_PostSuggestion_Suggest_RequestDescriptionStars
                        case .ton:
                            string = environment.strings.Chat_PostSuggestion_Suggest_RequestDescriptionTon
                        }
                    } else {
                        switch state.currency {
                        case .stars:
                            string = environment.strings.Chat_PostSuggestion_Suggest_OfferDescriptionStars(channel.compactDisplayTitle).string
                        case .ton:
                            string = environment.strings.Chat_PostSuggestion_Suggest_OfferDescriptionTon(channel.compactDisplayTitle).string
                        }
                    }
                    let amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                    amountFooter = AnyComponent(MultilineTextComponent(
                        text: .plain(amountInfoString),
                        maximumNumberOfLines: 0
                    ))
                case .admin:
                    let string: String
                    switch state.currency {
                    case .stars:
                        string = environment.strings.Chat_PostSuggestion_Suggest_RequestDescriptionStars
                    case .ton:
                        string = environment.strings.Chat_PostSuggestion_Suggest_RequestDescriptionTon
                    }
                    let amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                    amountFooter = AnyComponent(MultilineTextComponent(
                        text: .plain(amountInfoString),
                        maximumNumberOfLines: 0
                    ))
                }
            case let .starGiftOffer(_, uniqueGift, _):
                let giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: environment.dateTimeFormat))"
                let string: String
                switch state.currency {
                case .stars:
                    string = environment.strings.Gift_Offer_PriceDescriptionStars(giftTitle).string
                case .ton:
                    string = environment.strings.Gift_Offer_PriceDescriptionTon(giftTitle).string
                }
                let amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                amountFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(amountInfoString),
                    maximumNumberOfLines: 0
                ))
            case let .starGiftOnchainOffer(uniqueGift, _):
                // The footer keeps the description's height while it shows the shorter "insufficient funds" or "the
                // owner will receive" line, so the sections below do not jump as the amount is typed.
                let giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: environment.dateTimeFormat))"
                let amountInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Gift_OnchainOffer_PriceDescription(giftTitle).string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                let descriptionFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(amountInfoString),
                    maximumNumberOfLines: 0
                ))
                if hasInsufficientWalletFunds {
                    let footerString = NSMutableAttributedString()
                    footerString.append(NSAttributedString(string: environment.strings.Gift_OnchainOffer_InsufficientFunds + " ", font: amountFont, textColor: theme.list.itemDestructiveColor))
                    let linkString = NSMutableAttributedString(string: environment.strings.Gift_OnchainOffer_DepositFunds, font: amountFont, textColor: theme.list.itemAccentColor)
                    linkString.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), value: "deposit", range: NSRange(location: 0, length: linkString.length))
                    if let range = linkString.string.range(of: ">"), let chevronImage = state.cachedChevronImage?.0 {
                        linkString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: linkString.string))
                    }
                    footerString.append(linkString)
                    amountFooter = AnyComponent(StableHeightFooterComponent(content: AnyComponent(MultilineTextComponent(
                        text: .plain(footerString),
                        maximumNumberOfLines: 0,
                        highlightColor: environment.theme.list.itemAccentColor.withAlphaComponent(0.1),
                        highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                        highlightAction: { attributes in
                            if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                            } else {
                                return nil
                            }
                        },
                        tapAction: { _, _ in
                            if let controller = controller() as? StarsWithdrawScreen, let navigationController = controller.navigationController as? NavigationController {
                                controller.view.endEditing(true)
                                if let address = component.context.walletContext?.stateValue.walletAddress {
                                    // Deposit: the wallet's address to top it up.
                                    navigationController.pushViewController(component.context.sharedContext.makeWalletReceiveScreen(context: component.context, address: address), animated: true)
                                } else {
                                    navigationController.pushViewController(component.context.sharedContext.makeWalletScreen(context: component.context, opensCollectibles: false), animated: true)
                                }
                            }
                        }
                    )), reserve: descriptionFooter))
                } else if let value = state.amount?.value, value > 0 {
                    // With an amount entered: what the gift's owner gets, the offer less the gift's fee (`fee_bps`).
                    let ownerValue = starGiftOnchainSaleSellerAmount(price: value, feeBps: starGiftOnchainSaleFeeBps(gift: uniqueGift))
                    let ownerString = formatTonAmountText(ownerValue, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: 3, formatString: presentationData.strings.Currency_Grams)
                    let ownerInfoString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Gift_OnchainOffer_OwnerWillReceive(ownerString).string, attributes: amountMarkdownAttributes, textAlignment: .natural))
                    amountFooter = AnyComponent(StableHeightFooterComponent(content: AnyComponent(MultilineTextComponent(
                        text: .plain(ownerInfoString),
                        maximumNumberOfLines: 0
                    )), reserve: descriptionFooter))
                } else {
                    amountFooter = AnyComponent(StableHeightFooterComponent(content: descriptionFooter, reserve: descriptionFooter))
                }
            default:
                amountFooter = nil
            }
            let amountSection = amountSection.update(
                component: ListSectionComponent(
                    theme: theme,
                    style: .glass,
                    header: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: amountTitle.uppercased(),
                            font: Font.regular(presentationData.listsFontSize.itemListBaseHeaderFontSize),
                            textColor: theme.list.freeTextColor
                        )),
                        maximumNumberOfLines: 0
                    )),
                    footer: amountFooter,
                    items: [
                        AnyComponentWithIdentity(
                            id: "amount",
                            component: AnyComponent(
                                AmountFieldComponent(
                                    textColor: theme.list.itemPrimaryTextColor,
                                    secondaryColor: theme.list.itemSecondaryTextColor,
                                    placeholderColor: theme.list.itemPlaceholderTextColor,
                                    accentColor: theme.list.itemAccentColor,
                                    value: state.amount?.value,
                                    minValue: minAmount?.value,
                                    forceMinValue: false,
                                    allowZero: allowZero,
                                    maxValue: maxAmount?.value,
                                    placeholderText: amountPlaceholder,
                                    labelText: amountLabel,
                                    currency: state.currency,
                                    dateTimeFormat: presentationData.dateTimeFormat,
                                    amountUpdated: { [weak state] amount in
                                        state?.amount = amount.flatMap { StarsAmount(value: $0, nanos: 0) }
                                        state?.updated()
                                    },
                                    tag: amountTag
                                )
                            )
                        )
                    ]
                ),
                environment: {},
                availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                transition: .immediate
            )
            context.add(amountSection
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + amountSection.size.height / 2.0))
                .clipsToBounds(true)
                .cornerRadius(10.0)
            )
            contentSize.height += amountSection.size.height
            if let amountRightLabel {
                let amountAdditionalLabel = amountAdditionalLabel.update(
                    component: MultilineTextComponent(text: .plain(NSAttributedString(string: amountRightLabel, font: amountFont, textColor: amountTextColor))),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                    transition: context.transition
                )
                context.add(amountAdditionalLabel
                    .position(CGPoint(x: context.availableSize.width - amountAdditionalLabel.size.width / 2.0 - sideInset - 16.0, y: contentSize.height - amountAdditionalLabel.size.height / 2.0)))
            }
            
            var durationFrame = CGRect()
            // A Fragment (on-chain) listing sells for Grams only, so it has no "Only Accept Grams" choice.
            if case .starGiftResell = component.mode, !starGiftResellRequiresTon(component.mode) {
                contentSize.height += 24.0
                
                let onlyTonFooterString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(environment.strings.Stars_SellGift_OnlyTonInfo, attributes: amountMarkdownAttributes, textAlignment: .natural))
                let onlyTonFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(onlyTonFooterString),
                    maximumNumberOfLines: 0
                ))
                
                let onlyTonSection = onlyTonSection.update(
                    component: ListSectionComponent(
                        theme: theme,
                        style: .glass,
                        header: nil,
                        footer: onlyTonFooter,
                        items: [AnyComponentWithIdentity(
                            id: "switch",
                            component: AnyComponent(ListActionItemComponent(
                                theme: theme,
                                style: .glass,
                                title: AnyComponent(VStack([
                                    AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                                        text: .plain(NSAttributedString(
                                            string: environment.strings.Stars_SellGift_OnlyTon,
                                            font: Font.regular(presentationData.listsFontSize.baseDisplaySize),
                                            textColor: theme.list.itemPrimaryTextColor
                                        )),
                                        maximumNumberOfLines: 1
                                    ))),
                                ], alignment: .left, spacing: 2.0)),
                                accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: state.currency == .ton, isEnabled: !starGiftResellRequiresTon(component.mode), action: { [weak state] _ in
                                    guard let state else {
                                        return
                                    }
                                    if state.currency == .stars {
                                        if let amount = state.amount, let tonUsdRate = withdrawConfiguration.tonUsdRate, let usdWithdrawRate = withdrawConfiguration.usdWithdrawRate {
                                            var convertedValue = min(convertStarsToTon(amount, tonUsdRate: tonUsdRate, starsUsdRate: usdWithdrawRate), resaleConfiguration.starGiftResaleMaxTonAmount)
                                            if convertedValue < resaleConfiguration.starGiftResaleMinTonAmount {
                                                convertedValue = resaleConfiguration.starGiftResaleMinTonAmount
                                                if case .starGiftResell = component.mode, let controller = controller() as? StarsWithdrawScreen {
                                                    controller.presentMinAmountTooltip(convertedValue, currency: .ton)
                                                }
                                            }
                                            state.amount = StarsAmount(value: convertedValue, nanos: 0)
                                        } else {
                                            state.amount = StarsAmount(value: 0, nanos: 0)
                                        }
                                        state.currency = .ton
                                    } else {
                                        if let amount = state.amount, let tonUsdRate = withdrawConfiguration.tonUsdRate, let usdWithdrawRate = withdrawConfiguration.usdWithdrawRate {
                                            state.amount = StarsAmount(value: max(min(convertTonToStars(amount, tonUsdRate: tonUsdRate, starsUsdRate: usdWithdrawRate), resaleConfiguration.starGiftResaleMaxStarsAmount), resaleConfiguration.starGiftResaleMinStarsAmount), nanos: 0)
                                        } else {
                                            state.amount = StarsAmount(value: 0, nanos: 0)
                                        }
                                        state.currency = .stars
                                    }
                                    state.updated(transition: .spring(duration: 0.4))
                                })),
                                action: nil
                            ))
                        )]
                    ),
                    environment: {},
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                    transition: context.transition
                )
                context.add(onlyTonSection
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + onlyTonSection.size.height / 2.0))
                    .clipsToBounds(true)
                    .cornerRadius(10.0)
                )
                contentSize.height += onlyTonSection.size.height
            } else if case let .suggestedPost(mode, _, _, _) = component.mode {
                contentSize.height += 24.0
                
                let footerString: String
                switch mode {
                case .sender:
                    footerString = environment.strings.Chat_PostSuggestion_Suggest_OfferDateDescription
                case .admin:
                    footerString = environment.strings.Chat_PostSuggestion_Suggest_EditDateDescription
                }
                
                let timestampFooterString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(footerString, attributes: amountMarkdownAttributes, textAlignment: .natural))
                let timestampFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(timestampFooterString),
                    maximumNumberOfLines: 0
                ))
                
                let timeString: String
                if let timestamp = state.timestamp {
                    timeString = humanReadableStringForTimestamp(strings: strings, dateTimeFormat: presentationData.dateTimeFormat, timestamp: timestamp, alwaysShowTime: true, allowYesterday: true, format: HumanReadableStringFormat(
                        dateFormatString: { value in
                            return PresentationStrings.FormattedString(string: strings.SuggestPost_SetTimeFormat_Date(value).string, ranges: [])
                        },
                        tomorrowFormatString: { value in
                            return PresentationStrings.FormattedString(string: strings.SuggestPost_SetTimeFormat_TomorrowAt(value).string, ranges: [])
                        },
                        todayFormatString: { value in
                            return PresentationStrings.FormattedString(string: strings.SuggestPost_SetTimeFormat_TodayAt(value).string, ranges: [])
                        },
                        yesterdayFormatString: { value in
                            return PresentationStrings.FormattedString(string: strings.SuggestPost_SetTimeFormat_TodayAt(value).string, ranges: [])
                        }
                    )).string
                } else {
                    timeString = strings.SuggestPost_SetTimeFormat_Any
                }
                
                let timestampSection = timestampSection.update(
                    component: ListSectionComponent(
                        theme: theme,
                        style: .glass,
                        header: nil,
                        footer: timestampFooter,
                        items: [AnyComponentWithIdentity(
                            id: "timestamp",
                            component: AnyComponent(ListActionItemComponent(
                                theme: theme,
                                style: .glass,
                                title: AnyComponent(VStack([
                                    AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                                        text: .plain(NSAttributedString(
                                            string: environment.strings.SuggestPost_SetTime_Label,
                                            font: Font.regular(presentationData.listsFontSize.baseDisplaySize),
                                            textColor: environment.theme.list.itemPrimaryTextColor
                                        )),
                                        maximumNumberOfLines: 1
                                    ))),
                                ], alignment: .left, spacing: 2.0)),
                                icon: ListActionItemComponent.Icon(component: AnyComponentWithIdentity(id: 0, component: AnyComponent(MultilineTextComponent(
                                    text: .plain(NSAttributedString(
                                        string: timeString,
                                        font: Font.regular(presentationData.listsFontSize.baseDisplaySize),
                                        textColor: environment.theme.list.itemSecondaryTextColor
                                    )),
                                    maximumNumberOfLines: 1
                                )))),
                                accessory: .arrow,
                                action: { [weak state] _ in
                                    guard let state else {
                                        return
                                    }
                                    let component = state.component
                                    
                                    let theme = environment.theme
                                    
                                    let minimalTime: Int32 = Int32(Date().timeIntervalSince1970) + 5 * 60 + 10
                                    let controller = ChatScheduleTimeController(context: state.context, updatedPresentationData: (state.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), state.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) }), mode: .suggestPost(needsTime: false, isAdmin: false, funds: nil), style: .default, currentTime: state.timestamp, minimalTime: minimalTime, dismissByTapOutside: true, completion: { [weak state] time in
                                        guard let state else {
                                            return
                                        }
                                        state.timestamp = time == 0 ? nil : time
                                        state.updated(transition: .immediate)
                                    })
                                    component.controller()?.view.endEditing(true)
                                    component.controller()?.present(controller, in: .window(.root))
                                }
                            ))
                        )]
                    ),
                    environment: {},
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                    transition: context.transition
                )
                context.add(timestampSection
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + timestampSection.size.height / 2.0))
                    .clipsToBounds(true)
                    .cornerRadius(10.0)
                )
                contentSize.height += timestampSection.size.height
            } else if isStarGiftOfferMode(component.mode) {
                contentSize.height += 24.0
                
                let footerString: String
                if case let .starGiftOffer(peer, _, _) = component.mode {
                    let peerName = peer.compactDisplayTitle
                    switch state.currency {
                    case .stars:
                        footerString = environment.strings.Gift_Offer_DurationDescriptionStars(peerName).string
                    case .ton:
                        footerString = environment.strings.Gift_Offer_DurationDescriptionTon(peerName).string
                    }
                } else {
                    footerString = environment.strings.Gift_OnchainOffer_DurationDescription
                }
                
                let periodFooterString = NSAttributedString(attributedString: parseMarkdownIntoAttributedString(footerString, attributes: amountMarkdownAttributes, textAlignment: .natural))
                let periodFooter = AnyComponent(MultilineTextComponent(
                    text: .plain(periodFooterString),
                    maximumNumberOfLines: 0
                ))
                
                let hours = state.duration / 3600
                let durationString = environment.strings.Gift_Offer_Duration_Hours(hours)
                
                let periodSection = periodSection.update(
                    component: ListSectionComponent(
                        theme: theme,
                        style: .glass,
                        header: nil,
                        footer: periodFooter,
                        items: [AnyComponentWithIdentity(
                            id: "timestamp",
                            component: AnyComponent(ListActionItemComponent(
                                theme: theme,
                                style: .glass,
                                title: AnyComponent(VStack([
                                    AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                                        text: .plain(NSAttributedString(
                                            string: environment.strings.Gift_Offer_Duration,
                                            font: Font.regular(presentationData.listsFontSize.baseDisplaySize),
                                            textColor: environment.theme.list.itemPrimaryTextColor
                                        )),
                                        maximumNumberOfLines: 1
                                    ))),
                                ], alignment: .left, spacing: 2.0)),
                                icon: ListActionItemComponent.Icon(component: AnyComponentWithIdentity(id: 0, component: AnyComponent(MultilineTextComponent(
                                    text: .plain(NSAttributedString(
                                        string: durationString,
                                        font: Font.regular(presentationData.listsFontSize.baseDisplaySize),
                                        textColor: environment.theme.list.itemSecondaryTextColor
                                    )),
                                    maximumNumberOfLines: 1
                                )))),
                                accessory: .expandArrows,
                                action: { [weak state] _ in
                                    guard let state else {
                                        return
                                    }
                                    state.isPickingDuration = true
                                    state.updated(transition: .easeInOut(duration: 0.25))
                                }
                            ))
                        )]
                    ),
                    environment: {},
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                    transition: context.transition
                )
                context.add(periodSection
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + periodSection.size.height / 2.0))
                    .clipsToBounds(true)
                    .cornerRadius(10.0)
                )
                durationFrame = CGRect(origin: CGPoint(x: context.availableSize.width / 2.0 - periodSection.size.width / 2.0, y: contentSize.height), size: periodSection.size)

                contentSize.height += periodSection.size.height
            }
            
            contentSize.height += 32.0
    
            let buttonString: String
            if case .paidMedia = component.mode {
                buttonString = environment.strings.Stars_PaidContent_Create
            } else if case .starGiftResell = component.mode {
                if let amount = state.amount, amount.value > 0 {
                    let currencySymbol: String
                    let currencyAmount: String
                    switch state.currency {
                    case .stars:
                        currencySymbol = "#"
                        currencyAmount = presentationStringsFormattedNumber(amount, environment.dateTimeFormat.groupingSeparator)
                    case .ton:
                        currencySymbol = "$"
                        currencyAmount = formatTonAmountText(amount.value, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: nil)
                    }
                    buttonString = "\(environment.strings.Stars_SellGift_SellFor)  \(currencySymbol) \(currencyAmount)"
                } else {
                    buttonString = environment.strings.Stars_SellGift_Sell
                }
            } else if case .paidMessages = component.mode {
                buttonString = environment.strings.Stars_SendMessage_AdjustmentAction
            } else if case let .suggestedPost(mode, _, _, _) = component.mode {
                switch mode {
                case .sender:
                    if let amount = state.amount, amount != .zero {
                        let currencySymbol: String
                        let currencyAmount: String
                        switch state.currency {
                        case .stars:
                            currencySymbol = "#"
                            currencyAmount = presentationStringsFormattedNumber(amount, environment.dateTimeFormat.groupingSeparator)
                        case .ton:
                            currencySymbol = "$"
                            currencyAmount = formatTonAmountText(amount.value, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: nil)
                        }
                        buttonString = environment.strings.Chat_PostSuggestion_Suggest_OfferButtonPrice("\(currencySymbol) \(currencyAmount)").string
                    } else {
                        buttonString = environment.strings.Chat_PostSuggestion_Suggest_OfferButtonFree
                    }
                case .admin:
                    buttonString = environment.strings.Chat_PostSuggestion_Suggest_UpdateButton
                }
            } else if case .starGiftOnchainOffer = component.mode {
                if let amount = state.amount, amount > StarsAmount.zero {
                    buttonString = "\(environment.strings.Gift_Offer_Offer)  $ \(formatTonAmountText(amount.value, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: nil))"
                } else {
                    buttonString = environment.strings.Gift_Offer_Offer
                }
            } else if case  .starGiftOffer = component.mode {
                if let amount = state.amount {
                    let currencySymbol: String
                    let currencyAmount: String
                    switch state.currency {
                    case .stars:
                        currencySymbol = "#"
                        currencyAmount = presentationStringsFormattedNumber(amount, environment.dateTimeFormat.groupingSeparator)
                    case .ton:
                        currencySymbol = "$"
                        currencyAmount = formatTonAmountText(amount.value, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: nil)
                    }
                    buttonString = "\(environment.strings.Gift_Offer_Offer)  \(currencySymbol) \(currencyAmount)"
                } else {
                    buttonString = environment.strings.Gift_Offer_Offer
                }
            } else if let amount = state.amount {
                buttonString = "\(environment.strings.Stars_Withdraw_Withdraw)  # \(presentationStringsFormattedNumber(amount, environment.dateTimeFormat.groupingSeparator))"
            } else {
                buttonString = environment.strings.Stars_Withdraw_Withdraw
            }
            
            if state.cachedStarImage == nil || state.cachedStarImage?.1 !== theme {
                state.cachedStarImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/PremiumIcon"), color: theme.list.itemCheckColors.foregroundColor)!, theme)
            }
            if state.cachedTonImage == nil || state.cachedTonImage?.1 !== theme {
                state.cachedTonImage = (generateTintedImage(image: UIImage(bundleImageName: "Ads/TonAbout"), color: theme.list.itemCheckColors.foregroundColor)!, theme)
            }
            
            let buttonAttributedString = NSMutableAttributedString(string: buttonString, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)
            if let range = buttonAttributedString.string.range(of: "#"), let starImage = state.cachedStarImage?.0 {
                buttonAttributedString.addAttribute(.attachment, value: starImage, range: NSRange(range, in: buttonAttributedString.string))
                buttonAttributedString.addAttribute(.foregroundColor, value: theme.list.itemCheckColors.foregroundColor, range: NSRange(range, in: buttonAttributedString.string))
                buttonAttributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: buttonAttributedString.string))
                buttonAttributedString.addAttribute(.kern, value: 2.0, range: NSRange(range, in: buttonAttributedString.string))
            }
            if let range = buttonAttributedString.string.range(of: "$"), let tonImage = state.cachedTonImage?.0 {
                buttonAttributedString.addAttribute(.attachment, value: tonImage, range: NSRange(range, in: buttonAttributedString.string))
                buttonAttributedString.addAttribute(.foregroundColor, value: theme.list.itemCheckColors.foregroundColor, range: NSRange(range, in: buttonAttributedString.string))
                buttonAttributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: buttonAttributedString.string))
                buttonAttributedString.addAttribute(.kern, value: 2.0, range: NSRange(range, in: buttonAttributedString.string))
            }
            
            var isButtonEnabled = false
            let amount = state.amount ?? StarsAmount.zero
            if amount > StarsAmount.zero {
                isButtonEnabled = true
            } else if case let .paidMessages(_, minValue, _, _, _) = context.component.mode {
                if minValue <= 0 {
                    isButtonEnabled = true
                }
            } else if case .suggestedPost = context.component.mode {
                isButtonEnabled = true
            }
            if hasInsufficientWalletFunds {
                isButtonEnabled = false
            }
            
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            let button = button.update(
                component: ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                    ),
                    content: AnyComponentWithIdentity(
                        id: AnyHashable(0),
                        component: AnyComponent(MultilineTextComponent(text: .plain(buttonAttributedString)))
                    ),
                    isEnabled: isButtonEnabled,
                    displaysProgress: state.inProgress,
                    action: { [weak state] in
                        if let controller = controller() as? StarsWithdrawScreen, let state, !state.inProgress {
                            let amount = state.amount ?? StarsAmount.zero
                            
                            if let minAmount, amount < minAmount, (!allowZero || amount != .zero) {
                                controller.presentMinAmountTooltip(minAmount.value, currency: state.currency)
                            } else {
                                var dismiss = true
                                switch state.mode {
                                case let .withdraw(_, completion):
                                    completion(amount.value)
                                case let .accountWithdraw(completion):
                                    completion(amount.value)
                                case let .paidMedia(_, completion):
                                    completion(amount.value)
                                case let .reaction(_, completion):
                                    completion(amount.value)
                                case let .starGiftResell(_, _, completion):
                                    dismiss = false
                                    completion(CurrencyAmount(amount: amount, currency: state.currency))
                                case let .paidMessages(_, _, _, _, completion):
                                    completion(amount.value)
                                case let .suggestedPost(mode, _, _, completion):
                                    let needsLocalBalance: Bool
                                    switch mode {
                                    case .admin:
                                        needsLocalBalance = false
                                    case let .sender(_, isFromAdmin):
                                        needsLocalBalance = !isFromAdmin
                                    }
                                    
                                    if needsLocalBalance {
                                        switch state.currency {
                                        case .stars:
                                            if let balance = state.starsBalance, amount > balance {
                                                guard let starsContext = state.context.starsContext else {
                                                    return
                                                }
                                                let _ = (state.context.engine.payments.starsTopUpOptions()
                                                |> take(1)
                                                |> deliverOnMainQueue).startStandalone(next: { [weak controller, weak state] options in
                                                    guard let controller, let state else {
                                                        return
                                                    }
                                                    let purchaseController = state.context.sharedContext.makeStarsPurchaseScreen(context: state.context, starsContext: starsContext, options: options, purpose: .generic, targetPeerId: nil, customTheme: nil, completion: { _ in
                                                    })
                                                    controller.push(purchaseController)
                                                })
                                                
                                                return
                                            }
                                        case .ton:
                                            if let balance = state.tonBalance, amount > balance {
                                                let needed = amount - balance
                                                var fragmentUrl = "https://fragment.com/ads/topup"
                                                if let data = state.context.currentAppConfiguration.with({ $0 }).data, let value = data["ton_topup_url"] as? String {
                                                    fragmentUrl = value
                                                }
                                                controller.push(BalanceNeededScreen(
                                                    context: state.context,
                                                    amount: needed,
                                                    buttonAction: { [weak state] in
                                                        guard let state else {
                                                            return
                                                        }
                                                        state.context.sharedContext.applicationBindings.openUrl(fragmentUrl)
                                                    }
                                                ))
                                                return
                                            }
                                        }
                                    }
                                    completion(CurrencyAmount(amount: amount, currency: state.currency), state.timestamp)
                                case let .starGiftOffer(_, _, completion):
                                    completion(CurrencyAmount(amount: amount, currency: state.currency), state.duration)
                                case let .starGiftOnchainOffer(_, completion):
                                    dismiss = false
                                    state.inProgress = true
                                    state.updated(transition: .immediate)
                                    completion(amount.value, state.duration, { [weak state, weak controller] success in
                                        if success {
                                            controller?.dismissAnimated()
                                        } else if let state {
                                            state.inProgress = false
                                            state.updated(transition: .immediate)
                                        }
                                    })
                                }
                                
                                if dismiss {
                                    controller.dismissAnimated()
                                }
                            }
                        }
                    }
                ),
                availableSize: CGSize(width: context.availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0),
                transition: .immediate
            )
            context.add(button
                .position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + button.size.height / 2.0))
            )
            contentSize.height += button.size.height
            
            if environment.inputHeight > 0.0 {
                contentSize.height += 15.0
                contentSize.height += max(environment.inputHeight, environment.safeInsets.bottom)
            } else {
                contentSize.height += buttonInsets.bottom
            }
            
            
            if state.isPickingDuration {
                let sourceFrame = CGRect(origin: CGPoint(x: durationFrame.maxX - 52.0, y: durationFrame.minY + 120.0), size: CGSize(width: 52.0, height: 52.0))
                let durationPicker = durationPicker.update(
                    component: MenuComponent(
                        theme: theme,
                        sourceFrame: sourceFrame,
                        component: AnyComponent(DurationMenuComponent(
                            theme: theme,
                            strings: environment.strings,
                            value: state.duration,
                            valueUpdated: { [weak state] value in
                                guard let state else {
                                    return
                                }
                                state.isPickingDuration = false
                                state.duration = value
                                
                                state.updated(transition: .easeInOut(duration: 0.25))
                            }
                        )),
                        dismiss: { [weak state] in
                            guard let state else {
                                return
                            }
                            state.isPickingDuration = false
                            state.updated(transition: .easeInOut(duration: 0.25))
                        }
                    ),
                    availableSize: contentSize,
                    transition: context.transition
                )
                context.add(durationPicker
                    .position(CGPoint(x: contentSize.width / 2.0, y: contentSize.height / 2.0))
                    .appear(ComponentTransition.Appear({ _, view, transition in
                        if !transition.animation.isImmediate {
                            if let view = view as? MenuComponent.View {
                                view.animateIn()
                            }
                        }
                    }))
                    .disappear(ComponentTransition.Disappear({ view, transition, completion in
                        if !transition.animation.isImmediate {
                            if let view = view as? MenuComponent.View {
                                view.animateOut(completion: completion)
                            }
                        } else {
                            completion()
                        }
                    }))
                )
            }
        
            return contentSize
        }
        
        return body
    }
    
    final class State: ComponentState {
        fileprivate let context: AccountContext
        fileprivate let mode: StarsWithdrawScreen.Mode
        
        fileprivate var component: SheetContent
        
        fileprivate var forceUpdateAmount = false
        fileprivate var amount: StarsAmount?
        fileprivate var currency: CurrencyAmount.Currency = .stars
        fileprivate var timestamp: Int32?
        fileprivate var duration: Int32 = 172800
        /// An on-chain offer's next step is being prepared, or a caller's `setInProgress` is on: the button shows
        /// progress and ignores taps.
        fileprivate var inProgress = false
        
        fileprivate var starsBalance: StarsAmount?
        private var starsStateDisposable: Disposable?
        fileprivate var tonBalance: StarsAmount?
        private var tonStateDisposable: Disposable?
        fileprivate var walletBalance: StarsAmount?
        private var walletStateDisposable: Disposable?
        
        var cachedStarImage: (UIImage, PresentationTheme)?
        var cachedTonImage: (UIImage, PresentationTheme)?
        var cachedChevronImage: (UIImage, PresentationTheme)?
        
        var isPickingDuration = false
        
        init(component: SheetContent) {
            self.context = component.context
            self.mode = component.mode
            self.component = component
            
            var amount: StarsAmount?
            var currency: CurrencyAmount.Currency = .stars
            switch mode {
            case let .withdraw(stats, _):
                amount = StarsAmount(value: stats.balances.availableBalance.amount.value, nanos: 0)
            case .accountWithdraw:
                amount = context.starsContext?.currentState.flatMap { StarsAmount(value: $0.balance.value, nanos: 0) }
            case let .paidMedia(initialValue, _):
                amount = initialValue.flatMap { StarsAmount(value: $0, nanos: 0) }
            case .reaction:
                amount = nil
            case .starGiftResell:
                amount = nil
            case let .paidMessages(initialValue, _, _, _, _):
                amount = StarsAmount(value: initialValue, nanos: 0)
            case let .suggestedPost(_, initialValue, initialTimestamp, _):
                currency = initialValue.currency
                amount = initialValue.amount
                self.timestamp = initialTimestamp
            case .starGiftOffer:
                amount = nil
            case .starGiftOnchainOffer:
                amount = nil
                currency = .ton
            }
            
            self.currency = currency
            self.amount = amount
            
            super.init()
            
            var needsBalance = false
            switch self.mode {
            case .reaction:
                needsBalance = true
            case let .suggestedPost(mode, _, _, _):
                switch mode {
                case .sender:
                    needsBalance = true
                case .admin:
                    break
                }
            default:
                break
            }
            if needsBalance {
                if let starsContext = component.context.starsContext {
                    self.starsStateDisposable = (starsContext.state
                    |> deliverOnMainQueue).startStrict(next: { [weak self] state in
                        if let self, let balance = state?.balance {
                            self.starsBalance = balance
                            self.updated()
                        }
                    })
                }
                if let tonContext = component.context.tonContext {
                    self.tonStateDisposable = (tonContext.state
                    |> deliverOnMainQueue).startStrict(next: { [weak self] state in
                        if let self, let balance = state?.balance {
                            self.tonBalance = balance
                            self.updated()
                        }
                    })
                }
            }
            
            if case .starGiftOnchainOffer = self.mode, let walletContext = component.context.walletContext {
                self.walletBalance = walletContext.stateValue.balance.currentValue.flatMap { StarsAmount(value: $0, nanos: 0) }
                self.walletStateDisposable = (walletContext.state
                |> map { state -> Int64? in
                    return state.balance.currentValue
                }
                |> distinctUntilChanged
                |> deliverOnMainQueue).startStrict(next: { [weak self] balance in
                    guard let self else {
                        return
                    }
                    self.walletBalance = balance.flatMap { StarsAmount(value: $0, nanos: 0) }
                    self.updated()
                })
            }
            
            if case let .starGiftResell(giftToMatch, update, _) = self.mode {
                let resaleConfiguration = StarsSubscriptionConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 })
                if starGiftResellRequiresTon(self.mode) {
                    self.currency = .ton
                    let currentTon = update ? giftToMatch.resellAmounts?.first(where: { $0.currency == .ton })?.amount.value : nil
                    self.amount = StarsAmount(value: max(currentTon ?? 0, resaleConfiguration.starGiftResaleMinTonAmount), nanos: 0)
                } else if update {
                    if giftToMatch.resellForTonOnly {
                        if let resellStars = giftToMatch.resellAmounts?.first(where: { $0.currency == .ton }) {
                            self.amount = StarsAmount(value: max(resellStars.amount.value, resaleConfiguration.starGiftResaleMinTonAmount), nanos: 0)
                        }
                        self.currency = .ton
                    } else {
                        if let resellStars = giftToMatch.resellAmounts?.first(where: { $0.currency == .stars }) {
                            self.amount = StarsAmount(value: max(resellStars.amount.value, resaleConfiguration.starGiftResaleMinStarsAmount), nanos: 0)
                        }
                        self.currency = .stars
                    }
                } else {
                    let _ = (self.context.engine.payments.cachedStarGifts()
                     |> filter { $0 != nil }
                     |> take(1)
                     |> deliverOnMainQueue).start(next: { [weak self] gifts in
                        guard let self, let gifts else {
                            return
                        }
                        guard let matchingGift = gifts.first(where: { gift in
                            if case let .generic(gift) = gift, gift.title == giftToMatch.title {
                                return true
                            } else {
                                return false
                            }
                        }) else {
                            return
                        }
                        if case let .generic(genericGift) = matchingGift, let minResaleStars = genericGift.availability?.minResaleStars {
                            self.amount = StarsAmount(value: max(minResaleStars, resaleConfiguration.starGiftResaleMinStarsAmount), nanos: 0)
                            self.forceUpdateAmount = true
                            self.updated()
                        }
                    })
                }
            }
        }
        
        deinit {
            self.starsStateDisposable?.dispose()
            self.tonStateDisposable?.dispose()
            self.walletStateDisposable?.dispose()
        }
    }
    
    func makeState() -> State {
        return State(component: self)
    }
}

private final class StarsWithdrawSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    private let context: AccountContext
    private let mode: StarsWithdrawScreen.Mode
    
    init(
        context: AccountContext,
        mode: StarsWithdrawScreen.Mode
    ) {
        self.context = context
        self.mode = mode
    }
    
    static func ==(lhs: StarsWithdrawSheetComponent, rhs: StarsWithdrawSheetComponent) -> Bool {
        return true
    }
    
    final class State: ComponentState {
        /// The built-in wallet's balance, shown above the sheet for an on-chain offer (paid from that wallet).
        fileprivate private(set) var walletBalance: Int64?
        private var walletStateDisposable: Disposable?
        
        init(context: AccountContext, mode: StarsWithdrawScreen.Mode) {
            super.init()
            
            if case .starGiftOnchainOffer = mode, let walletContext = context.walletContext {
                self.walletBalance = walletContext.stateValue.balance.currentValue
                self.walletStateDisposable = (walletContext.state
                |> map { state -> Int64? in
                    return state.balance.currentValue
                }
                |> distinctUntilChanged
                |> deliverOnMainQueue).startStrict(next: { [weak self] balance in
                    guard let self else {
                        return
                    }
                    self.walletBalance = balance
                    self.updated(transition: .immediate)
                })
            }
        }
        
        deinit {
            self.walletStateDisposable?.dispose()
        }
    }
    
    func makeState() -> State {
        return State(context: self.context, mode: self.mode)
    }
        
    static var body: Body {
        let sheet = Child(SheetComponent<(EnvironmentType)>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)
        
        let sheetExternalState = SheetComponent<EnvironmentType>.ExternalState()
        
        return { context in
            let environment = context.environment[EnvironmentType.self]
            
            let controller = environment.controller
            
            var headerContent: AnyComponent<Empty>?
            if case .starGiftOnchainOffer = context.component.mode, let walletBalance = context.state.walletBalance {
                headerContent = AnyComponent(WalletBalanceHeaderButtonComponent(
                    theme: environment.theme,
                    strings: environment.strings,
                    dateTimeFormat: environment.dateTimeFormat,
                    balance: walletBalance,
                    action: { sourceView in
                        (controller() as? StarsWithdrawScreen)?.openWallet(sourceView: sourceView)
                    }
                ))
            }
            
            let sheet = sheet.update(
                component: SheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(SheetContent(
                        context: context.component.context,
                        mode: context.component.mode,
                        controller: {
                            return controller()
                        },
                        dismiss: {
                            animateOut.invoke(Action { _ in
                                if let controller = controller() {
                                    controller.dismiss(completion: nil)
                                }
                            })
                        }
                    )),
                    headerContent: headerContent,
                    style: .glass,
                    backgroundColor: .color(environment.theme.list.modalBlocksBackgroundColor),
                    followContentSizeChanges: false,
                    clipsContent: true,
                    isScrollEnabled: false,
                    externalState: sheetExternalState,
                    animateOut: animateOut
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
                                animateOut.invoke(Action { _ in
                                    if let controller = controller() {
                                        controller.dismiss(completion: nil)
                                    }
                                })
                            } else {
                                if let controller = controller() {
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
            
            if let controller = controller(), !controller.automaticallyControlPresentationContextLayout {
                var sideInset: CGFloat = 0.0
                var bottomInset: CGFloat = max(environment.safeInsets.bottom, sheetExternalState.contentHeight)
                if case .regular = environment.metrics.widthClass {
                    sideInset = floor((context.availableSize.width - 430.0) / 2.0) - 12.0
                    bottomInset = (context.availableSize.height - sheetExternalState.contentHeight) / 2.0 + sheetExternalState.contentHeight
                }
                
                let layout = ContainerViewLayout(
                    size: context.availableSize,
                    metrics: environment.metrics,
                    deviceMetrics: environment.deviceMetrics,
                    intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomInset, right: 0.0),
                    safeInsets: UIEdgeInsets(top: 0.0, left: max(sideInset, environment.safeInsets.left), bottom: 0.0, right: max(sideInset, environment.safeInsets.right)),
                    reservedCorners: environment.reservedCorners,
                    division: nil,
                    additionalInsets: .zero,
                    statusBarHeight: environment.fullStatusBarHeight,
                    inputHeight: nil,
                    inputHeightIsInteractivellyChanging: false,
                    inVoiceOver: false,
                    presentedInFormSheet: false
                )
                controller.presentationContext.containerLayoutUpdated(layout, transition: context.transition.containedViewLayoutTransition)
            }
            
            return context.availableSize
        }
    }
}

public final class StarsWithdrawScreen: ViewControllerComponentContainer {
    public enum Mode {
        public enum SuggestedPostMode {
            case sender(channel: EnginePeer, isFromAdmin: Bool)
            case admin
        }
        
        case withdraw(StarsRevenueStats, completion: (Int64) -> Void)
        case accountWithdraw(completion: (Int64) -> Void)
        case paidMedia(Int64?, completion: (Int64) -> Void)
        case reaction(Int64?, completion: (Int64) -> Void)
        case starGiftResell(StarGift.UniqueGift, Bool, completion: (CurrencyAmount) -> Void)
        case paidMessages(current: Int64, minValue: Int64, fractionAfterCommission: Int, kind: StarsWithdrawalScreenSubject.PaidMessageKind, completion: (Int64) -> Void)
        case suggestedPost(mode: SuggestedPostMode, price: CurrencyAmount, timestamp: Int32?, completion: (CurrencyAmount, Int32?) -> Void)
        case starGiftOffer(peer: EnginePeer, gift: StarGift.UniqueGift, completion: (CurrencyAmount, Int32) -> Void)
        /// A direct on-chain offer from the built-in wallet: the amount (nanotons) and the duration (seconds).
        case starGiftOnchainOffer(gift: StarGift.UniqueGift, completion: (Int64, Int32, @escaping (Bool) -> Void) -> Void)
    }
    
    private let context: AccountContext
    private let mode: StarsWithdrawScreen.Mode
        
    public init(
        context: AccountContext,
        mode: StarsWithdrawScreen.Mode
    ) {
        self.context = context
        self.mode = mode
        
        super.init(
            context: context,
            component: StarsWithdrawSheetComponent(
                context: context,
                mode: mode
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )
        
        self.navigationPresentation = .flatModal
        self.automaticallyControlPresentationContextLayout = false
    }
        
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        if let view = self.node.hostView.findTaggedView(tag: amountTag) as? AmountFieldComponent.View {
            Queue.mainQueue().after(0.01) {
                view.resetValue()
                view.activateInput()
                view.selectAll()
            }
        }
    }
    
    /// Opens the user's wallet card out of the balance button above the sheet, as the profile's balance does.
    fileprivate func openWallet(sourceView: UIView?) {
        let context = self.context
        let _ = (combineLatest(
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
            context.engine.wallet.card() |> take(1)
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self, weak sourceView] peer, card in
            guard let self, let peer else {
                return
            }
            let screen = PeerWalletScreen(context: context, peer: peer, card: card, sourceView: sourceView, sendMoney: { peerWalletScreen in
                peerWalletScreen.openScreen(context.sharedContext.makeWalletScreen(context: context))
            })
            self.push(screen)
        })
    }
    
    func presentMinAmountTooltip(_ minAmount: Int64, currency: CurrencyAmount.Currency) {
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        var text = presentationData.strings.Stars_Withdraw_Withdraw_ErrorMinimum(presentationData.strings.Stars_Withdraw_Withdraw_ErrorMinimum_Stars(Int32(clamping: minAmount))).string
        if case .starGiftResell = self.mode {
            switch currency {
            case .stars:
                text = presentationData.strings.Stars_SellGiftMinAmountToast_Text("\(presentationData.strings.Stars_Withdraw_Withdraw_ErrorMinimum_Stars(Int32(clamping: minAmount)))").string
            case .ton:
                let amountString = formatTonAmountText(minAmount, dateTimeFormat: presentationData.dateTimeFormat, formatString: presentationData.strings.Currency_Grams)
                text = presentationData.strings.Stars_SellGiftMinAmountToast_Text(amountString).string
            }
        } else if case let .suggestedPost(mode, _, _, _) = self.mode {
            let resaleConfiguration = StarsSubscriptionConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 })
            switch currency {
            case .stars:
                switch mode {
                case .admin:
                    text = presentationData.strings.Chat_PostSuggestion_Suggest_AdminMinAmountStars_Text("\(resaleConfiguration.channelMessageSuggestionMinStarsAmount)").string
                case let .sender(_, isFromAdmin):
                    if isFromAdmin {
                        text = presentationData.strings.Chat_PostSuggestion_Suggest_AdminMinAmountStars_Text("\(resaleConfiguration.channelMessageSuggestionMinStarsAmount)").string
                    } else {
                        text = presentationData.strings.Chat_PostSuggestion_Suggest_UserMinAmountStars_Text("\(resaleConfiguration.channelMessageSuggestionMinStarsAmount)").string
                    }
                }
            case .ton:
                break
            }
        } else if case .starGiftOnchainOffer = self.mode {
            let amountString = formatTonAmountText(minAmount, dateTimeFormat: presentationData.dateTimeFormat, formatString: presentationData.strings.Currency_Grams)
            text = presentationData.strings.Gift_OnchainOffer_MinAmountToast(amountString).string
        } else if case .starGiftOffer = self.mode {
            switch currency {
            case .stars:
                text = presentationData.strings.Gift_Offer_GiftMinAmountToast_Text("\(presentationData.strings.Stars_Withdraw_Withdraw_ErrorMinimum_Stars(Int32(clamping: minAmount)))").string
            case .ton:
                let amountString = formatTonAmountText(minAmount, dateTimeFormat: presentationData.dateTimeFormat, formatString: presentationData.strings.Currency_Grams)
                text = presentationData.strings.Gift_Offer_GiftMinAmountToast_Text(amountString).string
            }
        }
        
        let resultController = UndoOverlayController(
            presentationData: presentationData,
            content: .image(
                image: currency == .ton ? generateTintedImage(image: UIImage(bundleImageName: "Premium/TonGift"), color: .white)! : UIImage(bundleImageName: "Premium/Stars/StarLarge")!,
                title: nil,
                text: text,
                round: false,
                undoText: nil
            ),
            action: { _ in return true})
        self.present(resultController, in: .current)
        
        if let view = self.node.hostView.findTaggedView(tag: amountTag) as? AmountFieldComponent.View {
            view.animateError()
        }
    }
    
    public override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        if flag {
            self.dismissAnimated()
            Queue.mainQueue().after(0.3, {
                completion?()
            })
        } else {
            super.dismiss(animated: false, completion: completion)
        }
    }
        
    public func dismissAnimated() {
        if let view = self.node.hostView.findTaggedView(tag: SheetComponent<ViewControllerComponentContainer.Environment>.View.Tag()) as? SheetComponent<ViewControllerComponentContainer.Environment>.View {
            view.dismissAnimated()
        }
    }
    
    fileprivate var updateInProgress: ((Bool) -> Void)?
    
    /// Shows progress on the confirm button (taps are ignored meanwhile) while the caller completes the step the
    /// screen started, e.g. sending a gift's on-chain listing; the caller dismisses the screen when it succeeds.
    public func setInProgress(_ inProgress: Bool) {
        self.updateInProgress?(inProgress)
    }
}

private final class AmountFieldStarsFormatter: NSObject, UITextFieldDelegate {
    private let currency: CurrencyAmount.Currency
    private let dateTimeFormat: PresentationDateTimeFormat
    
    private let textField: UITextField
    private let minValue: Int64
    private let forceMinValue: Bool
    private let allowZero: Bool
    private let maxValue: Int64
    private let updated: (Int64) -> Void
    private let isEmptyUpdated: (Bool) -> Void
    private let animateError: () -> Void
    private let focusUpdated: (Bool) -> Void

    init?(textField: UITextField, currency: CurrencyAmount.Currency, dateTimeFormat: PresentationDateTimeFormat, minValue: Int64, forceMinValue: Bool, allowZero: Bool, maxValue: Int64, updated: @escaping (Int64) -> Void, isEmptyUpdated: @escaping (Bool) -> Void, animateError: @escaping () -> Void, focusUpdated: @escaping (Bool) -> Void) {
        self.textField = textField
        self.currency = currency
        self.dateTimeFormat = dateTimeFormat
        self.minValue = minValue
        self.forceMinValue = forceMinValue
        self.allowZero = allowZero
        self.maxValue = maxValue
        self.updated = updated
        self.isEmptyUpdated = isEmptyUpdated
        self.animateError = animateError
        self.focusUpdated = focusUpdated

        super.init()
    }
    
    func amountFrom(text: String) -> Int64 {
        var amount: Int64?
        if !text.isEmpty {
            switch self.currency {
            case .stars:
                if let value = Int64(text) {
                    amount = value
                }
            case .ton:
                let scale: Int64 = 1_000_000_000  // 10⁹  (one “nano”)
                if let decimalSeparator = self.dateTimeFormat.decimalSeparator.first, let dot = text.firstIndex(of: decimalSeparator) {
                    // Slices for the parts on each side of the dot
                    var wholeSlice = String(text[..<dot])
                    if wholeSlice.isEmpty {
                        wholeSlice = "0"
                    }
                    let fractionSlice  = text[text.index(after: dot)...]

                    // Make the fractional string exactly 9 characters long
                    var fractionStr = String(fractionSlice)
                    if fractionStr.count > 9 {
                        fractionStr = String(fractionStr.prefix(9))      // trim extra digits
                    } else {
                        fractionStr = fractionStr.padding(
                            toLength: 9, withPad: "0", startingAt: 0)     // pad with zeros
                    }

                    // Convert and combine
                    if let whole = Int64(wholeSlice),
                       let frac  = Int64(fractionStr) {
                        
                        let whole = min(whole, Int64.max / scale)
                        
                        amount = whole * scale + frac
                    }
                } else if let whole = Int64(text) {   // string had no dot at all
                    let whole = min(whole, Int64.max / scale)
                    
                    amount = whole * scale
                }
            }
        }
        return amount ?? 0
    }

    func onTextChanged(text: String) {
        self.updated(self.amountFrom(text: text))
        self.isEmptyUpdated(text.isEmpty)
    }
    
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        var acceptZero = false
        if case .ton = self.currency, self.minValue < 1_000_000_000 {
            acceptZero = true
        }
        
        var newText = ((textField.text ?? "") as NSString).replacingCharacters(in: range, with: string)
        if newText.contains(where: { c in
            switch c {
            case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
                return false
            default:
                if case .ton = self.currency {
                    if let decimalSeparator = self.dateTimeFormat.decimalSeparator.first, c == decimalSeparator {
                        return false
                    }
                }
                return true
            }
        }) {
            return false
        }
        if let decimalSeparator = self.dateTimeFormat.decimalSeparator.first, newText.count(where: { $0 == decimalSeparator }) > 1 {
            return false
        }
        
        switch self.currency {
        case .stars:
            if (newText == "0" && !acceptZero) || (newText.count > 1 && newText.hasPrefix("0")) {
                newText.removeFirst()
                textField.text = newText
                self.onTextChanged(text: newText)
                return false
            }
        case .ton:
            var fixedText = false
            if let decimalSeparator = self.dateTimeFormat.decimalSeparator.first, let index = newText.firstIndex(of: decimalSeparator) {
                let fractionalString = newText[newText.index(after: index)...]
                if fractionalString.count > 2 {
                    newText = String(newText[newText.startIndex ..< newText.index(index, offsetBy: 3)])
                    fixedText = true
                }
            }
            
            if newText == self.dateTimeFormat.decimalSeparator {
                if !acceptZero {
                    newText.removeFirst()
                } else {
                    newText = "0\(newText)"
                }
                fixedText = true
            }
            
            if (newText == "0" && !acceptZero) || (newText.count > 1 && newText.hasPrefix("0") && !newText.hasPrefix("0\(self.dateTimeFormat.decimalSeparator)")) {
                newText.removeFirst()
                fixedText = true
            }
            
            if fixedText {
                textField.text = newText
                self.onTextChanged(text: newText)
                return false
            }
        }
        
        let amount: Int64 = self.amountFrom(text: newText)
        if self.forceMinValue && amount < self.minValue {
            switch self.currency {
            case .stars:
                textField.text = "\(self.minValue)"
            case .ton:
                textField.text = "\(formatTonAmountText(self.minValue, dateTimeFormat: PresentationDateTimeFormat(timeFormat: self.dateTimeFormat.timeFormat, dateFormat: self.dateTimeFormat.dateFormat, dateSeparator: "", dateSuffix: "", requiresFullYear: false, decimalSeparator: self.dateTimeFormat.decimalSeparator, groupingSeparator: ""), maxDecimalPositions: nil))"
            }
            self.onTextChanged(text: self.textField.text ?? "")
            self.animateError()
            return false
        } else if amount > self.maxValue {
            switch self.currency {
            case .stars:
                textField.text = "\(self.maxValue)"
            case .ton:
                textField.text = "\(formatTonAmountText(self.maxValue, dateTimeFormat: PresentationDateTimeFormat(timeFormat: self.dateTimeFormat.timeFormat, dateFormat: self.dateTimeFormat.dateFormat, dateSeparator: "", dateSuffix: "", requiresFullYear: false, decimalSeparator: self.dateTimeFormat.decimalSeparator, groupingSeparator: ""), maxDecimalPositions: nil))"
            }
            self.onTextChanged(text: self.textField.text ?? "")
            self.animateError()
            return false
        }
        
        self.onTextChanged(text: newText)
        
        return true
    }
}

public final class AmountFieldComponent: Component {
    public typealias EnvironmentType = Empty
    
    let textColor: UIColor
    let secondaryColor: UIColor
    let placeholderColor: UIColor
    let accentColor: UIColor
    let value: Int64?
    let minValue: Int64?
    let forceMinValue: Bool
    let allowZero: Bool
    let maxValue: Int64?
    let placeholderText: String
    let textFieldOffset: CGPoint
    let labelText: String?
    let currency: CurrencyAmount.Currency
    let dateTimeFormat: PresentationDateTimeFormat
    let amountUpdated: (Int64?) -> Void
    let tag: AnyObject?
    
    public init(
        textColor: UIColor,
        secondaryColor: UIColor,
        placeholderColor: UIColor,
        accentColor: UIColor,
        value: Int64?,
        minValue: Int64?,
        forceMinValue: Bool,
        allowZero: Bool,
        maxValue: Int64?,
        placeholderText: String,
        textFieldOffset: CGPoint = .zero,
        labelText: String?,
        currency: CurrencyAmount.Currency,
        dateTimeFormat: PresentationDateTimeFormat,
        amountUpdated: @escaping (Int64?) -> Void,
        tag: AnyObject? = nil
    ) {
        self.textColor = textColor
        self.secondaryColor = secondaryColor
        self.placeholderColor = placeholderColor
        self.accentColor = accentColor
        self.value = value
        self.minValue = minValue
        self.forceMinValue = forceMinValue
        self.allowZero = allowZero
        self.maxValue = maxValue
        self.placeholderText = placeholderText
        self.textFieldOffset = textFieldOffset
        self.labelText = labelText
        self.currency = currency
        self.dateTimeFormat = dateTimeFormat
        self.amountUpdated = amountUpdated
        self.tag = tag
    }
    
    public static func ==(lhs: AmountFieldComponent, rhs: AmountFieldComponent) -> Bool {
        if lhs.textColor != rhs.textColor {
            return false
        }
        if lhs.secondaryColor != rhs.secondaryColor {
            return false
        }
        if lhs.placeholderColor != rhs.placeholderColor {
            return false
        }
        if lhs.accentColor != rhs.accentColor {
            return false
        }
        if lhs.value != rhs.value {
            return false
        }
        if lhs.minValue != rhs.minValue {
            return false
        }
        if lhs.allowZero != rhs.allowZero {
            return false
        }
        if lhs.maxValue != rhs.maxValue {
            return false
        }
        if lhs.placeholderText != rhs.placeholderText {
            return false
        }
        if lhs.labelText != rhs.labelText {
            return false
        }
        if lhs.currency != rhs.currency {
            return false
        }
        return true
    }
    
    public final class View: UIView, UITextFieldDelegate, ComponentTaggedView {
        public func matches(tag: Any) -> Bool {
            if let component = self.component, let componentTag = component.tag {
                let tag = tag as AnyObject
                if componentTag === tag {
                    return true
                }
            }
            return false
        }
        
        private let placeholderView: ComponentView<Empty>
        private let icon = ComponentView<Empty>()
        private let textField: TextFieldNodeView
        private var starsFormatter: AmountFieldStarsFormatter?
        private var tonFormatter: AmountFieldStarsFormatter?
        private let labelView: ComponentView<Empty>
        
        private var component: AmountFieldComponent?
        private weak var state: EmptyComponentState?
        private var isUpdating: Bool = false
        
        private var didSetValueOnce = false
        
        public override init(frame: CGRect) {
            self.placeholderView = ComponentView<Empty>()
            self.textField = TextFieldNodeView(frame: .zero)
            self.labelView = ComponentView<Empty>()

            super.init(frame: frame)
            
            self.addSubview(self.textField)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        public func activateInput() {
            self.textField.becomeFirstResponder()
        }
        
        public func deactivateInput() {
            self.textField.resignFirstResponder()
        }
        
        public func selectAll() {
            self.textField.selectAll(nil)
        }
                
        public func animateError() {
            self.textField.layer.addShakeAnimation()
            let hapticFeedback = HapticFeedback()
            hapticFeedback.error()
            DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 1.0, execute: {
                let _ = hapticFeedback
            })
        }
        
        public func resetValue() {
            guard let component = self.component, let value = component.value else {
                return
            }
            var text = ""
            switch component.currency {
            case .stars:
                text = "\(value)"
            case .ton:
                text = "\(formatTonAmountText(value, dateTimeFormat: PresentationDateTimeFormat(timeFormat: component.dateTimeFormat.timeFormat, dateFormat: component.dateTimeFormat.dateFormat, dateSeparator: "", dateSuffix: "", requiresFullYear: false, decimalSeparator: ".", groupingSeparator: ""), maxDecimalPositions: nil))"
            }
            self.textField.text = text
            self.placeholderView.view?.isHidden = !(self.textField.text ?? "").isEmpty
        }
        
        func update(component: AmountFieldComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            
            self.textField.textColor = component.textColor
            if self.component?.currency != component.currency || ((self.textField.text ?? "").isEmpty && !self.didSetValueOnce) {
                if let value = component.value, value != .zero {
                    var text = ""
                    switch component.currency {
                    case .stars:
                        text = "\(value)"
                    case .ton:
                        text = "\(formatTonAmountText(value, dateTimeFormat: PresentationDateTimeFormat(timeFormat: component.dateTimeFormat.timeFormat, dateFormat: component.dateTimeFormat.dateFormat, dateSeparator: "", dateSuffix: "", requiresFullYear: false, decimalSeparator: ".", groupingSeparator: ""), maxDecimalPositions: nil))"
                    }
                    self.textField.text = text
                    self.placeholderView.view?.isHidden = !text.isEmpty
                } else {
                    self.textField.text = ""
                }
                self.didSetValueOnce = true
            }
            self.textField.font = Font.regular(17.0)
            
            self.textField.returnKeyType = .done
            self.textField.autocorrectionType = .no
            self.textField.autocapitalizationType = .none
            
            if self.component?.currency != component.currency {
                switch component.currency {
                case .stars:
                    self.textField.delegate = self
                    self.textField.keyboardType = .numberPad
                    if self.starsFormatter == nil {
                        self.starsFormatter = AmountFieldStarsFormatter(
                            textField: self.textField,
                            currency: component.currency,
                            dateTimeFormat: component.dateTimeFormat,
                            minValue: component.minValue ?? 0,
                            forceMinValue: component.forceMinValue,
                            allowZero: component.allowZero,
                            maxValue: component.maxValue ?? Int64.max,
                            updated: { [weak self] value in
                                guard let self, let component = self.component else {
                                    return
                                }
                                if !self.isUpdating {
                                    component.amountUpdated(value == 0 ? nil : value)
                                }
                            },
                            isEmptyUpdated: { [weak self] isEmpty in
                                guard let self else {
                                    return
                                }
                                self.placeholderView.view?.isHidden = !isEmpty
                            },
                            animateError: { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.animateError()
                            },
                            focusUpdated: { _ in
                            }
                        )
                    }
                    self.tonFormatter = nil
                    self.textField.delegate = self.starsFormatter
                case .ton:
                    self.textField.keyboardType = .decimalPad
                    if self.tonFormatter == nil {
                        self.tonFormatter = AmountFieldStarsFormatter(
                            textField: self.textField,
                            currency: component.currency,
                            dateTimeFormat: component.dateTimeFormat,
                            minValue: component.minValue ?? 0,
                            forceMinValue: component.forceMinValue,
                            allowZero: component.allowZero,
                            maxValue: component.maxValue ?? 10000000,
                            updated: { [weak self] value in
                                guard let self, let component = self.component else {
                                    return
                                }
                                if !self.isUpdating {
                                    component.amountUpdated(value == 0 ? nil : value)
                                }
                            },
                            isEmptyUpdated: { [weak self] isEmpty in
                                guard let self else {
                                    return
                                }
                                self.placeholderView.view?.isHidden = !isEmpty
                            },
                            animateError: { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.animateError()
                            },
                            focusUpdated: { _ in
                            }
                        )
                    }
                    self.starsFormatter = nil
                    self.textField.delegate = self.tonFormatter
                }
                self.textField.reloadInputViews()
            }
                        
            self.component = component
            self.state = state
                       
            let size = CGSize(width: availableSize.width, height: 52.0)
            
            let sideInset: CGFloat = 16.0
            var leftInset: CGFloat = 16.0
            
            let iconName: String
            let iconMaxSize: CGSize?
            var iconOffset = CGPoint()
            switch component.currency {
            case .stars:
                iconName = "Premium/Stars/StarLarge"
                iconMaxSize = CGSize(width: 22.0, height: 22.0)
            case .ton:
                iconName = "Ads/GramBig"
                iconMaxSize = CGSize(width: 18.0, height: 18.0)
                iconOffset = CGPoint(x: 3.0, y: 1.0)
            }
            let iconSize = self.icon.update(
                transition: .immediate,
                component: AnyComponent(BundleIconComponent(
                    name: iconName,
                    tintColor: nil,
                    maxSize: iconMaxSize
                )),
                environment: {},
                containerSize: CGSize(width: 100.0, height: 100.0)
            )
            
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    self.addSubview(iconView)
                }
                iconView.frame = CGRect(origin: CGPoint(x: iconOffset.x + 15.0, y: iconOffset.y - 1.0 + floorToScreenPixels((size.height - iconSize.height) / 2.0)), size: iconSize)
            }
            
            leftInset += 24.0 + 6.0
            
            let placeholderSize = self.placeholderView.update(
                transition: .easeInOut(duration: 0.2),
                component: AnyComponent(
                    Text(
                        text: component.placeholderText,
                        font: Font.regular(17.0),
                        color: component.placeholderColor
                    )
                ),
                environment: {},
                containerSize: availableSize
            )
            
            if let placeholderComponentView = self.placeholderView.view {
                if placeholderComponentView.superview == nil {
                    self.insertSubview(placeholderComponentView, at: 0)
                }
                
                placeholderComponentView.frame = CGRect(origin: CGPoint(x: leftInset, y: -1.0 + floorToScreenPixels((size.height - placeholderSize.height) / 2.0) + 1.0 - UIScreenPixel), size: placeholderSize)
                placeholderComponentView.isHidden = !(self.textField.text ?? "").isEmpty
            }
            
            if let labelText = component.labelText {
                let labelSize = self.labelView.update(
                    transition: .immediate,
                    component: AnyComponent(
                        Text(
                            text: labelText,
                            font: Font.regular(17.0),
                            color: component.secondaryColor
                        )
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                
                if let labelView = self.labelView.view {
                    if labelView.superview == nil {
                        self.insertSubview(labelView, at: 0)
                    }
                    
                    labelView.frame = CGRect(origin: CGPoint(x: size.width - sideInset - labelSize.width, y: floorToScreenPixels((size.height - labelSize.height) / 2.0) + 1.0 - UIScreenPixel), size: labelSize)
                }
            } else if let labelView = self.labelView.view, labelView.superview != nil {
                labelView.removeFromSuperview()
            }
            
            self.textField.frame = CGRect(x: leftInset + component.textFieldOffset.x, y: 4.0 + component.textFieldOffset.y, width: size.width - 30.0, height: 44.0)
                        
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private struct StarsWithdrawConfiguration {
    static var defaultValue: StarsWithdrawConfiguration {
        return StarsWithdrawConfiguration(minWithdrawAmount: nil, maxPaidMediaAmount: nil, usdWithdrawRate: nil, tonUsdRate: nil)
    }
    
    let minWithdrawAmount: Int64?
    let maxPaidMediaAmount: Int64?
    let usdWithdrawRate: Double?
    let tonUsdRate: Double?
    
    fileprivate init(minWithdrawAmount: Int64?, maxPaidMediaAmount: Int64?, usdWithdrawRate: Double?, tonUsdRate: Double?) {
        self.minWithdrawAmount = minWithdrawAmount
        self.maxPaidMediaAmount = maxPaidMediaAmount
        self.usdWithdrawRate = usdWithdrawRate
        self.tonUsdRate = tonUsdRate
    }
    
    static func with(appConfiguration: AppConfiguration) -> StarsWithdrawConfiguration {
        if let data = appConfiguration.data {
            var minWithdrawAmount: Int64?
            if let value = data["stars_revenue_withdrawal_min"] as? Double {
                minWithdrawAmount = Int64(value)
            }
            var maxPaidMediaAmount: Int64?
            if let value = data["stars_paid_post_amount_max"] as? Double {
                maxPaidMediaAmount = Int64(value)
            }
            var usdWithdrawRate: Double?
            if let value = data["stars_usd_withdraw_rate_x1000"] as? Double {
                usdWithdrawRate = value
            }
            var tonUsdRate: Double?
            if let value = data["ton_usd_rate"] as? Double {
                tonUsdRate = value
            }
            
            return StarsWithdrawConfiguration(minWithdrawAmount: minWithdrawAmount, maxPaidMediaAmount: maxPaidMediaAmount, usdWithdrawRate: usdWithdrawRate, tonUsdRate: tonUsdRate)
        } else {
            return .defaultValue
        }
    }
}

private final class BalanceComponent: CombinedComponent {
    let context: AccountContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let currency: CurrencyAmount.Currency
    let balance: StarsAmount?
    let alignment: NSTextAlignment
    
    init(
        context: AccountContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        currency: CurrencyAmount.Currency,
        balance: StarsAmount?,
        alignment: NSTextAlignment
    ) {
        self.context = context
        self.theme = theme
        self.strings = strings
        self.currency = currency
        self.balance = balance
        self.alignment = alignment
    }
    
    static func ==(lhs: BalanceComponent, rhs: BalanceComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.currency != rhs.currency {
            return false
        }
        if lhs.balance != rhs.balance {
            return false
        }
        if lhs.alignment != rhs.alignment {
            return false
        }
        return true
    }
    
    static var body: Body {
        let title = Child(MultilineTextComponent.self)
        let balance = Child(MultilineTextComponent.self)
        let icon = Child(BundleIconComponent.self)
        
        return { context in
            var size = CGSize(width: 0.0, height: 0.0)
            
            let title = title.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(string: context.component.strings.SendStarReactions_Balance, font: Font.regular(14.0), textColor: context.component.theme.list.itemPrimaryTextColor))
                ),
                availableSize: context.availableSize,
                transition: .immediate
            )
            
            size.width = max(size.width, title.size.width)
            size.height += title.size.height
            
            let balanceText: String
            if let value = context.component.balance {
                switch context.component.currency {
                case .stars:
                    balanceText = "\(value.stringValue)"
                case .ton:
                    let dateTimeFormat = context.component.context.sharedContext.currentPresentationData.with({ $0 }).dateTimeFormat
                    balanceText = "\(formatTonAmountText(value.value, dateTimeFormat: dateTimeFormat))"
                }
            } else {
                balanceText = "..."
            }
            let balance = balance.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(string: balanceText, font: Font.medium(15.0), textColor: context.component.theme.list.itemPrimaryTextColor))
                ),
                availableSize: context.availableSize,
                transition: .immediate
            )
            
            let iconSize: CGSize
            let iconName: String
            var iconOffset = CGPoint()
            switch context.component.currency {
            case .stars:
                iconSize = CGSize(width: 18.0, height: 18.0)
                iconName = "Premium/Stars/StarLarge"
            case .ton:
                iconSize = CGSize(width: 13.0, height: 13.0)
                iconName = "Ads/GramBig"
                iconOffset = CGPoint(x: 0.0, y: 2.33)
            }
            
            let icon = icon.update(
                component: BundleIconComponent(
                    name: iconName,
                    tintColor: nil
                ),
                availableSize: iconSize,
                transition: context.transition
            )
            
            let titleSpacing: CGFloat = 1.0
            let iconSpacing: CGFloat = 2.0
            
            size.height += titleSpacing
            
            size.width = max(size.width, icon.size.width + iconSpacing + balance.size.width)
            size.height += balance.size.height
            
            if context.component.alignment == .right {
                context.add(
                    title.position(
                        title.size.centered(in: CGRect(origin: CGPoint(x: size.width - title.size.width, y: 0.0), size: title.size)).center
                    )
                )
                context.add(
                    balance.position(
                        balance.size.centered(in: CGRect(origin: CGPoint(x: size.width - balance.size.width, y: title.size.height + titleSpacing), size: balance.size)).center
                    )
                )
                context.add(
                    icon.position(
                        icon.size.centered(in: CGRect(origin: CGPoint(x: iconOffset.x + size.width - balance.size.width - icon.size.width - 1.0, y: iconOffset.y + title.size.height + titleSpacing), size: icon.size)).center
                    )
                )
            } else {
                context.add(
                    title.position(
                        title.size.centered(in: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: title.size)).center
                    )
                )
                context.add(
                    balance.position(
                        balance.size.centered(in: CGRect(origin: CGPoint(x: icon.size.width + iconSpacing, y: title.size.height + titleSpacing), size: balance.size)).center
                    )
                )
                context.add(
                    icon.position(
                        icon.size.centered(in: CGRect(origin: CGPoint(x: -1.0, y: title.size.height + titleSpacing), size: icon.size)).center
                    )
                )
            }

            return size
        }
    }
}

private final class CurrencyTabItemComponent: Component {
    typealias EnvironmentType = TabSelectorComponent.ItemEnvironment
    
    enum Icon {
        case stars
        case ton
    }
    
    let icon: Icon
    let title: String
    let theme: PresentationTheme
    
    init(
        icon: Icon,
        title: String,
        theme: PresentationTheme
    ) {
        self.icon = icon
        self.title = title
        self.theme = theme
    }
    
    static func ==(lhs: CurrencyTabItemComponent, rhs: CurrencyTabItemComponent) -> Bool {
        if lhs.icon != rhs.icon {
            return false
        }
        if lhs.title != rhs.title {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        return true
    }
    
    final class View: UIView {
        private let title = ComponentView<Empty>()
        private let icon = ComponentView<Empty>()
        
        override init(frame: CGRect) {
            super.init(frame: frame)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: CurrencyTabItemComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let iconSpacing: CGFloat = 4.0
            
            let iconSize = self.icon.update(
                transition: .immediate,
                component: AnyComponent(BundleIconComponent(
                    name: component.icon == .stars ? "Premium/Stars/StarLarge" : "Wallet/TopGram",
                    tintColor: nil
                )),
                environment: {},
                containerSize: CGSize(width: 100.0, height: 100.0)
            )
            
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.title, font: Font.medium(14.0), textColor: .white))
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width, height: 100.0)
            )
            
            let titleFrame = CGRect(origin: CGPoint(x: iconSize.width + iconSpacing, y: 0.0), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                titleView.frame = titleFrame
                
                transition.setTintColor(layer: titleView.layer, color: component.theme.list.freeTextColor.mixedWith(component.theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.5), alpha: environment[TabSelectorComponent.ItemEnvironment.self].value.selectionFraction))
            }
            
            let iconFrame = CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((titleSize.height - iconSize.height) * 0.5)), size: iconSize)
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    self.addSubview(iconView)
                }
                iconView.frame = iconFrame
            }
            
            return CGSize(width: iconSize.width + iconSpacing + titleSize.width, height: titleSize.height)
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}


private final class MenuComponent: Component {
    let theme: PresentationTheme
    let sourceFrame: CGRect
    let component: AnyComponent<Empty>
    let dismiss: () -> Void

    init(
        theme: PresentationTheme,
        sourceFrame: CGRect,
        component: AnyComponent<Empty>,
        dismiss: @escaping () -> Void
    ) {
        self.theme = theme
        self.sourceFrame = sourceFrame
        self.component = component
        self.dismiss = dismiss
    }

    public static func ==(lhs: MenuComponent, rhs: MenuComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.sourceFrame != rhs.sourceFrame {
            return false
        }
        if lhs.component != rhs.component {
            return false
        }
        return true
    }

    public final class View: UIView {
        private let buttonView: UIButton
        private let containerView: GlassBackgroundContainerView
        private let backgroundView: GlassBackgroundView
        private var componentView: ComponentView<Empty>?
        
        private var component: MenuComponent?
        
        public override init(frame: CGRect) {
            self.buttonView = UIButton()
            self.containerView = GlassBackgroundContainerView()
            self.backgroundView = GlassBackgroundView()
            
            super.init(frame: frame)
            
            self.addSubview(self.buttonView)
            self.addSubview(self.containerView)
            self.containerView.contentView.addSubview(self.backgroundView)
            
            self.buttonView.addTarget(self, action: #selector(self.tapped), for: .touchUpInside)
        }
        
        public required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc func tapped() {
            if let component = self.component {
                component.dismiss()
            }
        }
        
        func animateIn() {
            guard let component = self.component else {
                return
            }
            let transition = ComponentTransition.spring(duration: 0.3)
            transition.animatePosition(view: self.backgroundView, from: component.sourceFrame.center, to: self.backgroundView.center)
            transition.animateScale(view: self.backgroundView, from: 0.2, to: 1.0)
            self.containerView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
        }
        
        public func animateOut(completion: (() -> Void)? = nil) {
            guard let component = self.component else {
                return
            }
            
            let transition = ComponentTransition.spring(duration: 0.3)
            transition.setPosition(view: self.backgroundView, position: component.sourceFrame.center)
            transition.setScale(view: self.backgroundView, scale: 0.2)
            self.containerView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { _ in
                completion?()
            })
        }
                
        public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if !self.backgroundView.frame.contains(point) && self.buttonView.frame.contains(point) {
                return self.buttonView
            }
            return super.hitTest(point, with: event)
        }
        
        func update(component: MenuComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            var componentView: ComponentView<Empty>
            var componentTransition = transition
            if let current = self.componentView {
                componentView = current
            } else {
                componentTransition = .immediate
                componentView = ComponentView()
                self.componentView = componentView
            }
            
            let componentSize = componentView.update(
                transition: componentTransition,
                component: component.component,
                environment: {},
                containerSize: availableSize
            )
            let backgroundFrame = CGRect(origin: CGPoint(x: component.sourceFrame.maxX - componentSize.width, y: component.sourceFrame.minY - componentSize.height - 20.0), size: componentSize)
            if let view = componentView.view {
                if view.superview == nil {
                    self.backgroundView.contentView.addSubview(view)
                }
                componentTransition.setFrame(view: view, frame: CGRect(origin: .zero, size: componentSize))
            }
            
            self.backgroundView.update(size: backgroundFrame.size, cornerRadius: 30.0, isDark: component.theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: transition)
            self.backgroundView.frame = backgroundFrame
            
            self.containerView.frame = CGRect(origin: .zero, size: availableSize)
            self.containerView.update(size: availableSize, isDark: component.theme.overallDarkAppearance, transition: transition)
            
            self.buttonView.frame = CGRect(origin: .zero, size: availableSize)
            
            return availableSize
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class MenuButtonComponent: Component {
    let theme: PresentationTheme
    let text: String
    let isSelected: Bool
    let width: CGFloat?
    let action: () -> Void
    
    init(
        theme: PresentationTheme,
        text: String,
        isSelected: Bool,
        width: CGFloat?,
        action: @escaping () -> Void
    ) {
        self.theme = theme
        self.text = text
        self.isSelected = isSelected
        self.width = width
        self.action = action
    }

    static func ==(lhs: MenuButtonComponent, rhs: MenuButtonComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.isSelected != rhs.isSelected {
            return false
        }
        if lhs.width != rhs.width {
            return false
        }
        return true
    }

    final class View: UIView {
        private var component: MenuButtonComponent?
        private weak var componentState: EmptyComponentState?
        
        private let selectionLayer = SimpleLayer()
        private let title = ComponentView<Empty>()
        private let icon = ComponentView<Empty>()
        private let button = HighlightTrackingButton()
                
        override init(frame: CGRect) {
            super.init(frame: frame)
                        
            self.layer.addSublayer(self.selectionLayer)
            self.selectionLayer.masksToBounds = true
            self.selectionLayer.opacity = 0.0
            
            self.button.addTarget(self, action: #selector(self.buttonPressed), for: .touchUpInside)
            
            self.button.highligthedChanged = { [weak self] highlighted in
                if let self {
                    if highlighted {
                        self.selectionLayer.opacity = 1.0
                        self.selectionLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    } else {
                        self.selectionLayer.opacity = 0.0
                        self.selectionLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                    }
                }
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc private func buttonPressed() {
            if let component = self.component {
                component.action()
            }
        }
                
        func update(component: MenuButtonComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.componentState = state
            
            let leftInset: CGFloat = 60.0
            let rightInset: CGFloat = 40.0
                        
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    Text(text: component.text, font: Font.regular(17.0), color: component.theme.contextMenu.primaryColor)
                ),
                environment: {},
                containerSize: availableSize
            )
            let titleFrame = CGRect(origin: CGPoint(x: 60.0, y: floorToScreenPixels((availableSize.height - titleSize.height) / 2.0)), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                titleView.frame = titleFrame
            }
            
            let size = CGSize(width: component.width ?? (leftInset + rightInset + titleSize.width), height: availableSize.height)
            
            if component.isSelected {
                let iconSize = self.icon.update(
                    transition: .immediate,
                    component: AnyComponent(
                        BundleIconComponent(
                            name: "Media Gallery/Check",
                            tintColor: component.theme.contextMenu.primaryColor
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: 44.0, height: 44.0)
                )
                let iconFrame = CGRect(origin: CGPoint(x: 25.0, y: floorToScreenPixels((size.height - iconSize.height) / 2.0)), size: iconSize)
                if let iconView = self.icon.view {
                    if iconView.superview == nil {
                        self.addSubview(iconView)
                    }
                    iconView.frame = iconFrame
                }
            }
            
            self.selectionLayer.backgroundColor = component.theme.contextMenu.itemHighlightedBackgroundColor.withMultipliedAlpha(0.5).cgColor
            transition.setFrame(layer: self.selectionLayer, frame: CGRect(origin: .zero, size: size).insetBy(dx: 10.0, dy: 0.0))
            self.selectionLayer.cornerRadius = size.height / 2.0
                       
            if self.button.superview == nil {
                self.addSubview(self.button)
            }
            self.button.frame = CGRect(origin: .zero, size: size)
            
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class DurationMenuComponent: Component {
    let theme: PresentationTheme
    let strings: PresentationStrings
    let value: Int32
    let valueUpdated: (Int32) -> Void
    
    init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        value: Int32,
        valueUpdated: @escaping (Int32) -> Void
    ) {
        self.theme = theme
        self.strings = strings
        self.value = value
        self.valueUpdated = valueUpdated
    }

    public static func ==(lhs: DurationMenuComponent, rhs: DurationMenuComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.value != rhs.value {
            return false
        }
        return true
    }

    public final class View: UIView {
        private let backgroundView: GlassBackgroundView
        private var itemViews: [Int32: ComponentView<Empty>] = [:]
        
        private var component: DurationMenuComponent?
        
        private let values: [Int32] = [
            21600, 43200, 86400, 129600, 172800, 259200
        ]
        
        private var width: CGFloat?
        
        public override init(frame: CGRect) {
            self.backgroundView = GlassBackgroundView()
            
            super.init(frame: frame)
            
            self.addSubview(self.backgroundView)
        }
        
        public required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
                
        func update(component: DurationMenuComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            let itemHeight: CGFloat = 40.0
            
            var maxWidth: CGFloat = 0.0
            var originY: CGFloat = 12.0
            for value in self.values {
                let itemView: ComponentView<Empty>
                if let current = self.itemViews[value] {
                    itemView = current
                } else {
                    itemView = ComponentView()
                    self.itemViews[value] = itemView
                }
                
                let hours = value / 3600
                let repeatString: String = component.strings.Gift_Offer_Duration_Hours(Int32(hours))
            
                let itemSize = itemView.update(
                    transition: transition,
                    component: AnyComponent(
                        MenuButtonComponent(
                            theme: component.theme,
                            text: repeatString,
                            isSelected: component.value == value,
                            width: self.width,
                            action: { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.component?.valueUpdated(value)
                            }
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width, height: itemHeight)
                )
                maxWidth = max(maxWidth, itemSize.width)
                let itemFrame = CGRect(origin: CGPoint(x: 0.0, y: originY), size: itemSize)
                if let itemView = itemView.view {
                    if itemView.superview == nil {
                        self.addSubview(itemView)
                    }
                    transition.setFrame(view: itemView, frame: itemFrame)
                }
                originY += 40.0
            }
            
            let size = CGSize(width: maxWidth, height: originY + 8.0)
            
            if self.width == nil {
                self.width = maxWidth
                Queue.mainQueue().justDispatch {
                    state.updated()
                }
            }
                        
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The fee of an on-chain lot in basis points: the gift's `fee_bps`, 200 when the server gave none, never more than
/// the whole price.
private func starGiftOnchainSaleFeeBps(gift: StarGift.UniqueGift) -> Int64 {
    return min(10_000, Int64(max(0, gift.feeBps ?? 200)))
}

/// What the seller receives for an on-chain lot listed at `price` (nanotons): the price less its fee.
private func starGiftOnchainSaleSellerAmount(price: Int64, feeBps: Int64) -> Int64 {
    let (product, overflow) = price.multipliedReportingOverflow(by: feeBps)
    let fee = overflow ? (price / 10_000) * feeBps : product / 10_000
    return max(0, price - fee)
}

/// A gift held on-chain (owned by a wallet address) is listed through Fragment, which sells for TON only.
private func starGiftResellRequiresTon(_ mode: StarsWithdrawScreen.Mode) -> Bool {
    if case let .starGiftResell(gift, _, _) = mode, case .address = gift.owner {
        return true
    }
    return false
}

/// The bounds of a direct on-chain gift offer, in nanotons (1 to 1,000,000 Gram).
private let starGiftOnchainOfferMinAmount: Int64 = 1_000_000_000
private let starGiftOnchainOfferMaxAmount: Int64 = 1_000_000 * 1_000_000_000

private func isStarGiftOfferMode(_ mode: StarsWithdrawScreen.Mode) -> Bool {
    switch mode {
    case .starGiftOffer, .starGiftOnchainOffer:
        return true
    default:
        return false
    }
}

/// The built-in wallet's balance on a glass button above the sheet ("Balance: 💎 1,434.45 >"), laid out as the profile's.
private final class WalletBalanceHeaderButtonComponent: Component {
    let theme: PresentationTheme
    let strings: PresentationStrings
    let dateTimeFormat: PresentationDateTimeFormat
    let balance: Int64
    let action: (UIView?) -> Void
    
    init(theme: PresentationTheme, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat, balance: Int64, action: @escaping (UIView?) -> Void) {
        self.theme = theme
        self.strings = strings
        self.dateTimeFormat = dateTimeFormat
        self.balance = balance
        self.action = action
    }
    
    static func ==(lhs: WalletBalanceHeaderButtonComponent, rhs: WalletBalanceHeaderButtonComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.dateTimeFormat != rhs.dateTimeFormat {
            return false
        }
        if lhs.balance != rhs.balance {
            return false
        }
        return true
    }
    
    final class View: UIView {
        private let button = ComponentView<Empty>()
        private var component: WalletBalanceHeaderButtonComponent?
        
        func update(component: WalletBalanceHeaderButtonComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            let primaryColor = component.theme.list.itemPrimaryTextColor
            let formattedBalance = formatTonAmountText(component.balance, dateTimeFormat: component.dateTimeFormat, maxDecimalPositions: 2)
            let title = component.strings.Wallet_Send_Balance("").string.trimmingCharacters(in: .whitespacesAndNewlines)
            let amountText = tonAmountAttributedString(formattedBalance, integralFont: Font.semibold(12.0), fractionalFont: Font.semibold(9.0), color: primaryColor, decimalSeparator: component.dateTimeFormat.decimalSeparator)
            
            let size = self.button.update(
                transition: transition,
                component: AnyComponent(PlainButtonComponent(
                    content: AnyComponent(HStack([
                        AnyComponentWithIdentity(id: "title", component: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: title, font: Font.regular(12.0), textColor: primaryColor))
                        ))),
                        AnyComponentWithIdentity(id: "icon", component: AnyComponent(ZStack([
                            AnyComponentWithIdentity(id: "base", component: AnyComponent(BundleIconComponent(name: "Wallet/TopGram", tintColor: component.theme.list.itemAccentColor, maxSize: CGSize(width: 14.0, height: 14.0)))),
                            AnyComponentWithIdentity(id: "star", component: AnyComponent(BundleIconComponent(name: "Wallet/TransactionGramHighlight", tintColor: .white, maxSize: CGSize(width: 14.0, height: 14.0))))
                        ]))),
                        AnyComponentWithIdentity(id: "amount", component: AnyComponent(MultilineTextComponent(text: .plain(amountText)))),
                        AnyComponentWithIdentity(id: "arrow", component: AnyComponent(BundleIconComponent(name: "Item List/InlineTextRightArrow", tintColor: component.theme.list.itemSecondaryTextColor)))
                    ], spacing: 4.0)),
                    background: AnyComponent(GlassFillBackgroundComponent(isDark: component.theme.overallDarkAppearance)),
                    minSize: CGSize(width: 0.0, height: 20.0),
                    contentInsets: UIEdgeInsets(top: 1.0, left: 8.0, bottom: 1.0, right: 8.0),
                    action: { [weak self] in
                        guard let self, let component = self.component else {
                            return
                        }
                        component.action(self.button.view)
                    }
                )),
                environment: {},
                containerSize: availableSize
            )
            if let buttonView = self.button.view {
                if buttonView.superview == nil {
                    self.addSubview(buttonView)
                }
                buttonView.isAccessibilityElement = true
                buttonView.accessibilityLabel = component.strings.Wallet_Send_Balance(formattedBalance).string
                buttonView.accessibilityTraits = .button
                transition.setFrame(view: buttonView, frame: CGRect(origin: .zero, size: size))
            }
            return size
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// A glass capsule filling whatever size it is given.
private final class GlassFillBackgroundComponent: Component {
    let isDark: Bool
    
    init(isDark: Bool) {
        self.isDark = isDark
    }
    
    static func ==(lhs: GlassFillBackgroundComponent, rhs: GlassFillBackgroundComponent) -> Bool {
        return lhs.isDark == rhs.isDark
    }
    
    final class View: UIView {
        private let backgroundView = GlassBackgroundView()
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            self.backgroundView.isUserInteractionEnabled = false
            self.addSubview(self.backgroundView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: GlassFillBackgroundComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.backgroundView.update(size: availableSize, cornerRadius: availableSize.height * 0.5, isDark: component.isDark, tintColor: .init(kind: .panel), transition: transition)
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: .zero, size: availableSize))
            return availableSize
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}


/// A footer that shows `content` but is never shorter than `reserve`, laid out at the same width; `reserve` is only
/// measured, never shown.
private final class StableHeightFooterComponent: Component {
    let content: AnyComponent<Empty>
    let reserve: AnyComponent<Empty>

    init(content: AnyComponent<Empty>, reserve: AnyComponent<Empty>) {
        self.content = content
        self.reserve = reserve
    }

    static func ==(lhs: StableHeightFooterComponent, rhs: StableHeightFooterComponent) -> Bool {
        return lhs.content == rhs.content && lhs.reserve == rhs.reserve
    }

    final class View: UIView {
        private let contentView = ComponentView<Empty>()
        private let reserveView = ComponentView<Empty>()

        func update(component: StableHeightFooterComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let reserveSize = self.reserveView.update(transition: .immediate, component: component.reserve, environment: {}, containerSize: availableSize)
            let contentSize = self.contentView.update(transition: transition, component: component.content, environment: {}, containerSize: availableSize)
            if let view = self.contentView.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: CGRect(origin: .zero, size: contentSize))
            }
            return CGSize(width: max(contentSize.width, reserveSize.width), height: max(contentSize.height, reserveSize.height))
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

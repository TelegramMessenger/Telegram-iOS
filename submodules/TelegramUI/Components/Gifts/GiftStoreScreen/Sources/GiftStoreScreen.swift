import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import AccountContext
import ComponentFlow
import ViewControllerComponent
import MultilineTextComponent
import BalancedTextComponent
import BundleIconComponent
import Markdown
import TelegramStringFormatting
import PlainButtonComponent
import BlurredBackgroundComponent
import PremiumStarComponent
import TextFormat
import GiftItemComponent
import InAppPurchaseManager
import GiftViewScreen
import UndoUI
import ContextUI
import TelegramNotices
import GiftMarketModel
import LottieComponent
import GiftLoadingShimmerView
import EdgeEffect
import GlassBackgroundComponent
import ContextUI

// Debug builds show the filters whatever the number of listings.
#if DEBUG
private let minimumCountToDisplayFilters = 0
#else
private let minimumCountToDisplayFilters = 18
#endif

public final class GiftStoreContentComponent: Component {
    let context: AccountContext
    let resaleGiftsContext: ResaleGiftsContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let dateTimeFormat: PresentationDateTimeFormat
    let safeInsets: UIEdgeInsets
    let statusBarHeight: CGFloat
    let navigationHeight: CGFloat
    /// Market mode: the search field's height under the header, which pushes the chips and the grid down.
    let headerOffset: CGFloat
    /// A `tg://gifts` link is still applying: the grid stays on the shimmer, so what loaded before its filters is not shown.
    let isHeld: Bool
    let overNavigationContainer: UIView
    let peerId: EnginePeer.Id
    /// The collection whose lots are listed; nil for the Gift Market.
    let gift: StarGift.Gift?
    let isPlain: Bool
    let confirmPurchaseImmediately: Bool
    /// The craft screen's picker: an on-chain fixed-sale lot bought here moves on to the user's profile by itself.
    let moveToGiftsForCrafting: Bool
    let starsTopUpOptions: Signal<[StarsTopUpOption]?, NoError>?
    let scrollToTop: () -> Void
    let controller: () -> ViewController?
    let completion: ((StarGift.UniqueGift) -> Void)?
    /// An on-chain lot bought for crafting is confirmed: the picker closes then, before the purchase is sent.
    let onchainPurchaseConfirmed: ((StarGift.UniqueGift) -> Void)?
    
    public init(
        context: AccountContext,
        resaleGiftsContext: ResaleGiftsContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        dateTimeFormat: PresentationDateTimeFormat,
        safeInsets: UIEdgeInsets,
        statusBarHeight: CGFloat,
        navigationHeight: CGFloat,
        headerOffset: CGFloat = 0.0,
        isHeld: Bool = false,
        overNavigationContainer: UIView,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift?,
        isPlain: Bool,
        confirmPurchaseImmediately: Bool,
        moveToGiftsForCrafting: Bool = false,
        starsTopUpOptions: Signal<[StarsTopUpOption]?, NoError>?,
        scrollToTop: @escaping () -> Void,
        controller: @escaping () -> ViewController?,
        completion: ((StarGift.UniqueGift) -> Void)?,
        onchainPurchaseConfirmed: ((StarGift.UniqueGift) -> Void)? = nil
    ) {
        self.context = context
        self.resaleGiftsContext = resaleGiftsContext
        self.theme = theme
        self.strings = strings
        self.dateTimeFormat = dateTimeFormat
        self.safeInsets = safeInsets
        self.statusBarHeight = statusBarHeight
        self.navigationHeight = navigationHeight
        self.headerOffset = headerOffset
        self.isHeld = isHeld
        self.overNavigationContainer = overNavigationContainer
        self.peerId = peerId
        self.gift = gift
        self.isPlain = isPlain
        self.confirmPurchaseImmediately = confirmPurchaseImmediately
        self.moveToGiftsForCrafting = moveToGiftsForCrafting
        self.starsTopUpOptions = starsTopUpOptions
        self.scrollToTop = scrollToTop
        self.controller = controller
        self.completion = completion
        self.onchainPurchaseConfirmed = onchainPurchaseConfirmed
    }

    public static func ==(lhs: GiftStoreContentComponent, rhs: GiftStoreContentComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.gift != rhs.gift {
            return false
        }
        if lhs.safeInsets != rhs.safeInsets {
            return false
        }
        if lhs.statusBarHeight != rhs.statusBarHeight {
            return false
        }
        if lhs.navigationHeight != rhs.navigationHeight {
            return false
        }
        if lhs.headerOffset != rhs.headerOffset {
            return false
        }
        if lhs.isHeld != rhs.isHeld {
            return false
        }
        if lhs.moveToGiftsForCrafting != rhs.moveToGiftsForCrafting {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        private let loadingView = GiftLoadingShimmerView()
        private let emptyResultsAnimation = ComponentView<Empty>()
        private let emptyResultsTitle = ComponentView<Empty>()
        private let clearFilters = ComponentView<Empty>()
        /// "N more such gifts exist, but they're not for sale. View Anyway": under the last page, or in the empty state.
        private let unlistedText = ComponentView<Empty>()
        private var unlistedTextSize: CGSize?
        private var chevronImage: (UIImage, PresentationTheme)?
        /// "View Anyway" waits for the first gifts before opening the sheet: this holds them meanwhile.
        private var pendingUnlistedLoader: GiftUnlistedGiftsLoader?
        
        private var giftItems: [AnyHashable: ComponentView<Empty>] = [:]
        private let filterSelector = ComponentView<Empty>()
        
        private var initialCount: Int32?
        private var showLoading = true
        
        private var selectedFilterId: AnyHashable?
        
        private var starGiftsDisposable: Disposable?
        /// Market mode: the catalog, for the Collections sheet and the Collection chip's title.
        fileprivate private(set) var catalogGifts: [StarGift.Gift] = []
        private var catalogDisposable: Disposable?
        fileprivate var starGiftsContext: ResaleGiftsContext?
        fileprivate var starGiftsState: ResaleGiftsContext.State?
        
        private var component: GiftStoreContentComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        private var isUpdating: Bool = false
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.addSubview(self.loadingView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.starGiftsDisposable?.dispose()
            self.catalogDisposable?.dispose()
        }
        
        override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let result = super.hitTest(point, with: event) {
                return result
            }
            guard !self.isHidden, self.alpha > 0.01, self.isUserInteractionEnabled else {
                return nil
            }
            // "Clear Filters" is placed by the visible height (centred in the empty state, near the bottom below few
            // results), so it lies outside this view's bounds (the view is only as tall as its content) when few or
            // no gifts match, and UIKit routes no touches outside a view's bounds.
            if let unlistedTextView = self.unlistedText.view, unlistedTextView.superview === self, unlistedTextView.frame.contains(point) {
                return unlistedTextView.hitTest(self.convert(point, to: unlistedTextView), with: event)
            }
            if let clearFiltersView = self.clearFilters.view, clearFiltersView.superview === self {
                return clearFiltersView.hitTest(self.convert(point, to: clearFiltersView), with: event)
            }
            return nil
        }
        
        private var currentGifts: ([StarGift], Set<String>, Set<String>, Set<String>)?
        private var effectiveGifts: [StarGift]? {
            if self.component?.isHeld == true {
                return []
            }
            if let gifts = self.starGiftsState?.gifts {
                return gifts
            } else {
                return nil
            }
        }
        
        private var effectiveIsLoading: Bool {
            if self.component?.isHeld == true {
                return true
            }
            if self.starGiftsState?.gifts == nil || self.starGiftsState?.dataState == .loading {
                return true
            }
            return false
        }
        
        private var currentBounds: CGRect?
        private var contentHeight: CGFloat = 0.0
        public func updateScrolling(bounds: CGRect, interactive: Bool = false, transition: ComponentTransition) {
            guard let component = self.component else {
                return
            }
            self.currentBounds = bounds
                        
            let availableWidth = bounds.width
            let availableHeight = bounds.height
            
            var topInset = component.navigationHeight + 53.0
            if let initialCount = self.initialCount, initialCount < minimumCountToDisplayFilters {
                topInset = component.navigationHeight
            }
            topInset += component.headerOffset
                        
            let visibleBounds = bounds.insetBy(dx: 0.0, dy: -10.0)
            if let starGifts = self.effectiveGifts {
                let sideInset: CGFloat = 16.0 + component.safeInsets.left
                // iPhone Duo: the right margin is the right side's own (the side strip), so the third column stays out of
                // the strip. With equal insets this is the old width.
                let rightSideInset: CGFloat = 16.0 + component.safeInsets.right
                
                let optionSpacing: CGFloat = 10.0
                let optionWidth = (availableWidth - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                
                var validIds: [AnyHashable] = []
                var itemFrame = CGRect(origin: CGPoint(x: sideInset, y: topInset + 9.0), size: starsOptionSize)
                
                let controller = component.controller
                
                // The market prices every lot in Gram, as the mockups do, unless only Stars listings are shown.
                var pricesInTon = false
                if case .market = component.resaleGiftsContext.source, component.resaleGiftsContext.currentState?.currencyFilter != [.stars] {
                    pricesInTon = true
                }
                
                for gift in starGifts {
                    guard case let .unique(uniqueGift) = gift else {
                        continue
                    }
                    var isVisible = false
                    if visibleBounds.intersects(itemFrame) {
                        isVisible = true
                    }
                    
                    if isVisible {
                        let itemId = AnyHashable(gift.id)
                        validIds.append(itemId)
                        
                        var itemTransition = transition
                        let visibleItem: ComponentView<Empty>
                        if let current = self.giftItems[itemId] {
                            visibleItem = current
                        } else {
                            visibleItem = ComponentView()
                            if !transition.animation.isImmediate {
                                itemTransition = .immediate
                            }
                            self.giftItems[itemId] = visibleItem
                        }
                        
                        var ribbon: GiftItemComponent.Ribbon?
                        var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                        for attribute in uniqueGift.attributes {
                            if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                                ribbonColor = .custom(outerColor, innerColor)
                                break
                            }
                        }
                        ribbon = GiftItemComponent.Ribbon(
                            text: "#\(uniqueGift.number)",
                            font: .monospaced,
                            color: ribbonColor
                        )
                                                
                        let priceString: String
                        var priceCurrency: CurrencyAmount.Currency = .stars
                        if pricesInTon, let tonAmount = uniqueGift.resellAmounts?.first(where: { $0.currency == .ton }) {
                            priceString = "# \(formatTonAmountText(tonAmount.amount.value, dateTimeFormat: component.dateTimeFormat, maxDecimalPositions: 2))"
                            priceCurrency = .ton
                        } else if uniqueGift.resellAmounts?.contains(where: { $0.currency == .stars }) != true, let tonAmount = uniqueGift.resellAmounts?.first(where: { $0.currency == .ton }) {
                            // A Fragment lot may be priced in TON alone.
                            priceString = formatTonAmountText(tonAmount.amount.value, dateTimeFormat: component.dateTimeFormat, maxDecimalPositions: nil, formatString: component.strings.Currency_Grams)
                        } else {
                            priceString = "# \(presentationStringsFormattedNumber(uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })?.amount.value ?? 0, component.dateTimeFormat.groupingSeparator))"
                        }
                        let subject: GiftItemComponent.Subject = .uniqueGift(
                            gift: uniqueGift,
                            price: priceString
                        )
                        let _ = visibleItem.update(
                            transition: itemTransition,
                            component: AnyComponent(
                                PlainButtonComponent(
                                    content: AnyComponent(
                                        GiftItemComponent(
                                            context: component.context,
                                            style: .glass,
                                            theme: component.theme,
                                            strings: component.strings,
                                            peer: nil,
                                            subject: subject,
                                            ribbon: ribbon,
                                            priceCurrency: priceCurrency
                                        )
                                    ),
                                    effectAlignment: .center,
                                    action: { [weak self] in
                                        guard let self, let component = self.component else {
                                            return
                                        }
                                        if component.confirmPurchaseImmediately && component.moveToGiftsForCrafting && GiftCraftOnchainPurchaseManager.handles(gift: uniqueGift) {
                                            // The picker closes as soon as the purchase is confirmed, so this list may be
                                            // gone by the time it is sent: nothing below holds on to it.
                                            let starGiftsContext = self.starGiftsContext
                                            let completion = component.completion
                                            weak let navigationController = controller()?.navigationController as? NavigationController
                                            GiftCraftOnchainPurchaseManager.buy(
                                                context: component.context,
                                                gift: uniqueGift,
                                                getController: {
                                                    // Once the picker is closed, the wallet's prompt and any error go
                                                    // to the screen under it (the craft screen).
                                                    if let current = controller() {
                                                        return current
                                                    }
                                                    return navigationController?.topViewController as? ViewController
                                                },
                                                updateProgress: { _ in },
                                                purchaseConfirmed: { [onchainPurchaseConfirmed = component.onchainPurchaseConfirmed] in
                                                    onchainPurchaseConfirmed?(uniqueGift)
                                                },
                                                purchaseSent: {
                                                    // Bought from the wallet, not through the context's buyStarGift.
                                                    starGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                                                    completion?(uniqueGift)
                                                }
                                            )
                                        } else if component.confirmPurchaseImmediately, let starsTopUpOptions = component.starsTopUpOptions {
                                            buyStarGiftImpl(
                                                context: component.context,
                                                recipientPeerId: component.context.account.peerId,
                                                uniqueGift: uniqueGift,
                                                showAttributes: true,
                                                acceptedPrice: nil,
                                                skipConfirmation: false,
                                                starsTopUpOptions: starsTopUpOptions,
                                                buyGift: { [weak self] slug, peerId, price, hideName, text, entities in
                                                    return self?.starGiftsContext?.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities) ?? .complete()
                                                },
                                                getController: controller,
                                                updateProgress: { _ in },
                                                updateIsBalanceVisible: { _ in },
                                                purchaseSentFromWallet: { [weak self] in
                                                    // Paid with Grams from the wallet, not through the context's
                                                    // buyStarGift: the lot leaves the list here.
                                                    self?.starGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                                                },
                                                completion: { [weak self] in
                                                    if let self, let component = self.component {
                                                        if uniqueGift.flags.contains(.isOnchainSale) {
                                                            // Bought from the wallet, not through the context's buyStarGift.
                                                            self.starGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                                                        }
                                                        component.completion?(uniqueGift)
                                                    }
                                                }
                                            )
                                        } else {
                                            if let controller = controller() {
                                                let mainController: ViewController
                                                if let controller = controller as? GiftStoreScreen,
                                                   let parentController = controller.parentController() {
                                                    mainController = parentController
                                                } else {
                                                    mainController = controller
                                                }
                                                
                                                let allSubjects: [GiftViewScreen.Subject] = (self.effectiveGifts ?? []).compactMap { gift in
                                                    if case let .unique(uniqueGift) = gift {
                                                        return .uniqueGift(uniqueGift, component.peerId)
                                                    }
                                                    return nil
                                                }
                                                let index = self.effectiveGifts?.firstIndex(where: { $0 == .unique(uniqueGift) }) ?? 0
                                                
                                                let giftController = GiftViewScreen(
                                                    context: component.context,
                                                    subject: .uniqueGift(uniqueGift, component.peerId),
                                                    allSubjects: allSubjects,
                                                    index: index,
                                                    allSubjectsUpdates: self.starGiftsContext.flatMap { starGiftsContext in
                                                        starGiftsContext.state
                                                        |> map { state -> [GiftViewScreen.Subject] in
                                                            return state.gifts.compactMap { gift in
                                                                if case let .unique(uniqueGift) = gift {
                                                                    return .uniqueGift(uniqueGift, component.peerId)
                                                                }
                                                                return nil
                                                            }
                                                        }
                                                    },
                                                    loadMoreSubjects: { [weak self] in
                                                        self?.starGiftsContext?.loadMore()
                                                    },
                                                    buyGift: { slug, peerId, price, hideName, text, entities in
                                                        return self.starGiftsContext?.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities) ?? .complete()
                                                    },
                                                    updateResellStars: { _, price in
                                                        return self.starGiftsContext?.updateStarGiftResellPrice(slug: uniqueGift.slug, price: price) ?? .complete()
                                                    }
                                                )
                                                // Bought from the wallet, not through the context's buyStarGift: the lot
                                                // leaves the list here (the page swipes between gifts, so the one bought
                                                // is the one reported).
                                                giftController.isMarket = component.gift == nil
                                                giftController.onchainPurchaseSent = { [weak self] boughtGift in
                                                    guard let self else {
                                                        return
                                                    }
                                                    // The list's own copy, by slug: the page may hold a refreshed one, and
                                                    // the context removes by equality.
                                                    let listedGift = self.effectiveGifts?.first(where: { gift in
                                                        if case let .unique(uniqueGift) = gift {
                                                            return uniqueGift.slug == boughtGift.slug
                                                        }
                                                        return false
                                                    })
                                                    self.starGiftsContext?.removeStarGift(gift: listedGift ?? .unique(boughtGift))
                                                }
                                                mainController.push(giftController)
                                            }
                                        }
                                    },
                                    animateAlpha: false
                                )
                            ),
                            environment: {
                            },
                            containerSize: starsOptionSize
                        )
                        if let itemView = visibleItem.view {
                            if itemView.superview == nil {
                                if let _ = self.loadingView.superview {
                                    self.insertSubview(itemView, belowSubview: self.loadingView)
                                } else {
                                    self.addSubview(itemView)
                                }
                            }
                            itemTransition.setFrame(view: itemView, frame: itemFrame)
                        }
                    }
                    itemFrame.origin.x += itemFrame.width + optionSpacing
                    if itemFrame.maxX > availableWidth {
                        itemFrame.origin.x = sideInset
                        itemFrame.origin.y += starsOptionSize.height + optionSpacing
                    }
                }
                
                var removeIds: [AnyHashable] = []
                for (id, item) in self.giftItems {
                    if !validIds.contains(id) {
                        removeIds.append(id)
                        if let itemView = item.view {
                            if !transition.animation.isImmediate {
                                itemView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.25, removeOnCompletion: false)
                                itemView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                                    itemView.removeFromSuperview()
                                })
                            } else {
                                itemView.removeFromSuperview()
                            }
                        }
                    }
                }
                for id in removeIds {
                    self.giftItems.removeValue(forKey: id)
                }
            }
            
            let fadeTransition = ComponentTransition.easeInOut(duration: 0.25)
            
            var unlistedTextFrame: CGRect?
            let isEmptyResults = self.effectiveGifts?.isEmpty == true && self.starGiftsState?.dataState != .loading
            if let starGifts = self.effectiveGifts, !starGifts.isEmpty, let unlistedTextSize = self.updateUnlistedText(width: availableWidth - 44.0 * 2.0, isEmpty: false) {
                let optionSpacing: CGFloat = 10.0
                let rows = ceil(CGFloat(starGifts.count) / 3.0)
                let gridMaxY = topInset + 9.0 + rows * (154.0 + optionSpacing) - optionSpacing
                unlistedTextFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - unlistedTextSize.width) / 2.0), y: gridMaxY + 30.0), size: unlistedTextSize)
            }
            let emptyUnlistedTextSize = isEmptyResults ? self.updateUnlistedText(width: availableWidth - 44.0 * 2.0, isEmpty: true) : nil
            
            let emptyResultsActionSize = self.clearFilters.update(
                transition: .immediate,
                component: AnyComponent(
                    PlainButtonComponent(
                        content: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: component.strings.Gift_Store_ClearFilters, font: Font.regular(17.0), textColor: component.theme.list.itemAccentColor)),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 0
                            )
                        ),
                        effectAlignment: .center,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.showLoading = true
                            self.starGiftsContext?.updateFilterAttributes([])
                            component.scrollToTop()
                        },
                        animateScale: false
                    )
                ),
                environment: {},
                containerSize: CGSize(width: availableWidth - 44.0 * 2.0, height: 100.0)
            )
            
            var showClearFilters = false
            if let filterAttributes = self.starGiftsState?.filterAttributes, !filterAttributes.isEmpty {
                showClearFilters = true
            }
            
            let bottomInset: CGFloat = component.safeInsets.bottom
            
            var emptyResultsActionFrame = CGRect(
                origin: CGPoint(
                    x: floorToScreenPixels((availableWidth - emptyResultsActionSize.width) / 2.0),
                    y: max(self.contentHeight - 70.0, availableHeight - bottomInset - emptyResultsActionSize.height - 16.0)
                ),
                size: emptyResultsActionSize
            )
            
            // Below the unlisted line under the last page, never over it.
            if let unlistedTextFrame, emptyResultsActionFrame.minY < unlistedTextFrame.maxY + 24.0 {
                emptyResultsActionFrame.origin.y = unlistedTextFrame.maxY + 24.0
            }
            
            if let effectiveGifts = self.effectiveGifts, effectiveGifts.isEmpty && self.starGiftsState?.dataState != .loading {
                let emptyAnimationHeight = 148.0
                let visibleHeight = availableHeight
                let emptyAnimationSpacing: CGFloat = 20.0
                let emptyTextSpacing: CGFloat = 18.0
                                                                
                let emptyResultsTitleSize = self.emptyResultsTitle.update(
                    transition: .immediate,
                    component: AnyComponent(
                        MultilineTextComponent(
                            text: .plain(NSAttributedString(string: component.strings.Gift_Store_EmptyResults, font: Font.semibold(17.0), textColor: component.theme.list.itemPrimaryTextColor)),
                            horizontalAlignment: .center
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableWidth, height: 100.0)
                )
               
                let emptyResultsAnimationSize = self.emptyResultsAnimation.update(
                    transition: .immediate,
                    component: AnyComponent(LottieComponent(
                        content: LottieComponent.AppBundleContent(name: "ChatListNoResults")
                    )),
                    environment: {},
                    containerSize: CGSize(width: emptyAnimationHeight, height: emptyAnimationHeight)
                )
      
                let emptyUnlistedSpacing: CGFloat = 8.0
                let emptyTotalHeight = emptyAnimationHeight + emptyAnimationSpacing + emptyResultsTitleSize.height + emptyResultsActionSize.height + emptyTextSpacing + (emptyUnlistedTextSize.map { $0.height + emptyUnlistedSpacing } ?? 0.0)
                let emptyAnimationY = topInset + floorToScreenPixels((visibleHeight - topInset - bottomInset - emptyTotalHeight) / 2.0)
                
                let emptyResultsAnimationFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsAnimationSize.width) / 2.0), y: emptyAnimationY), size: emptyResultsAnimationSize)
                
                let emptyResultsTitleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsTitleSize.width) / 2.0), y: emptyResultsAnimationFrame.maxY + emptyAnimationSpacing), size: emptyResultsTitleSize)
                
                var emptyTextMaxY = emptyResultsTitleFrame.maxY
                if let emptyUnlistedTextSize {
                    let frame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyUnlistedTextSize.width) / 2.0), y: emptyResultsTitleFrame.maxY + emptyUnlistedSpacing), size: emptyUnlistedTextSize)
                    unlistedTextFrame = frame
                    emptyTextMaxY = frame.maxY
                }
                emptyResultsActionFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsActionSize.width) / 2.0), y: emptyTextMaxY + emptyTextSpacing), size: emptyResultsActionSize)
                
                if let view = self.emptyResultsAnimation.view as? LottieComponent.View {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                        view.playOnce()
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsAnimationFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsAnimationFrame.center)
                }
                if let view = self.emptyResultsTitle.view {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsTitleFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsTitleFrame.center)
                }
            } else {
                if let view = self.emptyResultsAnimation.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
                if let view = self.emptyResultsTitle.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
            }
            
            if let unlistedTextFrame, let view = self.unlistedText.view {
                if view.superview == nil {
                    view.alpha = 0.0
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    self.addSubview(view)
                }
                view.frame = unlistedTextFrame
            } else if let view = self.unlistedText.view, view.superview != nil {
                view.removeFromSuperview()
            }
            
            if showClearFilters {
                if let view = self.clearFilters.view {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsActionFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsActionFrame.center)
                    
                    view.alpha = self.starGiftsState?.attributes.isEmpty == true ? 0.0 : 1.0
                }
            } else {
                if let view = self.clearFilters.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
            }
            
            let bottomContentOffset = max(0.0, self.contentHeight - bounds.origin.y - bounds.height)
            if interactive, bottomContentOffset < 800.0 {
                self.starGiftsContext?.loadMore()
            }
        }
        
        /// How many gifts under the filters are off the market, once the last page has loaded; nil hides the line.
        private var displayedUnlistedCount: Int32? {
            // Not in the crafting picker: a gift off the market cannot be picked there.
            guard let component = self.component, !component.resaleGiftsContext.forCrafting, !component.isHeld, let state = self.starGiftsState, let unlistedCount = state.unlistedCount, unlistedCount > 0, case .ready(false, _) = state.dataState else {
                return nil
            }
            return unlistedCount
        }
        
        /// Lays out the unlisted line for `width`; nil when it is not shown.
        private func updateUnlistedText(width: CGFloat, isEmpty: Bool) -> CGSize? {
            guard let component = self.component, let count = self.displayedUnlistedCount else {
                return nil
            }
            let theme = component.theme
            if self.chevronImage == nil || self.chevronImage?.1 !== theme {
                self.chevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: theme.list.itemAccentColor)!, theme)
            }
            let textFont = Font.regular(15.0)
            let textColor = theme.list.itemSecondaryTextColor
            let markdownAttributes = MarkdownAttributes(
                body: MarkdownAttributeSet(font: textFont, textColor: textColor),
                bold: MarkdownAttributeSet(font: textFont, textColor: textColor),
                link: MarkdownAttributeSet(font: textFont, textColor: theme.list.itemAccentColor),
                linkAttribute: { contents in
                    return (TelegramTextAttributes.URL, contents)
                }
            )
            let rawText = isEmpty ? component.strings.Gift_Store_Unlisted_Empty(count) : component.strings.Gift_Store_Unlisted_More(count)
            let text = parseMarkdownIntoAttributedString(rawText, attributes: markdownAttributes, textAlignment: .center).mutableCopy() as! NSMutableAttributedString
            if let range = text.string.range(of: ">"), let chevronImage = self.chevronImage?.0 {
                text.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: text.string))
            }
            return self.unlistedText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(text),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    highlightColor: theme.list.itemAccentColor.withAlphaComponent(0.1),
                    highlightAction: { attributes in
                        if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                            return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                        }
                        return nil
                    },
                    tapAction: { [weak self] _, _ in
                        self?.openUnlisted()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: width, height: 200.0)
            )
        }
        
        /// "View Anyway": the gifts under the same filters that are off the market.
        private func openUnlisted() {
            guard self.pendingUnlistedLoader == nil, let component = self.component, let state = self.starGiftsState, let count = self.displayedUnlistedCount else {
                return
            }
            let giftIds: [Int64]
            switch component.resaleGiftsContext.source {
            case let .collection(giftId):
                giftIds = [giftId]
            case .market:
                giftIds = state.giftIds
            }
            let loader = GiftUnlistedGiftsLoader(context: component.context, giftIds: giftIds, attributes: state.filterAttributes)
            self.pendingUnlistedLoader = loader
            loader.updated = { [weak self, weak loader] in
                guard let self, let loader, self.pendingUnlistedLoader === loader else {
                    return
                }
                if loader.isEmpty {
                    if loader.canLoadMore {
                        // No gift takes offers: the other section's first page.
                        loader.loadMore()
                    } else {
                        self.pendingUnlistedLoader = nil
                    }
                    return
                }
                self.pendingUnlistedLoader = nil
                self.presentUnlisted(loader: loader, count: count)
            }
        }
        
        private func presentUnlisted(loader: GiftUnlistedGiftsLoader, count: Int32) {
            guard let component = self.component, let controller = component.controller() else {
                return
            }
            let mainController: ViewController
            if let controller = controller as? GiftStoreScreen, let parentController = controller.parentController() {
                mainController = parentController
            } else {
                mainController = controller
            }
            let context = component.context
            let peerId = component.peerId
            let sheet = GiftUnlistedSheetScreen(context: context, count: count, loader: loader, openGift: { [weak mainController] gift, gifts in
                guard let mainController else {
                    return
                }
                let subjects: [GiftViewScreen.Subject] = gifts.map { .uniqueGift($0, peerId) }
                let giftController = GiftViewScreen(
                    context: context,
                    subject: .uniqueGift(gift, peerId),
                    allSubjects: subjects,
                    index: gifts.firstIndex(where: { $0.id == gift.id }) ?? 0
                )
                giftController.isMarket = true
                mainController.push(giftController)
            })
            mainController.push(sheet)
        }
        
        /// Market search: a typed query or a Recent collection replaces the grid, shown with the loading shimmer.
        fileprivate func updateQuery(_ query: String?) {
            let query = query.flatMap { $0.isEmpty ? nil : $0 }
            guard self.starGiftsState?.query != query else {
                return
            }
            self.showLoading = true
            self.starGiftsContext?.updateQuery(query)
        }

        fileprivate func applyCollection(_ id: Int64) {
            self.showLoading = true
            self.starGiftsContext?.updateGiftIds([id])
        }

        func updateCurrencyFilter(_ currencyFilter: ResaleGiftsContext.CurrencyFilter) {
            guard let component = self.component else {
                return
            }
            self.showLoading = true
            component.resaleGiftsContext.updateCurrencyFilter(currencyFilter)
            component.scrollToTop()
        }
        
        /// Toggles one listing category. The request names every checked category: Stars and TON together are not the
        /// same as the empty filter, which leaves out the on-chain fixed sales held in wallets (`ton_only` brings them).
        func toggleCurrencyFilter(_ item: ResaleGiftsContext.CurrencyFilter) {
            guard let component = self.component else {
                return
            }
            var filter = displayedCurrencyFilter(component.resaleGiftsContext.currentState?.currencyFilter ?? [])
            if filter.contains(item) {
                filter.remove(item)
            } else {
                filter.insert(item)
            }
            // The empty filter would bring back Stars and TON listings, hidden ones included: the last checked
            // category stays checked.
            if filter.isEmpty {
                return
            }
            self.updateCurrencyFilter(filter)
        }
        
        func openSortContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = component.controller(), !self.effectiveIsLoading else {
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }

            if case .market = component.resaleGiftsContext.source {
                self.openMarketSortContextMenu(sourceView: sourceView, controller: controller, presentationData: presentationData)
                return
            }

            var items: [ContextMenuItem] = []
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByPrice, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortValue"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.value)
                component.scrollToTop()
            })))
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByDate, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortDate"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.date)
                component.scrollToTop()
            })))
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByNumber, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortNumber"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.number)
                component.scrollToTop()
            })))
            
            items.append(.separator)
            let displayedFilter = displayedCurrencyFilter(component.resaleGiftsContext.currentState?.currencyFilter ?? [])
            let offeredFilter = offeredResaleCurrencyFilter(context: component.context, forCrafting: component.resaleGiftsContext.forCrafting, peerId: component.peerId)
            // Fragment listings are not a choice in the menu.
            let filterItems: [(ResaleGiftsContext.CurrencyFilter, String)] = [
                (.stars, presentationData.strings.Gift_Store_Filter_Stars),
                (.ton, presentationData.strings.Gift_Store_Filter_Ton)
            ].filter { offeredFilter.contains($0.0) }
            for (item, title) in filterItems {
                let isChecked = displayedFilter.contains(item)
                items.append(.action(ContextMenuActionItem(text: title, icon: { theme in
                    return isChecked ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage()
                }, action: { [weak self] _, f in
                    f(.default)
                    self?.toggleCurrencyFilter(item)
                })))
            }
            
            let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }

        /// The market's menu (mockup 12): four orders with a check on the current one, then All Listings / For Stars
        /// Only. Fragment listings are never offered in the market.
        private func openMarketSortContextMenu(sourceView: UIView, controller: ViewController, presentationData: PresentationData) {
            guard let component = self.component else {
                return
            }
            let strings = presentationData.strings
            let currentSorting = self.starGiftsState?.sorting ?? .date

            func checkIcon(_ isChecked: Bool) -> (PresentationTheme) -> UIImage? {
                return { theme in
                    return isChecked ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage()
                }
            }

            var items: [ContextMenuItem] = []
            let sortings: [(ResaleGiftsContext.Sorting, String)] = [
                (.date, strings.Gift_Market_Sort_Newest),
                (.value, strings.Gift_Market_Sort_PriceAsc),
                (.valueDescending, strings.Gift_Market_Sort_PriceDesc),
                (.number, strings.Gift_Market_Sort_NumberAsc)
            ]
            for (sorting, title) in sortings {
                items.append(.action(ContextMenuActionItem(text: title, icon: { _ in return nil }, additionalLeftIcon: checkIcon(sorting == currentSorting), action: { [weak self] _, f in
                    f(.default)
                    guard let self, sorting != currentSorting else {
                        return
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateSorting(sorting)
                    component.scrollToTop()
                })))
            }

            let offeredFilter = offeredResaleCurrencyFilter(context: component.context, forCrafting: false, peerId: component.peerId).subtracting(.fragment)
            if offeredFilter.contains(.stars) && offeredFilter.contains(.ton) {
                let displayedFilter = displayedCurrencyFilter(component.resaleGiftsContext.currentState?.currencyFilter ?? [])
                let isStarsOnly = displayedFilter == [.stars]
                let listings: [(ResaleGiftsContext.CurrencyFilter, String, Bool)] = [
                    (offeredFilter, strings.Gift_Store_AllListings, !isStarsOnly),
                    ([.stars], strings.Gift_Store_StarsOnlyListings, isStarsOnly)
                ]
                items.append(.separator)
                for (filter, title, isChecked) in listings {
                    items.append(.action(ContextMenuActionItem(text: title, icon: { _ in return nil }, additionalLeftIcon: checkIcon(isChecked), action: { [weak self] _, f in
                        f(.default)
                        guard let self, !isChecked else {
                            return
                        }
                        self.updateCurrencyFilter(filter)
                    })))
                }
            }

            let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }

        enum AttributeSheetKind {
            case model
            case backdrop
            case symbol
        }
        
        func openAttributeSheet(kind: AttributeSheetKind) {
            guard let component = self.component, let controller = component.controller(), let starGiftsState = self.starGiftsState, !self.effectiveIsLoading else {
                return
            }
            let strings = component.context.sharedContext.currentPresentationData.with { $0 }.strings
            
            let resaleGiftsContext = component.resaleGiftsContext
            let showsRarity: Bool
            if case .market = resaleGiftsContext.source {
                showsRarity = starGiftsState.giftIds.count == 1
            } else {
                showsRarity = true
            }
            
            func filterKey(_ attribute: StarGift.UniqueGift.Attribute) -> ResaleGiftsContext.Attribute? {
                switch attribute {
                case let .model(_, file, _, crafted):
                    if case .model = kind, !(resaleGiftsContext.forCrafting && crafted) {
                        return .model(file.fileId.id)
                    }
                case let .backdrop(_, id, _, _, _, _, _):
                    if case .backdrop = kind {
                        return .backdrop(id)
                    }
                case let .pattern(_, file, _):
                    if case .symbol = kind {
                        return .pattern(file.fileId.id)
                    }
                default:
                    break
                }
                return nil
            }
            func isOfKind(_ attribute: ResaleGiftsContext.Attribute) -> Bool {
                switch (attribute, kind) {
                case (.model, .model), (.backdrop, .backdrop), (.pattern, .symbol):
                    return true
                default:
                    return false
                }
            }
            
            var rows: [(row: GiftFilterSheetRow, count: Int32)] = []
            for attribute in starGiftsState.attributes {
                guard let key = filterKey(attribute) else {
                    continue
                }
                let count = starGiftsState.attributeCount[key]
                let icon: GiftFilterSheetRow.Icon
                let title: String
                let rarity: StarGift.UniqueGift.Attribute.Rarity
                var isCrafted = false
                switch attribute {
                case let .model(name, file, rarityValue, crafted):
                    icon = .sticker(file)
                    title = name
                    rarity = rarityValue
                    isCrafted = crafted
                case let .backdrop(name, _, innerColor, outerColor, _, _, rarityValue):
                    icon = .backdrop(center: UInt32(bitPattern: innerColor), edge: UInt32(bitPattern: outerColor))
                    title = name
                    rarity = rarityValue
                case let .pattern(name, file, rarityValue):
                    icon = .pattern(file)
                    title = name
                    rarity = rarityValue
                default:
                    continue
                }
                rows.append((GiftFilterSheetRow(id: AnyHashable(key), icon: icon, title: title, rarity: showsRarity ? rarity : nil, isNew: false, onSaleCount: count, isCrafted: isCrafted), count ?? 0))
            }
            // Most listings first, as the menus did.
            rows.sort(by: { $0.count > $1.count })
            
            let currentFilterAttributes = starGiftsState.filterAttributes
            let selected = currentFilterAttributes.filter(isOfKind).map { AnyHashable($0) }
            
            let title: String
            switch kind {
            case .model:
                title = strings.Gift_Store_Sheet_Models
            case .backdrop:
                title = strings.Gift_Store_Sheet_Backdrops
            case .symbol:
                title = strings.Gift_Store_Sheet_Symbols
            }
            
            let sheet = GiftFilterSheetScreen(
                context: component.context,
                title: title,
                rows: rows.map(\.row),
                selection: .attributes(GiftMarketAttributeSelection(selected)),
                apply: { [weak self] selection in
                    guard let self, let component = self.component, case let .attributes(attributes) = selection else {
                        return
                    }
                    // Keep the other kinds' filters, in their order, and append this kind's.
                    var updatedFilterAttributes = (self.starGiftsState?.filterAttributes ?? currentFilterAttributes).filter { !isOfKind($0) }
                    updatedFilterAttributes.append(contentsOf: attributes.selected.compactMap { $0.base as? ResaleGiftsContext.Attribute })
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                }
            )
            controller.push(sheet)
        }
        
        func openCollectionSheet() {
            guard let component = self.component, let controller = component.controller(), !self.effectiveIsLoading else {
                return
            }
            let context = component.context
            let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
            let appConfiguration = context.currentAppConfiguration.with { $0 }
            let limit = GiftMarketConfiguration.with(appConfiguration: appConfiguration).collectionsLimit
            let ratesConfiguration = StarsSubscriptionConfiguration.with(appConfiguration: appConfiguration)
            let dateTimeFormat = context.sharedContext.currentPresentationData.with { $0 }.dateTimeFormat
            
            let rows = self.catalogGifts.map { gift in
                // The floor price comes in Stars only; it shows in Gram, converted at the withdrawal rates.
                var tonPrice: String?
                if let minResaleStars = gift.availability?.minResaleStars, minResaleStars > 0 {
                    let tonValue = convertStarsToTon(StarsAmount(value: minResaleStars, nanos: 0), tonUsdRate: ratesConfiguration.tonUsdRate, starsUsdRate: Double(ratesConfiguration.usdWithdrawRate))
                    tonPrice = formatTonAmountText(tonValue, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 1)
                }
                return GiftFilterSheetRow(
                    id: AnyHashable(gift.id),
                    icon: .sticker(gift.file),
                    title: gift.title ?? "",
                    rarity: nil,
                    isNew: gift.flags.contains(.isNew),
                    onSaleCount: Int32(clamping: gift.availability?.resale ?? 0),
                    tonPrice: tonPrice
                )
            }
            let sheet = GiftFilterSheetScreen(
                context: context,
                title: strings.Gift_Store_Sheet_Collections,
                rows: rows,
                selection: .collections(GiftMarketCollectionSelection(limit: limit, giftIds: self.starGiftsState?.giftIds ?? [])),
                apply: { [weak self] selection in
                    guard let self, let component = self.component, case let .collections(collections) = selection else {
                        return
                    }
                    if collections.giftIds.count == 1 {
                        let _ = ApplicationSpecificNotice.recordGiftMarketRecentSearch(engine: context.engine, entry: .collection(collections.giftIds[0])).start()
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateGiftIds(collections.giftIds)
                    component.scrollToTop()
                }
            )
            controller.push(sheet)
        }
        
        func update(component: GiftStoreContentComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            self.state = state
            
            if self.component == nil {
                self.starGiftsContext = component.resaleGiftsContext
                self.starGiftsDisposable = (self.starGiftsContext!.state
                |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard let self else {
                        return
                    }
                    let previousFilterAttributes = self.starGiftsState?.filterAttributes
                    let previousSorting = self.starGiftsState?.sorting
                    let previousDataState = self.starGiftsState?.dataState
                    let previousItems = self.starGiftsState?.gifts
                    self.starGiftsState = state
                    
                    // Loading the next page keeps the list on screen, so no shimmer. A currency filter change goes
                    // straight to `.loading` too, from a state that still has an offset, but with the list emptied.
                    if case .loading = state.dataState, case let .ready(_, nextOffset) = previousDataState, nextOffset != nil, !state.gifts.isEmpty {
                        self.showLoading = false
                    }
                    
                    var transition: ComponentTransition = .immediate
                    if let previousFilterAttributes, previousFilterAttributes != state.filterAttributes {
                        transition = .easeInOut(duration: 0.25)
                    } else if let previousSorting, previousSorting != state.sorting {
                        transition = .easeInOut(duration: 0.25)
                    }
                    
                    if previousItems?.isEmpty == true, case .loading = previousDataState, component.confirmPurchaseImmediately {
                        transition = .spring(duration: 0.3)
                    }
                    
                    if !self.isUpdating {
                        self.state?.updated(transition: transition)
                    }
                })
                if case .market = component.resaleGiftsContext.source {
                    self.catalogDisposable = (component.context.engine.payments.cachedStarGifts()
                    |> deliverOnMainQueue).start(next: { [weak self] gifts in
                        guard let self else {
                            return
                        }
                        self.catalogGifts = (gifts ?? []).compactMap { gift in
                            if case let .generic(gift) = gift, (gift.availability?.resale ?? 0) > 0 {
                                return gift
                            }
                            return nil
                        }
                        if !self.isUpdating {
                            self.state?.updated(transition: .immediate)
                        }
                    })
                }
            }
            self.component = component
            
            if let count = self.starGiftsState?.count, count > 0 {
                if self.initialCount == nil {
                    self.initialCount = count
                }
            }
            
            let isLoading = self.effectiveIsLoading
            if component.isHeld {
                self.showLoading = true
            } else if case let .ready(loadMore, nextOffset) = self.starGiftsState?.dataState {
                if loadMore && nextOffset == nil {
                } else {
                    self.showLoading = false
                }
            }
            
            let theme = component.theme
            let strings = component.strings
                                    
            let bottomContentInset: CGFloat = 56.0
            let sideInset: CGFloat = 16.0 + component.safeInsets.left
            // iPhone Duo: the right side's own margin (the side strip), matching `updateScrolling`.
            let rightSideInset: CGFloat = 16.0 + component.safeInsets.right
                        
            var contentHeight: CGFloat = 0.0
            contentHeight += component.navigationHeight + component.headerOffset
            
            var topInset: CGFloat = 0.0
            if component.statusBarHeight > 0.0 {
                topInset = component.statusBarHeight - 6.0
            }
            
            let optionSpacing: CGFloat = 10.0
            let optionWidth = (availableSize.width - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
                         
            var sortingTitle = strings.Gift_Store_Sort_Date
            var sortingIcon: String = "GiftFilterDate"
            var sortingIndex: Int = 0
            if let sorting = self.starGiftsState?.sorting {
                switch sorting {
                case .value:
                    sortingTitle = component.strings.Gift_Store_Sort_Price
                    sortingIcon = "GiftFilterPrice"
                    sortingIndex = 0
                case .valueDescending:
                    sortingTitle = component.strings.Gift_Store_Sort_Price
                    sortingIcon = "GiftFilterPrice"
                    sortingIndex = 3
                case .date:
                    sortingTitle = component.strings.Gift_Store_Sort_Date
                    sortingIcon = "GiftFilterDate"
                    sortingIndex = 1
                case .number:
                    sortingTitle = component.strings.Gift_Store_Sort_Number
                    sortingIcon = "GiftFilterNumber"
                    sortingIndex = 2
                }
            }
            
            enum FilterItemId: Int32 {
                case sort
                case collection
                case model
                case backdrop
                case symbol
            }
            
            var filterItems: [FilterSelectorComponent.Item] = []
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.sort),
                index: sortingIndex,
                iconName: sortingIcon,
                title: sortingTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.sort)
                        self.openSortContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
            
            let isMarket: Bool
            if case .market = component.resaleGiftsContext.source {
                isMarket = true
            } else {
                isMarket = false
            }
            let marketGiftIds = self.starGiftsState?.giftIds ?? []
            if isMarket {
                let collectionTitle: String
                if marketGiftIds.count == 1 {
                    collectionTitle = self.catalogGifts.first(where: { $0.id == marketGiftIds[0] })?.title ?? component.strings.Gift_Store_Filter_Selected_Collection(1)
                } else if marketGiftIds.count > 1 {
                    collectionTitle = component.strings.Gift_Store_Filter_Selected_Collection(Int32(marketGiftIds.count))
                } else {
                    collectionTitle = component.strings.Gift_Store_Filter_Collection
                }
                filterItems.append(FilterSelectorComponent.Item(
                    id: AnyHashable(FilterItemId.collection),
                    index: marketGiftIds.count,
                    title: collectionTitle,
                    action: { [weak self] view in
                        if let self, !self.effectiveIsLoading {
                            self.openCollectionSheet()
                        }
                    }
                ))
            }
            
            var modelTitle = component.strings.Gift_Store_Filter_Model
            var backdropTitle = component.strings.Gift_Store_Filter_Backdrop
            var symbolTitle = component.strings.Gift_Store_Filter_Symbol
            var modelCount: Int32 = 0
            var backdropCount: Int32 = 0
            var symbolCount: Int32 = 0
            if let filterAttributes = self.starGiftsState?.filterAttributes {
                for attribute in filterAttributes {
                    switch attribute {
                    case .model:
                        modelCount += 1
                    case .backdrop:
                        backdropCount += 1
                    case .pattern:
                        symbolCount += 1
                    }
                }
                
                if modelCount > 0 {
                    modelTitle = component.strings.Gift_Store_Filter_Selected_Model(modelCount)
                }
                if backdropCount > 0 {
                    backdropTitle = component.strings.Gift_Store_Filter_Selected_Backdrop(backdropCount)
                }
                if symbolCount > 0 {
                    symbolTitle = component.strings.Gift_Store_Filter_Selected_Symbol(symbolCount)
                }
            }
            
            // The market's model filter applies only within one collection.
            if !isMarket || marketGiftIds.count == 1 {
                filterItems.append(FilterSelectorComponent.Item(
                    id: AnyHashable(FilterItemId.model),
                    index: Int(modelCount),
                    title: modelTitle,
                    action: { [weak self] view in
                        if let self, !self.effectiveIsLoading {
                            self.openAttributeSheet(kind: .model)
                        }
                    }
                ))
            }
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.backdrop),
                index: Int(backdropCount),
                title: backdropTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.openAttributeSheet(kind: .backdrop)
                    }
                }
            ))
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.symbol),
                index: Int(symbolCount),
                title: symbolTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.openAttributeSheet(kind: .symbol)
                    }
                }
            ))
                        
            let loadingTransition: ComponentTransition = .easeInOut(duration: 0.25)
            
            var showingFilters = false
            let filterSize = self.filterSelector.update(
                transition: transition,
                component: AnyComponent(FilterSelectorComponent(
                    context: component.context,
                    theme: theme,
                    items: filterItems,
                    selectedItemId: self.selectedFilterId
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - 10.0 * 2.0, height: 50.0)
            )
            if let filterSelectorView = self.filterSelector.view {
                if filterSelectorView.superview == nil {
                    filterSelectorView.alpha = 0.0
                    component.overNavigationContainer.addSubview(filterSelectorView)
                }
                transition.setFrame(view: filterSelectorView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - filterSize.width) / 2.0), y: topInset + 60.0 + 18.0 + component.headerOffset), size: filterSize))
                
                #if DEBUG
                // With no listings at all `initialCount` stays nil: the filters are shown then as well.
                let displaysFilters = true
                #else
                let displaysFilters = (self.initialCount ?? 0) >= minimumCountToDisplayFilters
                #endif
                if displaysFilters {
                    loadingTransition.setAlpha(view: filterSelectorView, alpha: 1.0)
                    showingFilters = true
                }
            }
            
            if let starGifts = self.starGiftsState?.gifts {
                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                let optionSpacing: CGFloat = 10.0
                contentHeight += ceil(CGFloat(starGifts.count) / 3.0) * (starsOptionSize.height + optionSpacing)
                contentHeight += -optionSpacing + 66.0
                if !starGifts.isEmpty, let unlistedTextSize = self.updateUnlistedText(width: availableSize.width - 44.0 * 2.0, isEmpty: false) {
                    contentHeight += unlistedTextSize.height + 20.0
                }
            }
            
            contentHeight += bottomContentInset
            contentHeight += component.safeInsets.bottom
            
            self.contentHeight = contentHeight
                        
            self.updateScrolling(bounds: self.currentBounds ?? .zero, transition: transition)
                        
            let loadingSize = CGSize(width: availableSize.width, height: min(1000.0, availableSize.height))
            if isLoading && self.showLoading {
                self.loadingView.update(size: loadingSize, theme: component.theme, showFilters: !showingFilters, isPlain: component.isPlain, transition: .immediate)
                loadingTransition.setAlpha(view: self.loadingView, alpha: 1.0)
            } else {
                loadingTransition.setAlpha(view: self.loadingView, alpha: 0.0)
            }
            transition.setFrame(view: self.loadingView, frame: CGRect(origin: CGPoint(x: 0.0, y: component.navigationHeight + component.headerOffset + 10.0), size: loadingSize))
                
            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }
    
    public func makeView() -> View {
        return View()
    }
            
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

final class GiftStoreScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let resaleGiftsContext: ResaleGiftsContext
    let overNavigationContainer: UIView
    let mode: GiftStoreScreen.Mode
    /// A `tg://gifts` link's search text, already applied to `resaleGiftsContext`: the field shows it as applied.
    let initialQuery: String?
    /// True while a `tg://gifts` link's filters are still resolving.
    let marketLinkPending: Signal<Bool, NoError>?
    
    /// The recipient of a purchase: the market buys for the user.
    var peerId: EnginePeer.Id {
        switch self.mode {
        case let .collection(peerId, _):
            return peerId
        case .market:
            return self.context.account.peerId
        }
    }
    
    var gift: StarGift.Gift? {
        if case let .collection(_, gift) = self.mode {
            return gift
        }
        return nil
    }
    
    init(
        context: AccountContext,
        resaleGiftsContext: ResaleGiftsContext,
        overNavigationContainer: UIView,
        mode: GiftStoreScreen.Mode,
        initialQuery: String? = nil,
        marketLinkPending: Signal<Bool, NoError>? = nil
    ) {
        self.context = context
        self.resaleGiftsContext = resaleGiftsContext
        self.overNavigationContainer = overNavigationContainer
        self.mode = mode
        self.initialQuery = initialQuery
        self.marketLinkPending = marketLinkPending
    }

    static func ==(lhs: GiftStoreScreenComponent, rhs: GiftStoreScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.mode != rhs.mode {
            return false
        }
        return true
    }
    
    private final class ScrollView: UIScrollView {
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }
     
    final class View: UIView, UIScrollViewDelegate {
        private let scrollView: ScrollView
        
        private let edgeEffectView: EdgeEffectView
        
        private let balance = ComponentView<Empty>()
        private let balanceBackgroundView: GlassContextExtractableContainer
        
        private let title = ComponentView<Empty>()
        private let subtitle = ComponentView<Empty>()
        private let content = ComponentView<Empty>()
        private let starsFilter = ComponentView<Empty>()
        
        /// Market search (Task 7): the field under the header, the Recent card while it is focused.
        private let searchField = ComponentView<Empty>()
        private let recentPanel = ComponentView<Empty>()
        private var isMarketLinkPending = false
        private var marketLinkPendingDisposable: Disposable?
        private var isSearchActive = false
        /// The text in the field while searching; applied to the grid 0.3 s after the last keystroke.
        private var searchText = ""
        /// The query the grid is filtered by, as the field shows it once search ends.
        private var appliedSearchQuery: String?
        private var searchDebounceTimer: SwiftSignalKit.Timer?
        private var recentSearches = GiftMarketRecentSearches()
        private var recentSearchesDisposable: Disposable?
                
        private var starsStateDisposable: Disposable?
        /// The Grams balance the corner button shows (`giftGramsBalance`): the wallet plus the Gram earnings available to withdraw.
        private var gramsBalance: Int64?
        
        private var initialCount: Int32?
        
        private var component: GiftStoreScreenComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        private var isUpdating: Bool = false
        
        override init(frame: CGRect) {
            self.balanceBackgroundView = GlassContextExtractableContainer()
            self.balanceBackgroundView.morphsIntoContextMenu = true
            
            self.scrollView = ScrollView()
            self.scrollView.showsVerticalScrollIndicator = true
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.scrollsToTop = false
            self.scrollView.delaysContentTouches = false
            self.scrollView.canCancelContentTouches = true
            self.scrollView.contentInsetAdjustmentBehavior = .never
            if #available(iOS 13.0, *) {
                self.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            }
            self.scrollView.alwaysBounceVertical = true
                        
            self.edgeEffectView = EdgeEffectView()
            
            super.init(frame: frame)
            
            self.scrollView.delegate = self
            self.addSubview(self.scrollView)
            
            self.addSubview(self.edgeEffectView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.starsStateDisposable?.dispose()
            self.recentSearchesDisposable?.dispose()
            self.marketLinkPendingDisposable?.dispose()
            self.searchDebounceTimer?.invalidate()
        }
        
        private var contentView: GiftStoreContentComponent.View? {
            return self.content.view as? GiftStoreContentComponent.View
        }
        
        private func setBackButtonHidden(_ hidden: Bool) {
            (self.environment?.controller() as? ViewController)?.navigationBar?.hidesBackButton = hidden
        }
        
        private func activateSearch() {
            guard !self.isSearchActive else {
                return
            }
            self.isSearchActive = true
            self.searchText = self.appliedSearchQuery ?? ""
            self.setBackButtonHidden(true)
            self.state?.updated(transition: .spring(duration: 0.4))
        }
        
        private func searchTextChanged(_ text: String) {
            self.searchText = text
            self.searchDebounceTimer?.invalidate()
            let timer = SwiftSignalKit.Timer(timeout: 0.3, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.searchDebounceTimer = nil
                self.applySearchText()
            }, queue: Queue.mainQueue())
            self.searchDebounceTimer = timer
            timer.start()
            // The Recent card hides as soon as anything is typed.
            self.state?.updated(transition: .immediate)
        }
        
        private func applySearchText() {
            let query = self.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            self.appliedSearchQuery = query.isEmpty ? nil : query
            self.contentView?.updateQuery(self.appliedSearchQuery)
        }
        
        /// X or the keyboard's return: the typed text stays applied, and a non-empty one goes to Recent.
        private func endSearch() {
            guard let component = self.component, self.isSearchActive else {
                return
            }
            self.searchDebounceTimer?.invalidate()
            self.searchDebounceTimer = nil
            self.applySearchText()
            if let query = self.appliedSearchQuery {
                let _ = ApplicationSpecificNotice.recordGiftMarketRecentSearch(engine: component.context.engine, entry: .text(query)).start()
            }
            self.isSearchActive = false
            self.setBackButtonHidden(false)
            self.state?.updated(transition: .spring(duration: 0.4))
        }
        
        private func clearSearch() {
            self.searchDebounceTimer?.invalidate()
            self.searchDebounceTimer = nil
            self.searchText = ""
            self.appliedSearchQuery = nil
            self.contentView?.updateQuery(nil)
            self.state?.updated(transition: .spring(duration: 0.4))
        }
        
        private func recentItemSelected(_ item: GiftMarketRecentPanelComponent.Item) {
            guard let component = self.component else {
                return
            }
            switch item {
            case let .collection(id, _, _):
                // The collection replaces the text: the filter is set, the query cleared, search ends.
                self.searchDebounceTimer?.invalidate()
                self.searchDebounceTimer = nil
                self.searchText = ""
                self.appliedSearchQuery = nil
                self.contentView?.updateQuery(nil)
                self.contentView?.applyCollection(id)
                let _ = ApplicationSpecificNotice.recordGiftMarketRecentSearch(engine: component.context.engine, entry: .collection(id)).start()
                self.isSearchActive = false
                self.setBackButtonHidden(false)
                self.state?.updated(transition: .spring(duration: 0.4))
            case let .text(text):
                (self.searchField.view as? GiftMarketSearchFieldComponent.View)?.setText(text)
            }
        }
        
        /// Recent shows only while the field is empty: any typed text hides it.
        /// Market: a long press on the title copies the `tg://gifts` link of what is shown (collections, attributes by
        /// name, sort, Stars only, the applied search).
        @objc private func titleLongPressed(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let component = self.component, let state = component.resaleGiftsContext.currentState else {
                return
            }
            let catalog = self.contentView?.catalogGifts ?? []
            let collections = state.giftIds.compactMap { id in catalog.first(where: { $0.id == id })?.title }
            var models: [String] = []
            var backdrops: [String] = []
            var symbols: [String] = []
            for filterAttribute in state.filterAttributes {
                for attribute in state.attributes {
                    switch (filterAttribute, attribute) {
                    case let (.model(id), .model(name, file, _, _)) where file.fileId.id == id:
                        models.append(name)
                    case let (.backdrop(id), .backdrop(name, backdropId, _, _, _, _, _)) where backdropId == id:
                        backdrops.append(name)
                    case let (.pattern(id), .pattern(name, file, _)) where file.fileId.id == id:
                        symbols.append(name)
                    default:
                        continue
                    }
                    break
                }
            }
            let sorting: GiftMarketLink.Sorting
            switch state.sorting {
            case .date:
                sorting = .date
            case .value:
                sorting = .priceAscending
            case .valueDescending:
                sorting = .priceDescending
            case .number:
                sorting = .number
            }
            let url = GiftMarketLink.makeUrl(collections: collections, models: collections.count == 1 ? models : [], backdrops: backdrops, symbols: symbols, sorting: sorting, starsOnly: state.currencyFilter == [.stars], query: state.query)
            UIPasteboard.general.string = url
            HapticFeedback().impact(.light)
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            self.environment?.controller()?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        }
        
        private func recentItems() -> [GiftMarketRecentPanelComponent.Item] {
            guard self.searchText.isEmpty else {
                return []
            }
            let catalog = self.contentView?.catalogGifts ?? []
            func gift(_ id: Int64) -> StarGift.Gift? {
                return catalog.first(where: { $0.id == id })
            }
            return self.recentSearches.matching(prefix: self.searchText, collectionTitle: { gift($0)?.title }).compactMap { entry in
                switch entry {
                case let .collection(id):
                    guard let gift = gift(id), let title = gift.title else {
                        return nil
                    }
                    return .collection(id: id, title: title, file: gift.file)
                case let .text(text):
                    return .text(text)
                }
            }
        }

        func scrollToTop() {
            self.scrollView.setContentOffset(CGPoint(), animated: true)
        }
        
        var starsFilterIsHidden = false
        
        var nextScrollTransition: ComponentTransition?
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            self.updateScrolling(bounds: scrollView.bounds, interactive: !self.isUpdating, transition: self.nextScrollTransition ?? .immediate)
        }
        
        private func updateScrolling(bounds: CGRect, interactive: Bool = false, transition: ComponentTransition) {
            if let contentView = self.content.view as? GiftStoreContentComponent.View {
                contentView.updateScrolling(bounds: bounds, interactive: interactive, transition: transition)
            }
            
            let starsFilterIsHidden = bounds.origin.y > 100.0
            if starsFilterIsHidden != self.starsFilterIsHidden {
                self.starsFilterIsHidden = starsFilterIsHidden
                self.updateStarsFilterFrame(transition: .spring(duration: 0.4))
            }
        }
        
        private var starsFilterLayout: (size: CGSize, containerSize: CGSize, bottomInset: CGFloat)?
        
        private func updateStarsFilterFrame(transition: ComponentTransition) {
            guard let layout = self.starsFilterLayout, let starsFilterView = self.starsFilter.view else {
                return
            }
            let starsFilterFrame = CGRect(origin: CGPoint(x: floor((layout.containerSize.width - layout.size.width) / 2.0), y: self.starsFilterIsHidden ? layout.containerSize.height + 64.0 : layout.containerSize.height - layout.size.height - layout.bottomInset - 16.0), size: layout.size)
            if starsFilterView.superview == nil {
                self.addSubview(starsFilterView)
            }
            transition.setFrame(view: starsFilterView, frame: starsFilterFrame)
        }
        
        func presentBalanceMenu() {
            guard let component = self.component, let starsContext = component.context.starsContext, let controller = self.environment?.controller() else {
                return
            }
            let tonBalance = self.gramsBalance ?? 0
            if tonBalance == 0 {
                let starsController = component.context.sharedContext.makeStarsTransactionsScreen(context: component.context, starsContext: starsContext)
                controller.push(starsController)
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                
            let sourceView = self.balanceBackgroundView
            
            let items: Signal<[ContextMenuItem], NoError> = combineLatest(
                queue: Queue.mainQueue(),
                starsContext.state,
                giftGramsBalance(context: component.context)
            )
            |> take(1)
            |> map { [weak self] starsState, tonBalance -> [ContextMenuItem] in
                let starsBalance = starsState?.balance ?? .zero
                
                var items: [ContextMenuItem] = []
                
                items.append(.action(ContextMenuActionItem(
                    text: presentationData.strings.Gift_Store_Balance_MyStars,
                    textLayout: .secondLineWithValue(formatStarsAmountText(starsBalance, dateTimeFormat: presentationData.dateTimeFormat)),
                    icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Stars"), color: theme.contextMenu.primaryColor) },
                    action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            let controller = component.context.sharedContext.makeStarsTransactionsScreen(context: component.context, starsContext: starsContext)
                            environment.controller()?.push(controller)
                        }
                    }
                )))
                
                items.append(.action(ContextMenuActionItem(
                    text: presentationData.strings.Gift_Store_Balance_MyTon,
                    textLayout: .secondLineWithValue(formatTonAmountText(tonBalance, dateTimeFormat: presentationData.dateTimeFormat)),
                    icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Ton"), color: theme.contextMenu.primaryColor) },
                    action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            let controller = component.context.sharedContext.makeWalletScreen(context: component.context)
                            environment.controller()?.push(controller)
                        }
                    }
                )))
                
                return items
            }

            let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)), items: items |> map { ContextController.Items(content: .list($0)) }, gesture: nil)
            controller.presentInGlobalOverlay(contextController)
        }
                
        func update(component: GiftStoreScreenComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            
            let environment = environment[EnvironmentType.self].value
            let themeUpdated = self.environment?.theme !== environment.theme
            self.environment = environment
            self.state = state
            
            if self.component == nil {
                self.starsStateDisposable = (giftGramsBalance(context: component.context)
                |> deliverOnMainQueue).start(next: { [weak self] gramsBalance in
                    guard let self else {
                        return
                    }
                    self.gramsBalance = gramsBalance
                    if !self.isUpdating {
                        self.state?.updated()
                    }
                })
            }
            if self.component == nil, let marketLinkPending = component.marketLinkPending {
                self.marketLinkPendingDisposable = (marketLinkPending
                |> deliverOnMainQueue).start(next: { [weak self] isPending in
                    guard let self, self.isMarketLinkPending != isPending else {
                        return
                    }
                    self.isMarketLinkPending = isPending
                    if !self.isUpdating {
                        self.state?.updated(transition: .easeInOut(duration: 0.2))
                    }
                })
            }
            if self.component == nil, case .market = component.resaleGiftsContext.source {
                self.appliedSearchQuery = component.initialQuery
                self.recentSearchesDisposable = (ApplicationSpecificNotice.giftMarketRecentSearches(engine: component.context.engine)
                |> deliverOnMainQueue).start(next: { [weak self] recentSearches in
                    guard let self else {
                        return
                    }
                    self.recentSearches = recentSearches
                    if !self.isUpdating {
                        self.state?.updated(transition: .immediate)
                    }
                })
            }
            self.component = component
                        
            let theme = environment.theme
            let strings = environment.strings
            
            var isMarket = false
            if case .market = component.resaleGiftsContext.source {
                isMarket = true
            }
            // The field under the header pushes the chips and the grid down; focused, it takes the header row.
            let searchFieldOffset: CGFloat = isMarket && !self.isSearchActive ? 52.0 : 0.0
            let headerAlpha: CGFloat = self.isSearchActive ? 0.0 : 1.0
            
            if themeUpdated {
                self.backgroundColor = environment.theme.list.blocksBackgroundColor
            }
                        
            let headerSideInset: CGFloat = 24.0 + environment.safeInsets.left
                        
            var topPanelHeight = environment.navigationHeight + 53.0
            if let initialCount = self.initialCount, initialCount < minimumCountToDisplayFilters {
                topPanelHeight = environment.navigationHeight
            }
            topPanelHeight += searchFieldOffset
            
            let edgeEffectHeight: CGFloat = topPanelHeight + 8.0
            let edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: availableSize.width, height: edgeEffectHeight))
            transition.setFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
            self.edgeEffectView.update(content: environment.theme.list.blocksBackgroundColor, blur: true, rect: edgeEffectFrame, edge: .top, edgeSize: min(30, edgeEffectFrame.height), transition: transition)
                              
            
            // The balance's text changes size when its balances arrive (the TON line): its update goes through this screen,
            // which sizes the glass around it.
            self.balance.parentState = state
            let balanceSize = self.balance.update(
                transition: .immediate,
                component: AnyComponent(
                    BalanceComponent(
                        context: component.context,
                        theme: environment.theme,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.presentBalanceMenu()
                        }
                    )
                ),
                environment: {},
                containerSize: availableSize
            )
            let balanceFrame = CGRect(origin: .zero, size: balanceSize)
            if let balanceView = self.balance.view {
                if balanceView.superview == nil {
                    self.balanceBackgroundView.contentView.addSubview(balanceView)
                }
                balanceView.frame = balanceFrame

                let balanceBackgroundFrame = CGRect(origin: CGPoint(x: availableSize.width - environment.safeInsets.right - environment.navigationBarTrailingButtonsInset - 16.0 - balanceSize.width, y: environment.navigationHeight - 60.0 + 2.0 + floor((60.0 - 44.0) * 0.5)), size: balanceSize)
                
                transition.setFrame(view: self.balanceBackgroundView, frame: balanceBackgroundFrame)
                transition.setAlpha(view: self.balanceBackgroundView, alpha: headerAlpha)
                self.balanceBackgroundView.update(size: balanceBackgroundFrame.size, cornerRadius: balanceBackgroundFrame.height * 0.5, isDark: environment.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)
            }
            if self.balanceBackgroundView.superview == nil {
                component.overNavigationContainer.addSubview(self.balanceBackgroundView)
            }
            
            var topInset: CGFloat = 0.0
            if environment.statusBarHeight > 0.0 {
                topInset = environment.statusBarHeight - 6.0
            }
            
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.gift.flatMap { $0.title ?? "Gift" } ?? strings.Gift_Market_Title, font: Font.semibold(17.0), textColor: theme.rootController.navigationBar.primaryTextColor)),
                    horizontalAlignment: .center
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset * 2.0, height: 100.0)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    if case .market = component.mode {
                        titleView.isUserInteractionEnabled = true
                        titleView.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(self.titleLongPressed(_:))))
                    }
                    component.overNavigationContainer.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - titleSize.width) / 2.0), y: topInset + 22.0), size: titleSize))
                transition.setAlpha(view: titleView, alpha: headerAlpha)
            }
                            
            let controller = environment.controller
            self.content.parentState = state
            let contentSize = self.content.update(
                transition: transition,
                component: AnyComponent(
                    GiftStoreContentComponent(
                        context: component.context,
                        resaleGiftsContext: component.resaleGiftsContext,
                        theme: theme,
                        strings: strings,
                        dateTimeFormat: environment.dateTimeFormat,
                        safeInsets: environment.safeInsets,
                        statusBarHeight: environment.statusBarHeight,
                        navigationHeight: environment.navigationHeight,
                        headerOffset: searchFieldOffset,
                        isHeld: self.isMarketLinkPending,
                        overNavigationContainer: component.overNavigationContainer,
                        peerId: component.peerId,
                        gift: component.gift,
                        isPlain: false,
                        confirmPurchaseImmediately: false,
                        starsTopUpOptions: nil,
                        scrollToTop: { [weak self] in
                            self?.scrollToTop()
                        },
                        controller: {
                            return controller()
                        },
                        completion: nil
                    )
                ),
                environment: {
                },
                containerSize: CGSize(width: availableSize.width, height: .greatestFiniteMagnitude)
            )
            let contentFrame = CGRect(origin: .zero, size: contentSize)
            if let contentView = self.content.view {
                if contentView.superview == nil {
                    self.scrollView.addSubview(contentView)
                }
                transition.setFrame(view: contentView, frame: contentFrame)
            }
            

            let effectiveCount: Int32
            if let contentView = self.content.view as? GiftStoreContentComponent.View, let starGiftsState = contentView.starGiftsState, let count = starGiftsState.count, count > 0 || self.initialCount != nil {
                if self.initialCount == nil {
                    self.initialCount = count
                }
                effectiveCount = Int32(count)
            } else if let resale = component.gift?.availability?.resale {
                effectiveCount = Int32(resale)
            } else {
                effectiveCount = 0
            }
            
            let subtitleSize = self.subtitle.update(
                transition: transition,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(NSAttributedString(string: effectiveCount == 0 ? environment.strings.Gift_Store_ForResaleNoResults : (component.gift == nil ? environment.strings.Gift_Market_OnSale(effectiveCount) : environment.strings.Gift_Store_ForResale(effectiveCount)), font: Font.regular(13.0), textColor: theme.rootController.navigationBar.secondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset * 2.0, height: 100.0)
            )
            let subtitleFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - subtitleSize.width) / 2.0), y: topInset + 43.0), size: subtitleSize)
            if let subtitleView = self.subtitle.view {
                if subtitleView.superview == nil {
                    component.overNavigationContainer.addSubview(subtitleView)
                }
                transition.setFrame(view: subtitleView, frame: subtitleFrame)
                // A link still applying would count what loaded before its filters.
                transition.setAlpha(view: subtitleView, alpha: self.isMarketLinkPending ? 0.0 : headerAlpha)
            }
            
            if isMarket {
                let fieldSideInset: CGFloat = 16.0
                let searchFieldSize = self.searchField.update(
                    transition: transition,
                    component: AnyComponent(GiftMarketSearchFieldComponent(
                        theme: theme,
                        placeholder: strings.Gift_Market_Search,
                        clearTitle: strings.Gift_Market_Clear,
                        isActive: self.isSearchActive,
                        appliedQuery: self.appliedSearchQuery,
                        activate: { [weak self] in
                            self?.activateSearch()
                        },
                        textChanged: { [weak self] text in
                            self?.searchTextChanged(text)
                        },
                        submit: { [weak self] in
                            self?.endSearch()
                        },
                        close: { [weak self] in
                            self?.endSearch()
                        },
                        clear: { [weak self] in
                            self?.clearSearch()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - fieldSideInset * 2.0 - environment.safeInsets.left - environment.safeInsets.right, height: 44.0)
                )
                let searchFieldY: CGFloat
                if self.isSearchActive {
                    // The header row, where the back button, the title and the balance were.
                    searchFieldY = environment.navigationHeight - 60.0 + 2.0 + floor((60.0 - 44.0) * 0.5)
                } else {
                    searchFieldY = topInset + 72.0
                }
                let searchFieldFrame = CGRect(origin: CGPoint(x: fieldSideInset + environment.safeInsets.left, y: searchFieldY), size: searchFieldSize)
                if let searchFieldView = self.searchField.view {
                    if searchFieldView.superview == nil {
                        component.overNavigationContainer.addSubview(searchFieldView)
                    }
                    transition.setFrame(view: searchFieldView, frame: searchFieldFrame)
                }
                
                let recentItems = self.isSearchActive ? self.recentItems() : []
                if !recentItems.isEmpty {
                    let recentPanelSize = self.recentPanel.update(
                        transition: .immediate,
                        component: AnyComponent(GiftMarketRecentPanelComponent(
                            context: component.context,
                            theme: theme,
                            title: strings.Gift_Market_Recent,
                            items: recentItems,
                            action: { [weak self] item in
                                self?.recentItemSelected(item)
                            }
                        )),
                        environment: {},
                        containerSize: CGSize(width: searchFieldSize.width, height: 1000.0)
                    )
                    let recentPanelFrame = CGRect(origin: CGPoint(x: searchFieldFrame.minX, y: topPanelHeight + 8.0), size: recentPanelSize)
                    if let recentPanelView = self.recentPanel.view {
                        if recentPanelView.superview == nil {
                            self.addSubview(recentPanelView)
                            recentPanelView.frame = recentPanelFrame
                            recentPanelView.alpha = 0.0
                        }
                        recentPanelView.frame = recentPanelFrame
                        ComponentTransition.easeInOut(duration: 0.2).setAlpha(view: recentPanelView, alpha: 1.0)
                    }
                } else if let recentPanelView = self.recentPanel.view {
                    ComponentTransition.easeInOut(duration: 0.2).setAlpha(view: recentPanelView, alpha: 0.0)
                }
                self.recentPanel.view?.isUserInteractionEnabled = !recentItems.isEmpty
            }
            
            // The "stars listings only" switch at the bottom shows whatever the user's Grams balance.
            if offeredResaleCurrencyFilter(context: component.context, forCrafting: component.resaleGiftsContext.forCrafting, peerId: component.peerId).contains(.stars) {
                let starsFilterSize = self.starsFilter.update(
                    transition: transition,
                    component: AnyComponent(
                        StarsFilterComponent(theme: theme, text: environment.strings.Gift_Store_ShowStarsListings, isSelected: component.resaleGiftsContext.currentState?.currencyFilter == [.stars], selectionUpdated: { [weak self] starsOnly in
                            guard let self else {
                                return
                            }
                            if let contentView = self.content.view as? GiftStoreContentComponent.View {
                                contentView.updateCurrencyFilter(starsOnly ? [.stars] : initialResaleCurrencyFilter(context: component.context, peerId: component.peerId))
                            }
                        })
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - headerSideInset * 2.0, height: 100.0)
                )
                self.starsFilterLayout = (starsFilterSize, availableSize, environment.safeInsets.bottom)
                self.updateStarsFilterFrame(transition: transition)
            }
            
            let previousBounds = self.scrollView.bounds
            
            if self.scrollView.frame != CGRect(origin: CGPoint(), size: availableSize) {
                self.scrollView.frame = CGRect(origin: CGPoint(), size: availableSize)
            }
            if self.scrollView.contentSize != contentSize {
                if contentSize.height < self.scrollView.contentSize.height, !transition.animation.isImmediate {
                    self.nextScrollTransition = transition
                }
                self.scrollView.contentSize = contentSize
                self.nextScrollTransition = nil
            }
            let scrollInsets = UIEdgeInsets(top: topPanelHeight, left: 0.0, bottom: 0.0, right: 0.0)
            if self.scrollView.verticalScrollIndicatorInsets != scrollInsets {
                self.scrollView.verticalScrollIndicatorInsets = scrollInsets
            }
                        
            if !previousBounds.isEmpty, !transition.animation.isImmediate {
                let bounds = self.scrollView.bounds
                if bounds.maxY != previousBounds.maxY {
                    let offsetY = previousBounds.maxY - bounds.maxY
                    transition.animateBoundsOrigin(view: self.scrollView, from: CGPoint(x: 0.0, y: offsetY), to: CGPoint(), additive: true)
                }
            }
                        
            self.updateScrolling(bounds: self.scrollView.bounds, transition: transition)
                        
            return availableSize
        }
    }
    
    func makeView() -> View {
        return View()
    }
            
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public class GiftStoreScreen: ViewControllerComponentContainer {
    private let context: AccountContext
    
    private let overNavigationContainer: UIView
    private let isMarket: Bool
    
    public var parentController: () -> ViewController? = {
        return nil
    }
    
    /// One collection's lots, bought for `peerId` (the store reached from a gift), or the Gift Market: every
    /// collection's, bought for the user, from Settings.
    public enum Mode: Equatable {
        case collection(peerId: EnginePeer.Id, gift: StarGift.Gift)
        case market
    }
    
    public convenience init(
        context: AccountContext,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift
    ) {
        self.init(context: context, mode: .collection(peerId: peerId, gift: gift))
    }
    
    private var marketLinkDisposable: Disposable?
    private let marketLinkPending: ValuePromise<Bool>
    
    /// `marketLinkParameters`: a `tg://gifts` link's query (market mode only), preselecting what `GiftMarketLink` reads.
    public init(
        context: AccountContext,
        mode: Mode,
        marketLinkParameters: [String: String]? = nil
    ) {
        self.context = context
        self.overNavigationContainer = SparseContainerView()
        if case .market = mode {
            self.isMarket = true
        } else {
            self.isMarket = false
        }
        
        let resaleGiftsContext: ResaleGiftsContext
        var marketLink: GiftMarketLink?
        switch mode {
        case let .collection(peerId, gift):
            let initialCurrencyFilter = initialResaleCurrencyFilter(context: context, peerId: peerId)
            resaleGiftsContext = ResaleGiftsContext(account: self.context.account, source: .collection(giftId: gift.id), forCrafting: false, currencyFilter: initialCurrencyFilter, onchainFixedSalesOnly: false, ownListingsExcluded: peerId != context.account.peerId)
        case .market:
            let link = marketLinkParameters.flatMap { GiftMarketLink(parameters: $0) }
            marketLink = link
            var initialCurrencyFilter = initialResaleCurrencyFilter(context: context, peerId: context.account.peerId)
            if link?.starsOnly == true {
                initialCurrencyFilter = [.stars]
            }
            let initialSorting: ResaleGiftsContext.Sorting
            switch link?.sorting {
            case .priceAscending:
                initialSorting = .value
            case .priceDescending:
                initialSorting = .valueDescending
            case .number:
                initialSorting = .number
            case .date, .none:
                initialSorting = .date
            }
            resaleGiftsContext = ResaleGiftsContext(account: self.context.account, source: .market, forCrafting: false, initialSorting: initialSorting, currencyFilter: initialCurrencyFilter, onchainFixedSalesOnly: false, ownListingsExcluded: false)
            if let query = link?.query {
                resaleGiftsContext.updateQuery(query)
            }
        }
        
        // A link whose collections or attribute names resolve later holds the grid until its filters are applied.
        let marketLinkPending = ValuePromise<Bool>(marketLink.flatMap { !$0.collectionNames.isEmpty || $0.hasAttributeNames } ?? false, ignoreRepeated: true)
        self.marketLinkPending = marketLinkPending
        
        super.init(context: context, component: GiftStoreScreenComponent(
            context: context,
            resaleGiftsContext: resaleGiftsContext,
            overNavigationContainer: self.overNavigationContainer,
            mode: mode,
            initialQuery: marketLink?.query,
            marketLinkPending: marketLink != nil ? marketLinkPending.get() : nil
        ), navigationBarAppearance: .transparent, theme: .default, updatedPresentationData: nil)
        
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.context.sharedContext.currentPresentationData.with { $0 }.strings.Common_Back, style: .plain, target: nil, action: nil)
        
        self.scrollToTop = { [weak self] in
            guard let self, let componentView = self.node.hostView.componentView as? GiftStoreScreenComponent.View else {
                return
            }
            componentView.scrollToTop()
        }
        
        if let navigationBar = self.navigationBar {
            navigationBar.customOverBackgroundContentView.insertSubview(self.overNavigationContainer, at: 0)
        }
        
        if let marketLink {
            self.applyMarketLinkFilters(marketLink, resaleGiftsContext: resaleGiftsContext)
        }
    }
    
    /// A link's collections resolve by name against the cached catalog (those on sale), so they and the models, which
    /// apply only within one collection, wait for it; backdrops and symbols given by id alone apply at once. Attributes
    /// given by name wait for the first answer for those collections, whose offered attributes they resolve against.
    /// Unknown values drop.
    private func applyMarketLinkFilters(_ link: GiftMarketLink, resaleGiftsContext: ResaleGiftsContext) {
        func idAttributes(collectionCount: Int) -> [ResaleGiftsContext.Attribute] {
            return link.effectiveModelIds(collectionCount: collectionCount).map { .model($0) } + link.backdropIds.map { .backdrop($0) } + link.symbolIds.map { .pattern($0) }
        }
        let resolveNames: ([Int64]) -> Signal<[ResaleGiftsContext.Attribute], NoError> = { [weak resaleGiftsContext] giftIds in
            guard let resaleGiftsContext else {
                return .complete()
            }
            return resaleGiftsContext.state
            |> filter { state in
                // The answer for these collections: an earlier one may still be the state.
                if case .ready = state.dataState, state.giftIds == giftIds, !state.attributes.isEmpty {
                    return true
                }
                return false
            }
            |> take(1)
            |> map { state -> [ResaleGiftsContext.Attribute] in
                var models: [(id: Int64, name: String)] = []
                var backdrops: [(id: Int32, name: String)] = []
                var symbols: [(id: Int64, name: String)] = []
                for attribute in state.attributes {
                    switch attribute {
                    case let .model(name, file, _, _):
                        models.append((id: file.fileId.id, name: name))
                    case let .backdrop(name, id, _, _, _, _, _):
                        backdrops.append((id: id, name: name))
                    case let .pattern(name, file, _):
                        symbols.append((id: file.fileId.id, name: name))
                    default:
                        break
                    }
                }
                let resolved = link.resolveAttributes(collectionCount: giftIds.count, models: models, backdrops: backdrops, symbols: symbols)
                return resolved.modelIds.map { .model($0) } + resolved.backdropIds.map { .backdrop($0) } + resolved.symbolIds.map { .pattern($0) }
            }
        }
        // Completes once the grid shows an answer under the applied filters: the first `.ready` that is not the
        // reset a filter change pushes (`canLoadMore` with no offset, which no answer has).
        let settled: ([Int64], [ResaleGiftsContext.Attribute]) -> Signal<Never, NoError> = { [weak resaleGiftsContext] giftIds, filterAttributes in
            guard let resaleGiftsContext else {
                return .complete()
            }
            return resaleGiftsContext.state
            |> filter { state in
                guard state.giftIds == giftIds, filterAttributes.isEmpty || state.filterAttributes == filterAttributes else {
                    return false
                }
                if case let .ready(canLoadMore, nextOffset) = state.dataState, !(canLoadMore && nextOffset == nil) {
                    return true
                }
                return false
            }
            |> take(1)
            |> ignoreValues
        }
        let applyAttributes: ([Int64]) -> Signal<Never, NoError> = { [weak resaleGiftsContext] giftIds in
            if link.hasAttributeNames {
                return resolveNames(giftIds)
                |> deliverOnMainQueue
                |> mapToSignal { filterAttributes -> Signal<Never, NoError> in
                    if !filterAttributes.isEmpty {
                        resaleGiftsContext?.updateFilterAttributes(filterAttributes)
                    }
                    return settled(giftIds, filterAttributes)
                }
            }
            let filterAttributes = idAttributes(collectionCount: giftIds.count)
            if !filterAttributes.isEmpty {
                resaleGiftsContext?.updateFilterAttributes(filterAttributes)
            }
            return settled(giftIds, filterAttributes)
        }
        // The hold ends when the filters show, or after 4 s whatever happens (a catalog that never loads, an
        // attribute the answer drops).
        let marketLinkPending = self.marketLinkPending
        let release: (Signal<Never, NoError>) -> Disposable = { signal in
            return (signal
            |> timeout(4.0, queue: Queue.mainQueue(), alternate: .complete())
            |> deliverOnMainQueue).start(completed: {
                marketLinkPending.set(false)
            })
        }
        if link.collectionNames.isEmpty {
            self.marketLinkDisposable = release(link.hasAttributeNames ? applyAttributes([]) : .complete())
            if !link.hasAttributeNames {
                let filterAttributes = idAttributes(collectionCount: 0)
                if !filterAttributes.isEmpty {
                    resaleGiftsContext.updateFilterAttributes(filterAttributes)
                }
            }
            return
        }
        let limit = GiftMarketConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).collectionsLimit
        self.marketLinkDisposable = release(self.context.engine.payments.cachedStarGifts()
        |> filter { $0 != nil }
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { [weak resaleGiftsContext] gifts -> Signal<Never, NoError> in
            let catalog: [(id: Int64, title: String)] = (gifts ?? []).compactMap { gift in
                if case let .generic(gift) = gift, (gift.availability?.resale ?? 0) > 0, let title = gift.title {
                    return (id: gift.id, title: title)
                }
                return nil
            }
            let giftIds = link.collectionIds(catalog: catalog, limit: limit)
            if !giftIds.isEmpty {
                resaleGiftsContext?.updateGiftIds(giftIds)
            }
            return applyAttributes(giftIds)
        })
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.marketLinkDisposable?.dispose()
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
    }
    
    /// Market mode: the search field puts the chips 52 pt lower, below the bar's glass container (the bar's height plus
    /// 44 pt), which clipped the chips' glass and shadow there. The background height only sizes that container: the
    /// bar stays transparent.
    override public func updateNavigationBarLayout(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.applyNavigationBarLayout(layout, navigationLayout: self.navigationLayout(layout: layout), additionalBackgroundHeight: self.isMarket ? 52.0 : 0.0, transition: transition)
    }
}

private extension StarGift {
    var id: String {
        switch self {
        case let .generic(gift):
            return "\(gift.id)"
        case let .unique(gift):
            return gift.slug
        }
    }
}

private final class GiftStoreReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView
    
    let forceDisplayBelowKeyboard = true
    
    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// The listing categories the catalog's filter menu offers: Stars and TON unless the app config hides them
/// (`stargifts_stars_resale`, `stargifts_ton_resale`), Fragment with `stargifts_fragment_resale_enabled`. Crafting
/// offers Stars and TON only, whatever the config. Fragment lots are bought into the user's own wallet only, so a gift
/// for someone else (`peerId` not the user) never offers them either; the on-chain fixed sales, which can be bought
/// for someone else, come with TON.
private func offeredResaleCurrencyFilter(context: AccountContext, forCrafting: Bool, peerId: EnginePeer.Id) -> ResaleGiftsContext.CurrencyFilter {
    if forCrafting {
        return [.stars, .ton]
    }
    let allowsFragment = peerId == context.account.peerId
    let configuration = StarsSubscriptionConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    var result: ResaleGiftsContext.CurrencyFilter = []
    if configuration.starGiftStarsResaleFilter != .hidden {
        result.insert(.stars)
    }
    if configuration.starGiftTonResaleFilter != .hidden {
        result.insert(.ton)
    }
    if configuration.starGiftFragmentResaleEnabled && allowsFragment {
        result.insert(.fragment)
    }
    return result
}

/// The filter the catalog opens with: Stars and TON when the config makes them `default`, Fragment when it is enabled.
/// With none of them, every offered category, so the catalog never opens empty; with nothing offered, the server
/// default (the empty filter).
private func initialResaleCurrencyFilter(context: AccountContext, peerId: EnginePeer.Id) -> ResaleGiftsContext.CurrencyFilter {
    let allowsFragment = peerId == context.account.peerId
    let configuration = StarsSubscriptionConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    var result: ResaleGiftsContext.CurrencyFilter = []
    if configuration.starGiftStarsResaleFilter == .default {
        result.insert(.stars)
    }
    if configuration.starGiftTonResaleFilter == .default {
        result.insert(.ton)
    }
    if configuration.starGiftFragmentResaleEnabled && allowsFragment {
        result.insert(.fragment)
    }
    if result.isEmpty {
        result = offeredResaleCurrencyFilter(context: context, forCrafting: false, peerId: peerId)
    }
    // Stars and TON stay explicit in the request: the empty filter is not the same list (measured 2026-11-18, it
    // leaves out the on-chain fixed sales held in wallets, which `ton_only` brings).
    return result
}

/// The categories a filter shows checked. The empty filter (nothing offered by the config) is the server default,
/// which shows as Stars and TON.
private func displayedCurrencyFilter(_ filter: ResaleGiftsContext.CurrencyFilter) -> ResaleGiftsContext.CurrencyFilter {
    return filter.isEmpty ? [.stars, .ton] : filter
}

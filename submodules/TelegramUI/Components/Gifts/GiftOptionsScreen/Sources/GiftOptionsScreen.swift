import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramNotices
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
import TabSelectorComponent
import GiftSetupScreen
import GiftViewScreen
import UndoUI
import EdgeEffect
import GlassBarButtonComponent
import AlertComponent

final class GiftOptionsScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let overNavigationContainer: UIView
    let starsContext: StarsContext
    let peerId: EnginePeer.Id
    let premiumOptions: [CachedPremiumGiftOption]
    let hasBirthday: Bool
    let opensCollectibles: Bool
    /// Only the Collectibles: no Premium options above them and no tabs.
    let collectiblesOnly: Bool
    let completion: (() -> Void)?
    
    init(
        context: AccountContext,
        overNavigationContainer: UIView,
        starsContext: StarsContext,
        peerId: EnginePeer.Id,
        premiumOptions: [CachedPremiumGiftOption],
        hasBirthday: Bool,
        opensCollectibles: Bool,
        collectiblesOnly: Bool,
        completion: (() -> Void)?
    ) {
        self.context = context
        self.overNavigationContainer = overNavigationContainer
        self.starsContext = starsContext
        self.peerId = peerId
        self.premiumOptions = premiumOptions
        self.hasBirthday = hasBirthday
        self.opensCollectibles = opensCollectibles
        self.collectiblesOnly = collectiblesOnly
        self.completion = completion
    }

    static func ==(lhs: GiftOptionsScreenComponent, rhs: GiftOptionsScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.premiumOptions != rhs.premiumOptions {
            return false
        }
        if lhs.hasBirthday != rhs.hasBirthday {
            return false
        }
        if lhs.collectiblesOnly != rhs.collectiblesOnly {
            return false
        }
        return true
    }
    
    private final class ScrollView: UIScrollView {
        /// VoiceOver: the section titles, drawn outside the scroll view (they stick under the navigation bar), are read
        /// in their place among the content, as headings.
        var accessibilityHeadingViews: (() -> [UIView])?
        /// The heading elements, kept so the accessibility client's references stay valid between queries.
        private var accessibilityHeadingElements: [UIAccessibilityElement] = []
        
        override var accessibilityElements: [Any]? {
            get {
                guard let accessibilityHeadingViews = self.accessibilityHeadingViews else {
                    return super.accessibilityElements
                }
                var items: [(frame: CGRect, element: Any)] = []
                for subview in self.subviews {
                    if subview.isHidden || subview.alpha < 0.01 || subview.accessibilityElementsHidden {
                        continue
                    }
                    items.append((subview.frame, subview))
                }
                let headingViews = accessibilityHeadingViews()
                while self.accessibilityHeadingElements.count < headingViews.count {
                    self.accessibilityHeadingElements.append(UIAccessibilityElement(accessibilityContainer: self))
                }
                for (index, headingView) in headingViews.enumerated() {
                    guard headingView.superview != nil, !headingView.isHidden, headingView.alpha >= 0.01, let label = headingView.accessibilityLabel, !label.isEmpty else {
                        continue
                    }
                    let element = self.accessibilityHeadingElements[index]
                    element.accessibilityLabel = label
                    element.accessibilityTraits = .header
                    let frame = headingView.convert(headingView.bounds, to: self)
                    element.accessibilityFrameInContainerSpace = frame
                    items.append((frame, element))
                }
                // Top to bottom, then leading to trailing within a row of tiles.
                return items.sorted(by: { lhs, rhs in
                    if abs(lhs.frame.minY - rhs.frame.minY) > 0.5 {
                        return lhs.frame.minY < rhs.frame.minY
                    }
                    return lhs.frame.minX < rhs.frame.minX
                }).map(\.element)
            } set(value) {
                super.accessibilityElements = value
            }
        }
        
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }
    
    public enum StarsFilter: Equatable {
        case all
        case limited
        case inStock
        case resale
        case stars(Int64)
        case transfer
        
        init(rawValue: Int64) {
            switch rawValue {
            case 0:
                self = .all
            case -1:
                self = .limited
            case -2:
                self = .inStock
            case -3:
                self = .transfer
            case -4:
                self = .resale
            default:
                self = .stars(rawValue)
            }
        }
        
        public var rawValue: Int64 {
            switch self {
            case .all:
                return 0
            case .limited:
                return -1
            case .inStock:
                return -2
            case .transfer:
                return -3
            case .resale:
                return -4
            case let .stars(stars):
                return stars
            }
        }
    }
    
    final class View: UIView, UIScrollViewDelegate {
        private let topOverscrollLayer = SimpleLayer()
        private let scrollView: ScrollView
        
        private let topEdgeEffectView: EdgeEffectView
        private let bottomEdgeEffectView: EdgeEffectView
        private let topSeparator = ComponentView<Empty>()
        private let cancelButton = ComponentView<Empty>()
        
        private let header = ComponentView<Empty>()
        
        private let balanceTitle = ComponentView<Empty>()
        private let balanceValue = ComponentView<Empty>()
        private let balanceIcon = ComponentView<Empty>()
        
        private let premiumTitle = ComponentView<Empty>()
        private let premiumDescription = ComponentView<Empty>()
        private var premiumItems: [AnyHashable: ComponentView<Empty>] = [:]
        
        private let starsTitle = ComponentView<Empty>()
        private let starsDescription = ComponentView<Empty>()
        private var starsItems: [AnyHashable: ComponentView<Empty>] = [:]
        private let tabSelector = ComponentView<Empty>()
        private var starsFilter: StarsFilter = .all
        private var appliedStarsFilter: StarsFilter = .all
        
        private var switchingFilter = false
        
        private var loadingGiftId: Int64?
        
        private var _effectiveStarGifts: ([StarGift], StarsFilter, Int)?
        private var effectiveStarGifts: [StarGift]? {
            get {
                if let (currentGifts, currentFilter, currentVersion) = self._effectiveStarGifts, currentFilter == self.starsFilter && currentFilter != .transfer && currentVersion == self.state?.starGiftsVersion {
                    return currentGifts
                } else if let state = self.state, let allGifts = state.starGifts {
                    if case .transfer = self.starsFilter {
                        let filteredGifts: [StarGift] = self.state?.transferStarGifts?.map { gift in
                            return gift.gift
                        } ?? []
                        self._effectiveStarGifts = (filteredGifts, self.starsFilter, state.starGiftsVersion)
                        return filteredGifts
                    } else {
                        var sortedGifts = allGifts
                        if self.component?.hasBirthday == true {
                            var updatedGifts: [StarGift] = []
                            for starGift in allGifts {
                                if case let .generic(gift) = starGift {
                                    if gift.flags.contains(.isBirthdayGift) {
                                        updatedGifts.append(starGift)
                                    }
                                }
                            }
                            for starGift in allGifts {
                                if case let .generic(gift) = starGift {
                                    if !gift.flags.contains(.isBirthdayGift) {
                                        updatedGifts.append(starGift)
                                    }
                                }
                            }
                            sortedGifts = updatedGifts
                        }
                        let filteredGifts: [StarGift] = sortedGifts.filter {
                            switch self.starsFilter {
                            case .all:
                                return true
                            case .limited:
                                if case let .generic(gift) = $0 {
                                    if gift.availability != nil {
                                        return true
                                    }
                                }
                            case .inStock:
                                if case let .generic(gift) = $0 {
                                    if gift.availability == nil || gift.availability!.remains > 0 {
                                        return true
                                    }
                                }
                            case let .stars(stars):
                                if case let .generic(gift) = $0 {
                                    if gift.price == stars {
                                        return true
                                    }
                                }
                            case .resale:
                                if case let .generic(gift) = $0 {
                                    if let availability = gift.availability, availability.resale > 0 {
                                        return true
                                    }
                                }
                            case .transfer:
                                break
                            }
                            return false
                        }
                        self._effectiveStarGifts = (filteredGifts, self.starsFilter, state.starGiftsVersion)
                        return filteredGifts
                    }
                } else {
                    return nil
                }
            }
        }
        
        private var isUpdating: Bool = false
        
        private var starsStateDisposable: Disposable?
        private var starsState: StarsContext.State?
        
        private let optionsPromise = Promise<[StarsTopUpOption]?>(nil)
        
        private var component: GiftOptionsScreenComponent?
        private(set) weak var state: State?
        private var environment: EnvironmentType?
        
        private var tabSelectorOrigin: CGFloat = 0.0
        private var starsItemsOrigin: CGFloat = 0.0
        
        private var dismissed = false
        
        private var auctionDisposable = MetaDisposable()
        
        private var chevronImage: (UIImage, PresentationTheme)?
        
        private var resaleConfiguration: StarsSubscriptionConfiguration?
        
        override init(frame: CGRect) {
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
            
            self.topEdgeEffectView = EdgeEffectView()
            self.bottomEdgeEffectView = EdgeEffectView()
            
            super.init(frame: frame)
            
            self.scrollView.delegate = self
            self.addSubview(self.scrollView)
            
            self.scrollView.layer.addSublayer(self.topOverscrollLayer)
            
            self.scrollView.accessibilityHeadingViews = { [weak self] in
                guard let self else {
                    return []
                }
                return [self.premiumTitle.view, self.starsTitle.view].compactMap { $0 }
            }
        }
        
        /// VoiceOver: the bar items (Close, the balance) before the content.
        override var accessibilityElements: [Any]? {
            get {
                let visible = self.subviews.filter { !$0.isHidden && $0.alpha >= 0.01 && !$0.accessibilityElementsHidden }
                return visible.filter { $0 !== self.scrollView } + [self.scrollView]
            } set(value) {
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.starsStateDisposable?.dispose()
            self.auctionDisposable.dispose()
        }

        func scrollToTop() {
            self.scrollView.setContentOffset(CGPoint(), animated: true)
        }
        
        var nextScrollTransition: ComponentTransition?
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            self.updateScrolling(interactive: true, transition: self.nextScrollTransition ?? .immediate)
        }
        
        private func openGift(gift: StarGift, skipDateCheck: Bool = false) {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            let context = component.context
            let strings = environment.strings
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            let starGift = gift
            
            if let controller = environment.controller() as? GiftOptionsScreen {
                let mainController: ViewController
                if let parentController = controller.parentController() {
                    mainController = parentController
                } else {
                    mainController = controller
                }
                if case let .generic(gift) = gift {
                    if !skipDateCheck, let lockedUntilDate = gift.lockedUntilDate, currentTime < lockedUntilDate {
                        self.loadingGiftId = gift.id
                        Queue.mainQueue().after(0.25) {
                            if self.loadingGiftId != nil {
                                self.state?.updated()
                            }
                        }
                        
                        let _ = (component.context.engine.payments.checkCanSendStarGift(giftId: gift.id)
                        |> deliverOnMainQueue).start(next: { [weak self, weak controller] result in
                            guard let self, let controller else {
                                return
                            }
                            self.loadingGiftId = nil
                            self.state?.updated()
                            
                            switch result {
                            case .available:
                                self.openGift(gift: starGift, skipDateCheck: true)
                            case let .unavailable(text, entities):
                                let alertController = AlertScreen(
                                    context: context,
                                    content: [
                                        AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: strings.Gift_Options_GiftLocked_Title))),
                                        AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .textWithEntities(context, text, entities), action: { [weak controller] attributes in
                                            if let value = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] as? String {
                                                if let navigationController = controller?.navigationController as? NavigationController {
                                                    context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: value, forceExternal: false, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: navigationController, dismissInput: {})
                                                }
                                            }
                                        })))
                                    ],
                                    actions: [
                                        .init(title: strings.Common_OK, type: .default)
                                    ]
                                )
                                controller.present(alertController, in: .window(.root))
                            case .failed:
                                break
                            }
                        })
                        return
                    }
                    
                    if let perUserLimit = gift.perUserLimit, perUserLimit.remains == 0 && (gift.availability?.resale ?? 0) == 0 {
                        let text = environment.strings.Gift_Options_Gift_BuyLimitReached(perUserLimit.total)
                        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                        let controller = UndoOverlayController(presentationData: presentationData, content: .sticker(context: component.context, file: gift.file, loop: true, title: nil, text: text, undoText: nil, customAction: nil), action: { _ in return false })
                        mainController.present(controller, in: .current)
                        return
                    }
                    if gift.flags.contains(.requiresPremium) && !component.context.isPremium && !((gift.availability?.resale ?? 0) > 0) {
                        let controller = component.context.sharedContext.makePremiumIntroController(context: component.context, source: .premiumGift(gift.file), forceDark: false, dismissed: nil)
                        mainController.push(controller)
                        return
                    }
                    
                    if gift.flags.contains(.isAuction) && !((gift.availability?.resale ?? 0) > 0) {
                        guard let giftAuctionsManager = component.context.giftAuctionsManager else {
                            return
                        }
                        self.auctionDisposable.set((giftAuctionsManager.auctionContext(for: .giftId(gift.id))
                        |> deliverOnMainQueue).start(next: { [weak self, weak mainController] auctionContext in
                            guard let self, let auctionContext, let component = self.component, let mainController else {
                                return
                            }
                            if let currentBidPeerId = auctionContext.currentBidPeerId {
                                if currentBidPeerId == component.peerId {
                                    let giftController = component.context.sharedContext.makeGiftAuctionBidScreen(
                                        context: component.context,
                                        toPeerId: currentBidPeerId,
                                        text: nil,
                                        entities: nil,
                                        hideName: false,
                                        auctionContext: auctionContext,
                                        acquiredGifts: nil
                                    )
                                    mainController.push(giftController)
                                } else {
                                    let _ = (context.engine.data.get(
                                        TelegramEngine.EngineData.Item.Peer.Peer(id: currentBidPeerId),
                                        TelegramEngine.EngineData.Item.Peer.Peer(id: component.peerId)
                                    )
                                    |> deliverOnMainQueue).start(next: { [weak self, weak mainController] fromPeer, toPeer in
                                        guard let component = self?.component, let mainController, let fromPeer, let toPeer else {
                                            return
                                        }
                                        
                                        let alertController = giftAuctionTransferController(context: context, fromPeer: fromPeer, toPeer: toPeer, commit: {
                                            if component.peerId == context.account.peerId {
                                                buyStarGiftForSelf(context: context, gift: gift, forceUnique: nil, controller: mainController)
                                                return
                                            }
                                            let controller = GiftSetupScreen(
                                                context: context,
                                                peerId: component.peerId,
                                                subject: .starGift(gift, nil),
                                                completion: nil
                                            )
                                            mainController.push(controller)
                                        })
                                        mainController.present(alertController, in: .window(.root))
                                    })
                                }
                            } else {
                                let _ = (ApplicationSpecificNotice.getGiftAuctionTips(accountManager: context.sharedContext.accountManager)
                                |> deliverOnMainQueue).start(next: { [weak mainController] count in
                                    let presentAuction = {
                                        let giftController = component.context.sharedContext.makeGiftAuctionViewScreen(
                                            context: component.context,
                                            auctionContext: auctionContext,
                                            peerId: component.peerId,
                                            completion: { [weak mainController] acquiredGifts, upgradeAttributes in
                                                if component.peerId == context.account.peerId, let upgradeAttributes, let navigationController = mainController?.navigationController as? NavigationController {
                                                    let controller = context.sharedContext.makeGiftAuctionWearPreviewScreen(context: context, auctionContext: auctionContext, acquiredGifts: acquiredGifts, attributes: upgradeAttributes, completion: {
                                                        let controller = context.sharedContext.makeGiftAuctionBidScreen(
                                                            context: context,
                                                            toPeerId: context.account.peerId,
                                                            text: "",
                                                            entities: [],
                                                            hideName: true,
                                                            auctionContext: auctionContext,
                                                            acquiredGifts: acquiredGifts
                                                        )
                                                        navigationController.pushViewController(controller)
                                                    })
                                                    mainController?.push(controller)
                                                } else if component.peerId == context.account.peerId {
                                                    if let mainController {
                                                        buyStarGiftForSelf(context: context, gift: gift, forceUnique: nil, auctionAcquiredGifts: acquiredGifts, controller: mainController)
                                                    }
                                                } else {
                                                    let controller = GiftSetupScreen(
                                                        context: context,
                                                        peerId: component.peerId,
                                                        subject: .starGift(gift, nil),
                                                        auctionAcquiredGifts: acquiredGifts,
                                                        completion: nil
                                                    )
                                                    mainController?.push(controller)
                                                }
                                            }
                                        )
                                        mainController?.push(giftController)
                                    }
                                    
                                    if count > 0 {
                                        presentAuction()
                                    } else {
                                        let infoController = component.context.sharedContext.makeGiftAuctionInfoScreen(
                                            context: component.context,
                                            auctionContext: auctionContext,
                                            completion: {
                                                presentAuction()
                                                let _ = ApplicationSpecificNotice.incrementGiftAuctionTips(accountManager: component.context.sharedContext.accountManager).startStandalone()
                                            }
                                        )
                                        mainController?.push(infoController)
                                    }
                                })
                            }
                        }))
                    } else {
                        if let availability = gift.availability, availability.remains == 0 || gift.perUserLimit?.remains == 0 || component.peerId.namespace == Namespaces.Peer.CloudChannel {
                            if availability.resale > 0 {
                                let storeController = component.context.sharedContext.makeGiftStoreController(
                                    context: component.context,
                                    peerId: component.peerId,
                                    gift: gift
                                )
                                mainController.push(storeController)
                            } else {
                                let giftController = GiftViewScreen(
                                    context: component.context,
                                    subject: .soldOutGift(gift)
                                )
                                mainController.push(giftController)
                            }
                        } else {
                            var forceUnique: Bool?
                            if let disallowedGifts = self.state?.disallowedGifts {
                                if disallowedGifts.contains(.limited) && !disallowedGifts.contains(.unique) {
                                    forceUnique = true
                                } else if !disallowedGifts.contains(.limited) && disallowedGifts.contains(.unique) {
                                    forceUnique = false
                                }
                            }
                            
                            if component.peerId == component.context.account.peerId {
                                buyStarGiftForSelf(context: component.context, gift: gift, forceUnique: forceUnique, controller: mainController, completion: component.completion)
                                return
                            }
                            let giftController = GiftSetupScreen(
                                context: component.context,
                                peerId: component.peerId,
                                subject: .starGift(gift, forceUnique),
                                completion: component.completion
                            )
                            mainController.push(giftController)
                        }
                    }
                } else if case let .unique(gift) = gift {
                    self.transferGift(gift)
                }
            }
        }
        
        private var isInAttachmentMenu: Bool {
            if let controller = self.environment?.controller() {
                return type(of: controller) != GiftOptionsScreen.self
            } else {
                return false
            }
        }
                
        private func updateScrolling(interactive: Bool = false, transition: ComponentTransition) {
            guard let environment = self.environment, let component = self.component else {
                return
            }
            
            let theme = self.isInAttachmentMenu ? environment.theme.withModalBlocksBackground() : environment.theme
            
            let availableWidth = self.scrollView.bounds.width
            let contentOffset = self.scrollView.contentOffset.y
                        
            let topPanelAlpha = min(20.0, contentOffset) / 20.0
            transition.setAlpha(view: self.topEdgeEffectView, alpha: topPanelAlpha)
            
            let topInset: CGFloat = 0.0
            let headerTopInset: CGFloat = environment.navigationHeight - 56.0
            
            let premiumTitleInitialPosition = (headerTopInset + 160.0)
            let premiumTitleOffsetDelta = premiumTitleInitialPosition - (environment.statusBarHeight + (environment.navigationHeight - environment.statusBarHeight) / 2.0)
            let premiumTitleOffset = contentOffset + max(0.0, min(1.0, contentOffset / premiumTitleOffsetDelta)) * 10.0
            let premiumTitleFraction = max(0.0, min(1.0, premiumTitleOffset / premiumTitleOffsetDelta))
            let premiumTitleScale = 1.0 - premiumTitleFraction * 0.36
            var premiumTitleAdditionalOffset: CGFloat = 0.0
            
            let starsTitleOffsetDelta = (topInset + 100.0) - (environment.statusBarHeight + (environment.navigationHeight - environment.statusBarHeight) / 2.0)
            
            let starsTitleOffset: CGFloat
            let starsTitleFraction: CGFloat
            if contentOffset > 350, self.starsTitle.view != nil {
                starsTitleOffset = contentOffset + max(0.0, min(1.0, (contentOffset - 350.0) / starsTitleOffsetDelta)) * 10.0
                starsTitleFraction = max(0.0, min(1.0, (starsTitleOffset - 350.0) / starsTitleOffsetDelta))
                if contentOffset > 380.0 {
                    premiumTitleAdditionalOffset = contentOffset - 380.0
                }
            } else {
                starsTitleOffset = contentOffset
                starsTitleFraction = 0.0
            }
            let starsTitleScale = 1.0 - starsTitleFraction * 0.36
            if let starsTitleView = self.starsTitle.view {
                var starsTitlePosition: CGFloat = 455.0
                if let descriptionPosition = self.starsDescription.view?.frame.minY {
                    starsTitlePosition = descriptionPosition - 28.0
                }
                transition.setPosition(view: starsTitleView, position: CGPoint(x: availableWidth / 2.0, y: max(topInset + starsTitlePosition - starsTitleOffset, environment.statusBarHeight + (environment.navigationHeight - environment.statusBarHeight) / 2.0)))
                transition.setScale(view: starsTitleView, scale: starsTitleScale)
            }
            
            if let premiumTitleView = self.premiumTitle.view {
                transition.setPosition(view: premiumTitleView, position: CGPoint(x: availableWidth / 2.0, y: max(premiumTitleInitialPosition - premiumTitleOffset, environment.statusBarHeight + (environment.navigationHeight - environment.statusBarHeight) / 2.0) - premiumTitleAdditionalOffset))
                transition.setScale(view: premiumTitleView, scale: premiumTitleScale)
            }
            
            if let headerView = self.header.view {
                transition.setPosition(view: headerView, position: CGPoint(x: availableWidth / 2.0, y: headerTopInset + headerView.bounds.height / 2.0 - 30.0 - premiumTitleOffset * premiumTitleScale))
                transition.setScale(view: headerView, scale: premiumTitleScale)
            }
            
            let visibleBounds = self.scrollView.bounds.insetBy(dx: 0.0, dy: -10.0)
            if let starGifts = self.effectiveStarGifts {
                let sideInset: CGFloat = 16.0 + environment.safeInsets.left
                // iPhone Duo: the right margin is the right side's own (the side strip), as for the premium options in
                // `update`, so the third column stays out of the strip. With equal insets this is the old width.
                let rightSideInset: CGFloat = 16.0 + environment.safeInsets.right
                
                let optionSpacing: CGFloat = 10.0
                let optionWidth = (availableWidth - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                
                var validIds: [AnyHashable] = []
                var itemFrame = CGRect(origin: CGPoint(x: sideInset, y: self.starsItemsOrigin), size: starsOptionSize)
                
                for gift in starGifts {
                    var isVisible = false
                    if visibleBounds.intersects(itemFrame) {
                        isVisible = true
                    }
                    
                    if isVisible {
                        let itemId = AnyHashable(gift.id)
                        validIds.append(itemId)
                        
                        var itemTransition = transition
                        let visibleItem: ComponentView<Empty>
                        if let current = self.starsItems[itemId] {
                            visibleItem = current
                        } else {
                            visibleItem = ComponentView()
                            if !transition.animation.isImmediate {
                                itemTransition = .immediate
                            }
                            self.starsItems[itemId] = visibleItem
                        }
                        
                        let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                        var ribbon: GiftItemComponent.Ribbon?
                        var outline: GiftItemComponent.Outline?
                        var isSoldOut = false
                        var isLoading = false
                        switch gift {
                        case let .generic(gift):
                            if let _ = gift.soldOut {
                                if let availability = gift.availability, availability.resale > 0 {
                                    ribbon = GiftItemComponent.Ribbon(
                                        text: environment.strings.Gift_Options_Gift_Resale,
                                        color: .green
                                    )
                                } else {
                                    ribbon = GiftItemComponent.Ribbon(
                                        text: environment.strings.Gift_Options_Gift_SoldOut,
                                        color: .red
                                    )
                                }
                                isSoldOut = true
                            } else if let _ = gift.availability {
                                let text: String
                                var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                                if gift.flags.contains(.isAuction) {
                                    if let auctionStartDate = gift.auctionStartDate, currentTime < auctionStartDate {
                                        text = environment.strings.Gift_Options_Gift_Soon
                                    } else {
                                        text = environment.strings.Gift_Options_Gift_Auction
                                    }
                                    ribbonColor = .orange
                                    outline = .orange
                                } else if let perUserLimit = gift.perUserLimit, component.peerId.namespace != Namespaces.Peer.CloudChannel {
                                    text = environment.strings.Gift_Options_Gift_Limited_Left(perUserLimit.remains)
                                } else {
                                    text = environment.strings.Gift_Options_Gift_Limited
                                }
                                ribbon = GiftItemComponent.Ribbon(
                                    text: text,
                                    color: ribbonColor
                                )
                            }
                            if !isSoldOut && gift.flags.contains(.requiresPremium) {
                                let text: String
                                if gift.flags.contains(.isAuction) {
                                    if let auctionStartDate = gift.auctionStartDate, currentTime < auctionStartDate {
                                        text = environment.strings.Gift_Options_Gift_Soon
                                    } else {
                                        text = environment.strings.Gift_Options_Gift_Auction
                                    }
                                } else if component.context.isPremium, let perUserLimit = gift.perUserLimit {
                                    text = environment.strings.Gift_Options_Gift_Premium_Left(perUserLimit.remains)
                                } else {
                                    text = environment.strings.Gift_Options_Gift_Premium
                                }
                                ribbon = GiftItemComponent.Ribbon(
                                    text: text,
                                    color: .orange
                                )
                                outline = .orange
                            }
                            
                            if gift.id == self.loadingGiftId {
                                isLoading = true
                            }
                        case let .unique(gift):
                            var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                            for attribute in gift.attributes {
                                if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                                    ribbonColor = .custom(outerColor, innerColor)
                                    break
                                }
                            }
                            ribbon = GiftItemComponent.Ribbon(
                                text: "#\(gift.number)",
                                font: .monospaced,
                                color: ribbonColor
                            )
                        }
                        
                        var lockedUntilDate: Int32?
                        let subject: GiftItemComponent.Subject
                        switch gift {
                        case let .generic(gift):
                            if gift.flags.contains(.isAuction) {
                                var action = environment.strings.Gift_Options_Gift_JoinAuction
                                if let auctionStartDate = gift.auctionStartDate, currentTime < auctionStartDate {
                                    action = environment.strings.Gift_Options_Gift_ViewAuction
                                } else if gift.availability?.remains == 0 {
                                    action = environment.strings.Gift_Options_Gift_ViewAuction
                                }
                                subject = .starGift(gift: gift, price: action)
                            } else if let availability = gift.availability, availability.remains == 0, availability.resale > 0, let minResaleStars = availability.minResaleStars {
                                let priceString = presentationStringsFormattedNumber(Int32(minResaleStars), environment.dateTimeFormat.groupingSeparator)
                                if let resaleConfiguration = self.resaleConfiguration, minResaleStars == resaleConfiguration.starGiftResaleMaxStarsAmount || availability.resale == 1 {
                                    subject = .starGift(gift: gift, price: "# \(priceString)")
                                } else {
                                    subject = .starGift(gift: gift, price: "# \(priceString)+")
                                }
                            } else {
                                subject = .starGift(gift: gift, price: "# \(presentationStringsFormattedNumber(Int32(gift.price), environment.dateTimeFormat.groupingSeparator))")
                            }
                            lockedUntilDate = gift.lockedUntilDate
                        case let .unique(gift):
                            subject = .uniqueGift(gift: gift, price: nil)
                        }
                        
                        let _ = visibleItem.update(
                            transition: itemTransition,
                            component: AnyComponent(
                                PlainButtonComponent(
                                    content: AnyComponent(
                                        GiftItemComponent(
                                            context: component.context,
                                            style: .glass,
                                            theme: theme,
                                            strings: environment.strings,
                                            peer: nil,
                                            subject: subject,
                                            ribbon: ribbon,
                                            outline: outline,
                                            isLoading: isLoading,
                                            isSoldOut: isSoldOut,
                                            isDateLocked: lockedUntilDate != nil
                                        )
                                    ),
                                    effectAlignment: .center,
                                    action: { [weak self] in
                                        guard let self else {
                                            return
                                        }
                                        self.openGift(gift: gift)
                                    },
                                    animateAlpha: false
                                )
                            ),
                            environment: {},
                            containerSize: starsOptionSize
                        )
                        if let itemView = visibleItem.view {
                            if itemView.superview == nil {
                                self.scrollView.addSubview(itemView)
                                if !transition.animation.isImmediate {
                                    transition.animateAlpha(view: itemView, from: 0.0, to: 1.0)
                                    transition.animateScale(view: itemView, from: 0.01, to: 1.0)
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
                for (id, item) in self.starsItems {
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
                    self.starsItems.removeValue(forKey: id)
                }
            }
            
            var topPanelHeight = environment.navigationHeight
            let tabSelectorThreshold = self.tabSelectorOrigin - 8.0
            if contentOffset > tabSelectorThreshold - environment.navigationHeight {
                topPanelHeight += 39.0
            }
            
            
            let edgeEffectHeight: CGFloat = 88.0
            let topEdgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: availableWidth, height: edgeEffectHeight))
            transition.setFrame(view: self.topEdgeEffectView, frame: topEdgeEffectFrame)
            self.topEdgeEffectView.update(content: theme.list.blocksBackgroundColor, blur: true, alpha: 1.0, rect: topEdgeEffectFrame, edge: .top, edgeSize: topEdgeEffectFrame.height, transition: transition)
            if self.topEdgeEffectView.superview == nil {
                if let headerView = self.header.view {
                    self.insertSubview(self.topEdgeEffectView, aboveSubview: headerView)
                }
                if self.isInAttachmentMenu {
                    self.addSubview(self.bottomEdgeEffectView)
                }
            }
            
            let bottomEdgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: self.bounds.height - edgeEffectHeight - environment.additionalInsets.bottom), size: CGSize(width: availableWidth, height: edgeEffectHeight))
            transition.setFrame(view: self.bottomEdgeEffectView, frame: bottomEdgeEffectFrame)
            self.bottomEdgeEffectView.update(content: theme.list.blocksBackgroundColor, blur: true, alpha: 1.0, rect: bottomEdgeEffectFrame, edge: .bottom, edgeSize: bottomEdgeEffectFrame.height, transition: transition)
                        
            let bottomContentOffset = max(0.0, self.scrollView.contentSize.height - self.scrollView.contentOffset.y - self.scrollView.frame.height)
            if interactive, bottomContentOffset < 320.0, case .transfer = self.starsFilter {
                self.state?.starGiftsContext.loadMore()
            }
        }
        
        func transferGift(_ transferGift: StarGift.UniqueGift) {
            guard let component = self.component, let environment = self.environment, let peer = self.state?.peer, let controller = environment.controller() as? GiftOptionsScreen else {
                return
            }
            
            guard let gift = self.state?.transferStarGifts?.first(where: { gift in
                if case let .unique(gift) = gift.gift, gift.slug == transferGift.slug {
                    return true
                } else {
                    return false
                }
            }), let reference = gift.reference else {
                return
            }
            
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            if let canTransferDate = gift.canTransferDate, currentTime < canTransferDate {
                let dateString = stringForFullDate(timestamp: canTransferDate, strings: environment.strings, dateTimeFormat: environment.dateTimeFormat)
                let alertController = textAlertController(
                    context: component.context,
                    title: environment.strings.Gift_Transfer_Unavailable_Title,
                    text: environment.strings.Gift_Transfer_Unavailable_Text(dateString).string,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: environment.strings.Common_OK, action: {})
                    ],
                    parseMarkdown: true
                )
                controller.present(alertController, in: .window(.root))
                return
            }
            
            let mainController: ViewController
            if let parentController = controller.parentController() {
                mainController = parentController
            } else {
                mainController = controller
            }
            
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            
            var dismissAlertImpl: (() -> Void)?
            let alertController = giftTransferAlertController(
                context: context,
                gift: transferGift,
                peer: peer,
                transferStars: gift.transferStars ?? 0,
                navigationController: mainController.navigationController as? NavigationController,
                commit: { [weak self, weak mainController] in
                    let proceed: (Bool) -> Void = { waitForTopUp in
                        var errorImpl: ((TransferStarGiftError) -> Void)?
                        var completedImpl: (() -> Void)?
                        
                        if waitForTopUp, let starsContext = context.starsContext {
                            let _ = (starsContext.onUpdate
                            |> deliverOnMainQueue).start(next: {
                                let _ = (context.engine.payments.transferStarGift(prepaid: gift.transferStars == 0, reference: reference, peerId: peer.id)
                                |> deliverOnMainQueue).start(error: { error in
                                    errorImpl?(error)
                                }, completed: {
                                    completedImpl?()
                                })
                            })
                        } else {
                            let _ = (context.engine.payments.transferStarGift(prepaid: gift.transferStars == 0, reference: reference, peerId: peer.id)
                            |> deliverOnMainQueue).start(error: { error in
                                errorImpl?(error)
                            }, completed: {
                                completedImpl?()
                            })
                        }
                        
                        guard let controller = mainController, let navigationController = controller.navigationController as? NavigationController else {
                            return
                        }
                        
                        errorImpl = { [weak navigationController] error in
                            guard let navigationController else {
                                return
                            }
                            dismissAlertImpl?()
                            
                            var errorText: String?
                            switch error {
                            case .disallowedStarGift:
                                errorText = presentationData.strings.Gift_Send_ErrorDisallowed(peer.compactDisplayTitle).string
                            default:
                                errorText = presentationData.strings.Gift_Send_ErrorUnknown
                            }
                            
                            if let errorText = errorText {
                                let alertController = textAlertController(context: context, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})], parseMarkdown: true)
                                if let lastController = navigationController.viewControllers.last as? ViewController {
                                    lastController.present(alertController, in: .window(.root))
                                }
                            }
                        }
                        
                        completedImpl = {
                            dismissAlertImpl?()
                            
                            if peer.id.namespace == Namespaces.Peer.CloudChannel {
                                // The stack edit. When the channel's profile (its Gifts) is appended, it waits for the
                                // profile: the stack is read again then (the edit filters it by type, as before), and nothing
                                // happens if the gift screen is gone. The screen may sit in a container, so its being alive
                                // is the test, not its place in the stack.
                                func editStack(profileController: ViewController?) {
                                    var controllers = navigationController.viewControllers
                                    controllers = controllers.filter { !($0 is GiftSetupScreen) && !($0 is GiftOptionsScreenProtocol) }
                                    if let profileController {
                                        controllers.append(profileController)
                                    }
                                    navigationController.setViewControllers(controllers, animated: true)
                                    if let completion = component.completion {
                                        completion()
                                    }
                                }
                                var foundController = false
                                for controller in navigationController.viewControllers.reversed() {
                                    if let controller = controller as? PeerInfoScreen, controller.peerId == component.peerId {
                                        foundController = true
                                        break
                                    }
                                }
                                if foundController {
                                    editStack(profileController: nil)
                                } else {
                                    Task { @MainActor in
                                        let profileController = await context.sharedContext.makePeerInfoController(
                                            context: context,
                                            updatedPresentationData: nil,
                                            peer: peer,
                                            mode: .gifts,
                                            avatarInitiallyExpanded: false,
                                            fromChat: false,
                                            requestsContext: nil
                                        )
                                        guard mainController != nil else {
                                            return
                                        }
                                        editStack(profileController: profileController)
                                    }
                                }
                            } else {
                                let navigateToChat = {
                                    var controllers = navigationController.viewControllers
                                    controllers = controllers.filter { !($0 is GiftSetupScreen) && !($0 is GiftOptionsScreenProtocol) && !($0 is PeerInfoScreen) && !($0 is ContactSelectionController) }
                                    var foundController = false
                                    for controller in controllers.reversed() {
                                        if let chatController = controller as? ChatController, case .peer(id: component.peerId) = chatController.chatLocation {
                                            chatController.hintPlayNextOutgoingGift()
                                            foundController = true
                                            break
                                        }
                                    }
                                    if !foundController {
                                        let chatController = component.context.sharedContext.makeChatController(context: component.context, chatLocation: .peer(id: component.peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                                        chatController.hintPlayNextOutgoingGift()
                                        controllers.append(chatController)
                                    }
                                    navigationController.setViewControllers(controllers, animated: true)
                                    if let completion = component.completion {
                                        completion()
                                    }
                                }
                                if peer.id.namespace == Namespaces.Peer.CloudUser {
                                    let _ = (ApplicationSpecificNotice.incrementDismissedBirthdayPremiumGiftTip(accountManager: component.context.sharedContext.accountManager, peerId: component.peerId, timestamp: Int32(Date().timeIntervalSince1970))
                                    |> deliverOnMainQueue).startStandalone(completed: navigateToChat)
                                } else {
                                    navigateToChat()
                                }
                            }
                        }
                    }
                    
                    if let self, let transferStars = gift.transferStars, transferStars > 0, let starsContext = context.starsContext, let starsState = self.starsState {
                        if starsState.balance < StarsAmount(value: transferStars, nanos: 0) {
                            let _ = (self.optionsPromise.get()
                            |> filter { $0 != nil }
                            |> take(1)
                            |> deliverOnMainQueue).startStandalone(next: { [weak mainController] options in
                                let purchaseController = context.sharedContext.makeStarsPurchaseScreen(
                                    context: context,
                                    starsContext: starsContext,
                                    options: options ?? [],
                                    purpose: .transferStarGift(requiredStars: transferStars),
                                    targetPeerId: nil,
                                    customTheme: nil,
                                    completion: { stars in
                                        starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                                        proceed(true)
                                    }
                                )
                                mainController?.push(purchaseController)
                            })
                        } else {
                            proceed(false)
                        }
                    } else {
                        proceed(false)
                    }
                }
            )
            controller.present(alertController, in: .current)
            
            dismissAlertImpl = { [weak alertController] in
                alertController?.dismiss()
            }
        }
        
        func update(component: GiftOptionsScreenComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            
            let environment = environment[EnvironmentType.self].value
            let controller = environment.controller
            let themeUpdated = self.environment?.theme !== environment.theme
            self.environment = environment
            self.state = state
            
            let previousStarsFilter = self.appliedStarsFilter
            self.appliedStarsFilter = self.starsFilter
            
            if self.component == nil {
                self.starsStateDisposable = (component.starsContext.state
                |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard let self else {
                        return
                    }
                    self.starsState = state
                    if !self.isUpdating {
                        self.state?.updated()
                    }
                })
                
                if let state = component.starsContext.currentState, state.balance < StarsAmount(value: 100, nanos: 0) {
                    self.optionsPromise.set(component.context.engine.payments.starsTopUpOptions()
                    |> map(Optional.init))
                }
                
                self.resaleConfiguration = StarsSubscriptionConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
                if component.opensCollectibles || component.collectiblesOnly {
                    self.starsFilter = .resale
                }
            }
            self.component = component
            
            let theme = self.isInAttachmentMenu ? environment.theme.withModalBlocksBackground() : environment.theme
            let strings = environment.strings
            
            if let disallowedGifts = self.state?.disallowedGifts, disallowedGifts == .All, let controller = controller(), !self.dismissed {
                if let navigationController = controller.navigationController as? NavigationController, let peer = state.peer {
                    Queue.mainQueue().after(0.3) {
                        let alertController = textAlertController(context: component.context, title: nil, text: strings.Gift_Send_GiftsDisallowed(peer.compactDisplayTitle).string, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})])
                        (navigationController.viewControllers.last as? ViewController)?.present(alertController, in: .window(.root))
                    }
                }
                controller.dismiss()
                self.dismissed = true
            }
            
            if !component.collectiblesOnly && (state.starGifts ?? []).isEmpty && !(state.transferStarGifts ?? []).isEmpty {
                self.starsFilter = .transfer
            }
            
            if themeUpdated {
                self.backgroundColor = theme.list.blocksBackgroundColor
            }
                        
            let textColor = theme.list.itemPrimaryTextColor
            let accentColor = theme.list.itemAccentColor
            
            let textFont = Font.regular(15.0)
            let boldTextFont = Font.semibold(15.0)
            
            let bottomContentInset: CGFloat = 24.0
            // iPhone Duo: one side's safe inset is the side strip; the right margin is its own and centered
            // content is centered in the band between the insets. With equal insets these are the old values.
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            let rightSideInset: CGFloat = 16.0 + environment.safeInsets.right
            let bandCenterX: CGFloat = environment.safeInsets.left + (availableSize.width - environment.safeInsets.left - environment.safeInsets.right) / 2.0
            let headerSideInset: CGFloat = 24.0 + environment.safeInsets.left
            // The header texts are centred on the band (`bandCenterX`), so they are also measured within it: beside
            // iPhone Duo's side strip a width of `W - 2 * headerSideInset` ran 18pt off the left edge. Equal insets
            // give the same width as before.
            let headerRightSideInset: CGFloat = 24.0 + environment.safeInsets.right
                        
            let premiumConfiguration = PremiumConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
            
            let isPremiumDisabled = premiumConfiguration.isPremiumDisabled || state.disallowedGifts?.contains(.premium) == true
            let isSelfGift = component.peerId == component.context.account.peerId
            let isChannelGift = component.peerId.namespace == Namespaces.Peer.CloudChannel
            // The header and layout without Premium: Premium unavailable, or only the Collectibles shown.
            let hidesPremium = isPremiumDisabled || component.collectiblesOnly
            
            var contentHeight: CGFloat = 0.0
            contentHeight += environment.navigationHeight - 56.0 + 188.0
                    
            let headerSize = self.header.update(
                transition: .immediate,
                component: AnyComponent(
                    GiftAvatarComponent(
                        context: component.context,
                        theme: theme,
                        peers: state.peer.flatMap { [$0] } ?? [],
                        isVisible: true,
                        hasIdleAnimations: true,
                        color: UIColor(rgb: 0xf9b004),
                        hasLargeParticles: true,
                        action: { [weak self] in
                            guard let self, let component = self.component, let controller = controller(), let navigationController = controller.navigationController as? NavigationController else {
                                return
                            }
                            guard component.peerId != component.context.account.peerId else {
                                return
                            }
                            let _ = (component.context.engine.data.get(
                                TelegramEngine.EngineData.Item.Peer.Peer(id: component.peerId)
                            )
                            |> deliverOnMainQueue).start(next: { peer in
                                guard let peer else {
                                    return
                                }
                                component.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, chatController: nil, context: component.context, chatLocation: .peer(peer), subject: nil, botStart: nil, updateTextInputState: nil, keepStack: .always, useExisting: true, purposefulAction: nil, scrollToEndIfExists: false, activateMessageSearch: nil, animated: true))
                            })
                        }
                    )
                ),
                environment: {},
                containerSize: CGSize(width: min(414.0, availableSize.width), height: 220.0)
            )
            if let headerView = self.header.view {
                if headerView.superview == nil {
                    self.addSubview(headerView)
                }
                transition.setBounds(view: headerView, bounds: CGRect(origin: .zero, size: headerSize))
            }
            
                        
//            let topPanelSize = self.topPanel.update(
//                transition: transition,
//                component: AnyComponent(BlurredBackgroundComponent(
//                    color: theme.rootController.navigationBar.blurredBackgroundColor
//                )),
//                environment: {},
//                containerSize: CGSize(width: availableSize.width, height: environment.navigationHeight)
//            )
//            
//            let topSeparatorSize = self.topSeparator.update(
//                transition: transition,
//                component: AnyComponent(Rectangle(
//                    color: theme.rootController.navigationBar.separatorColor
//                )),
//                environment: {},
//                containerSize: CGSize(width: availableSize.width, height: UIScreenPixel)
//            )
//            let topPanelFrame = CGRect(origin: .zero, size: CGSize(width: availableSize.width, height: topPanelSize.height))
//            let topSeparatorFrame = CGRect(origin: CGPoint(x: 0.0, y: topPanelSize.height), size: CGSize(width: topSeparatorSize.width, height: topSeparatorSize.height))
//            if let topPanelView = self.topPanel.view, let topSeparatorView = self.topSeparator.view {
//                if topPanelView.superview == nil {
//                    self.addSubview(topPanelView)
//                    self.addSubview(topSeparatorView)
//                }
//                transition.setFrame(view: topPanelView, frame: topPanelFrame)
//                transition.setFrame(view: topSeparatorView, frame: topSeparatorFrame)
//            }
            
            var isGlass = false
            if let controller = controller(), controller._hasGlassStyle {
                isGlass = true
            }
            
            let cancelButtonFrame: CGRect
            if isGlass {
                let barButtonSize = CGSize(width: 44.0, height: 44.0)
                let cancelButtonSize = self.cancelButton.update(
                    transition: transition,
                    component: AnyComponent(GlassBarButtonComponent(
                        size: barButtonSize,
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
                            controller()?.dismiss()
                        }
                    )),
                    environment: {},
                    containerSize: barButtonSize
                )
                // iPhone Duo: with a side strip the screen's own Close leaves the header row for the strip, centred where a
                // standard bar's back or close goes.
                if let sideColumnButtonFrame = environment.sideColumnNavigationButtonFrame {
                    cancelButtonFrame = CGRect(origin: CGPoint(x: floorToScreenPixels(sideColumnButtonFrame.midX - cancelButtonSize.width * 0.5), y: floorToScreenPixels(sideColumnButtonFrame.midY - cancelButtonSize.height * 0.5)), size: cancelButtonSize)
                } else {
                    cancelButtonFrame = CGRect(origin: CGPoint(x: environment.safeInsets.left + 16.0, y: 16.0), size: cancelButtonSize)
                }
            } else {
                let cancelButtonSize = self.cancelButton.update(
                    transition: transition,
                    component: AnyComponent(
                        PlainButtonComponent(
                            content: AnyComponent(
                                MultilineTextComponent(
                                    text: .plain(NSAttributedString(string: strings.Common_Cancel, font: Font.regular(17.0), textColor: theme.rootController.navigationBar.accentTextColor)),
                                    horizontalAlignment: .center
                                )
                            ),
                            effectAlignment: .center,
                            action: {
                                controller()?.dismiss()
                            },
                            animateScale: false
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width, height: 100.0)
                )
                cancelButtonFrame = CGRect(origin: CGPoint(x: environment.safeInsets.left + 16.0, y: environment.statusBarHeight + (environment.navigationHeight - environment.statusBarHeight) / 2.0 - cancelButtonSize.height / 2.0), size: cancelButtonSize)
            }
            
            if let view = self.cancelButton.view, view.superview == nil {
                self.addSubview(view)
            }
            let balanceTitleSize = self.balanceTitle.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(
                        string: strings.Stars_Purchase_Balance,
                        font: Font.regular(14.0),
                        textColor: theme.actionSheet.primaryTextColor
                    )),
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: availableSize
            )
            
            let formattedBalance = formatStarsAmountText(self.starsState?.balance ?? StarsAmount.zero, dateTimeFormat: environment.dateTimeFormat)
            let smallLabelFont = Font.regular(11.0)
            let labelFont = Font.semibold(14.0)
            let balanceText = tonAmountAttributedString(formattedBalance, integralFont: labelFont, fractionalFont: smallLabelFont, color: theme.actionSheet.primaryTextColor, decimalSeparator: environment.dateTimeFormat.decimalSeparator)
            
            var balanceInset: CGFloat = 16.0
            if let controller = controller(), controller._hasGlassStyle {
                balanceInset += 6.0
            }
            balanceInset += environment.navigationBarTrailingButtonsInset
            
            let balanceValueSize = self.balanceValue.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(balanceText),
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: availableSize
            )
            let balanceIconSize = self.balanceIcon.update(
                transition: .immediate,
                component: AnyComponent(BundleIconComponent(name: "Premium/Stars/StarSmall", tintColor: nil)),
                environment: {},
                containerSize: availableSize
            )
            
            if let balanceTitleView = self.balanceTitle.view, let balanceValueView = self.balanceValue.view, let balanceIconView = self.balanceIcon.view {
                if balanceTitleView.superview == nil {
                    self.addSubview(balanceTitleView)
                    self.addSubview(balanceValueView)
                    // The Stars glyph beside the amount; "Balance" and the number are read.
                    balanceIconView.accessibilityElementsHidden = true
                    self.addSubview(balanceIconView)
                }
                let navigationHeight = environment.navigationHeight - environment.statusBarHeight
                let topBalanceOriginY = environment.statusBarHeight + (navigationHeight - balanceTitleSize.height - balanceValueSize.height) / 2.0
                balanceTitleView.center = CGPoint(x: availableSize.width - balanceInset - environment.safeInsets.right - balanceTitleSize.width / 2.0, y: topBalanceOriginY + balanceTitleSize.height / 2.0)
                balanceTitleView.bounds = CGRect(origin: .zero, size: balanceTitleSize)
                balanceValueView.center = CGPoint(x: availableSize.width - balanceInset - environment.safeInsets.right - balanceValueSize.width / 2.0, y: topBalanceOriginY + balanceTitleSize.height + balanceValueSize.height / 2.0)
                balanceValueView.bounds = CGRect(origin: .zero, size: balanceValueSize)
                balanceIconView.center = CGPoint(x: availableSize.width - balanceInset - environment.safeInsets.right - balanceValueSize.width - balanceIconSize.width / 2.0 - 2.0, y: topBalanceOriginY + balanceTitleSize.height + balanceValueSize.height / 2.0 - UIScreenPixel)
                balanceIconView.bounds = CGRect(origin: .zero, size: balanceIconSize)
            }
            
            #if targetEnvironment(macCatalyst)
            let balanceWidth = max(balanceTitleSize.width, balanceIconSize.width + 2.0 + balanceValueSize.width)
            let balanceLeft = availableSize.width - environment.safeInsets.right - balanceInset - balanceWidth
            let cancelButtonX = max(environment.safeInsets.left, balanceLeft - 12.0 - cancelButtonFrame.width)
            let headerButtonFrame = CGRect(x: cancelButtonX, y: cancelButtonFrame.minY, width: cancelButtonFrame.width, height: cancelButtonFrame.height)
            #else
            let headerButtonFrame = cancelButtonFrame
            #endif
            if let view = self.cancelButton.view {
                transition.setFrame(view: view, frame: headerButtonFrame)
            }

            let premiumTitleString: String
            if isSelfGift {
                premiumTitleString = strings.Gift_Options_GiftSelf_Title
            } else if isChannelGift {
                premiumTitleString = strings.Gift_Options_GiftChannel_Title
            } else if hidesPremium {
                premiumTitleString = strings.Gift_Options_Gift_Title
            } else {
                premiumTitleString = strings.Gift_Options_Premium_Title
            }
            let premiumTitleSize = self.premiumTitle.update(
                transition: transition,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: premiumTitleString, font: Font.bold(28.0), textColor: theme.rootController.navigationBar.primaryTextColor)),
                    horizontalAlignment: .center
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset - headerRightSideInset, height: 100.0)
            )
            if let premiumTitleView = self.premiumTitle.view {
                if premiumTitleView.superview == nil {
                    // Read from the scroll view, in its place among the content.
                    premiumTitleView.accessibilityElementsHidden = true
                    self.addSubview(premiumTitleView)
                }
                transition.setBounds(view: premiumTitleView, bounds: CGRect(origin: .zero, size: premiumTitleSize))
            }
            
            if self.chevronImage == nil || self.chevronImage?.1 !== theme {
                self.chevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Settings/TextArrowRight"), color: accentColor)!, theme)
            }
            let markdownAttributes = MarkdownAttributes(body: MarkdownAttributeSet(font: textFont, textColor: textColor), bold: MarkdownAttributeSet(font: boldTextFont, textColor: textColor), link: MarkdownAttributeSet(font: textFont, textColor: accentColor), linkAttribute: { contents in
                return (TelegramTextAttributes.URL, contents)
            })
            let peerName = state.peer?.compactDisplayTitle ?? ""
            
            var premiumDescriptionRawString: String
            var isPremiumDescription = false
            if isSelfGift {
                // Only the Collectibles: their own text, as for a gift to someone else.
                premiumDescriptionRawString = component.collectiblesOnly ? strings.Gift_Options_Collectibles_Text : strings.Gift_Options_GiftSelf_Text
            } else if isChannelGift {
                premiumDescriptionRawString = strings.Gift_Options_GiftChannel_Text(peerName).string
            } else if hidesPremium {
                premiumDescriptionRawString = strings.Gift_Options_Gift_Text(peerName).string
            } else {
                premiumDescriptionRawString = strings.Gift_Options_Premium_Text(peerName).string
                isPremiumDescription = true
            }
            if !isPremiumDescription && self.starsFilter == .resale && component.peerId != component.context.account.peerId {
                premiumDescriptionRawString = strings.Gift_Options_Collectibles_Text
            }
            
            let premiumDescriptionString = parseMarkdownIntoAttributedString(premiumDescriptionRawString, attributes: markdownAttributes).mutableCopy() as! NSMutableAttributedString
            if let range = premiumDescriptionString.string.range(of: ">"), let chevronImage = self.chevronImage?.0 {
                premiumDescriptionString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: premiumDescriptionString.string))
            }
            let premiumDescriptionSize = self.premiumDescription.update(
                transition: transition,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(premiumDescriptionString),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.2,
                    highlightColor: accentColor.withAlphaComponent(0.1),
                    highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                    highlightAction: { attributes in
                        if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                            return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                        } else {
                            return nil
                        }
                    },
                    tapAction: { [weak self] _, _ in
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        let introController: ViewController
                        if isPremiumDisabled {
                            introController = component.context.sharedContext.makeStarsIntroScreen(context: component.context)
                        } else {
                            introController = component.context.sharedContext.makePremiumIntroController(context: component.context, source: .settings, forceDark: false, dismissed: nil)
                            introController.navigationPresentation = .modal
                        }
                        if let controller = environment.controller() as? GiftOptionsScreen {
                            let mainController: ViewController
                            if let parentController = controller.parentController() {
                                mainController = parentController
                            } else {
                                mainController = controller
                            }
                            mainController.push(introController)
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset - headerRightSideInset, height: 1000.0)
            )
            let premiumDescriptionFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - premiumDescriptionSize.width / 2.0), y: contentHeight), size: premiumDescriptionSize)
            if let premiumDescriptionView = self.premiumDescription.view {
                if premiumDescriptionView.superview == nil {
                    self.scrollView.addSubview(premiumDescriptionView)
                }
                transition.setFrame(view: premiumDescriptionView, frame: premiumDescriptionFrame)
            }
            contentHeight += premiumDescriptionSize.height
            contentHeight += 11.0
            
            let optionSpacing: CGFloat = 10.0
            let optionWidth = (availableSize.width - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
            
            let showStarPrice = (self.starsState?.balance.value ?? 0) > 10
            
            var hasGenericGifts = false
            var hasTransferGifts = false
            if !(self.state?.starGifts ?? []).isEmpty {
                hasGenericGifts = true
            }
            if !(self.state?.transferStarGifts ?? []).isEmpty {
                hasTransferGifts = true
            }
            let hasAnyGifts = hasGenericGifts || hasTransferGifts
            
            if isSelfGift || isChannelGift || hidesPremium {
                if !self.premiumItems.isEmpty {
                    for (_, itemView) in self.premiumItems {
                        itemView.view?.removeFromSuperview()
                    }
                    self.premiumItems.removeAll()
                }
                
                contentHeight += 6.0
            } else {
                if let premiumProducts = state.premiumProducts {
                    var premiumOptionSize = CGSize(width: optionWidth, height: 178.0)
                    
                    var validIds: [AnyHashable] = []
                    var itemFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: premiumOptionSize)
                    
                    for product in premiumProducts {
                        if let _ = product.starsPrice {
                            premiumOptionSize.height = 178.0 + 23.0
                        }
                        
                        let itemId = AnyHashable(product.id)
                        validIds.append(itemId)
                        
                        var itemTransition = transition
                        let visibleItem: ComponentView<Empty>
                        if let current = self.premiumItems[itemId] {
                            visibleItem = current
                        } else {
                            visibleItem = ComponentView()
                            if !transition.animation.isImmediate {
                                itemTransition = .immediate
                            }
                            self.premiumItems[itemId] = visibleItem
                        }
                        
                        let title: String
                        switch product.months {
                        case 6:
                            title = strings.Gift_Options_Premium_Months(6)
                        case 12:
                            title = strings.Gift_Options_Premium_Years(1)
                        default:
                            title = strings.Gift_Options_Premium_Months(3)
                        }
                        
                        var label: String?
                        if showStarPrice {
                            if let starsPrice = product.starsPrice {
                                label = strings.Gift_Options_Premium_OrStars("**#\(presentationStringsFormattedNumber(Int32(starsPrice), environment.dateTimeFormat.groupingSeparator))**").string
                            }
                        }
                        
                        let giftItemComponent = GiftItemComponent(
                            context: component.context,
                            style: .glass,
                            theme: theme,
                            strings: environment.strings,
                            peer: nil,
                            subject: .premium(months: product.months, price: product.price),
                            title: title,
                            subtitle: strings.Gift_Options_Premium_Premium,
                            label: label,
                            ribbon: product.discount.flatMap {
                                GiftItemComponent.Ribbon(
                                    text:  "-\($0)%",
                                    color: .purple
                                )
                            },
                            isLoading: false,
                            showsLastAnimationFrame: true
                        )
                        
                        let _ = visibleItem.update(
                            transition: itemTransition,
                            component: AnyComponent(
                                PlainButtonComponent(
                                    content: AnyComponent(
                                        giftItemComponent
                                    ),
                                    effectAlignment: .center,
                                    action: { [weak self] in
                                        if let self, let component = self.component {
                                            if let controller = controller() as? GiftOptionsScreen {
                                                let mainController: ViewController
                                                if let parentController = controller.parentController() {
                                                    mainController = parentController
                                                } else {
                                                    mainController = controller
                                                }
                                                let giftController = GiftSetupScreen(
                                                    context: component.context,
                                                    peerId: component.peerId,
                                                    subject: .premium(product),
                                                    completion: component.completion
                                                )
                                                mainController.push(giftController)
                                            }
                                        }
                                    },
                                    animateAlpha: false
                                )
                            ),
                            environment: {},
                            containerSize: premiumOptionSize
                        )
                        if let itemView = visibleItem.view {
                            if itemView.superview == nil {
                                self.scrollView.addSubview(itemView)
                                if !transition.animation.isImmediate {
                                    transition.animateAlpha(view: itemView, from: 0.0, to: 1.0)
                                }
                            }
                            itemTransition.setFrame(view: itemView, frame: itemFrame)
                        }
                        itemFrame.origin.x += itemFrame.width + optionSpacing
                        if itemFrame.maxX > availableSize.width {
                            itemFrame.origin.x = sideInset
                            itemFrame.origin.y += premiumOptionSize.height + optionSpacing
                        }
                    }
                    
                    var removeIds: [AnyHashable] = []
                    for (id, item) in self.premiumItems {
                        if !validIds.contains(id) {
                            removeIds.append(id)
                            if let itemView = item.view {
                                if !transition.animation.isImmediate {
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
                        self.premiumItems.removeValue(forKey: id)
                    }
                    
                    contentHeight += ceil(CGFloat(premiumProducts.count) / 3.0) * premiumOptionSize.height
                    contentHeight += 66.0
                }
                                
                if hasAnyGifts {
                    let starsTitleSize = self.starsTitle.update(
                        transition: transition,
                        component: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: strings.Gift_Options_Gift_Title, font: Font.bold(28.0), textColor: theme.rootController.navigationBar.primaryTextColor)),
                            horizontalAlignment: .center
                        )),
                        environment: {},
                        containerSize: CGSize(width: availableSize.width - headerSideInset - headerRightSideInset, height: 100.0)
                    )
                    if let starsTitleView = self.starsTitle.view {
                        if starsTitleView.superview == nil {
                            // Read from the scroll view, in its place among the content.
                            starsTitleView.accessibilityElementsHidden = true
                            self.addSubview(starsTitleView)
                        }
                        transition.setBounds(view: starsTitleView, bounds: CGRect(origin: .zero, size: starsTitleSize))
                    }
                    
                    var starsDescriptionRawString = strings.Gift_Options_Gift_Text(peerName).string
                    if self.starsFilter == .resale {
                        starsDescriptionRawString = strings.Gift_Options_Collectibles_Text
                    }
                    let starsDescriptionString = parseMarkdownIntoAttributedString(starsDescriptionRawString, attributes: markdownAttributes).mutableCopy() as! NSMutableAttributedString
                    if let range = starsDescriptionString.string.range(of: ">"), let chevronImage = self.chevronImage?.0 {
                        starsDescriptionString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: starsDescriptionString.string))
                    }
                    
                    var descriptionTransition = transition
                    if previousStarsFilter != self.appliedStarsFilter, let starsDescriptionView = self.starsDescription.view {
                        descriptionTransition = .immediate
                        if let snapshotView = starsDescriptionView.snapshotView(afterScreenUpdates: false) {
                            snapshotView.frame = starsDescriptionView.frame
                            self.scrollView.addSubview(snapshotView)
                            snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                                snapshotView.removeFromSuperview()
                            })
                            starsDescriptionView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                        }
                    }
                    
                    let starsDescriptionSize = self.starsDescription.update(
                        transition: descriptionTransition,
                        component: AnyComponent(BalancedTextComponent(
                            text: .plain(starsDescriptionString),
                            horizontalAlignment: .center,
                            maximumNumberOfLines: 0,
                            lineSpacing: 0.2,
                            highlightColor: accentColor.withAlphaComponent(0.1),
                            highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                            highlightAction: { attributes in
                                if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                    return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                                } else {
                                    return nil
                                }
                            },
                            tapAction: { [weak self] _, _ in
                                guard let self, let component = self.component, let environment = self.environment else {
                                    return
                                }
                                let introController = component.context.sharedContext.makeStarsIntroScreen(context: component.context)
                                if let controller = environment.controller() as? GiftOptionsScreen {
                                    let mainController: ViewController
                                    if let parentController = controller.parentController() {
                                        mainController = parentController
                                    } else {
                                        mainController = controller
                                    }
                                    mainController.push(introController)
                                }
                            }
                        )),
                        environment: {},
                        containerSize: CGSize(width: availableSize.width - headerSideInset - headerRightSideInset, height: 1000.0)
                    )
                    let starsDescriptionFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - starsDescriptionSize.width / 2.0), y: contentHeight), size: starsDescriptionSize)
                    if let starsDescriptionView = self.starsDescription.view {
                        if starsDescriptionView.superview == nil {
                            self.scrollView.addSubview(starsDescriptionView)
                        }
                        descriptionTransition.setFrame(view: starsDescriptionView, frame: starsDescriptionFrame)
                    }
                    contentHeight += starsDescriptionSize.height
                    contentHeight += 16.0
                }
            }
            
            if hasGenericGifts && !component.collectiblesOnly {
                var tabSelectorItems: [TabSelectorComponent.Item] = []
                tabSelectorItems.append(TabSelectorComponent.Item(
                    id: AnyHashable(StarsFilter.all.rawValue),
                    title: strings.Gift_Options_Gift_Filter_AllGifts
                ))
                
                if hasTransferGifts {
                    tabSelectorItems.append(TabSelectorComponent.Item(
                        id: AnyHashable(StarsFilter.transfer.rawValue),
                        title: strings.Gift_Options_Gift_Filter_MyGifts
                    ))
                }
                
                var hasResale = false
                var starsAmountsSet = Set<Int64>()
                if let starGifts = self.state?.starGifts {
                    for gift in starGifts {
                        if case let .generic(gift) = gift {
                            starsAmountsSet.insert(gift.price)
                            if let availability = gift.availability {
                                if availability.remains == 0 && availability.resale > 0 {
                                    hasResale = true
                                }
                            }
                        }
                    }
                }
                
                if hasResale {
                    tabSelectorItems.append(TabSelectorComponent.Item(
                        id: AnyHashable(StarsFilter.resale.rawValue),
                        title: strings.Gift_Options_Gift_Filter_Collectibles
                    ))
                }
                
                let tabSelectorSize = self.tabSelector.update(
                    transition: transition,
                    component: AnyComponent(TabSelectorComponent(
                        context: component.context,
                        colors: TabSelectorComponent.Colors(
                            foreground: theme.list.itemSecondaryTextColor,
                            selection: theme.list.itemSecondaryTextColor.withMultipliedAlpha(0.15),
                            simple: true
                        ),
                        theme: theme,
                        items: tabSelectorItems,
                        selectedId: AnyHashable(self.starsFilter.rawValue),
                        setSelectedId: { [weak self] id in
                            guard let self, let idValue = id.base as? Int64 else {
                                return
                            }
                            let starsFilter = StarsFilter(rawValue: idValue)
                            if self.starsFilter != starsFilter {
                                if self.scrollView.contentOffset.y > self.tabSelectorOrigin - 56.0 {
                                    self.scrollView.setContentOffset(CGPoint(x: 0.0, y: self.tabSelectorOrigin - 56.0), animated: true)
                                }
                                
                                self.switchingFilter = true
                                self.starsFilter = starsFilter
                                self.state?.updated(transition: .easeInOut(duration: 0.25))
                                Queue.mainQueue().after(0.1, {
                                    self.switchingFilter = false
                                })
                            }
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - 10.0 * 2.0, height: 50.0)
                )
                self.tabSelectorOrigin = contentHeight
                if let tabSelectorView = self.tabSelector.view {
                    if tabSelectorView.superview == nil {
                        self.scrollView.addSubview(tabSelectorView)
                    }
                    transition.setFrame(view: tabSelectorView, frame: CGRect(origin: CGPoint(x: floor(bandCenterX - tabSelectorSize.width / 2.0), y: contentHeight), size: tabSelectorSize))
                }
                contentHeight += tabSelectorSize.height
                contentHeight += 19.0
            }
            
            if let starGifts = self.effectiveStarGifts {
                self.starsItemsOrigin = contentHeight

                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                let optionSpacing: CGFloat = 10.0
                contentHeight += ceil(CGFloat(starGifts.count) / 3.0) * (starsOptionSize.height + optionSpacing)
                contentHeight += -optionSpacing + 66.0
            }
            
            contentHeight += bottomContentInset
            contentHeight += environment.safeInsets.bottom
            
            let previousBounds = self.scrollView.bounds
            
            let contentSize = CGSize(width: availableSize.width, height: contentHeight)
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
            let scrollInsets = UIEdgeInsets(top: environment.navigationHeight, left: 0.0, bottom: 0.0, right: 0.0)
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
            
            self.topOverscrollLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: -3000.0), size: CGSize(width: availableSize.width, height: 3000.0))
            
            self.updateScrolling(transition: transition)
            
            return availableSize
        }
    }
    
    func makeView() -> View {
        return View()
    }
    
    final class State: ComponentState {
        private let context: AccountContext
        private var disposable: Disposable?
        private var updateDisposable: Disposable?
        
        fileprivate var peer: EnginePeer?
        fileprivate var disallowedGifts: TelegramDisallowedGifts?
        fileprivate var premiumProducts: [PremiumGiftProduct]?
        fileprivate var starGifts: [StarGift]?
        fileprivate var starGiftsVersion: Int = 0
        
        fileprivate let starGiftsContext: ProfileGiftsContext
        fileprivate var transferStarGifts: [ProfileGiftsContext.State.StarGift]?
        
        init(
            context: AccountContext,
            peerId: EnginePeer.Id,
            premiumOptions: [CachedPremiumGiftOption]
        ) {
            self.context = context
            
            self.starGiftsContext = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, filter: [.unique, .displayed, .hidden])
            
            super.init()
            
            let availableProducts: Signal<[InAppPurchaseManager.Product], NoError>
            if let inAppPurchaseManager = context.inAppPurchaseManager {
                availableProducts = inAppPurchaseManager.availableProducts
            } else {
                availableProducts = .single([])
            }
                        
            self.disposable = combineLatest(
                queue: Queue.mainQueue(),
                context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer.init(id: peerId)
                ),
                context.engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Peer.DisallowedGifts(id: peerId)
                ),
                availableProducts,
                context.engine.payments.cachedStarGifts(),
                self.starGiftsContext.state
            ).start(next: { [weak self] peer, disallowedGifts, availableProducts, starGifts, profileGiftsState in
                guard let self else {
                    return
                }
                
                if disallowedGifts == nil && self.peer == nil, case .user = peer {
                    let _ = context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId).startStandalone()
                }
                
                self.peer = peer
                if peerId == context.account.peerId {
                    self.disallowedGifts = []
                } else {
                    self.disallowedGifts = disallowedGifts ?? []
                }
                if peerId != context.account.peerId {
                    if availableProducts.isEmpty {
                        var premiumProducts: [PremiumGiftProduct] = []
                        for option in premiumOptions {
                            if option.currency == "XTR" {
                                continue
                            }
                            let starsGiftOption = premiumOptions.first(where: { $0.currency == "XTR" && $0.months == option.months })
                            premiumProducts.append(
                                PremiumGiftProduct(
                                    giftOption: CachedPremiumGiftOption(
                                        months: option.months,
                                        currency: option.currency,
                                        amount: option.amount,
                                        botUrl: "",
                                        storeProductId: option.storeProductId
                                    ),
                                    starsGiftOption: starsGiftOption,
                                    storeProduct: nil,
                                    discount: nil
                                )
                            )
                        }
                        self.premiumProducts = premiumProducts.sorted(by: { $0.months < $1.months })
                    } else {
                        let shortestOptionPrice: (Int64, NSDecimalNumber)
                        if let product = availableProducts.first(where: { $0.id.hasSuffix(".monthly") }) {
                            shortestOptionPrice = (Int64(Float(product.priceCurrencyAndAmount.amount)), product.priceValue)
                        } else {
                            shortestOptionPrice = (1, NSDecimalNumber(decimal: 1))
                        }
                        
                        var premiumProducts: [PremiumGiftProduct] = []
                        for option in premiumOptions {
                            if let product = availableProducts.first(where: { $0.id == option.storeProductId }), !product.isSubscription {
                                let fraction = Float(product.priceCurrencyAndAmount.amount) / Float(option.months) / Float(shortestOptionPrice.0)
                                let discountValue = Int(round((1.0 - fraction) * 20.0) * 5.0)
                                let starsGiftOption = premiumOptions.first(where: { $0.currency == "XTR" && $0.months == option.months })
                                
                                premiumProducts.append(PremiumGiftProduct(
                                    giftOption: option,
                                    starsGiftOption: starsGiftOption,
                                    storeProduct: product,
                                    discount: discountValue > 0 ? discountValue : nil
                                ))
                            }
                        }
                        self.premiumProducts = premiumProducts.sorted(by: { $0.months < $1.months })
                    }
                    
                    if let disallowedGifts, disallowedGifts.contains(.unique) {
                    } else {
                        self.transferStarGifts = profileGiftsState.filteredGifts.compactMap { gift in
                            if case .unique = gift.gift {
                                return gift
                            } else {
                                return nil
                            }
                        }
                    }
                }
                
                var filteredStarGifts = starGifts
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    filteredStarGifts = filteredStarGifts?.filter { gift in
                        if case let .generic(gift) = gift, let availability = gift.availability, availability.resale == 0 {
                            return false
                        }
                        return true
                    }
                }
                if let disallowedGifts = self.disallowedGifts, !disallowedGifts.isEmpty {
                    filteredStarGifts = filteredStarGifts?.filter { gift in
                        if case let .generic(gift) = gift {
                            if disallowedGifts.contains(.unlimited) {
                                if gift.availability == nil {
                                    return false
                                }
                            }
                            if disallowedGifts.contains(.limited) {
                                if gift.availability != nil {
                                    if !disallowedGifts.contains(.unique) && gift.upgradeStars != nil {
                                        
                                    } else {
                                        return false
                                    }
                                }
                            }
                            if disallowedGifts.contains(.unique) && gift.availability?.remains == 0 {
                                return false
                            }
                        }
                        return true
                    }
                }
                
                if self.starGifts != filteredStarGifts {
                    self.starGiftsVersion += 1
                }
                self.starGifts = filteredStarGifts
                
                self.updated()
            })
            
            self.updateDisposable = self.context.engine.payments.keepStarGiftsUpdated().start()
        }
        
        deinit {
            self.disposable?.dispose()
            self.updateDisposable?.dispose()
        }
    }
    
    func makeState() -> State {
        return State(context: self.context, peerId: self.peerId, premiumOptions: self.premiumOptions)
    }
    
    func update(view: View, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

open class GiftOptionsScreen: ViewControllerComponentContainer, GiftOptionsScreenProtocol {
    private let context: AccountContext
    
    private let overNavigationContainer: UIView
    
    public var parentController: () -> ViewController? = {
        return nil
    }
    
    public init(
        context: AccountContext,
        starsContext: StarsContext,
        peerId: EnginePeer.Id,
        premiumOptions: [CachedPremiumGiftOption],
        hasBirthday: Bool,
        opensCollectibles: Bool = false,
        collectiblesOnly: Bool = false,
        completion: (() -> Void)? = nil
    ) {
        self.context = context
        
        self.overNavigationContainer = SparseContainerView()
        
        super.init(context: context, component: GiftOptionsScreenComponent(
            context: context,
            overNavigationContainer: self.overNavigationContainer,
            starsContext: starsContext,
            peerId: peerId,
            premiumOptions: premiumOptions,
            hasBirthday: hasBirthday,
            opensCollectibles: opensCollectibles,
            collectiblesOnly: collectiblesOnly,
            completion: completion
        ), navigationBarAppearance: .none, theme: .default, updatedPresentationData: nil)
        
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.context.sharedContext.currentPresentationData.with { $0 }.strings.Common_Back, style: .plain, target: nil, action: nil)
        
        
        self.scrollToTop = { [weak self] in
            guard let self, let componentView = self.node.hostView.componentView as? GiftOptionsScreenComponent.View else {
                return
            }
            componentView.scrollToTop()
        }
        
        if let navigationBar = self.navigationBar {
            navigationBar.customOverBackgroundContentView.insertSubview(self.overNavigationContainer, at: 0)
        }
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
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

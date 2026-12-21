import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import PresentationDataUtils
import ComponentFlow
import ViewControllerComponent
import SheetComponent
import MultilineTextComponent
import MultilineTextWithEntitiesComponent
import BundleIconComponent
import ButtonComponent
import Markdown
import BalancedTextComponent
import AvatarNode
import TextFormat
import TelegramStringFormatting
import StarsAvatarComponent
import EmojiTextAttachmentView
import EmojiStatusComponent
import UndoUI
import ConfettiEffect
import PlainButtonComponent
import CheckComponent
import TooltipUI
import LottieComponent
import ContextUI
import TelegramNotices
import PremiumLockButtonSubtitleComponent
import StarsBalanceOverlayComponent
import BalanceNeededScreen
import GiftItemComponent
import GiftAnimationComponent
import ChatThemeScreen
import ProfileLevelRatingBarComponent
import AnimatedTextComponent
import InfoParagraphComponent
import ChatMessagePaymentAlertController
import TableComponent
import PeerTableCellComponent
import AvatarComponent
import GlassControls
import GlassBarButtonComponent
import GlassBackgroundComponent
import EdgeEffect
import TextSelectionNode
import Pasteboard
import Speak
import TranslateUI
import TelegramUIPreferences
import WalletContext
import StarsWithdrawalScreen
import WalletPeerSelectionScreen

private let giftViewTopOverscrollBackgroundHeight: CGFloat = 250.0

private final class SelectableGiftMessageTextComponent: Component {
    let context: AccountContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let text: NSAttributedString
    let selectionControlColor: UIColor
    let canCopy: Bool
    let controller: () -> ViewController?
    let performAction: (NSAttributedString, TextSelectionAction) -> Void

    init(
        context: AccountContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        text: NSAttributedString,
        selectionControlColor: UIColor,
        canCopy: Bool,
        controller: @escaping () -> ViewController?,
        performAction: @escaping (NSAttributedString, TextSelectionAction) -> Void
    ) {
        self.context = context
        self.theme = theme
        self.strings = strings
        self.text = text
        self.selectionControlColor = selectionControlColor
        self.canCopy = canCopy
        self.controller = controller
        self.performAction = performAction
    }

    static func ==(lhs: SelectableGiftMessageTextComponent, rhs: SelectableGiftMessageTextComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if !lhs.selectionControlColor.isEqual(rhs.selectionControlColor) {
            return false
        }
        if lhs.canCopy != rhs.canCopy {
            return false
        }
        return true
    }

    final class View: UIView {
        private let text = ComponentView<Empty>()
        private var textSelectionNode: TextSelectionNode?
        private weak var selectionTheme: PresentationTheme?
        private weak var selectionStrings: PresentationStrings?
        private var didRevealSpoilersForSelection = false
        private var component: SelectableGiftMessageTextComponent?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.clipsToBounds = false
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            if self.bounds.contains(point) {
                return true
            }
            if let textSelectionNode {
                let localPoint = self.convert(point, to: textSelectionNode.view)
                return textSelectionNode.view.hitTest(localPoint, with: event) != nil
            }
            return false
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let textSelectionNode {
                let localPoint = self.convert(point, to: textSelectionNode.view)
                if let result = textSelectionNode.view.hitTest(localPoint, with: event) {
                    return result
                }
            }
            return super.hitTest(point, with: event)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if self.window == nil {
                self.removeTextSelectionNode()
            }
        }

        private func restoreSpoilersRevealedForSelection() {
            guard self.didRevealSpoilersForSelection else {
                return
            }
            self.didRevealSpoilersForSelection = false
            if let textView = self.text.view as? MultilineTextWithEntitiesComponent.View {
                textView.textNode.dustNode?.update(revealed: false)
            }
        }

        private func removeTextSelectionNode() {
            guard let textSelectionNode = self.textSelectionNode else {
                return
            }
            self.textSelectionNode = nil
            textSelectionNode.cancelSelection()
            textSelectionNode.highlightAreaNode.view.removeFromSuperview()
            textSelectionNode.view.removeFromSuperview()
            self.restoreSpoilersRevealedForSelection()
        }

        private func ensureTextSelectionNode(textView: MultilineTextWithEntitiesComponent.View) {
            guard let component = self.component else {
                return
            }

            if self.selectionTheme !== component.theme || self.selectionStrings !== component.strings {
                self.removeTextSelectionNode()
            }
            self.selectionTheme = component.theme
            self.selectionStrings = component.strings

            let textSelectionNode: TextSelectionNode
            if let current = self.textSelectionNode {
                textSelectionNode = current
            } else {
                textSelectionNode = TextSelectionNode(
                    theme: TextSelectionTheme(selection: UIColor.white.withAlphaComponent(0.4), knob: component.selectionControlColor, isDark: true),
                    strings: component.strings,
                    textNodeOrView: .node(textView.textNode),
                    updateIsActive: { [weak self] value in
                        if !value {
                            self?.restoreSpoilersRevealedForSelection()
                        }
                    },
                    present: { [weak self] controller, arguments in
                        self?.component?.controller()?.presentInGlobalOverlay(controller, with: arguments)
                    },
                    rootView: { [weak self] in
                        return self?.component?.controller()?.displayNode.view
                    },
                    performAction: { [weak self] text, action in
                        self?.component?.performAction(text, action)
                    }
                )
                textSelectionNode.enableQuote = false
                textSelectionNode.updateRange = { [weak self, weak textView] selectionRange in
                    guard let self, !self.didRevealSpoilersForSelection, let textView, let selectionRange, let dustNode = textView.textNode.dustNode, !dustNode.isRevealed, let textLayout = textView.textNode.cachedLayout else {
                        return
                    }
                    for (spoilerRange, _) in textLayout.spoilers {
                        if let intersection = selectionRange.intersection(spoilerRange), intersection.length > 0 {
                            self.didRevealSpoilersForSelection = true
                            dustNode.update(revealed: true)
                            return
                        }
                    }
                }

                self.textSelectionNode = textSelectionNode
                self.insertSubview(textSelectionNode.highlightAreaNode.view, belowSubview: textView)
                self.addSubview(textSelectionNode.view)

                let tapRecognizer = TapLongTapOrDoubleTapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
                tapRecognizer.tapActionAtPoint = { _ in
                    return .waitForSingleTap
                }
                textSelectionNode.view.addGestureRecognizer(tapRecognizer)
            }

            textSelectionNode.enableCopy = component.canCopy
            textSelectionNode.enableSpeak = isSpeakSelectionEnabled()
            textSelectionNode.enableShare = component.canCopy
        }

        @objc private func tapGesture(_ recognizer: TapLongTapOrDoubleTapGestureRecognizer) {
            if self.textSelectionNode?.didRecognizeTap == true {
                return
            }
            guard case .ended = recognizer.state, let (gesture, location) = recognizer.lastRecognizedGestureAndLocation, case .tap = gesture, let textSelectionNode = self.textSelectionNode, let textView = self.text.view as? MultilineTextWithEntitiesComponent.View else {
                return
            }

            let textPoint = textSelectionNode.view.convert(location, to: textView.textNode.view)
            guard let (_, attributes) = textView.textNode.attributesAtPoint(textPoint), attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler)] != nil, let dustNode = textView.textNode.dustNode, !dustNode.isRevealed else {
                return
            }
            let dustPoint = textSelectionNode.view.convert(location, to: dustNode.view)
            dustNode.revealAtLocation(dustPoint)
        }

        func update(component: SelectableGiftMessageTextComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            if let previousComponent = self.component {
                if previousComponent.text != component.text || !previousComponent.selectionControlColor.isEqual(component.selectionControlColor) {
                    self.removeTextSelectionNode()
                }
            }
            self.component = component

            let textSize = self.text.update(
                transition: transition,
                component: AnyComponent(MultilineTextWithEntitiesComponent(
                    context: component.context,
                    animationCache: component.context.animationCache,
                    animationRenderer: component.context.animationRenderer,
                    placeholderColor: .white,
                    text: .plain(component.text),
                    horizontalAlignment: .left,
                    maximumNumberOfLines: 0,
                    handleSpoilers: true
                )),
                environment: {},
                containerSize: availableSize
            )

            if let textView = self.text.view as? MultilineTextWithEntitiesComponent.View {
                if textView.superview == nil {
                    self.addSubview(textView)
                }
                textView.frame = CGRect(origin: .zero, size: textSize)

                self.ensureTextSelectionNode(textView: textView)
                if let textSelectionNode = self.textSelectionNode {
                    let shouldUpdateLayout = textSelectionNode.frame.size != textSize
                    textSelectionNode.frame = CGRect(origin: .zero, size: textSize)
                    textSelectionNode.highlightAreaNode.frame = textSelectionNode.frame
                    if shouldUpdateLayout {
                        textSelectionNode.updateLayout()
                    }
                }
            }

            return textSize
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

private final class GiftViewLeftControlButtonComponent: CombinedComponent {
    typealias EnvironmentType = Empty

    let isBackButton: Bool
    let content: GlassControlPanelComponent

    init(isBackButton: Bool, content: GlassControlPanelComponent) {
        self.isBackButton = isBackButton
        self.content = content
    }

    static func ==(lhs: GiftViewLeftControlButtonComponent, rhs: GiftViewLeftControlButtonComponent) -> Bool {
        if lhs.isBackButton != rhs.isBackButton {
            return false
        }
        if lhs.content != rhs.content {
            return false
        }
        return true
    }

    static var body: Body {
        let closeButton = Child(GlassControlPanelComponent.self)
        let backButton = Child(GlassControlPanelComponent.self)

        return { context in
            let button = context.component.isBackButton ? backButton : closeButton
            let updatedButton = button.update(
                component: context.component.content,
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(updatedButton
                .position(CGPoint(x: updatedButton.size.width * 0.5, y: updatedButton.size.height * 0.5))
                .appear(.default(scale: true, alpha: true))
                .disappear(.default(scale: true, alpha: true))
            )
            return updatedButton.size
        }
    }
}

/// The Value row's percentage for a lot: d = round((V - P) / V * 100), the discount (positive) or overpayment
/// (negative) against the server's valuation V. V is `value_usd_amount` in the lot's currency: Grams at
/// `ton_usd_rate`, rounded to 0.01; Stars at `stars_usd_sell_rate_x1000` (the buying rate, not the withdrawal one),
/// rounded to a whole Star. P is the lot's price in that currency. Nil without a valuation or a rate.
private func giftValuePercentage(context: AccountContext, valueUsdAmount: Int64?, price: CurrencyAmount) -> Int? {
    guard let valueUsdAmount, valueUsdAmount > 0, price.amount.value > 0 else {
        return nil
    }
    let valueUsd = Double(valueUsdAmount) / 100.0
    let data = context.currentAppConfiguration.with { $0 }.data
    let value: Double
    let priceValue: Double
    switch price.currency {
    case .stars:
        // Cents per 1000 Stars.
        guard let rate = data?["stars_usd_sell_rate_x1000"] as? Double, rate > 0.0 else {
            return nil
        }
        let usdPerStar = rate / 1000.0 / 100.0
        value = (valueUsd / usdPerStar).rounded()
        priceValue = Double(price.amount.value)
    case .ton:
        guard let rate = data?["ton_usd_rate"] as? Double, rate > 0.0 else {
            return nil
        }
        value = (valueUsd / rate * 100.0).rounded() / 100.0
        priceValue = Double(price.amount.value) / 1_000_000_000.0
    }
    guard value > 0.0 else {
        return nil
    }
    return Int(((value - priceValue) / value * 100.0).rounded())
}

/// The valuation's change over the past week, in percent of the value a week ago. Nil without both values.
private func giftValueWeekChangePercentage(valueUsdAmount: Int64?, valueWeekAgoUsdAmount: Int64?) -> Int? {
    guard let valueUsdAmount, let valueWeekAgoUsdAmount, valueWeekAgoUsdAmount > 0 else {
        return nil
    }
    return Int((Double(valueUsdAmount - valueWeekAgoUsdAmount) / Double(valueWeekAgoUsdAmount) * 100.0).rounded())
}

private final class GiftViewSheetContent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    final class ExternalState {
        fileprivate var topOverscrollBackgroundColor: UIColor?
        fileprivate var topOverscrollBackgroundTransition: ComponentTransition = .immediate
        fileprivate var controlPanel: GlassControlPanelComponent?
        fileprivate var controlPanelTransition: ComponentTransition = .immediate
        fileprivate var leftControlButton: GiftViewLeftControlButtonComponent?
        fileprivate var button: ButtonComponent?
        fileprivate var buttonTransition: ComponentTransition = .immediate
        fileprivate var upgradeNextButton: PlainButtonComponent?
        fileprivate var upgradePriceButton: PlainButtonComponent?
        /// Under the main button: "Send as a Gift" in the Gift Market.
        fileprivate var secondaryButton: ButtonComponent?
    }
    
    let context: AccountContext
    let subject: GiftViewScreen.Subject
    let animateOut: ActionSlot<Action<()>>
    let getController: () -> ViewController?
    let externalState: ExternalState
    
    init(
        context: AccountContext,
        subject: GiftViewScreen.Subject,
        animateOut: ActionSlot<Action<()>>,
        getController: @escaping () -> ViewController?,
        externalState: ExternalState
    ) {
        self.context = context
        self.subject = subject
        self.animateOut = animateOut
        self.getController = getController
        self.externalState = externalState
    }
    
    static func ==(lhs: GiftViewSheetContent, rhs: GiftViewSheetContent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.subject != rhs.subject {
            return false
        }
        if lhs.externalState !== rhs.externalState {
            return false
        }
        return true
    }
    
    final class State: ComponentState {
        let controlButtonsTag = GenericComponentViewTag()
        let modelButtonTag = GenericComponentViewTag()
        let backdropButtonTag = GenericComponentViewTag()
        let symbolButtonTag = GenericComponentViewTag()
        let statusTag = GenericComponentViewTag()
        
        private let context: AccountContext
        private(set) var subject: GiftViewScreen.Subject
        var justUpgraded = false
        var revealedAttributes = Set<StarGift.UniqueGift.Attribute.AttributeType>()
        var revealedNumberDigits: Int = 0
        
        private let getController: () -> ViewController?
        
        private var disposable: Disposable?
        var initialized = false
        
        var recipientPeerIdPromise = ValuePromise<EnginePeer.Id?>(nil)
        var recipientPeerId: EnginePeer.Id? {
            didSet {
                self.recipientPeerIdPromise.set(self.recipientPeerId)
            }
        }
        
        var peerMap: [EnginePeer.Id: EnginePeer] = [:]
        var starGiftsMap: [Int64: StarGift.Gift] = [:]
        
        var cachedStarImage: (UIImage, PresentationTheme)?
        var cachedSmallStarImage: (UIImage, PresentationTheme)?
        var cachedSubtitleStarImage: (UIImage, PresentationTheme)?
        var cachedTonImage: (UIImage, PresentationTheme)?
        var cachedGiftMessageBackgroundImage: (UIColor, CGSize, UIImage)?
        var currentSpeechHolder: SpeechSynthesizerHolder?
        
        var cachedChevronImage: (UIImage, PresentationTheme)?
        var cachedSmallChevronImage: (UIImage, PresentationTheme)?
        var cachedHiddenImage: (UIImage, PresentationTheme)?
        
        var inProgress = false
        var canSkip = false
        
        var testUpgradeAnimation = !"".isEmpty
                
        var upgradeForm: BotPaymentForm?
        var upgradeFormDisposable: Disposable?
        var upgradeDisposable: Disposable?
        var scheduledUpgradeCommit = false
        
        let levelsDisposable = MetaDisposable()
        var nextGiftToUpgrade: ProfileGiftsContext.State.StarGift?
        
        var giftVariantsDisposable = MetaDisposable()
        
        var buyForm: BotPaymentForm?
        var buyFormDisposable: Disposable?
        var buyDisposable: Disposable?
        var resellTooEarlyTimestamp: Int32?
        
        var inWearPreview = false
        var pendingWear = false
        var pendingTakeOff = false
        
        var inUpgradePreview = false
        var scheduledUpgradePreview = false
        var upgradePreview: StarGiftUpgradePreview?
        let upgradePreviewDisposable = DisposableSet()
        var upgradePreviewTimer: SwiftSignalKit.Timer?
        
        var keepOriginalInfo = false
                
        private var starsTopUpOptionsDisposable: Disposable?
        private(set) var starsTopUpOptions: [StarsTopUpOption] = [] {
            didSet {
                self.starsTopUpOptionsPromise.set(self.starsTopUpOptions)
            }
        }
        private let starsTopUpOptionsPromise = ValuePromise<[StarsTopUpOption]?>(nil)
        
        private let animateOut: ActionSlot<Action<()>>
        
        init(
            context: AccountContext,
            subject: GiftViewScreen.Subject,
            animateOut: ActionSlot<Action<()>>,
            getController: @escaping () -> ViewController?
        ) {
            self.context = context
            self.subject = subject
            self.animateOut = animateOut
            self.getController = getController
            
            super.init()
            
            if let arguments = subject.arguments {
                if let upgradeStars = arguments.upgradeStars, upgradeStars > 0, !arguments.nameHidden && !arguments.upgradeSeparate {
                    self.keepOriginalInfo = true
                }
                
                var peerIds: [EnginePeer.Id] = [context.account.peerId]
                if let peerId = arguments.peerId {
                    peerIds.append(peerId)
                }
                if let fromPeerId = arguments.fromPeerId, !peerIds.contains(fromPeerId) {
                    peerIds.append(fromPeerId)
                }
                if let reference = arguments.reference, case let .peer(peerId, _) = reference, !peerIds.contains(peerId) {
                    peerIds.append(peerId)
                }
                if let messageGiftSenderPeerId = subject.messageGiftSenderPeerId, !peerIds.contains(messageGiftSenderPeerId) {
                    peerIds.append(messageGiftSenderPeerId)
                }
                if case let .message(message) = subject {
                    for media in message.media {
                        peerIds.append(contentsOf: media.peerIds)
                    }
                }
                
                if case let .unique(gift) = arguments.gift {
                    if let releasedBy = gift.releasedBy {
                        peerIds.append(releasedBy)
                    }
                    if case let .peerId(peerId) = gift.owner {
                        peerIds.append(peerId)
                    }
                    if let peerId = gift.hostPeerId {
                        peerIds.append(peerId)
                    }
                    for attribute in gift.attributes {
                        if case let .originalInfo(senderPeerId, recipientPeerId, _, _, _) = attribute {
                            if let senderPeerId {
                                peerIds.append(senderPeerId)
                            }
                            peerIds.append(recipientPeerId)
                            break
                        }
                    }
                    
                    var isOwn = false
                    var ownerPeerId: EnginePeer.Id?
                    if case let .peerId(peerId) = gift.owner {
                        ownerPeerId = peerId
                    }
                    if arguments.incoming || ownerPeerId == context.account.peerId {
                        isOwn = true
                    }
                    
                    // A Fragment on-chain lot has no resale invoice: it is bought through buyStarGiftOnchain. Neither has
                    // a gift that is not listed, whose amounts are empty rather than nil once decoded (as on an
                    // on-chain offer's card): the server answers STARGIFT_NOT_FOUND.
                    let isListed = arguments.resellAmounts?.contains(where: { $0.amount.value > 0 }) == true
                    if isListed, !isOwn, !gift.flags.contains(.isOnchainSale) {
                        self.buyFormDisposable = (context.engine.payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: context.account.peerId, ton: gift.resellForTonOnly, hideName: true, text: nil, entities: nil), themeParams: nil)
                        |> deliverOnMainQueue).start(next: { [weak self] paymentForm in
                            guard let self else {
                                return
                            }
                            self.buyForm = paymentForm
                            self.updated()
                        }, error: { [weak self] error in
                            guard let self else {
                                return
                            }
                            if case let .starGiftResellTooEarly(remaining) = error {
                                let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                                self.resellTooEarlyTimestamp = currentTime + remaining
                            }
                        })
                    }
                    
                    if self.testUpgradeAnimation {
                        if gift.giftId != 0 {
                            self.upgradePreviewDisposable.add((context.engine.payments.starGiftUpgradePreview(giftId: gift.giftId)
                            |> deliverOnMainQueue).start(next: { [weak self] upgradePreview in
                                guard let self, let upgradePreview else {
                                    return
                                }
                                self.upgradePreview = upgradePreview
                                
                                for attribute in upgradePreview.attributes {
                                    switch attribute {
                                    case let .model(_, file, _, _):
                                        self.upgradePreviewDisposable.add(freeMediaFileResourceInteractiveFetched(account: self.context.account, userLocation: .other, fileReference: .standalone(media: file), resource: file.resource).start())
                                    case let .pattern(_, file, _):
                                        self.upgradePreviewDisposable.add(freeMediaFileResourceInteractiveFetched(account: self.context.account, userLocation: .other, fileReference: .standalone(media: file), resource: file.resource).start())
                                    default:
                                        break
                                    }
                                }
                                
                                self.updated()
                            }))
                        }
                    }
                } else if case let .generic(gift) = arguments.gift {
                    if let releasedBy = gift.releasedBy {
                        peerIds.append(releasedBy)
                    }
                    if arguments.canUpgrade || arguments.upgradeStars != nil || arguments.prepaidUpgradeHash != nil {
                        self.upgradePreviewDisposable.add((context.engine.payments.starGiftUpgradePreview(giftId: gift.id)
                        |> deliverOnMainQueue).start(next: { [weak self] upgradePreview in
                            guard let self, let upgradePreview else {
                                return
                            }
                            self.upgradePreview = upgradePreview
                            
                            for attribute in upgradePreview.attributes {
                                switch attribute {
                                case let .model(_, file, _, _):
                                    self.upgradePreviewDisposable.add(freeMediaFileResourceInteractiveFetched(account: self.context.account, userLocation: .other, fileReference: .standalone(media: file), resource: file.resource).start())
                                case let .pattern(_, file, _):
                                    self.upgradePreviewDisposable.add(freeMediaFileResourceInteractiveFetched(account: self.context.account, userLocation: .other, fileReference: .standalone(media: file), resource: file.resource).start())
                                default:
                                    break
                                }
                            }

                            self.updated()
                            
                            if arguments.upgradeStars == nil {
                                let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                                if let _ = upgradePreview.nextPrices.first(where: { currentTime < $0.date }) {
                                    self.upgradePreviewTimer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
                                        self?.upgradePreviewTimerTick()
                                    }, queue: Queue.mainQueue())
                                    self.upgradePreviewTimer?.start()
                                    self.upgradePreviewTimerTick()
                                }
                            }
                            
                            if self.scheduledUpgradePreview {
                                self.inProgress = false
                                self.scheduledUpgradePreview = false
                                self.requestUpgradePreview()
                            }
                        }))
                        
                        self.fetchUpgradeForm()
                    }
                }
                
                let peerIdsSignal: Signal<[EnginePeer.Id], NoError>
                if case let .uniqueGift(_, recipientPeerIdValue) = subject, let recipientPeerIdValue {
                    self.recipientPeerId = recipientPeerIdValue
                    self.recipientPeerIdPromise.set(recipientPeerIdValue)
                    peerIdsSignal = self.recipientPeerIdPromise.get()
                    |> map { recipientPeerId in
                        var peerIds = peerIds
                        if let recipientPeerId {
                            peerIds.append(recipientPeerId)
                        }
                        return peerIds
                    }
                } else {
                    peerIdsSignal = .single(peerIds)
                }
                                
                self.disposable = combineLatest(queue: Queue.mainQueue(),
                    peerIdsSignal
                    |> distinctUntilChanged
                    |> mapToSignal { peerIds in
                        return context.engine.data.get(EngineDataMap(
                            peerIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.Peer in
                                return TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                            }
                        ))
                    },
                    .single(nil) |> then(context.engine.payments.cachedStarGifts())
                ).startStrict(next: { [weak self] peers, starGifts in
                    if let strongSelf = self {
                        var peersMap: [EnginePeer.Id: EnginePeer] = [:]
                        for (peerId, maybePeer) in peers {
                            if let peer = maybePeer {
                                peersMap[peerId] = peer
                            }
                        }
                        strongSelf.peerMap = peersMap

                        var starGiftsMap: [Int64: StarGift.Gift] = [:]
                        if let starGifts {
                            for gift in starGifts {
                                if case let .generic(gift) = gift {
                                    starGiftsMap[gift.id] = gift
                                }
                            }
                        }
                        strongSelf.starGiftsMap = starGiftsMap
                        
                        strongSelf.initialized = true
                        
                        strongSelf.updated(transition: .immediate)
                    }
                })
            }

            if case let .unique(gift) = subject.arguments?.gift, gift.resellForTonOnly {
                
            } else {
                self.starsTopUpOptionsDisposable = (context.engine.payments.starsTopUpOptions()
                |> deliverOnMainQueue).start(next: { [weak self] options in
                    guard let self else {
                        return
                    }
                    self.starsTopUpOptions = options
                })
            }
        }
        
        deinit {
            self.disposable?.dispose()
            self.upgradePreviewDisposable.dispose()
            self.upgradePreviewTimer?.invalidate()
            self.upgradeFormDisposable?.dispose()
            self.upgradeDisposable?.dispose()
            self.buyFormDisposable?.dispose()
            self.buyDisposable?.dispose()
            self.levelsDisposable.dispose()
            self.starsTopUpOptionsDisposable?.dispose()
            self.giftVariantsDisposable.dispose()
        }

        func openPeer(_ peer: EnginePeer, gifts: Bool = false, profile: Bool = false, dismiss: Bool = true) {
            guard let controller = self.getController() as? GiftViewScreen, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
                        
            controller.dismissAllTooltips()

            if profile,
               let currentController = navigationController.viewControllers.last(where: { $0 !== controller }),
               let currentProfile = currentController as? PeerInfoScreen,
               currentProfile.peerId == peer.id {
                self.dismiss(animated: true)
                return
            }
            
            let context = self.context
            let action = { [navigationController] in
                if gifts {
                    let profileGifts = ProfileGiftsContext(account: context.account, peerId: peer.id)
                    let _ = (profileGifts.state
                    |> filter { state in
                        if case .ready = state.dataState {
                            return true
                        }
                        return false
                    }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak navigationController] _ in
                        // The state isn't on the main actor. No source: the gift sheet was dismissed before this runs.
                        Task { @MainActor in
                            context.sharedContext.pushPeerInfoController(context: context, peer: peer, mode: peer.id == context.account.peerId ? .myProfileGifts : .gifts, push: { profileController in
                                navigationController?.pushViewController(profileController)
                            })
                        }
                        let _ = profileGifts
                    })
                } else if profile {
                    // The state isn't on the main actor. No source: the gift sheet was dismissed before this runs.
                    Task { @MainActor in
                        context.sharedContext.pushPeerInfoController(context: context, peer: peer, push: { profileController in
                            navigationController.pushViewController(profileController)
                        })
                    }
                } else {
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                        navigationController: navigationController,
                        chatController: nil,
                        context: context,
                        chatLocation: .peer(peer),
                        subject: nil,
                        botStart: nil,
                        updateTextInputState: nil,
                        keepStack: .always,
                        useExisting: true,
                        purposefulAction: nil,
                        scrollToEndIfExists: false,
                        activateMessageSearch: nil,
                        animated: true
                    ))
                }
            }
            
            if dismiss {
                self.dismiss(animated: true)
                Queue.mainQueue().after(0.4, {
                    action()
                })
            } else {
                action()
            }
        }
               
        /// Closes the sheet and pushes the Gift Market preselected by `parameters` (`tg://gifts`'s).
        func openMarket(parameters: [String: String]) {
            guard let controller = self.getController() as? GiftViewScreen, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            controller.dismissAllTooltips()
            let context = self.context
            self.dismiss(animated: true)
            Queue.mainQueue().after(0.4, { [weak navigationController] in
                navigationController?.pushViewController(context.sharedContext.makeGiftMarketController(context: context, linkParameters: parameters))
            })
        }
        
        func openAddress(_ address: String) {
            guard let controller = self.getController() as? GiftViewScreen, let navigationController = controller.navigationController as? NavigationController else  {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let configuration = GiftViewConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
            let url = configuration.explorerUrl + address
            
            Queue.mainQueue().after(0.3) {
                self.context.sharedContext.openExternalUrl(
                    context: self.context,
                    urlContext: .generic,
                    url: url,
                    forceExternal: false,
                    presentationData: presentationData,
                    navigationController: navigationController,
                    dismissInput: {}
                )
            }
            
            self.dismiss(animated: true)
        }
        
        func copyAddress(_ address: String) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            
            UIPasteboard.general.string = address
            controller.dismissAllTooltips()
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            controller.present(
                UndoOverlayController(
                    presentationData: presentationData,
                    content: .copy(text: presentationData.strings.Gift_View_CopiedAddress),
                    position: .bottom,
                    action: { _ in return true }
                ),
                in: .current
            )
            
            HapticFeedback().tap()
        }

        func performGiftMessageTextSelectionAction(text: NSAttributedString, action: TextSelectionAction, canCopy: Bool) {
            guard let controller = self.getController() else {
                return
            }

            switch action {
            case .copy:
                guard canCopy else {
                    return
                }
                storeAttributedTextInPasteboard(text)

                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                controller.present(
                    UndoOverlayController(
                        presentationData: presentationData,
                        content: .copy(text: presentationData.strings.Conversation_TextCopied),
                        position: .bottom,
                        action: { _ in return true }
                    ),
                    in: .current
                )
            case .share:
                guard canCopy else {
                    return
                }
                let shareController = self.context.sharedContext.makeShareScreen(
                    context: self.context,
                    params: ShareControllerParams(
                        subject: .text(text.string),
                        externalShare: true
                    )
                )
                controller.present(shareController, in: .window(.root))
            case .lookup:
                let lookupController = UIReferenceLibraryViewController(term: text.string)
                if let window = controller.view.window {
                    lookupController.popoverPresentationController?.sourceView = window
                    lookupController.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
                    window.rootViewController?.present(lookupController, animated: true)
                }
            case .speak:
                if let speechHolder = speakText(text: text.string) {
                    speechHolder.completion = { [weak self, weak speechHolder] in
                        guard let self else {
                            return
                        }
                        if self.currentSpeechHolder === speechHolder {
                            self.currentSpeechHolder = nil
                        }
                    }
                    self.currentSpeechHolder = speechHolder
                }
            case .translate:
                let _ = (self.context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
                |> take(1)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] sharedData in
                    guard let self else {
                        return
                    }

                    let translationSettings: TranslationSettings
                    if let current = sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) {
                        translationSettings = current
                    } else {
                        translationSettings = TranslationSettings.defaultSettings
                    }

                    let (_, language) = canTranslateText(
                        context: self.context,
                        text: text.string,
                        showTranslate: translationSettings.showTranslate,
                        showTranslateIfTopical: false,
                        ignoredLanguages: translationSettings.ignoredLanguages
                    )
                    let _ = ApplicationSpecificNotice.incrementTranslationSuggestion(accountManager: self.context.sharedContext.accountManager, timestamp: Int32(Date().timeIntervalSince1970)).startStandalone()

                    Task { @MainActor [weak self] in
                        guard let self, let controller = self.getController() else {
                            return
                        }
                        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                        let copyResult: ((ComposedRichMessage) -> Void)?
                        if canCopy {
                            copyResult = { [weak controller] result in
                                guard let controller else {
                                    return
                                }
                                switch result {
                                case let .plain(text, entities):
                                    storeMessageTextInPasteboard(text, entities: entities)
                                case .rich(_), .empty:
                                    return
                                }
                                controller.present(
                                    UndoOverlayController(
                                        presentationData: presentationData,
                                        content: .copy(text: presentationData.strings.Conversation_TextCopied),
                                        elevatedLayout: true,
                                        animateInAsReplacement: false,
                                        action: { _ in return false }
                                    ),
                                    in: .window(.root)
                                )
                            }
                        } else {
                            copyResult = nil
                        }

                        let translationController = await self.context.sharedContext.makeTextProcessingScreen(
                            context: self.context,
                            theme: nil,
                            mode: .translate(fromLanguage: language, applyResult: nil),
                            inputText: .plain(text: text.string, entities: []),
                            copyResult: copyResult,
                            translateChat: nil
                        )
                        controller.present(translationController, in: .window(.root))
                    }
                })
            case .quote:
                break
            }
        }
        
        func isMyWalletGift(_ gift: StarGift.UniqueGift) -> Bool {
            return isUniqueGiftOwnedByMyWallet(context: self.context, gift: gift)
        }
        
        /// A gift in the user's own wallet is listed on Fragment from here, also while it is shown on a profile.
        /// `stargifts_fragment_resale_enabled` gates only the catalog's "From Fragment" filter; when selling is off the
        /// server answers STARGIFT_ONCHAIN_SALE_DISABLED.
        func canSellOnchain(_ gift: StarGift.UniqueGift) -> Bool {
            return self.isMyWalletGift(gift) || self.isMyListedOnchainSale(gift)
        }

        /// An on-chain lot (`onchain_sale`) of the user's (or of a channel they show it on): it is managed only through the
        /// on-chain methods, `cancelStarGiftOnchainSale` / `updateStarGiftOnchainPrice`. While a fixed sale is listed
        /// the NFT sits in escrow, so `owner` is the sale contract rather than the wallet.
        func isMyListedOnchainSale(_ gift: StarGift.UniqueGift) -> Bool {
            // `onchain_sale` alone picks the methods. The server also sets `my_sale` on the user's listed gift that it
            // keeps in custody (minted, owned by the user's id) without `onchain_sale` (measured 2026-11-18): that
            // one is re-priced and unlisted through the resale methods, like any gift of a profile.
            guard gift.flags.contains(.isOnchainSale) else {
                return false
            }
            // `my_sale`: the server's own answer, also for a lot that is not shown on any profile.
            if gift.flags.contains(.isMySale) {
                return true
            }
            guard gift.resellAmounts?.contains(where: { $0.amount.value > 0 }) == true, let hostPeerId = gift.hostPeerId else {
                return false
            }
            if hostPeerId == self.context.account.peerId {
                return true
            }
            if let reference = self.subject.arguments?.reference, case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel, hostPeerId == peerId {
                return true
            }
            return false
        }
        
        func onchainProfileDisplayState(_ gift: StarGift.UniqueGift) -> Bool? {
            if self.isMyWalletGift(gift) {
                return gift.hostPeerId != nil
            }
            if let hostPeerId = gift.hostPeerId {
                if hostPeerId == self.context.account.peerId {
                    return true
                }
                if let reference = self.subject.arguments?.reference, case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel, hostPeerId == peerId {
                    return true
                }
            }
            return nil
        }

        var canDeleteGift: Bool {
            guard let arguments = self.subject.arguments, arguments.reference != nil, case let .generic(gift) = arguments.gift, gift.availability == nil else {
                return false
            }
            if arguments.converted || arguments.upgraded || arguments.refunded {
                return false
            }
            if let reference = arguments.reference, case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel {
                if case let .channel(channel) = self.peerMap[peerId], channel.flags.contains(.isCreator) {
                    return true
                }
                return false
            }
            if let toPeerId = arguments.auctionToPeerId, toPeerId != self.context.account.peerId {
                return false
            }
            return arguments.incoming || arguments.peerId == self.context.account.peerId
        }

        func deleteGift() {
            guard let controller = self.getController() as? GiftViewScreen, let arguments = self.subject.arguments, let reference = arguments.reference else {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let navigationController = controller.navigationController as? NavigationController
            let alertController = textAlertController(
                context: self.context,
                title: presentationData.strings.Gift_Delete_Title,
                text: presentationData.strings.Gift_Delete_Text,
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: { [weak self, weak controller, weak navigationController] in
                        guard let self else {
                            return
                        }
                        if let controller, let deleteGift = controller.deleteGift {
                            controller.actionsAfterDismiss.append({
                                deleteGift(reference)
                            })
                        } else if let profileGiftsContext = controller?.profileGiftsContext {
                            profileGiftsContext.deleteStarGift(reference: reference)
                        } else {
                            let _ = self.context.engine.payments.deleteStarGift(reference: reference).startStandalone()
                        }

                        controller?.dismissAnimated()

                        if let navigationController {
                            Queue.mainQueue().after(0.5) { [navigationController] in
                                if let lastController = navigationController.viewControllers.last as? ViewController {
                                    let resultController = UndoOverlayController(
                                        presentationData: presentationData,
                                        content: .universalImage(
                                            image: generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: .white)!,
                                            size: nil,
                                            title: nil,
                                            text: presentationData.strings.Gift_Delete_Success,
                                            customUndoText: nil,
                                            timeout: nil
                                        ),
                                        elevatedLayout: !(lastController is ChatController) && !(lastController is PeerInfoScreen),
                                        appearance: (lastController as? PeerInfoScreen)?.isGiftsBottomPanelVisible == true ? UndoOverlayController.Appearance(bottomInset: 57.0) : nil,
                                        action: { _ in return true }
                                    )
                                    lastController.present(resultController, in: .current)
                                }
                            }
                        }
                    })
                ]
            )
            controller.present(alertController, in: .window(.root))
        }

        func updateSavedToProfile(_ added: Bool) {
            guard let controller = self.getController() as? GiftViewScreen, let arguments = self.subject.arguments else {
                return
            }
            
            var isOnchain = false
            if case let .unique(gift) = arguments.gift, self.onchainProfileDisplayState(gift) != nil {
                isOnchain = true
                let profileGiftsContext = controller.profileGiftsContext
                let _ = (self.context.engine.payments.displayStarGift(peerId: added ? self.context.account.peerId : nil, slug: gift.slug)
                |> deliverOnMainQueue).startStandalone(completed: {
                    profileGiftsContext?.reload()
                })
            } else {
                guard let reference = arguments.reference else {
                    return
                }
                if let updateSavedToProfile = controller.updateSavedToProfile {
                    updateSavedToProfile(reference, added)
                } else {
                    let _ = (self.context.engine.payments.updateStarGiftAddedToProfile(reference: reference, added: added)
                    |> deliverOnMainQueue).startStandalone()
                }
            }
            
            var animationFile: TelegramMediaFile?
            switch arguments.gift {
            case let .generic(gift):
                animationFile = gift.file
            case let .unique(gift):
                for attribute in gift.attributes {
                    if case let .model(_, file, _, _) = attribute {
                        animationFile = file
                        break
                    }
                }
            }
            
            controller.dismissAnimated()
            
            let giftsPeerId: EnginePeer.Id?
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let text: String
            
            if case let .peer(peerId, _) = arguments.reference, peerId.namespace == Namespaces.Peer.CloudChannel {
                giftsPeerId = peerId
                text = added ? presentationData.strings.Gift_Displayed_ChannelText : presentationData.strings.Gift_Hidden_ChannelText
            } else {
                giftsPeerId = context.account.peerId
                text = added ? presentationData.strings.Gift_Displayed_NewText : presentationData.strings.Gift_Hidden_NewText
            }
            
            if let navigationController = controller.navigationController as? NavigationController {
                Queue.mainQueue().after(0.5) { [navigationController] in
                    if let lastController = navigationController.viewControllers.last as? ViewController, let animationFile {
                        let resultController = UndoOverlayController(
                            presentationData: presentationData,
                            content: .sticker(
                                context: self.context,
                                file: animationFile,
                                loop: false,
                                title: nil,
                                text: text,
                                // A gift on the wallet is gone from the profile once hidden: there is nothing to view.
                                undoText: isOnchain && !added ? nil : presentationData.strings.Gift_Displayed_View,
                                customAction: nil
                            ),
                            elevatedLayout: !(lastController is ChatController) && !(lastController is PeerInfoScreen),
                            appearance: (lastController as? PeerInfoScreen)?.isGiftsBottomPanelVisible == true ? UndoOverlayController.Appearance(bottomInset: 57.0) : nil,
                            action: { [weak navigationController, weak lastController] action in
                                if case .undo = action, let navigationController, let giftsPeerId {
                                    let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: giftsPeerId))
                                    |> deliverOnMainQueue).start(next: { [weak navigationController] peer in
                                        guard let peer, let navigationController else {
                                            return
                                        }
                                        // The state isn't on the main actor. The source is the screen the toast is on.
                                        let context = self.context
                                        Task { @MainActor in
                                            context.sharedContext.pushPeerInfoController(context: context, peer: peer, mode: giftsPeerId == context.account.peerId ? .myProfileGifts : .gifts, source: lastController, push: { controller in
                                                navigationController.pushViewController(controller, animated: true)
                                            })
                                        }
                                    })
                                }
                                return true
                            }
                        )
                        lastController.present(resultController, in: .current)
                    }
                }
            }
        }
        
        func convertToStars() {
            guard let controller = self.getController() as? GiftViewScreen, let starsContext = context.starsContext, let arguments = self.subject.arguments, let reference = arguments.reference, let fromPeerName = arguments.fromPeerCompactName, let convertStars = arguments.convertStars, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            
            let configuration = GiftConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
            let starsConvertMaxDate = arguments.date + configuration.convertToStarsPeriod
            
            var isChannelGift = false
            if case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel {
                isChannelGift = true
            }
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            
            if currentTime > starsConvertMaxDate {
                let days: Int32 = Int32(ceil(Float(configuration.convertToStarsPeriod) / 86400.0))
                let alertController = textAlertController(
                    context: self.context,
                    title: presentationData.strings.Gift_Convert_Title,
                    text: presentationData.strings.Gift_Convert_Period_Unavailable_Text(presentationData.strings.Gift_Convert_Period_Unavailable_Days(days)).string,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                    ],
                    parseMarkdown: true
                )
                controller.present(alertController, in: .window(.root))
            } else {
                let delta = starsConvertMaxDate - currentTime
                let days: Int32 = Int32(ceil(Float(delta) / 86400.0))
                
                let text = presentationData.strings.Gift_Convert_Period_Text(
                    fromPeerName,
                    presentationData.strings.Gift_Convert_Period_Stars(Int32(clamping: convertStars)),
                    presentationData.strings.Gift_Convert_Period_Days(days)
                ).string
                
                let alertController = textAlertController(
                    context: self.context,
                    title: presentationData.strings.Gift_Convert_Title,
                    text: text,
                    actions: [
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_Convert_Convert, action: { [weak self, weak controller, weak navigationController] in
                            guard let self else {
                                return
                            }
                            
                            if let convertToStars = controller?.convertToStars {
                                convertToStars(reference)
                            } else {
                                let _ = (self.context.engine.payments.convertStarGift(reference: reference)
                                |> deliverOnMainQueue).startStandalone()
                            }
                            
                            controller?.dismissAnimated()
                            
                            if let navigationController {
                                Queue.mainQueue().after(2.5) {
                                    starsContext.load(force: true)
                                    
                                    let text: String
                                    if isChannelGift {
                                        text = presentationData.strings.Gift_Convert_Success_ChannelText(
                                            presentationData.strings.Gift_Convert_Success_ChannelText_Stars(Int32(clamping: convertStars))
                                        ).string
                                    } else {
                                        text = presentationData.strings.Gift_Convert_Success_Text(
                                            presentationData.strings.Gift_Convert_Success_Text_Stars(Int32(clamping: convertStars))
                                        ).string
                                        if let starsContext = self.context.starsContext {
                                            navigationController.pushViewController(
                                                self.context.sharedContext.makeStarsTransactionsScreen(
                                                    context: self.context,
                                                    starsContext: starsContext
                                                ),
                                                animated: true
                                            )
                                        }
                                    }
                                    
                                    if let lastController = navigationController.viewControllers.last as? ViewController {
                                        let resultController = UndoOverlayController(
                                            presentationData: presentationData,
                                            content: .universal(
                                                animation: "StarsBuy",
                                                scale: 0.066,
                                                colors: [:],
                                                title: presentationData.strings.Gift_Convert_Success_Title,
                                                text: text,
                                                customUndoText: nil,
                                                timeout: nil
                                            ),
                                            elevatedLayout: !(lastController is ChatController),
                                            action: { _ in return true }
                                        )
                                        lastController.present(resultController, in: .current)
                                    }
                                }
                            }
                        })
                    ],
                    parseMarkdown: true
                )
                controller.present(alertController, in: .window(.root))
            }
        }
        
        func openStarsIntro() {
            guard let controller = self.getController() else {
                return
            }
            let introController = self.context.sharedContext.makeStarsIntroScreen(context: self.context)
            controller.push(introController)
        }
        
        func openDropOriginalDetails() {
            guard let controller = self.getController(), let gift = self.subject.arguments?.gift, case let .unique(uniqueGift) = gift, let price = self.subject.arguments?.dropOriginalDetailsStars else {
                return
            }
            let removeInfoController = giftRemoveInfoAlertController(
                context: self.context,
                gift: uniqueGift,
                peers: self.peerMap,
                removeInfoStars: price,
                navigationController: controller.navigationController as? NavigationController,
                commit: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.commitDropOriginalDetails()
                }
            )
            controller.present(removeInfoController, in: .window(.root))
        }
        
        func commitDropOriginalDetails() {
            guard let arguments = self.subject.arguments, let controller = self.getController() as? GiftViewScreen, let gift = self.subject.arguments?.gift, case let .unique(uniqueGift) = gift, let starsContext = self.context.starsContext, let starsState = starsContext.currentState, let reference = arguments.reference, let price = self.subject.arguments?.dropOriginalDetailsStars else {
                return
            }
            
            let context = self.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            
            let proceed = { [weak self, weak starsContext, weak controller] in
                guard let self, let controller else {
                    return
                }
                let dropOriginalDetailsImpl = controller.dropOriginalDetails
                
                let signal: Signal<Never, DropStarGiftOriginalDetailsError>
                if let dropOriginalDetailsImpl {
                    signal = dropOriginalDetailsImpl(reference)
                } else {
                    signal = context.engine.payments.dropStarGiftOriginalDetails(reference: reference)
                }
                
                self.upgradeDisposable = (signal
                |> deliverOnMainQueue).start(error: { _ in
                }, completed: { [weak self, weak starsContext, weak controller] in
                    guard let self else {
                        return
                    }
                    Queue.mainQueue().after(2.5) {
                        starsContext?.load(force: true)
                    }
                    switch self.subject {
                    case let .profileGift(peerId, gift):
                        let updatedAttributes = uniqueGift.attributes.filter { $0.attributeType != .originalInfo }
                        self.subject = .profileGift(peerId, gift.withGift(.unique(uniqueGift.withAttributes(updatedAttributes))))
                    case let .message(message):
                        if let action = message.media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction, case let .starGiftUnique(gift, isUpgrade, isTransferred, savedToProfile, canExportDate, transferStars, isRefunded, isPrepaidUpgrade, peerId, senderId, savedId, resaleAmount, canTransferDate, canResaleDate, _, assigned, fromOffer, canCraftAt, isCrafted, text, entities, nameHidden) = action.action, case let .unique(uniqueGift) = gift {
                            let updatedAttributes = uniqueGift.attributes.filter { $0.attributeType != .originalInfo }
                            let updatedMedia: [EngineMedia] = [
                                .action(TelegramMediaAction(
                                    action: .starGiftUnique(
                                        gift: .unique(uniqueGift.withAttributes(updatedAttributes)),
                                        isUpgrade: isUpgrade,
                                        isTransferred: isTransferred,
                                        savedToProfile: savedToProfile,
                                        canExportDate: canExportDate,
                                        transferStars: transferStars,
                                        isRefunded: isRefunded,
                                        isPrepaidUpgrade: isPrepaidUpgrade,
                                        peerId: peerId,
                                        senderId: senderId,
                                        savedId: savedId,
                                        resaleAmount: resaleAmount,
                                        canTransferDate: canTransferDate,
                                        canResaleDate: canResaleDate,
                                        dropOriginalDetailsStars: nil,
                                        assigned: assigned,
                                        fromOffer: fromOffer,
                                        canCraftAt: canCraftAt,
                                        isCrafted: isCrafted,
                                        text: text,
                                        entities: entities,
                                        nameHidden: nameHidden
                                    )
                                ))
                            ]
                            
                            var mappedPeers: [EnginePeer.Id: EnginePeer] = [:]
                            for (id, peer) in message.peers {
                                mappedPeers[id] = EnginePeer(peer)
                            }

                            var mappedAssociatedMessages: [EngineMessage.Id: EngineMessage] = [:]
                            for (id, message) in message.associatedMessages {
                                mappedAssociatedMessages[id] = EngineMessage(message)
                            }
                            
                            let updatedMessage = EngineMessage(
                                stableId: message.stableId,
                                stableVersion: message.stableVersion,
                                id: message.id,
                                globallyUniqueId: message.globallyUniqueId,
                                groupingKey: message.groupingKey,
                                groupInfo: message.groupInfo,
                                threadId: message.threadId,
                                timestamp: message.timestamp,
                                flags: message.flags,
                                tags: message.tags,
                                globalTags: message.globalTags,
                                localTags: message.localTags,
                                customTags: message.customTags,
                                forwardInfo: message.forwardInfo,
                                author: message.author,
                                text: message.text,
                                attributes: message.attributes,
                                media: updatedMedia,
                                peers: mappedPeers,
                                associatedMessages: mappedAssociatedMessages,
                                associatedMessageIds: message.associatedMessageIds,
                                associatedMedia: message.associatedMedia,
                                associatedThreadInfo: message.associatedThreadInfo,
                                associatedStories: message.associatedStories
                            )
                            self.subject = .message(updatedMessage)
                        }
                    default:
                        break
                    }
                    self.updated(transition: .spring(duration: 0.3))
                    
                    let giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"
                    controller?.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: presentationData.strings.Gift_RemoveDetails_Success(giftTitle).string, cancel: nil, destructive: false), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                })
            }
            
            if starsState.balance < StarsAmount(value: price, nanos: 0) {
                let _ = (self.starsTopUpOptionsPromise.get()
                |> filter { $0 != nil }
                |> take(1)
                |> deliverOnMainQueue).startStandalone(next: { [weak self, starsContext] options in
                    guard let self, let controller = self.getController() else {
                        return
                    }
                    let purchaseController = self.context.sharedContext.makeStarsPurchaseScreen(
                        context: self.context,
                        starsContext: starsContext,
                        options: options ?? [],
                        purpose: .removeOriginalDetailsStarGift(requiredStars: price),
                        targetPeerId: nil,
                        customTheme: nil,
                        completion: { [weak self, weak starsContext] stars in
                            guard let self, let starsContext else {
                                return
                            }
                            self.inProgress = true
                            self.updated()
                            
                            starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                            let _ = (starsContext.onUpdate
                            |> deliverOnMainQueue).start(next: {
                                proceed()
                            })
                        }
                    )
                    controller.push(purchaseController)
                })
            } else {
                proceed()
            }
        }
        
        private var isOpeningValue = false
        func openValue() {
            guard let controller = self.getController(), let gift = self.subject.arguments?.gift, case let .unique(uniqueGift) = gift, !self.isOpeningValue else {
                return
            }
            self.isOpeningValue = true
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let _ = (self.context.engine.payments.getUniqueStarGiftValueInfo(slug: uniqueGift.slug)
            |> deliverOnMainQueue).start(next: { [weak self] valueInfo in
                guard let self else {
                    return
                }
                Queue.mainQueue().after(0.2) {
                    self.isOpeningValue = false
                }
                if let valueInfo {
                    let valueController = GiftValueScreen(context: self.context, gift: gift, valueInfo: valueInfo)
                    controller.push(valueController)
                } else {
                    guard let controller = self.getController() as? GiftViewScreen else {
                        return
                    }
                    let alertController = textAlertController(
                        context: self.context,
                        title: nil,
                        text: presentationData.strings.Login_UnknownError,
                        actions: [
                            TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                        ],
                        parseMarkdown: true
                    )
                    controller.present(alertController, in: .window(.root))
                }
            })
        }
        
        func sendGift(peerId: EnginePeer.Id) {
            guard let controller = self.getController() else {
                return
            }
            let _ = (self.context.engine.payments.premiumGiftCodeOptions(peerId: nil, onlyCached: true)
            |> filter { !$0.isEmpty }
            |> deliverOnMainQueue).start(next: { [weak self, weak controller] giftOptions in
                guard let self, let controller else {
                    return
                }
                let premiumOptions = giftOptions.filter { $0.users == 1 }.map { CachedPremiumGiftOption(months: $0.months, currency: $0.currency, amount: $0.amount, botUrl: "", storeProductId: $0.storeProductId) }
                let giftController = self.context.sharedContext.makeGiftOptionsController(context: self.context, peerId: peerId, premiumOptions: premiumOptions, hasBirthday: false, completion: nil)
                controller.push(giftController)
            })
            
            Queue.mainQueue().after(0.6, {
                self.dismiss(animated: false)
            })
        }
        
        func shareGift() {
            guard let arguments = self.subject.arguments, case let .unique(gift) = arguments.gift, let controller = self.getController() as? GiftViewScreen else {
                return
            }
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            var shareStoryImpl: (() -> Void)?
            if let shareStory = controller.shareStory {
                shareStoryImpl = {
                    shareStory(gift)
                }
            }
            let link = "https://t.me/nft/\(gift.slug)"
            let shareController = self.context.sharedContext.makeShareScreen(
                context: self.context,
                params: ShareControllerParams(
                    subject: .url(link),
                    externalShare: false,
                    actionCompleted: { [weak controller] in
                        controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                    },
                    enqueued: { [weak self, weak controller] peerIds, _ in
                        guard let self else {
                            return
                        }
                        let _ = (self.context.engine.data.get(
                            EngineDataList(
                                peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)
                            )
                        )
                        |> deliverOnMainQueue).startStandalone(next: { [weak self, weak controller] peerList in
                            guard let self else {
                                return
                            }
                            let peers = peerList.compactMap { $0 }
                            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                            let text: String
                            var savedMessages = false
                            if peerIds.count == 1, let peerId = peerIds.first, peerId == context.account.peerId {
                                text = presentationData.strings.Conversation_ForwardTooltip_SavedMessages_One
                                savedMessages = true
                            } else {
                                if peers.count == 1, let peer = peers.first {
                                    var peerName = peer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                    peerName = peerName.replacingOccurrences(of: "**", with: "")
                                    text = presentationData.strings.Conversation_ForwardTooltip_Chat_One(peerName).string
                                } else if peers.count == 2, let firstPeer = peers.first, let secondPeer = peers.last {
                                    var firstPeerName = firstPeer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : firstPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                    firstPeerName = firstPeerName.replacingOccurrences(of: "**", with: "")
                                    var secondPeerName = secondPeer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : secondPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                    secondPeerName = secondPeerName.replacingOccurrences(of: "**", with: "")
                                    text = presentationData.strings.Conversation_ForwardTooltip_TwoChats_One(firstPeerName, secondPeerName).string
                                } else if let peer = peers.first {
                                    var peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                    peerName = peerName.replacingOccurrences(of: "**", with: "")
                                    text = presentationData.strings.Conversation_ForwardTooltip_ManyChats_One(peerName, "\(peers.count - 1)").string
                                } else {
                                    text = ""
                                }
                            }

                            controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: savedMessages, text: text), elevatedLayout: false, animateInAsReplacement: false, action: { [weak self, weak controller] action in
                                if let self, savedMessages, action == .info {
                                    let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
                                    |> deliverOnMainQueue).start(next: { [weak self, weak controller] peer in
                                        guard let peer else {
                                            return
                                        }
                                        self?.openPeer(peer)
                                        Queue.mainQueue().after(0.6) {
                                            controller?.dismiss(animated: false, completion: nil)
                                        }
                                    })
                                }
                                return false
                            }, additionalView: nil), in: .current)
                        })
                    },
                    shareStory: shareStoryImpl
                )
            )
            controller.present(shareController, in: .window(.root))
        }

        func setAsGiftTheme() {
            guard let arguments = self.subject.arguments, let controller = self.getController() as? GiftViewScreen, let navigationController = controller.navigationController as? NavigationController, case let .unique(gift) = arguments.gift else {
                return
            }
            
            let context = self.context
            
            let themePeerId = Promise<EnginePeer.Id?>()
            themePeerId.set(
                .single(gift.themePeerId)
                |> then(
                    context.engine.payments.getUniqueStarGift(slug: gift.slug)
                    |> map(Optional.init)
                    |> `catch` { _ -> Signal<StarGift.UniqueGift?, NoError> in
                        return .single(nil)
                    }
                    |> map { gift in
                        return gift?.themePeerId
                    }
                )
            )
            
            let peerController = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeRecent, .doNotSearchMessages], requestPeerType: [.user(.init(isBot: false, isPremium: nil))], hasContactSelector: false, hasCreation: false))
            peerController.peerSelected = { [weak peerController, weak navigationController] peer, _ in
                if let navigationController {
                    let proceed = {
                        let _ = context.engine.themes.setChatWallpaper(peerId: peer.id, wallpaper: nil, forBoth: true).startStandalone()
                        let _ = context.engine.themes.setChatTheme(peerId: peer.id, chatTheme: .gift(.unique(gift), [])).startStandalone()
                        
                        peerController?.dismiss()
                        
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                            navigationController: navigationController,
                            chatController: nil,
                            context: context,
                            chatLocation: .peer(peer),
                            subject: nil,
                            botStart: nil,
                            updateTextInputState: nil,
                            keepStack: .always,
                            useExisting: true,
                            purposefulAction: nil,
                            scrollToEndIfExists: false,
                            activateMessageSearch: nil,
                            animated: true
                        ))
                    }
                    
                    let _ = (themePeerId.get()
                    |> deliverOnMainQueue
                    |> take(1)).start(next: { [weak navigationController] themePeerId in
                        if let themePeerId, themePeerId != peer.id {
                            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: themePeerId))
                            |> deliverOnMainQueue).start(next: { [weak navigationController] peer in
                                guard let peer else {
                                    proceed()
                                    return
                                }
                                let controller = giftThemeTransferAlertController(
                                    context: context,
                                    gift: gift,
                                    previousPeer: peer,
                                    commit: {
                                        proceed()
                                    }
                                )
                                (navigationController?.viewControllers.last as? ViewController)?.present(controller, in: .window(.root))
                            })
                        } else {
                            proceed()
                        }
                    })
                }
            }
            self.dismiss(animated: true)
                
            Queue.mainQueue().after(0.4) {
                navigationController.pushViewController(peerController)
            }
        }
        
        func presentActionLockedForHostedGift(gift: StarGift.UniqueGift) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            let context = self.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            if self.isMyListedOnchainSale(gift) {
                let alertController = textAlertController(
                    context: context,
                    title: presentationData.strings.Gift_UnavailableAction_Title,
                    text: presentationData.strings.Gift_UnavailableAction_UnlistText,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_View_Resale_Unlist_Unlist, action: { [weak self] in
                            self?.unlistGiftOnchain(gift)
                        }),
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {})
                    ],
                    actionLayout: .vertical
                )
                controller.present(alertController, in: .window(.root))
                return
            }
            if self.isMyWalletGift(gift) {
                let alertController = textAlertController(
                    context: context,
                    title: presentationData.strings.Gift_UnavailableAction_Title,
                    text: presentationData.strings.Gift_UnavailableAction_MoveToProfileText,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                    ],
                    actionLayout: .vertical
                )
                controller.present(alertController, in: .window(.root))
                return
            }
            let alertController = textAlertController(
                context: context,
                title: presentationData.strings.Gift_UnavailableAction_Title,
                text: presentationData.strings.Gift_UnavailableAction_Text,
                actions: [
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_UnavailableAction_OpenFragment, action: {
                        context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://fragment.com/gift/\(gift.slug)", forceExternal: true, presentationData: presentationData, navigationController: controller.navigationController as? NavigationController, dismissInput: {})
                    }),
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {})
                ],
                actionLayout: .vertical
            )
            controller.present(alertController, in: .window(.root))
        }
        
        func presentGiftUnavailableForCraftingFirst(gift: StarGift.UniqueGift) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            let context = self.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let alertController = textAlertController(
                context: context,
                title: presentationData.strings.Gift_Craft_UnavailableBlockchain_Title,
                text: presentationData.strings.Gift_Craft_UnavailableBlockchain_Text,
                actions: [
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                ],
                actionLayout: .vertical
            )
            controller.present(alertController, in: .window(.root))
        }
        
        /// Whether the gift offers Craft: a gift the server lets craft (`can_craft_at`), or one held in the user's own
        /// wallet, which the craft screen moves to the profile before crafting it.
        func canCraft(gift: StarGift, canCraftDate: Int32?) -> Bool {
            if canCraftDate != nil {
                return true
            }
            if case let .unique(gift) = gift, self.isMyWalletGift(gift) {
                return true
            }
            return false
        }
        
        func craftGift() {
            guard let arguments = self.subject.arguments, let controller = self.getController() as? GiftViewScreen, case let .unique(gift) = arguments.gift else {
                return
            }
            
            controller.dismissAllTooltips()
            
            // A listed on-chain lot sits in its sale contract: it is unlisted first. Any other gift of the user's wallet
            // is crafted from there, the craft screen moving it to the profile first, also while it is shown on one.
            let isWalletGift = !self.isMyListedOnchainSale(gift) && self.isMyWalletGift(gift)
            guard gift.hostPeerId == nil || isWalletGift else {
                self.presentActionLockedForHostedGift(gift: gift)
                return
            }
                        
            let configuration = GiftViewConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 })
            guard gift.giftAddress == nil || configuration.craftMintedFirstSource else {
                self.presentGiftUnavailableForCraftingFirst(gift: gift)
                return
            }
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            if !isWalletGift, let canCraftDate = arguments.canCraftDate, currentTime < canCraftDate {
                let dateString = stringForFullDate(timestamp: canCraftDate, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
                let alertController = textAlertController(
                    context: self.context,
                    title: presentationData.strings.Gift_Craft_Unavailable_Title,
                    text: presentationData.strings.Gift_Craft_Unavailable_Text(dateString).string,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                    ],
                    parseMarkdown: true
                )
                controller.present(alertController, in: .window(.root))
                return
            }
            
            if let navigationController = controller.navigationController as? NavigationController {
                controller.dismissAnimated()
                
                let craftScreen = self.context.sharedContext.makeGiftCraftScreen(
                    context: self.context,
                    gift: gift,
                    profileGiftsContext: controller.profileGiftsContext
                )
                navigationController.pushViewController(craftScreen)
            }
        }
        
        func depositGift(_ gift: StarGift.UniqueGift) {
            requestGiftWalletSigningAccess(context: self.context, getController: self.getController, action: { [weak self] in
                self?.depositGiftWithSigningAccess(gift)
            })
        }
        
        private func depositGiftWithSigningAccess(_ gift: StarGift.UniqueGift) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            controller.dismissAllTooltips()
            
            let context = self.context
            let _ = (context.account.stateManager.contactBirthdays
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak controller] birthdays in
                guard let controller else {
                    return
                }
                let transferController = context.sharedContext.makePremiumGiftController(context: context, source: .starGiftDeposit(birthdays, gift), completion: { peerIds in
                    guard let peerId = peerIds.first else {
                        return .complete()
                    }
                    return depositStarGiftFromWallet(context: context, gift: gift, peerId: peerId)
                    |> deliverOnMainQueue
                })
                controller.push(transferController)
            })
        }
        
        /// A gift held in the user's wallet is transferred on the blockchain, as from the wallet itself: the wallet's
        /// recipient screen (a contact, an address, a scanned code, "Move to Gifts"), then the transfer's confirmation.
        private func transferWalletGift(_ gift: StarGift.UniqueGift) {
            guard let walletContext = self.context.walletContext else {
                self.depositGift(gift)
                return
            }
            let collectible: WalletContext.Collectible
            if let current = walletContext.stateValue.collectibles.items.first(where: { $0.giftSlug == gift.slug }) {
                collectible = current
            } else if let giftAddress = gift.giftAddress {
                // The wallet has not listed it yet (its collectibles are still loading): the gift names its own NFT.
                collectible = WalletContext.Collectible(
                    address: giftAddress,
                    name: "\(gift.title) #\(gift.number)",
                    kind: .gift,
                    giftSlug: gift.slug
                )
            } else {
                self.depositGift(gift)
                return
            }
            let context = self.context
            requestGiftWalletSigningAccess(context: context, getController: self.getController, action: { [weak self] in
                guard let self, let controller = self.getController() as? GiftViewScreen else {
                    return
                }
                controller.dismissAllTooltips()
                
                // The transfer's network fee is paid from the wallet.
                if let balance = walletContext.stateValue.balance.currentValue, balance < 100_000_000 {
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    controller.present(textAlertController(
                        context: context,
                        title: presentationData.strings.Wallet_Backup_InsufficientFundsTitle,
                        text: presentationData.strings.Wallet_Transfer_CollectibleTopUpText,
                        actions: [
                            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                            TextAlertAction(type: .defaultAction, title: presentationData.strings.Wallet_Backup_TopUp, action: { [weak controller] in
                                guard let controller, let address = walletContext.stateValue.walletAddress else {
                                    return
                                }
                                controller.push(context.sharedContext.makeWalletReceiveScreen(context: context, address: address))
                            })
                        ]
                    ), in: .window(.root))
                    return
                }
                
                // Once the gift has left the wallet its page closes with the screens above it.
                let closeGiftScreen: () -> Void = { [weak controller] in
                    guard let controller else {
                        return
                    }
                    if let navigationController = controller.navigationController as? NavigationController {
                        var viewControllers = navigationController.viewControllers
                        viewControllers.removeAll(where: { $0 === controller })
                        navigationController.setViewControllers(viewControllers, animated: false)
                    } else {
                        controller.dismiss(animated: false)
                    }
                }
                var moveToGiftsImpl: (() -> Void)?
                let peerSelectionScreen = WalletPeerSelectionScreen(
                    context: context,
                    walletContext: walletContext,
                    mode: .collectible(collectible),
                    dismissSourceScreen: closeGiftScreen,
                    moveToGifts: {
                        moveToGiftsImpl?()
                    }
                )
                moveToGiftsImpl = { [weak controller, weak peerSelectionScreen] in
                    guard let controller, let peerSelectionScreen else {
                        return
                    }
                    peerSelectionScreen.view.window?.endEditing(true)
                    if let navigationController = controller.navigationController as? NavigationController {
                        navigationController.setViewControllers(navigationController.viewControllers.filter { $0 !== peerSelectionScreen }, animated: true)
                    }
                    presentGiftMoveFromWalletToProfile(context: context, slug: gift.slug, controller: controller, completion: { [weak controller] in
                        controller?.dismissAnimated()
                    })
                }
                peerSelectionScreen.navigationPresentation = .modal
                controller.push(peerSelectionScreen)
            })
        }
        
        func transferGift() {
            // A listed lot is unlisted first: a fixed sale holds the NFT in its contract, and `isMyWalletGift` counts
            // such a lot as the wallet's own, so this is checked before the wallet's transfer.
            if let arguments = self.subject.arguments, case let .unique(gift) = arguments.gift, self.isMyListedOnchainSale(gift) {
                (self.getController() as? GiftViewScreen)?.dismissAllTooltips()
                self.presentActionLockedForHostedGift(gift: gift)
                return
            }
            if let arguments = self.subject.arguments, case let .unique(gift) = arguments.gift, self.isMyWalletGift(gift) {
                self.transferWalletGift(gift)
                return
            }
            guard let arguments = self.subject.arguments, let controller = self.getController() as? GiftViewScreen, case let .unique(gift) = arguments.gift, let reference = arguments.reference, let transferStars = arguments.transferStars else {
                return
            }
            
            guard gift.hostPeerId == nil else {
                self.presentActionLockedForHostedGift(gift: gift)
                return
            }
            
            controller.dismissAllTooltips()
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            if let canTransferDate = arguments.canTransferDate, currentTime < canTransferDate {
                let dateString = stringForFullDate(timestamp: canTransferDate, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
                let alertController = textAlertController(
                    context: self.context,
                    title: presentationData.strings.Gift_Transfer_Unavailable_Title,
                    text: presentationData.strings.Gift_Transfer_Unavailable_Text(dateString).string,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                    ],
                    parseMarkdown: true
                )
                controller.present(alertController, in: .window(.root))
                return
            }
            
            let context = self.context
            let _ = (self.context.account.stateManager.contactBirthdays
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak controller] birthdays in
                guard let self, let controller else {
                    return
                }
                var showSelf = false
                if arguments.peerId?.namespace == Namespaces.Peer.CloudChannel {
                    showSelf = true
                }
                
                let tranfserGiftImpl = controller.transferGift
                let profileGiftsContext = controller.profileGiftsContext
                
                let transferController = self.context.sharedContext.makePremiumGiftController(context: context, source: .starGiftTransfer(birthdays, reference, gift, transferStars, arguments.canExportDate, showSelf, savedToProfile: arguments.savedToProfile), completion: { peerIds in
                    guard let peerId = peerIds.first else {
                        return .complete()
                    }
                    Queue.mainQueue().after(2.5, {
                        if transferStars > 0 {
                            context.starsContext?.load(force: true)
                        }
                    })
                    
                    if let tranfserGiftImpl {
                        return tranfserGiftImpl(transferStars == 0, reference, peerId)
                    } else {
                        return (context.engine.payments.transferStarGift(prepaid: transferStars == 0, reference: reference, peerId: peerId)
                        |> deliverOnMainQueue)
                    }
                }, withdraw: profileGiftsContext.flatMap { profileGiftsContext in
                    return { reference, keepOnProfile, password in
                        return profileGiftsContext.withdrawStarGift(reference: reference, keepOnProfile: keepOnProfile, password: password)
                    }
                })
                controller.push(transferController)
            })
        }
        
        func resellGift(update: Bool = false) {
            guard let arguments = self.subject.arguments, case let .unique(gift) = arguments.gift, let controller = self.getController() as? GiftViewScreen else {
                return
            }
            
            if self.canSellOnchain(gift) {
                self.resellGiftOnchain(gift, update: update)
                return
            }
            
            guard gift.hostPeerId == nil && !self.isMyWalletGift(gift) else {
                self.presentActionLockedForHostedGift(gift: gift)
                return
            }
            
            let isTablet = controller.validLayout?.metrics.isTablet ?? false
            
            controller.dismissAllTooltips()
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            if let canResaleDate = arguments.canResaleDate, currentTime < canResaleDate {
                let dateString = stringForFullDate(timestamp: canResaleDate, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
                let alertController = textAlertController(
                    context: self.context,
                    title: presentationData.strings.Gift_Resale_Unavailable_Title,
                    text: presentationData.strings.Gift_Resale_Unavailable_Text(dateString).string,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                    ],
                    parseMarkdown: true
                )
                controller.present(alertController, in: .window(.root))
                return
            }
            
            let giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: presentationData.dateTimeFormat))"
            let reference = arguments.reference ?? .slug(slug: gift.slug)
            
            if let resellStars = gift.resellAmounts?.first, resellStars.amount.value > 0, !update {
                let alertController = textAlertController(
                    context: self.context,
                    title: presentationData.strings.Gift_View_Resale_Unlist_Title,
                    text: presentationData.strings.Gift_View_Resale_Unlist_Text,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_View_Resale_Unlist_Unlist, action: { [weak self, weak controller] in
                            guard let self, let controller else {
                                return
                            }
                            let _ = ((controller.updateResellStars?(reference, nil) ?? context.engine.payments.updateStarGiftResalePrice(reference: reference, price: nil))
                            |> deliverOnMainQueue).startStandalone(error: { error in
                                
                            }, completed: { [weak self, weak controller] in
                                guard let self, let controller else {
                                    return
                                }
                                switch self.subject {
                                case let .profileGift(peerId, currentSubject):
                                    self.subject = .profileGift(peerId, currentSubject.withGift(.unique(gift.withResellAmounts(nil).withResellForTonOnly(false))))
                                case let .uniqueGift(_, recipientPeerId):
                                    self.subject = .uniqueGift(gift.withResellAmounts(nil).withResellForTonOnly(false), recipientPeerId)
                                default:
                                    break
                                }
                                self.updated(transition: .easeInOut(duration: 0.2))
                                
                                let text = presentationData.strings.Gift_View_Resale_Unlist_Success(giftTitle).string
                                let tooltipController = UndoOverlayController(
                                    presentationData: presentationData,
                                    content: .universalImage(
                                        image: generateTintedImage(image: UIImage(bundleImageName: "Premium/Collectible/Unlist"), color: .white)!,
                                        size: nil,
                                        title: nil,
                                        text: text,
                                        customUndoText: nil,
                                        timeout: 3.0
                                    ),
                                    position: .bottom,
                                    animateInAsReplacement: false,
                                    appearance: isTablet ? nil : UndoOverlayController.Appearance(sideInset: 16.0, bottomInset: 62.0),
                                    action: { action in
                                        return false
                                    }
                                )
                                controller.present(tooltipController, in: isTablet ? .current : .window(.root))
                            })
                        }),
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                        })
                    ],
                    actionLayout: .vertical
                )
                controller.present(alertController, in: .window(.root))
            } else {
                let context = self.context
                var dismissImpl: (() -> Void)?
                let resellController = self.context.sharedContext.makeStarGiftResellScreen(context: self.context, gift: gift, update: update, completion: { [weak self, weak controller] price in
                    guard let self, let controller else {
                        return
                    }
                    controller.view.window?.endEditing(true)
                    let action = { [weak self, weak controller] in
                        guard let self, let controller else {
                            return
                        }
                        let _ = ((controller.updateResellStars?(reference, price) ?? context.engine.payments.updateStarGiftResalePrice(reference: reference, price: price))
                        |> deliverOnMainQueue).startStandalone(error: { [weak self, weak controller] error in
                            guard let self else {
                                return
                            }
                            
                            let title: String?
                            let text: String
                            switch error {
                            case .generic:
                                title = nil
                                text = presentationData.strings.Gift_Send_ErrorUnknown
                            case let .starGiftResellTooEarly(canResaleDate):
                                let dateString = stringForFullDate(timestamp: currentTime + canResaleDate, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
                                title = presentationData.strings.Gift_Resale_Unavailable_Title
                                text = presentationData.strings.Gift_Resale_Unavailable_Text(dateString).string
                            }
                            
                            let alertController = textAlertController(
                                context: self.context,
                                title: title,
                                text: text,
                                actions: [
                                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                                ],
                                parseMarkdown: true
                            )
                            controller?.present(alertController, in: .window(.root))
                        }, completed: { [weak self, weak controller] in
                            guard let self, let controller else {
                                return
                            }
                            
                            switch self.subject {
                            case let .profileGift(peerId, currentSubject):
                                self.subject = .profileGift(peerId, currentSubject.withGift(.unique(gift.withResellAmounts([price]).withResellForTonOnly(price.currency == .ton))))
                            case let .uniqueGift(_, recipientPeerId):
                                self.subject = .uniqueGift(gift.withResellAmounts([price]).withResellForTonOnly(price.currency == .ton), recipientPeerId)
                            default:
                                break
                            }
                            self.updated(transition: .easeInOut(duration: 0.2))
                            
                            var text = presentationData.strings.Gift_View_Resale_List_Success(giftTitle).string
                            if update {
                                let priceString: String
                                switch price.currency {
                                case .stars:
                                    priceString = presentationData.strings.Gift_View_Resale_Relist_Success_Stars(Int32(clamping: price.amount.value))
                                case .ton:
                                    priceString = formatTonAmountText(price.amount.value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: presentationData.strings.Currency_Grams)
                                }
                                text = presentationData.strings.Gift_View_Resale_Relist_Success(giftTitle, priceString).string
                            }
                                             
                            let tooltipController = UndoOverlayController(
                                presentationData: presentationData,
                                content: .universalImage(
                                    image: generateTintedImage(image: UIImage(bundleImageName: "Premium/Collectible/Sell"), color: .white)!,
                                    size: nil,
                                    title: nil,
                                    text: text,
                                    customUndoText: nil,
                                    timeout: 3.0
                                ),
                                position: .bottom,
                                animateInAsReplacement: false,
                                appearance: isTablet ? nil : UndoOverlayController.Appearance(sideInset: 16.0, bottomInset: 62.0),
                                action: { action in
                                    return false
                                }
                            )
                            controller.present(tooltipController, in: isTablet ? .current : .window(.root))
                        })
                        
                        dismissImpl?()
                    }
                    
                    let alertController = giftSaleAlertController(
                        context: context,
                        gift: gift,
                        resellAmount: price,
                        commit: {
                            action()
                        },
                        dismissed: {
                            
                        }
                    )
                    controller.present(alertController, in: .window(.root))
                })
                dismissImpl = { [weak resellController] in
                    resellController?.dismiss(animated: true)
                }
                controller.push(resellController)
            }
        }
        
        private func updateLocalResellAmounts(_ gift: StarGift.UniqueGift, price: CurrencyAmount?) {
            var updatedGift = gift.withResellAmounts(price.flatMap { [$0] }).withResellForTonOnly(price != nil)
            // A cancelled fixed sale returns the NFT from the sale contract to the wallet; without this the gift would
            // be neither a listed lot of the user's nor in their wallet, and its actions would stay locked.
            if price == nil, gift.flags.contains(.isOnchainSale), let walletAddress = self.context.walletContext?.stateValue.walletAddress {
                updatedGift = updatedGift.withOwner(.address(walletAddress))
            }
            if gift.flags.contains(.isOnchainSale) || self.isMyWalletGift(gift) {
                var flags = updatedGift.flags
                if price == nil {
                    flags.remove(.isMySale)
                } else {
                    // Listed through the on-chain methods: `my_sale` counts only together with `onchain_sale`.
                    flags.insert(.isMySale)
                    flags.insert(.isOnchainSale)
                }
                updatedGift = updatedGift.withFlags(flags)
            }
            if let controller = self.getController() as? GiftViewScreen {
                controller.updateGiftLocally?(self.subject.arguments?.reference ?? .slug(slug: gift.slug), updatedGift)
            }
            switch self.subject {
            case let .profileGift(peerId, currentSubject):
                self.subject = .profileGift(peerId, currentSubject.withGift(.unique(updatedGift)))
            case let .uniqueGift(_, recipientPeerId):
                self.subject = .uniqueGift(updatedGift, recipientPeerId)
            default:
                break
            }
            self.updated(transition: .easeInOut(duration: 0.2))
        }
        
        /// Takes an on-chain lot off sale (`cancelStarGiftOnchainSale`), without asking first.
        func unlistGiftOnchain(_ gift: StarGift.UniqueGift) {
            requestGiftWalletSigningAccess(context: self.context, getController: self.getController, action: { [weak self] in
                self?.unlistGiftOnchainWithSigningAccess(gift)
            })
        }
        
        private func unlistGiftOnchainWithSigningAccess(_ gift: StarGift.UniqueGift) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            let context = self.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: presentationData.dateTimeFormat))"
            
            self.inProgress = true
            self.updated()
            let _ = (unlistStarGiftOnchain(context: context, gift: gift)
            |> deliverOnMainQueue).start(error: { [weak self, weak controller] error in
                guard let self else {
                    return
                }
                self.inProgress = false
                self.updated()
                if let controller {
                    presentGiftOnchainSaleError(context: context, error: error, controller: controller)
                }
            }, completed: { [weak self, weak controller] in
                guard let self else {
                    return
                }
                self.inProgress = false
                self.updateLocalResellAmounts(gift, price: nil)
                guard let controller else {
                    return
                }
                let isTablet = controller.validLayout?.metrics.isTablet ?? false
                controller.present(UndoOverlayController(
                    presentationData: presentationData,
                    content: .universalImage(image: generateTintedImage(image: UIImage(bundleImageName: "Premium/Collectible/Unlist"), color: .white)!, size: nil, title: nil, text: presentationData.strings.Gift_Onchain_Unlist_Sent(giftTitle).string, customUndoText: nil, timeout: 4.0),
                    position: .bottom,
                    animateInAsReplacement: false,
                    appearance: isTablet ? nil : UndoOverlayController.Appearance(sideInset: 16.0, bottomInset: 62.0),
                    action: { _ in return false }
                ), in: isTablet ? .current : .window(.root))
            })
        }
        
        /// Lists, re-prices or unlists a gift held in the user's wallet as a Fragment on-chain lot: each step is a
        /// transaction the wallet sends, so the change shows once the network confirms it.
        func resellGiftOnchain(_ gift: StarGift.UniqueGift, update: Bool) {
            requestGiftWalletSigningAccess(context: self.context, getController: self.getController, action: { [weak self] in
                self?.resellGiftOnchainWithSigningAccess(gift, update: update)
            })
        }
        
        private func resellGiftOnchainWithSigningAccess(_ gift: StarGift.UniqueGift, update: Bool) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            controller.dismissAllTooltips()
            
            let context = self.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: presentationData.dateTimeFormat))"
            let isListed = gift.resellAmounts?.contains(where: { $0.amount.value > 0 }) == true
            
            let presentToast: (String, String) -> Void = { [weak controller] iconName, text in
                guard let controller else {
                    return
                }
                let isTablet = controller.validLayout?.metrics.isTablet ?? false
                controller.present(UndoOverlayController(
                    presentationData: presentationData,
                    content: .universalImage(image: generateTintedImage(image: UIImage(bundleImageName: iconName), color: .white)!, size: nil, title: nil, text: text, customUndoText: nil, timeout: 4.0),
                    position: .bottom,
                    animateInAsReplacement: false,
                    appearance: isTablet ? nil : UndoOverlayController.Appearance(sideInset: 16.0, bottomInset: 62.0),
                    action: { _ in return false }
                ), in: isTablet ? .current : .window(.root))
            }
            
            if isListed && !update {
                controller.present(textAlertController(
                    context: context,
                    title: presentationData.strings.Gift_View_Resale_Unlist_Title,
                    text: presentationData.strings.Gift_View_Resale_Unlist_Text,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_View_Resale_Unlist_Unlist, action: { [weak self] in
                            self?.unlistGiftOnchain(gift)
                        }),
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {})
                    ],
                    actionLayout: .vertical
                ), in: .window(.root))
                return
            }
            
            var dismissImpl: (() -> Void)?
            var resellControllerImpl: (() -> StarsWithdrawScreen?)?
            let resellController = context.sharedContext.makeStarGiftResellScreen(context: context, gift: gift, update: update, completion: { [weak self, weak controller] price in
                guard let self, let controller else {
                    return
                }
                controller.view.window?.endEditing(true)
                guard price.currency == .ton else {
                    // Fragment sells for TON only; the price screen does not offer Stars for a wallet's gift.
                    return
                }
                // The price screen stays with progress on its button until the transaction is sent.
                resellControllerImpl?()?.setInProgress(true)
                let signal = isListed
                    ? changeStarGiftOnchainPrice(context: context, gift: gift, amount: price.amount.value)
                    : listStarGiftOnchain(context: context, gift: gift, amount: price.amount.value)
                let _ = (signal
                |> deliverOnMainQueue).start(error: { [weak self, weak controller] error in
                    guard let self else {
                        return
                    }
                    if error.leftGiftUnlisted {
                        // Re-pricing cancelled the old listing: the gift is off sale now, whatever the price screen does.
                        dismissImpl?()
                        self.updateLocalResellAmounts(gift, price: nil)
                        if let controller {
                            presentGiftOnchainSaleError(context: context, error: error, controller: controller)
                        }
                        return
                    }
                    resellControllerImpl?()?.setInProgress(false)
                    if let presentingController = resellControllerImpl?() ?? controller {
                        presentGiftOnchainSaleError(context: context, error: error, controller: presentingController)
                    }
                }, completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    dismissImpl?()
                    self.updateLocalResellAmounts(gift, price: price)
                    if isListed {
                        presentToast("Premium/Collectible/Sell", presentationData.strings.Gift_Onchain_Reprice_Sent(giftTitle, formatTonAmountText(price.amount.value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: 2, formatString: presentationData.strings.Currency_Grams)).string)
                    } else {
                        presentToast("Premium/Collectible/Sell", presentationData.strings.Gift_Onchain_List_Sent(giftTitle).string)
                    }
                })
            })
            dismissImpl = { [weak resellController] in
                resellController?.dismiss(animated: true)
            }
            resellControllerImpl = { [weak resellController] in
                return resellController as? StarsWithdrawScreen
            }
            controller.push(resellController)
        }
        
        func viewUpgradedGift(messageId: EngineMessage.Id, delay: Bool) {
            guard let controller = self.getController(), let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            let _ = (self.context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId)
            )
            |> deliverOnMainQueue).start(next: { [weak self, weak navigationController] peer in
                guard let self, let navigationController, let peer else {
                    return
                }
                let action = {
                    self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always, useExisting: true, purposefulAction: {}, peekData: nil, forceAnimatedScroll: true))
                }
                
                if delay {
                    Queue.mainQueue().after(0.3) {
                        action()
                    }
                } else {
                    action()
                }
            })
        }
        
        
        func openUpgradeVariants(attribute: StarGift.UniqueGift.Attribute? = nil) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            
            var gift: StarGift?
            var selectedAttributes: [StarGift.UniqueGift.Attribute]?
            if let arguments = self.subject.arguments {
                gift = arguments.gift
                if case let .unique(uniqueGift) = arguments.gift {
                    selectedAttributes = uniqueGift.attributes
                }
            } else if case let .upgradePreview(genericGift, _, _) = self.subject {
                gift = .generic(genericGift)
            }
            
            guard let gift else {
                return
            }
            
            self.giftVariantsDisposable.set((self.context.engine.payments.getStarGiftUpgradeAttributes(giftId: gift.giftId)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] attributes in
                guard let self, let attributes else {
                    return
                }
                let variantsController = self.context.sharedContext.makeGiftUpgradeVariantsScreen(
                    context: self.context,
                    gift: gift,
                    crafted: false,
                    attributes: attributes,
                    selectedAttributes: selectedAttributes,
                    focusedAttribute: attribute
                )
                controller.push(variantsController)
            }))
        }
        
        func showAttributeInfo(tag: Any, text: String) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            controller.dismissAllTooltips()
            
            guard let sourceView = controller.node.hostView.findTaggedView(tag: tag), let absoluteLocation = sourceView.superview?.convert(sourceView.center, to: controller.view) else {
                return
            }
            
            let location = CGRect(origin: CGPoint(x: absoluteLocation.x, y: absoluteLocation.y - 12.0), size: CGSize())
            let tooltipController = TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: text), style: .wide, location: .point(location, .bottom), displayDuration: .default, inset: 16.0, shouldDismissOnTouch: { _, _ in
                return .dismiss(consume: false)
            })
            controller.present(tooltipController, in: .current)
        }
        
        func openMore() {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            guard let controlsView = controller.node.hostView.findTaggedView(tag: self.controlButtonsTag) as? GlassControlPanelComponent.View, let rightItemView = controlsView.rightItemView, rightItemView.itemView(id: AnyHashable("more")) != nil else {
                return
            }
            let sourceView = rightItemView.menuSourceView
            
            guard let arguments = self.subject.arguments else {
                return
            }
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            guard case let .unique(gift) = arguments.gift else {
                if self.canDeleteGift {
                    let items: [ContextMenuItem] = [
                        .action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_Delete, textColor: .destructive, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: nil)
                            
                            self?.deleteGift()
                        }))
                    ]
                    let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftViewContextReferenceContentSource(controller: controller, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
                    controller.presentInGlobalOverlay(contextController)
                }
                return
            }
            
            let link = "https://t.me/nft/\(gift.slug)"
            
            let _ = (self.context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: arguments.peerId ?? context.account.peerId)
            )
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, let controller = self.getController() as? GiftViewScreen else {
                    return
                }
                var items: [ContextMenuItem] = []
                let strings = presentationData.strings
                
                if let reference = arguments.reference, case .unique = arguments.gift, let togglePinnedToTop = controller.togglePinnedToTop, let pinnedToTop = arguments.pinnedToTop {
                    items.append(.action(ContextMenuActionItem(text: pinnedToTop ? strings.PeerInfo_Gifts_Context_Unpin : strings.PeerInfo_Gifts_Context_Pin , icon: { theme in generateTintedImage(image: UIImage(bundleImageName: pinnedToTop ? "Chat/Context Menu/Unpin" : "Chat/Context Menu/Pin"), color: theme.contextMenu.primaryColor) }, action: { [weak self, weak controller] c, f in
                        c?.dismiss(completion: { [weak self, weak controller] in
                            guard let self, let controller else {
                                return
                            }
                            
                            let pinnedToTop = !pinnedToTop
                            if togglePinnedToTop(reference, pinnedToTop) {
                                if pinnedToTop {
                                    controller.dismissAnimated()
                                } else {
                                    let toastText = strings.PeerInfo_Gifts_ToastUnpinned_Text
                                    controller.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_toastunpin", scale: 0.06, colors: [:], title: nil, text: toastText, customUndoText: nil, timeout: 5), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                                    if case let .profileGift(peerId, gift) = self.subject {
                                        self.subject = .profileGift(peerId, gift.withPinnedToTop(false))
                                    }
                                }
                            }
                        })
                    })))
                }
                                
                if case let .unique(gift) = arguments.gift, let resellAmount = gift.resellAmounts?.first, resellAmount.amount.value > 0 {
                    if arguments.reference != nil || gift.owner?.peerId == self.context.account.peerId || self.canSellOnchain(gift) {
                        items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_ChangePrice, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/PriceTag"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: nil)
                            
                            self?.resellGift(update: true)
                        })))
                    }
                }
                
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_CopyLink, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Link"), color: theme.contextMenu.primaryColor)
                }, action: { [weak controller] c, _ in
                    c?.dismiss(completion: nil)
                    
                    UIPasteboard.general.string = link
                    
                    controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                })))
                
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_Share, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, _ in
                    c?.dismiss(completion: nil)
                    
                    self?.shareGift()
                })))
                
                if let displayed = self.onchainProfileDisplayState(gift) {
                    items.append(.action(ContextMenuActionItem(text: displayed ? strings.Gift_View_Context_HideFromProfile : strings.Gift_View_Context_ShowOnProfile, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: displayed ? "Peer Info/HideIcon" : "Peer Info/ShowIcon"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, _ in
                        c?.dismiss(completion: nil)
                        
                        self?.updateSavedToProfile(!displayed)
                    })))
                }
                          
                if self.canCraft(gift: arguments.gift, canCraftDate: arguments.canCraftDate) {
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_Craft, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Premium/Craft/Craft"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, _ in
                        c?.dismiss(completion: nil)
                        
                        self?.craftGift()
                    })))
                }
                
                // Never on a gift opened from the user's own profile, whatever its owner address is.
                var isOwnProfileGift = false
                if case let .profileGift(peerId, _) = self.subject, peerId == self.context.account.peerId {
                    isOwnProfileGift = true
                }
                if case let .unique(uniqueGift) = arguments.gift, !isOwnProfileGift, canMakeStarGiftOnchainOffer(context: self.context, gift: uniqueGift) {
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_BuyOffer, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Media Grid/Paid"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, _ in
                        c?.dismiss(completion: nil)
                        
                        self?.openGiftOnchainBuyOffer()
                    })))
                }
                
                if case let .unique(uniqueGift) = arguments.gift, case let .peerId(ownerPeerId) = uniqueGift.owner, ownerPeerId != self.context.account.peerId, uniqueGift.minOfferStars != nil {
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_BuyOffer, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Media Grid/Paid"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, _ in
                        c?.dismiss(completion: nil)
                        
                        self?.openGiftBuyOffer()
                    })))
                }
                                
                if gift.flags.contains(.isThemeAvailable) {
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_SetAsTheme, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ApplyTheme"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, _ in
                        c?.dismiss(completion: nil)
                        
                        self?.setAsGiftTheme()
                    })))
                }
                
                if arguments.transferStars != nil || self.isMyWalletGift(gift) {
                    if case let .channel(channel) = peer, !channel.flags.contains(.isCreator) {
                        
                    } else {
                        items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_Transfer, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Replace"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] c, _ in
                            c?.dismiss(completion: nil)
                            
                            self?.transferGift()
                        })))
                    }
                }
                                
                // Only when the owner is a known peer: a gift owned by a name or an address has no profile to open.
                if let _ = arguments.resellAmounts, case let .uniqueGift(uniqueGift, recipientPeerId) = subject, let _ = recipientPeerId, case .peerId = uniqueGift.owner {
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_View_Context_ViewInProfile, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/ShowIcon"), color: theme.contextMenu.primaryColor)
                    }, action: { [weak self] c, _ in
                        c?.dismiss(completion: nil)
                        
                        guard let self,  case let .peerId(peerId) = uniqueGift.owner else {
                            return
                        }
                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                        |> deliverOnMainQueue).start(next: { [weak self] peer in
                            guard let self, let peer else {
                                return
                            }
                            self.openPeer(peer, gifts: true)
                            Queue.mainQueue().after(0.6) {
                                controller.dismiss(animated: false, completion: nil)
                            }
                        })
                    })))
                }
                
                let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftViewContextReferenceContentSource(controller: controller, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
                controller.presentInGlobalOverlay(contextController)
            })
        }
        
        func dismiss(animated: Bool) {
            guard let controller = self.getController() as? GiftViewScreen else {
                return
            }
            if animated {
                controller.dismissAllTooltips()
                controller.dismissBalanceOverlay()
                controller.requestLayout(forceUpdate: true, transition: .easeInOut(duration: 0.3).withUserData(ViewControllerComponentContainer.AnimateOutTransition()))
                self.animateOut.invoke(Action { [weak controller] _ in
                    controller?.dismiss(completion: nil)
                })
            } else {
                controller.dismiss(animated: false)
            }
        }
        
        func requestWearPreview() {
            self.inWearPreview = true
            self.updated(transition: .spring(duration: 0.4))
        }
        
        func commitWear(_ uniqueGift: StarGift.UniqueGift) {
            self.pendingWear = true
            self.pendingTakeOff = false
            self.inWearPreview = false
            self.updated(transition: .spring(duration: 0.4))
            
            if let arguments = self.subject.arguments, let peerId = arguments.peerId, peerId.namespace == Namespaces.Peer.CloudChannel {
                let _ = self.context.engine.peers.updatePeerStarGiftStatus(peerId: peerId, starGift: uniqueGift, expirationDate: nil).startStandalone()
            } else {
                let _ = self.context.engine.accountData.setStarGiftStatus(starGift: uniqueGift, expirationDate: nil).startStandalone()
            }
            
            let _ = ApplicationSpecificNotice.incrementStarGiftWearTips(accountManager: self.context.sharedContext.accountManager).startStandalone()
        }
        
        func commitTakeOff() {
            self.pendingTakeOff = true
            self.pendingWear = false
            self.updated(transition: .spring(duration: 0.4))
            
            if let arguments = self.subject.arguments, let peerId = arguments.peerId, peerId.namespace == Namespaces.Peer.CloudChannel {
                let _ = self.context.engine.peers.updatePeerEmojiStatus(peerId: peerId, fileId: nil, expirationDate: nil).startStandalone()
            } else {
                let _ = self.context.engine.accountData.setEmojiStatus(file: nil, expirationDate: nil).startStandalone()
            }
        }
        
        private func fetchUpgradeForm() {
            guard let reference = self.subject.arguments?.reference else {
                return
            }
            self.upgradeForm = nil
            self.upgradeFormDisposable = (self.context.engine.payments.fetchBotPaymentForm(source: .starGiftUpgrade(keepOriginalInfo: false, reference: reference), themeParams: nil)
            |> deliverOnMainQueue).start(next: { [weak self] paymentForm in
                guard let self else {
                    return
                }
                self.upgradeForm = paymentForm
                self.updated()
                
                if self.scheduledUpgradeCommit {
                    self.scheduledUpgradeCommit = false
                    self.commitUpgrade()
                }
            })
        }
        
        private(set) var effectiveUpgradePrice: StarGiftUpgradePreview.Price?
        private(set) var nextUpgradePrice: StarGiftUpgradePreview.Price?
        
        func upgradePreviewTimerTick() {
            guard let upgradePreview = self.upgradePreview, let gift = self.subject.arguments?.gift, case let .generic(gift) = gift else {
                return
            }
            let context = self.context
            var transition: ComponentTransition = .immediate
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            if let currentPrice = self.effectiveUpgradePrice {
                if let price = upgradePreview.nextPrices.reversed().first(where: { currentTime >= $0.date  }) {
                    if price.stars != currentPrice.stars {
                        self.effectiveUpgradePrice = price
                        if let nextPrice = upgradePreview.nextPrices.first(where: { $0.stars < price.stars }) {
                            self.nextUpgradePrice = nextPrice
                        } else {
                            transition = .spring(duration: 0.4)
                            self.nextUpgradePrice = nil
                        }
                        if upgradePreview.nextPrices[upgradePreview.nextPrices.count - 2] == price {
                            self.upgradePreviewDisposable.add((context.engine.payments.starGiftUpgradePreview(giftId: gift.id)
                            |> deliverOnMainQueue).start(next: { [weak self] nextUpgradePreview in
                                guard let self, let nextUpgradePreview else {
                                    return
                                }
                                self.upgradePreview = nextUpgradePreview.withAttributes(upgradePreview.attributes)
                            }))
                        }
                        
                        self.fetchUpgradeForm()
                    }
                } else {
                    self.upgradePreviewTimer?.invalidate()
                    self.upgradePreviewTimer = nil
                }
            } else if let price = upgradePreview.nextPrices.reversed().first(where: { currentTime >= $0.date}) {
                self.effectiveUpgradePrice = price
                if let nextPrice = upgradePreview.nextPrices.first(where: { $0.stars < price.stars }) {
                    self.nextUpgradePrice = nextPrice
                }
            }
                        
            self.updated(transition: transition)
        }
        
        func requestUpgradePreview() {
            if let _ = self.upgradePreview {
                self.context.starsContext?.load(force: false)
                
                self.inUpgradePreview = true
                self.updated(transition: .spring(duration: 0.4))
                
                if let controller = self.getController() as? GiftViewScreen, self.upgradeForm != nil {
                    controller.showBalance = true
                }
            } else {
                self.scheduledUpgradePreview = true
                
                self.inProgress = true
                self.updated()
            }
        }
        
        func cancelUpgradePreview() {
            self.inUpgradePreview = false
            self.updated(transition: .spring(duration: 0.4))
            
            if let controller = self.getController() as? GiftViewScreen {
                controller.showBalance = false
            }
        }
        
        /// `recipient` sends the gift to someone else ("Send as a Gift" in the Gift Market), through the message
        /// screen, which `presentingController` (the recipient picker) shows.
        func commitBuy(acceptedPrice: CurrencyAmount? = nil, skipConfirmation: Bool = false, recipient: EnginePeer.Id? = nil, presentingController: ViewController? = nil) {
            guard case let .unique(uniqueGift) = self.subject.arguments?.gift, let controller = self.getController() as? GiftViewScreen else {
                return
            }
            
            let context = self.context
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"
            
            // The recipient picker is over this sheet while sending to someone else.
            let alertHost: ViewController = presentingController ?? controller
            if let resellTooEarlyTimestamp = self.resellTooEarlyTimestamp {
                let dateString = stringForFullDate(timestamp: resellTooEarlyTimestamp, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
                let alertController = textAlertController(
                    context: context,
                    title: presentationData.strings.Gift_Buy_ErrorTooEarly_Title,
                    text: presentationData.strings.Gift_Buy_ErrorTooEarly_Text(dateString).string,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                    ],
                    parseMarkdown: true
                )
                alertHost.present(alertController, in: .window(.root))
                return
            }
            
            guard self.buyForm != nil || uniqueGift.flags.contains(.isOnchainSale) else {
                let alertController = textAlertController(
                    context: context,
                    title: nil,
                    text: presentationData.strings.Gift_Buy_ErrorUnknown,
                    actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})],
                    parseMarkdown: true
                )
                alertHost.present(alertController, in: .window(.root))
                return
            }
            
            let recipientPeerId = recipient ?? self.recipientPeerId ?? self.context.account.peerId
            let getController: () -> ViewController?
            if let presentingController {
                getController = { [weak presentingController] in
                    return presentingController
                }
            } else {
                getController = self.getController
            }
            buyStarGiftImpl(
                context: self.context,
                recipientPeerId: recipientPeerId,
                uniqueGift: uniqueGift,
                // Sent to someone else, the confirmation is over the message screen, not this sheet: it lists the
                // attributes itself.
                showAttributes: recipient != nil,
                acceptedPrice: acceptedPrice,
                skipConfirmation: skipConfirmation,
                // The Gift Market buys for the user at once, with no message (a gift with one is "Send as a Gift").
                skipMessage: controller.isMarket && recipient == nil,
                starsTopUpOptions: self.starsTopUpOptionsPromise.get(),
                buyGift: controller.buyGift,
                getController: getController,
                updateProgress: { [weak self] progress in
                    guard let self else {
                        return
                    }
                    self.inProgress = progress
                    self.updated()
                },
                updateIsBalanceVisible: { [weak controller] isVisible in
                    guard let controller else {
                        return
                    }
                    if let balanceView = controller.balanceOverlay.view {
                        balanceView.isHidden = !isVisible
                    }
                },
                purchaseSentFromWallet: { [weak controller] in
                    // A Stars listing paid with Grams from the wallet does not go through the list's buyStarGift:
                    // the lot leaves the store or profile list it was opened from, as an on-chain lot does.
                    controller?.onchainPurchaseSent?(uniqueGift)
                    controller?.profileGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                },
                completion: { [weak controller] in
                    guard let controller else {
                        return
                    }
                    
                    if uniqueGift.flags.contains(.isOnchainSale) {
                        // The purchase is only sent: the "purchase sent" toast already says the gift arrives once the
                        // network confirms it, so there is nothing to celebrate or navigate to yet.
                        controller.onchainPurchaseSent?(uniqueGift)
                        // Bought from a profile: the gift leaves that profile's list, as it does when it is bought
                        // through the list's own buyStarGift (which a purchase from the wallet does not go through).
                        controller.profileGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                        controller.dismissAnimated()
                        return
                    }
                    
                    var animationFile: TelegramMediaFile?
                    for attribute in uniqueGift.attributes {
                        if case let .model(_, file, _, _) = attribute {
                            animationFile = file
                            break
                        }
                    }
                    
                    if let navigationController = controller.navigationController as? NavigationController {
                        if recipientPeerId == context.account.peerId {
                            controller.dismissAnimated()
                            
                            navigationController.view.addSubview(ConfettiView(frame: navigationController.view.bounds))
                            
                            Queue.mainQueue().after(0.5, {
                                if let lastController = navigationController.viewControllers.last as? ViewController, let animationFile {
                                    let resultController = UndoOverlayController(
                                        presentationData: presentationData,
                                        content: .sticker(context: context, file: animationFile, loop: false, title: presentationData.strings.Gift_View_Resale_SuccessYou_Title, text: presentationData.strings.Gift_View_Resale_SuccessYou_Text(giftTitle).string, undoText: nil, customAction: nil),
                                        elevatedLayout: !(lastController is ChatController),
                                        action: {  _ in
                                            return true
                                        }
                                    )
                                    lastController.present(resultController, in: .current)
                                }
                            })
                        } else {
                            let navigateToChat = {
                                var controllers = Array(navigationController.viewControllers.prefix(1))
                                let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: recipientPeerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                                chatController.hintPlayNextOutgoingGift()
                                controllers.append(chatController)
                                navigationController.setViewControllers(controllers, animated: true)
                                
                                Queue.mainQueue().after(0.5, { [navigationController] in
                                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: recipientPeerId))
                                    |> deliverOnMainQueue).start(next: { [weak navigationController] peer in
                                        if let peer, let lastController = navigationController?.viewControllers.last as? ViewController, let animationFile {
                                            let resultController = UndoOverlayController(
                                                presentationData: presentationData,
                                                content: .sticker(context: context, file: animationFile, loop: false, title: presentationData.strings.Gift_View_Resale_Success_Title, text: presentationData.strings.Gift_View_Resale_Success_Text(peer.compactDisplayTitle).string, undoText: nil, customAction: nil),
                                                elevatedLayout: !(lastController is ChatController),
                                                action: {  _ in
                                                    return true
                                                }
                                            )
                                            lastController.present(resultController, in: .current)
                                        }
                                    })
                                })
                            }
                            if recipientPeerId.namespace == Namespaces.Peer.CloudUser {
                                let _ = (ApplicationSpecificNotice.incrementDismissedBirthdayPremiumGiftTip(accountManager: context.sharedContext.accountManager, peerId: recipientPeerId, timestamp: Int32(Date().timeIntervalSince1970))
                                |> deliverOnMainQueue).startStandalone(completed: navigateToChat)
                            } else {
                                navigateToChat()
                            }
                        }
                    }
                }
            )
        }
        
        /// "Send as a Gift" in the Gift Market: pick a user, then the message screen, then the confirmation.
        func sendAsGift() {
            guard let controller = self.getController() as? GiftViewScreen, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            let peerController = self.context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: self.context, filter: [.excludeRecent, .doNotSearchMessages], requestPeerType: [.user(.init(isBot: false, isPremium: nil))], hasContactSelector: false, hasCreation: false))
            peerController.peerSelected = { [weak self, weak peerController] peer, _ in
                guard let self, let peerController else {
                    return
                }
                self.commitBuy(recipient: peer.id, presentingController: peerController)
            }
            navigationController.pushViewController(peerController)
        }
        
        func skipAnimation() {
            guard let arguments = self.subject.arguments, case let .unique(uniqueGift) = arguments.gift else {
                return
            }
            self.canSkip = false
            self.revealedNumberDigits = "\(uniqueGift.number)".count
            self.revealedAttributes.insert(.backdrop)
            self.revealedAttributes.insert(.pattern)
            self.revealedAttributes.insert(.model)
            
            self.updated(transition: .easeInOut(duration: 0.2))
        }
        
        func commitUpgrade() {
            let duration = Double.random(in: 0.85 ..< 2.25)
            let firstFraction = Double.random(in: 0.2 ..< 0.4)
            let secondFraction = Double.random(in: 0.2 ..< 0.4)
            let thirdFraction = 1.0 - firstFraction - secondFraction
            let firstDuration = duration * firstFraction
            let secondDuration = duration * secondFraction
            let thirdDuration = duration * thirdFraction
            
            if self.testUpgradeAnimation, let arguments = self.subject.arguments, case let .unique(uniqueGift) = arguments.gift {
                self.inProgress = true
                self.updated()
                
                if let controller = self.getController() as? GiftViewScreen {
                    controller.showBalance = false
                }
                
                Queue.mainQueue().after(0.5, {
                    self.canSkip = true
                    self.updated(transition: .immediate)
                    
                    self.inProgress = false
                    self.inUpgradePreview = false
                    
                    self.justUpgraded = true
                    self.revealedNumberDigits = -1
                    
                    for i in 0 ..< "\(uniqueGift.number)".count {
                        Queue.mainQueue().after(0.2 + Double(i) * 0.3) {
                            self.revealedNumberDigits += 1
                            self.updated(transition: .immediate)
                        }
                    }
                    
                    Queue.mainQueue().after(firstDuration) {
                        self.revealedAttributes.insert(.backdrop)
                        self.updated(transition: .immediate)
                        
                        Queue.mainQueue().after(secondDuration) {
                            self.revealedAttributes.insert(.pattern)
                            self.updated(transition: .immediate)
                            
                            Queue.mainQueue().after(thirdDuration) {
                                self.revealedAttributes.insert(.model)
                                self.updated(transition: .immediate)

                                Queue.mainQueue().after(0.55) {
                                    self.canSkip = false
                                    self.updated(transition: .easeInOut(duration: 0.2))
                                }
                                
                                Queue.mainQueue().after(0.6) {
                                    if let controller = self.getController() as? GiftViewScreen {
                                        controller.animateSuccess()
                                    }
                                }
                            }
                        }
                    }
                    
                    self.updated(transition: .spring(duration: 0.4))
                })
                return
            }
            
            guard let arguments = self.subject.arguments, let peerId = arguments.peerId, let starsContext = self.context.starsContext, let starsState = starsContext.currentState else {
                return
            }
                        
            let proceed: (Int64?) -> Void = { [weak self, starsContext] formId in
                guard let self, let controller = self.getController() as? GiftViewScreen else {
                    return
                }
                self.inProgress = true
                self.updated()
                
                controller.showBalance = false
                
                let upgradeGiftImpl: ((Int64?, Bool) -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError>)
                if let upgradeGift = controller.upgradeGift {
                    guard let reference = arguments.reference else {
                        return
                    }
                    upgradeGiftImpl = { formId, keepOriginalInfo in
                        return upgradeGift(formId, reference, keepOriginalInfo)
                    }
                } else {
                    guard let reference = arguments.reference else {
                        return
                    }
                    upgradeGiftImpl = { formId, keepOriginalInfo in
                        return self.context.engine.payments.upgradeStarGift(formId: formId, reference: reference, keepOriginalInfo: keepOriginalInfo)
                    }
                }
            
                self.upgradeDisposable = (upgradeGiftImpl(formId, self.keepOriginalInfo)
                |> deliverOnMainQueue).start(next: { [weak self, weak starsContext] result in
                    guard let self, let controller = self.getController() as? GiftViewScreen else {
                        return
                    }
                    self.canSkip = true
                    self.updated(transition: .immediate)
                    
                    self.inProgress = false
                    self.inUpgradePreview = false
                    
                    if let reference = arguments.reference {
                        controller.upgradedGiftReferences.insert(reference)
                        self.nextGiftToUpgrade = controller.nextUpgradableGift
                    }
                     
                    self.justUpgraded = true
                    self.revealedNumberDigits = -1
                    
                    if case let .unique(uniqueGift) = result.gift {
                        for i in 0 ..< "\(uniqueGift.number)".count {
                            Queue.mainQueue().after(0.2 + Double(i) * 0.3) {
                                self.revealedNumberDigits += 1
                                self.updated(transition: .immediate)
                            }
                        }
                    }
                    
                    Queue.mainQueue().after(firstDuration) {
                        self.revealedAttributes.insert(.backdrop)
                        self.updated(transition: .immediate)
                        
                        Queue.mainQueue().after(secondDuration) {
                            self.revealedAttributes.insert(.pattern)
                            self.updated(transition: .immediate)
                            
                            Queue.mainQueue().after(thirdDuration) {
                                self.revealedAttributes.insert(.model)
                                self.updated(transition: .immediate)

                                Queue.mainQueue().after(0.55) {
                                    self.canSkip = false
                                    self.updated(transition: .easeInOut(duration: 0.2))
                                }
                                
                                Queue.mainQueue().after(0.6) {
                                    if let controller = self.getController() as? GiftViewScreen {
                                        controller.animateSuccess()
                                    }
                                }
                            }
                        }
                    }
                    
                    self.subject = .profileGift(peerId, result)
                    self.updated(transition: .spring(duration: 0.4))
                    
                    Queue.mainQueue().after(2.5) {
                        starsContext?.load(force: true)
                    }
                }, error: { [weak self] error in
                    guard let self else {
                        return
                    }
                    self.inProgress = false
                    self.scheduledUpgradeCommit = false
                    self.updated()

                    let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                    let text: String
                    switch error {
                    case .generic:
                        text = presentationData.strings.Login_UnknownError
                    case .alreadyUpgraded:
                        text = presentationData.strings.Login_UnknownError
                    }
                    if let controller = self.getController() as? GiftViewScreen {
                        controller.showBalance = self.inUpgradePreview && self.upgradeForm != nil
                        controller.present(textAlertController(
                            context: self.context,
                            title: nil,
                            text: text,
                            actions: [
                                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                            ],
                            parseMarkdown: false
                        ), in: .window(.root))
                    }
                })
            }
            
            if let upgradeStars = arguments.upgradeStars, upgradeStars > 0 {
                proceed(nil)
            } else if let upgradeForm = self.upgradeForm, let price = upgradeForm.invoice.prices.first?.amount {
                if starsState.balance < StarsAmount(value: price, nanos: 0) {
                    let _ = (self.starsTopUpOptionsPromise.get()
                    |> filter { $0 != nil }
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { [weak self, starsContext] options in
                        guard let self, let controller = self.getController() else {
                            return
                        }
                        let purchaseController = self.context.sharedContext.makeStarsPurchaseScreen(
                            context: self.context,
                            starsContext: starsContext,
                            options: options ?? [],
                            purpose: .upgradeStarGift(requiredStars: price),
                            targetPeerId: nil,
                            customTheme: nil,
                            completion: { [weak self, weak starsContext] stars in
                                guard let self, let starsContext else {
                                    return
                                }
                                self.inProgress = true
                                self.updated()
                                
                                starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                                let _ = (starsContext.onUpdate
                                |> deliverOnMainQueue).start(next: {
                                    proceed(upgradeForm.id)
                                })
                            }
                        )
                        controller.push(purchaseController)
                    })
                } else {
                    proceed(upgradeForm.id)
                }
            } else {
                self.scheduledUpgradeCommit = true
                
                self.inProgress = true
                self.updated()
                
                Queue.mainQueue().after(5.0, {
                    if self.scheduledUpgradeCommit {
                        self.scheduledUpgradeCommit = false
                        self.inProgress = false
                        self.updated()
                        
                        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                        let alertController = textAlertController(
                            context: self.context,
                            title: nil,
                            text: presentationData.strings.Login_UnknownError,
                            actions: [
                                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                            ],
                            parseMarkdown: true
                        )
                        if let controller = self.getController() {
                            controller.present(alertController, in: .window(.root))
                        }
                    }
                })
            }
        }
        
        func openUpgradePricePreview() {
            guard let controller = self.getController(), let upgradePreview = self.upgradePreview else {
                return
            }
            let costController = GiftUpgradeCostScreen(context: self.context, upgradePreview: upgradePreview)
            controller.push(costController)
        }
                
        func commitPrepaidUpgrade() {
            guard let arguments = self.subject.arguments, let controller = self.getController() as? GiftViewScreen, let peerId = arguments.peerId, let prepaidUpgradeHash = arguments.prepaidUpgradeHash, let starsContext = self.context.starsContext, let starsState = starsContext.currentState else {
                return
            }
            guard case let .generic(gift) = arguments.gift else {
                return
            }
            guard let gift = self.starGiftsMap[gift.id], let price = gift.upgradeStars else {
                return
            }
            let context = self.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let proceed: () -> Void = { [weak self, weak starsContext, controller] in
                guard let self else {
                    return
                }
                self.inProgress = true
                self.updated()
                     
                let source: BotPaymentInvoiceSource = .starGiftPrepaidUpgrade(peerId: peerId, hash: prepaidUpgradeHash)
                let signal = context.engine.payments.fetchBotPaymentForm(source: source, themeParams: nil)
                |> map(Optional.init)
                |> `catch` { _ in
                    return .single(nil)
                }
                |> mapToSignal { paymentForm in
                    if let paymentForm {
                        return context.engine.payments.sendStarsPaymentForm(formId: paymentForm.id, source: source)
                    } else {
                        return .fail(.generic)
                    }
                }
                
                self.upgradeDisposable = (signal
                |> deliverOnMainQueue).start(next: { [weak self, weak controller, weak starsContext] result in
                    guard let self else {
                        return
                    }
                    Queue.mainQueue().after(2.5) {
                        starsContext?.load(force: true)
                    }
                    
                    let navigationController = controller?.navigationController as? NavigationController
                    let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).start(next: { [weak self, weak navigationController] peer in
                        guard let self, let peer else {
                            return
                        }
                        self.openPeer(peer, gifts: false, dismiss: true)
                        
                        Queue.mainQueue().after(0.5) {
                            if let lastController = navigationController?.viewControllers.last as? ViewController {
                                let resultController = UndoOverlayController(
                                    presentationData: presentationData,
                                    content: .sticker(
                                        context: context,
                                        file: gift.file,
                                        loop: false,
                                        title: nil,
                                        text: presentationData.strings.Gift_Upgrade_Gift_Sent_Text,
                                        undoText: presentationData.strings.Gift_Upgrade_Gift_Sent_GiftMore,
                                        customAction: nil
                                    ),
                                    elevatedLayout: !(lastController is ChatController),
                                    action: { [weak navigationController, weak lastController] action in
                                        if case .undo = action, let navigationController {
                                            let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                                            |> deliverOnMainQueue).start(next: { [weak navigationController] peer in
                                                guard let peer, let navigationController else {
                                                    return
                                                }
                                                // The state isn't on the main actor. The source is the screen the toast is on.
                                                Task { @MainActor in
                                                    context.sharedContext.pushPeerInfoController(context: context, peer: peer, mode: .upgradableGifts, source: lastController, push: { controller in
                                                        navigationController.pushViewController(controller, animated: true)
                                                    })
                                                }
                                            })
                                        }
                                        return true
                                    }
                                )
                                lastController.present(resultController, in: .current)
                            }
                        }
                    })
                }, error: { _ in
                    
                })
            }
            
            if starsState.balance < StarsAmount(value: price, nanos: 0) {
                let _ = (self.starsTopUpOptionsPromise.get()
                |> filter { $0 != nil }
                |> take(1)
                |> deliverOnMainQueue).startStandalone(next: { [weak self, weak controller, starsContext] options in
                    guard let self, let controller else {
                        return
                    }
                    let purchaseController = self.context.sharedContext.makeStarsPurchaseScreen(
                        context: self.context,
                        starsContext: starsContext,
                        options: options ?? [],
                        purpose: .upgradeStarGift(requiredStars: price),
                        targetPeerId: nil,
                        customTheme: nil,
                        completion: { [weak self, weak starsContext] stars in
                            guard let self, let starsContext else {
                                return
                            }
                            self.inProgress = true
                            self.updated()
                            
                            starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                            let _ = (starsContext.onUpdate
                            |> deliverOnMainQueue).start(next: {
                                proceed()
                            })
                        }
                    )
                    controller.push(purchaseController)
                })
            } else {
                proceed()
            }
        }
        
        func switchToNextUpgradable() {
            if let controller = self.getController() as? GiftViewScreen {
                controller.switchToNextUpgradable()
            }
        }
        
        /// A gift held in a wallet: a direct on-chain offer to its owner, paid from the built-in wallet.
        func openGiftOnchainBuyOffer() {
            guard let gift = self.subject.arguments?.gift, case let .unique(uniqueGift) = gift else {
                return
            }
            openStarGiftOnchainOfferScreen(context: self.context, gift: uniqueGift, getController: { [weak self] in
                return self?.getController()
            })
        }
        
        func openGiftBuyOffer() {
            guard let gift = self.subject.arguments?.gift, case let .unique(uniqueGift) = gift, case let .peerId(ownerPeerId) = uniqueGift.owner, let controller = self.getController() else {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: ownerPeerId))
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, let peer else {
                    return
                }
                let buyController = self.context.sharedContext.makeStarsWithdrawalScreen(context: self.context, subject: .starGiftOffer(peer: peer, gift: uniqueGift, completion: { [weak self, controller] amount, duration in
                    guard let self else {
                        return
                    }
                    
                    let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.SendPaidMessageStars(id: peer.id))
                    |> deliverOnMainQueue).start(next: { [weak self, weak controller] sendPaidMessageStars in
                        guard let self else {
                            return
                        }
                        let action: (Int64?) -> Void = { allowPaidStars in
                            self.commitGiftBuyOffer(peer: peer, price: amount, duration: duration, allowPaidStars: allowPaidStars)
                        }
                        if let sendPaidMessageStars, sendPaidMessageStars.value > 0 {
                            let alertController = chatMessagePaymentAlertController(
                                context: nil,
                                presentationData: presentationData,
                                updatedPresentationData: nil,
                                peers: [EngineRenderedPeer(peer: peer)],
                                count: 1,
                                amount: sendPaidMessageStars,
                                totalAmount: nil,
                                hasCheck: false,
                                navigationController: controller?.navigationController as? NavigationController,
                                completion: { _ in
                                    action(sendPaidMessageStars.value)
                                }
                            )
                            controller?.present(alertController, in: .window(.root))
                        } else {
                            action(nil)
                        }
                    })
                }))
                controller.push(buyController)
            })
        }
        
        func commitGiftBuyOffer(peer: EnginePeer, price: CurrencyAmount, duration: Int32, allowPaidStars: Int64?) {
            guard let gift = self.subject.arguments?.gift, case let .unique(uniqueGift) = gift, let starsContext = self.context.starsContext, let starsState = starsContext.currentState else {
                return
            }
            
            let context = self.context
            let proceed = { [weak self, weak starsContext] in
                guard let self else {
                    return
                }
                self.upgradeDisposable = (context.engine.payments.sendStarGiftOffer(peerId: peer.id, slug: uniqueGift.slug, amount: price, duration: duration, allowPaidStars: allowPaidStars)
                |> deliverOnMainQueue).start(error: { _ in
                }, completed: { [weak self, weak starsContext] in
                    guard let self else {
                        return
                    }
                    Queue.mainQueue().after(2.5) {
                        starsContext?.load(force: true)
                    }
                    self.openPeer(peer, dismiss: true)
                })
            }
            
            if price.currency == .stars, starsState.balance < price.amount {
                let _ = (self.starsTopUpOptionsPromise.get()
                 |> filter { $0 != nil }
                 |> take(1)
                 |> deliverOnMainQueue).startStandalone(next: { [weak self, starsContext] options in
                    guard let self, let controller = self.getController() else {
                        return
                    }
                    var finalStars = price.amount.value
                    if let allowPaidStars {
                        finalStars += allowPaidStars
                    }
                    let purchaseController = context.sharedContext.makeStarsPurchaseScreen(
                        context: context,
                        starsContext: starsContext,
                        options: options ?? [],
                        purpose: .starGiftOffer(requiredStars: finalStars),
                        targetPeerId: nil,
                        customTheme: nil,
                        completion: { [weak self, weak starsContext] stars in
                            guard let self, let starsContext else {
                                return
                            }
                            self.inProgress = true
                            self.updated()
                            
                            starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                            let _ = (starsContext.onUpdate
                            |> deliverOnMainQueue).start(next: { [weak self] in
                                guard let self else {
                                    return
                                }
                                Queue.mainQueue().after(0.1, { [weak self] in
                                    guard let self, let starsContext = self.context.starsContext, let starsState = starsContext.currentState else {
                                        return
                                    }
                                    if starsState.balance < price.amount {
                                        self.inProgress = false
                                        self.updated()
                                        
                                        self.commitGiftBuyOffer(peer: peer, price: price, duration: duration, allowPaidStars: allowPaidStars)
                                    } else {
                                        proceed()
                                    }
                                });
                            })
                        }
                    )
                    controller.push(purchaseController)
                })
            } else if price.currency == .ton, let tonState = context.tonContext?.currentState, tonState.balance < price.amount {
                guard let controller = self.getController() else {
                    return
                }
                let needed = price.amount - tonState.balance
                var fragmentUrl = "https://fragment.com/ads/topup"
                if let data = self.context.currentAppConfiguration.with({ $0 }).data, let value = data["ton_topup_url"] as? String {
                    fragmentUrl = value
                }
                controller.push(BalanceNeededScreen(
                    context: self.context,
                    amount: needed,
                    buttonAction: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.context.sharedContext.applicationBindings.openUrl(fragmentUrl)
                    }
                ))
            } else {
                proceed()
            }
        }
    }
    
    func makeState() -> State {
        return State(context: self.context, subject: self.subject, animateOut: self.animateOut, getController: self.getController)
    }
    
    static var body: Body {
        let animation = Child(GiftCompositionComponent.self)
        let title = Child(MultilineTextComponent.self)
        let subtitle = Child(MultilineTextComponent.self)
        
        let descriptionButton = Child(PlainButtonComponent.self)
        let giftMessageSenderButtonChild = Child(PlainButtonComponent.self)
        let description = Child(MultilineTextComponent.self)
        let animatedDescription = Child(HStack<Empty>.self)
        let giftMessageBackground = Child(Image.self)
        let giftMessageTextComponent = Child(SelectableGiftMessageTextComponent.self)
        let giftMessageAvatar = Child(PlainButtonComponent.self)
        
        let transferButton = Child(HeaderButtonComponent.self)
        let wearButton = Child(HeaderButtonComponent.self)
        let resellButton = Child(HeaderButtonComponent.self)
        
        let wearAvatar = Child(AvatarComponent.self)
        let wearPeerName = Child(MultilineTextComponent.self)
        let wearTitle = Child(MultilineTextComponent.self)
        let wearDescription = Child(MultilineTextComponent.self)
        let wearPerks = Child(List<Empty>.self)
        
        let hostedDescription = Child(MultilineTextComponent.self)
        let hiddenText = Child(MultilineTextComponent.self)
        let table = Child(TableComponent.self)
        let additionalText = Child(MultilineTextComponent.self)
        
        let upgradeTitle = Child(MultilineTextComponent.self)
        let upgradeDescription = Child(GlassBarButtonComponent.self)
        let upgradePerks = Child(List<Empty>.self)
        let upgradeKeepName = Child(PlainButtonComponent.self)
        let upgradeDescriptionMeasure = Child(MultilineTextComponent.self)
        
        let priceButtonMeasure = Child(MultilineTextWithEntitiesComponent.self)
        let priceButton = Child(GlassBarButtonComponent.self)
    
        let spaceRegex = try? NSRegularExpression(pattern: "\\[(.*?)\\]", options: [])
        
        let giftCompositionExternalState = GiftCompositionComponent.ExternalState()
        
        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            
            let component = context.component
            let theme = environment.theme
            let strings = environment.strings
            let dateTimeFormat = environment.dateTimeFormat
            let nameDisplayOrder = component.context.sharedContext.currentPresentationData.with { $0 }.nameDisplayOrder
            let controller = environment.controller
            
            let state = context.state
            let subject = state.subject

            let canCopyGiftMessageText: Bool
            if case let .message(message) = subject {
                canCopyGiftMessageText = !message._asMessage().isCopyProtected()
            } else {
                canCopyGiftMessageText = true
            }
            
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            
            var titleString: String
            var subtitleString: String?
            var animationFile: TelegramMediaFile?
            let stars: Int64
            let convertStars: Int64?
            let text: String?
            let entities: [MessageTextEntity]?
            let giftMessageText: String?
            let giftMessageEntities: [MessageTextEntity]?
            var limitRemains: Int32?
            let limitTotal: Int32?
            var incoming = false
            var savedToProfile = false
            var converted = false
            var giftId: Int64 = 0
            var date: Int32?
            var soldOut = false
            var nameHidden = false
            var upgraded = false
            var exported = false
            var canUpgrade = false
            var upgradeStars: Int64?
            var genericGift:  StarGift.Gift?
            var uniqueGift: StarGift.UniqueGift?
            var isSelfGift = false
            var isChannelGift = false
            var isMyOwnedUniqueGift = false
            var isMyHostedUniqueGift = false
            var isMyWalletGift = false
            var releasedByPeer: EnginePeer?
            var canGiftUpgrade = false
            var isDismantled = false
            
            if case let .soldOutGift(gift) = subject {
                animationFile = gift.file
                stars = gift.price
                text = nil
                entities = nil
                giftMessageText = nil
                giftMessageEntities = nil
                limitRemains = nil
                limitTotal = gift.availability?.total
                convertStars = nil
                soldOut = true
                titleString = strings.Gift_View_UnavailableTitle
            } else if let arguments = subject.arguments {
                if let toPeerId = arguments.auctionToPeerId {
                    isSelfGift = arguments.messageId?.peerId.isTelegramNotifications == true && toPeerId == component.context.account.peerId
                } else {
                    isSelfGift = arguments.messageId?.peerId == component.context.account.peerId
                }
                switch arguments.gift {
                case let .generic(gift):
                    giftMessageText = nil
                    giftMessageEntities = nil
                    if let releasedBy = gift.releasedBy, let peer = state.peerMap[releasedBy], let addressName = peer.addressName {
                        subtitleString = strings.Gift_View_ReleasedBy("[@\(addressName)]()").string
                        releasedByPeer = peer
                    }
                    genericGift = gift
                    animationFile = gift.file
                    stars = gift.price
                    text = arguments.text
                    entities = arguments.entities
                    limitRemains = gift.availability?.remains
                    limitTotal = gift.availability?.total
                    convertStars = arguments.convertStars
                    converted = arguments.converted
                    giftId = gift.id
                    date = arguments.date
                    upgraded = arguments.upgraded
                    canUpgrade = arguments.canUpgrade
                    upgradeStars = arguments.upgradeStars
                case let .unique(gift):
                    stars = 0
                    text = nil
                    entities = nil
                    giftMessageText = arguments.text
                    giftMessageEntities = arguments.entities
                    limitRemains = nil
                    limitTotal = nil
                    convertStars = nil
                    uniqueGift = gift
                    isMyWalletGift = state.isMyWalletGift(gift)
                    if let hostPeerId = gift.hostPeerId {
                        if hostPeerId == component.context.account.peerId {
                            isMyHostedUniqueGift = true
                        } else if let reference = arguments.reference, case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel, hostPeerId == peerId {
                            isMyHostedUniqueGift = true
                        }
                    }
                }
                savedToProfile = arguments.savedToProfile
                if let reference = arguments.reference, case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel {
                    isChannelGift = true
                    incoming = true
                } else {
                    if let toPeerId = arguments.auctionToPeerId, toPeerId != component.context.account.peerId {
                        incoming = false
                    } else {
                        incoming = arguments.incoming || arguments.peerId == component.context.account.peerId
                    }
                }
                nameHidden = arguments.nameHidden
                canGiftUpgrade = arguments.prepaidUpgradeHash != nil
                
                if case let .peerId(peerId) = uniqueGift?.owner, peerId == component.context.account.peerId {
                    isMyOwnedUniqueGift = true
                }
                
                if let number = arguments.giftNumber, let title = genericGift?.title {
                    titleString = "\(title) **#\(formatCollectibleNumber(number, dateTimeFormat: environment.dateTimeFormat))**"
                } else if isSelfGift {
                    titleString = strings.Gift_View_Self_Title
                } else {
                    titleString = incoming ? strings.Gift_View_ReceivedTitle : strings.Gift_View_Title
                }
            } else {
                animationFile = nil
                stars = 0
                text = nil
                entities = nil
                giftMessageText = nil
                giftMessageEntities = nil
                limitTotal = nil
                convertStars = nil
                titleString = ""
            }
            
            if let uniqueGift, uniqueGift.owner == nil {
                isDismantled = true
            }

            let giftMessageNameHidden: Bool
            if case .message = subject {
                giftMessageNameHidden = false
            } else {
                giftMessageNameHidden = nameHidden
            }

            let giftMessagePeer: EnginePeer?
            if giftMessageText?.isEmpty == false {
                if let messageGiftSenderPeerId = subject.messageGiftSenderPeerId {
                    giftMessagePeer = state.peerMap[messageGiftSenderPeerId]
                } else if case let .profileGift(_, gift) = subject, let fromPeer = gift.fromPeer {
                    giftMessagePeer = fromPeer
                } else if let fromPeerId = subject.arguments?.fromPeerId {
                    giftMessagePeer = state.peerMap[fromPeerId]
                } else if case let .message(message) = subject, !message.flags.contains(.Incoming) {
                    giftMessagePeer = state.peerMap[component.context.account.peerId]
                } else {
                    giftMessagePeer = nil
                }
            } else {
                giftMessagePeer = nil
            }
            let hasGiftMessage = uniqueGift != nil && (giftMessageNameHidden || giftMessagePeer != nil) && giftMessageText?.isEmpty == false

            var showUpgradePreview = false
            if state.inUpgradePreview, let _ = state.upgradePreview {
                showUpgradePreview = true
            } else if case .upgradePreview = component.subject {
                showUpgradePreview = true
            }

            var showWearPreview = false
            if state.inWearPreview {
                showWearPreview = true
            } else if case .wearPreview = component.subject {
                showWearPreview = true
            }

            var giftMessageSelectionControlColor = theme.actionSheet.controlAccentColor
            if let uniqueGift {
                for attribute in uniqueGift.attributes {
                    if case let .backdrop(_, _, _, outerColor, _, _, _) = attribute {
                        giftMessageSelectionControlColor = UIColor(rgb: UInt32(bitPattern: outerColor))
                        break
                    }
                }
            }

            var giftMessageTextChild: _UpdatedChildComponent?
            var giftMessageTextIsDisplayed = false
            var giftMessageHeaderHeight: CGFloat?
            if !showUpgradePreview && !showWearPreview, hasGiftMessage, let giftMessageText {
                let giftMessageAttributedText: NSAttributedString
                if let giftMessageEntities, !giftMessageEntities.isEmpty {
                    let sourceMessage: EngineRawMessage?
                    if case let .message(message) = subject {
                        sourceMessage = message._asMessage()
                    } else {
                        sourceMessage = nil
                    }
                    giftMessageAttributedText = stringWithAppliedEntities(
                        giftMessageText,
                        entities: giftMessageEntities,
                        baseColor: .white,
                        linkColor: .white,
                        baseFont: Font.regular(13.0),
                        linkFont: Font.regular(13.0),
                        boldFont: Font.semibold(13.0),
                        italicFont: Font.italic(13.0),
                        boldItalicFont: Font.semiboldItalic(13.0),
                        fixedFont: Font.monospace(13.0),
                        blockQuoteFont: Font.regular(13.0),
                        message: sourceMessage,
                        paragraphAlignment: .left
                    )
                } else {
                    giftMessageAttributedText = NSAttributedString(
                        string: giftMessageText,
                        font: Font.regular(13.0),
                        textColor: .white,
                        paragraphAlignment: .left
                    )
                }

                let giftMessageTextMaxWidth = max(1.0, context.availableSize.width - sideInset * 2.0 - 22.0 - 34.0)
                let updatedGiftMessageTextChild = giftMessageTextComponent.update(
                    component: SelectableGiftMessageTextComponent(
                        context: component.context,
                        theme: theme,
                        strings: strings,
                        text: giftMessageAttributedText,
                        selectionControlColor: giftMessageSelectionControlColor,
                        canCopy: canCopyGiftMessageText,
                        controller: component.getController,
                        performAction: { [weak state] text, action in
                            state?.performGiftMessageTextSelectionAction(text: text, action: action, canCopy: canCopyGiftMessageText)
                        }
                    ),
                    availableSize: CGSize(width: giftMessageTextMaxWidth, height: CGFloat.greatestFiniteMagnitude),
                    transition: context.transition
                )
                giftMessageTextChild = updatedGiftMessageTextChild

                let minimumBubbleHeight: CGFloat = 30.0
                let bubbleHeight = max(updatedGiftMessageTextChild.size.height + 14.0, minimumBubbleHeight)
                giftMessageHeaderHeight = 258.0 + bubbleHeight
            }
            
            if !canUpgrade, let gift = state.starGiftsMap[giftId], let _ = gift.upgradeStars {
                canUpgrade = true
            }
                                    
            var originY: CGFloat = 0.0
            let displaysHeaderButtons = isMyOwnedUniqueGift || isMyHostedUniqueGift || isMyWalletGift || isChannelGift
            let headerButtonHeight: CGFloat = 58.0
            let headerButtonsBottomInset: CGFloat = 16.0
                        
            let headerHeight: CGFloat
            let headerSubject: GiftCompositionComponent.Subject?
            
            if let uniqueGift, !state.inUpgradePreview {
                if showWearPreview {
                    headerHeight = 200.0
                } else if hasGiftMessage {
                    headerHeight = (giftMessageHeaderHeight ?? 302.0) + (displaysHeaderButtons ? headerButtonHeight + headerButtonsBottomInset : 0.0)
                } else if displaysHeaderButtons {
                    headerHeight = 240.0 + headerButtonHeight + headerButtonsBottomInset
                } else {
                    headerHeight = 240.0
                }
                headerSubject = .unique(state.justUpgraded ? state.upgradePreview?.attributes : nil, uniqueGift)
            } else if state.inUpgradePreview, let attributes = state.upgradePreview?.attributes {
                headerHeight = 246.0
                headerSubject = .preview(attributes)
            } else if case let .upgradePreview(_, attributes, _) = component.subject {
                headerHeight = 246.0
                headerSubject = .preview(attributes)
            } else if case let .wearPreview(_, attributes) = component.subject, let attributes {
                headerHeight = 200.0
                headerSubject = .preview(attributes)
            } else if let animationFile {
                headerHeight = 210.0
                headerSubject = .generic(animationFile)
            } else {
                headerHeight = 210.0
                headerSubject = nil
            }
            
            var ownerPeerId: EnginePeer.Id?
            if let uniqueGift {
                if case let .peerId(peerId) = uniqueGift.owner {
                    ownerPeerId = peerId
                } else {
                    ownerPeerId = uniqueGift.hostPeerId
                }
            }
            let wearOwnerPeerId = ownerPeerId ?? component.context.account.peerId
            
            var wearPeerNameChild: _UpdatedChildComponent?
            if showWearPreview {
                var peerName = ""
                if let ownerPeer = state.peerMap[wearOwnerPeerId] {
                    peerName = ownerPeer.displayTitle(strings: strings, displayOrder: nameDisplayOrder)
                }
                wearPeerNameChild = wearPeerName.update(
                    component: MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: peerName,
                            font: Font.bold(20.0),
                            textColor: .white,
                            paragraphAlignment: .center
                        )),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 1
                    ),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 60.0, height: CGFloat.greatestFiniteMagnitude),
                    transition: .immediate
                )
                
                let giftTitle: String
                if let uniqueGift {
                    if case .wearPreview = component.subject {
                        giftTitle = uniqueGift.title
                    } else {
                        giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: environment.dateTimeFormat))"
                    }
                } else if let genericGift {
                    if let number = component.subject.arguments?.giftNumber {
                        giftTitle = "\(genericGift.title ?? "") #\(formatCollectibleNumber(number, dateTimeFormat: environment.dateTimeFormat))"
                    } else {
                        giftTitle = genericGift.title ?? ""
                    }
                } else {
                    giftTitle = ""
                }
                
                let wearTitle = wearTitle.update(
                    component: MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: strings.Gift_Wear_Wear(giftTitle).string,
                            font: Font.bold(24.0),
                            textColor: theme.actionSheet.primaryTextColor,
                            paragraphAlignment: .center
                        )),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 1
                    ),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: CGFloat.greatestFiniteMagnitude),
                    transition: .immediate
                )
                let wearDescription = wearDescription.update(
                    component: MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: strings.Gift_Wear_GetBenefits,
                            font: Font.regular(15.0),
                            textColor: theme.actionSheet.primaryTextColor,
                            paragraphAlignment: .center
                        )),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 1,
                        lineSpacing: 0.2
                    ),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 50.0, height: CGFloat.greatestFiniteMagnitude),
                    transition: .immediate
                )
                
                var titleOriginY = headerHeight + 10.0
                context.add(wearTitle
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: titleOriginY + wearTitle.size.height))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
                titleOriginY += wearTitle.size.height
                titleOriginY += 10.0
                
                context.add(wearDescription
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: titleOriginY + wearDescription.size.height))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
            }
            
            var animationOffset: CGPoint?
            var animationScale: CGFloat?
            if let wearPeerNameChild {
                animationOffset = CGPoint(x: wearPeerNameChild.size.width / 2.0 + 20.0 - 12.0, y: 79.0)
                animationScale = 0.19
            }
            
            var headerComponents: [() -> Void] = []
            
            let tableFont = Font.regular(15.0)
            let tableBoldFont = Font.semibold(15.0)
            let tableItalicFont = Font.italic(15.0)
            let tableBoldItalicFont = Font.semiboldItalic(15.0)
            let tableMonospaceFont = Font.monospace(15.0)
            let tableLargeMonospaceFont = Font.monospace(16.0)
            
            let tableTextColor = theme.list.itemPrimaryTextColor
            let tableLinkColor = theme.list.itemAccentColor
            
            var resellAmount: CurrencyAmount?
            var selling = false
            if let uniqueGift {
                if uniqueGift.resellForTonOnly {
                    resellAmount = uniqueGift.resellAmounts?.first(where: { $0.currency == .ton })
                } else {
                    resellAmount = uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })
                }
            }
            
            if let headerSubject {
                let animation = animation.update(
                    component: GiftCompositionComponent(
                        context: component.context,
                        theme: environment.theme,
                        subject: headerSubject,
                        animationOffset: animationOffset,
                        animationScale: animationScale,
                        displayAnimationStars: showWearPreview,
                        topBackgroundExtension: giftViewTopOverscrollBackgroundHeight,
                        revealedAttributes: state.revealedAttributes,
                        externalState: giftCompositionExternalState,
                        requestUpdate: { [weak state] transition in
                            state?.updated(transition: transition)
                        }
                    ),
                    availableSize: CGSize(width: context.availableSize.width, height: headerHeight),
                    transition: context.transition
                )
                headerComponents.append({
                    context.add(animation
                        .position(CGPoint(x: context.availableSize.width / 2.0, y: headerHeight / 2.0))
                    )
                })
            }
            originY += headerHeight
            
            var buttonsBackground: GlassControlGroupComponent.Background = .panel
            if let backgroundColor = giftCompositionExternalState.backgroundColor {
                buttonsBackground = .color(backgroundColor.mixedWith(.white, alpha: 0.2))
            }

            let vibrantColor: UIColor
            if let previewPatternColor = giftCompositionExternalState.previewPatternColor {
                vibrantColor = previewPatternColor.withMultiplied(hue: 1.0, saturation: 1.02, brightness: 1.25).mixedWith(UIColor.white, alpha: 0.3)
            } else {
                vibrantColor = UIColor.white.withAlphaComponent(0.6)
            }
            
            if let wearPeerNameChild {
                if let ownerPeer = state.peerMap[wearOwnerPeerId] {
                    let wearAvatar = wearAvatar.update(
                        component: AvatarComponent(
                            context: component.context,
                            theme: theme,
                            peer: ownerPeer
                        ),
                        environment: {},
                        availableSize: CGSize(width: 100.0, height: 100.0),
                        transition: context.transition
                    )
                    headerComponents.append({
                        context.add(wearAvatar
                            .position(CGPoint(x: context.availableSize.width / 2.0, y: 86.0))
                            .appear(.default(scale: true, alpha: true))
                            .disappear(.default(scale: true, alpha: true))
                        )
                    })
                }
                                                
                headerComponents.append({
                    context.add(wearPeerNameChild
                        .position(CGPoint(x: context.availableSize.width / 2.0 - 12.0, y: 167.0))
                        .appear(.default(alpha: true))
                        .disappear(.default(alpha: true))
                    )
                })
                originY += 91.0
                                
                let textColor = theme.actionSheet.primaryTextColor
                let secondaryTextColor = theme.actionSheet.secondaryTextColor
                let linkColor = theme.actionSheet.controlAccentColor
                
                var items: [AnyComponentWithIdentity<Empty>] = []
                items.append(
                    AnyComponentWithIdentity(
                        id: "badge",
                        component: AnyComponent(InfoParagraphComponent(
                            title: strings.Gift_Wear_Badge_Title,
                            titleColor: textColor,
                            text: isChannelGift ? strings.Gift_Wear_Badge_ChannelText : strings.Gift_Wear_Badge_Text,
                            textColor: secondaryTextColor,
                            accentColor: linkColor,
                            iconName: "Premium/Collectible/Badge",
                            iconColor: linkColor
                        ))
                    )
                )
                items.append(
                    AnyComponentWithIdentity(
                        id: "design",
                        component: AnyComponent(InfoParagraphComponent(
                            title: strings.Gift_Wear_Design_Title,
                            titleColor: textColor,
                            text: isChannelGift ? strings.Gift_Wear_Design_ChannelText : strings.Gift_Wear_Design_Text,
                            textColor: secondaryTextColor,
                            accentColor: linkColor,
                            iconName: "Premium/BoostPerk/CoverColor",
                            iconColor: linkColor
                        ))
                    )
                )
                items.append(
                    AnyComponentWithIdentity(
                        id: "proof",
                        component: AnyComponent(InfoParagraphComponent(
                            title: strings.Gift_Wear_Proof_Title,
                            titleColor: textColor,
                            text: isChannelGift ? strings.Gift_Wear_Proof_ChannelText : strings.Gift_Wear_Proof_Text,
                            textColor: secondaryTextColor,
                            accentColor: linkColor,
                            iconName: "Premium/Collectible/Proof",
                            iconColor: linkColor
                        ))
                    )
                )
                
                let perksSideInset = sideInset + 16.0
                let wearPerks = wearPerks.update(
                    component: List(items),
                    availableSize: CGSize(width: context.availableSize.width - perksSideInset * 2.0, height: 10000.0),
                    transition: context.transition
                )
                
                context.add(wearPerks
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: originY + wearPerks.size.height / 2.0))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
            
                originY += wearPerks.size.height
                originY += 16.0
            } else if showUpgradePreview {
                let title: String
                let uniqueText: String
                let tradableText: String
                if !incoming, case let .profileGift(peerId, _) = subject, let peer = state.peerMap[peerId] {
                    var peerName = peer.compactDisplayTitle
                    if peerName.count > 22 {
                        peerName = "\(peerName.prefix(22))…"
                    }
                    title = environment.strings.Gift_Upgrade_GiftTitle
                    uniqueText = strings.Gift_Upgrade_Unique_GiftDescription(peerName).string
                    tradableText = strings.Gift_Upgrade_Tradable_GiftDescription(peerName).string
                } else if case let .upgradePreview(_, _, peerName) = component.subject {
                    var peerName = peerName
                    if peerName.count > 22 {
                        peerName = "\(peerName.prefix(22))…"
                    }
                    title = environment.strings.Gift_Upgrade_IncludeTitle
                    uniqueText = strings.Gift_Upgrade_Unique_IncludeDescription
                    tradableText = strings.Gift_Upgrade_Tradable_IncludeDescription
                } else {
                    title = environment.strings.Gift_Upgrade_Title
                    uniqueText = strings.Gift_Upgrade_Unique_Description
                    tradableText = strings.Gift_Upgrade_Tradable_Description
                }
                
                var variant1: GiftItemComponent.Subject?
                var variant2: GiftItemComponent.Subject?
                var variant3: GiftItemComponent.Subject?
                
                var upgradeAttributes: [StarGift.UniqueGift.Attribute]?
                
                if case let .generic(gift) = component.subject.arguments?.gift {
                    variant1 = .starGift(gift: gift, price: "")
                    variant2 = .starGift(gift: gift, price: "")
                    variant3 = .starGift(gift: gift, price: "")
                }
                
                if let upgradePreview = state.upgradePreview {
                    upgradeAttributes = upgradePreview.attributes
                } else if case let .upgradePreview(_, attributes, _) = component.subject {
                    upgradeAttributes = attributes
                }

                if let upgradeAttributes {
                    var i = 0
                    for attribute in upgradeAttributes {
                        if case .model = attribute {
                            switch i {
                            case 0:
                                variant1 = .preview(attributes: [attribute], rarity: nil)
                            case 1:
                                variant2 = .preview(attributes: [attribute], rarity: nil)
                            case 2:
                                variant3 = .preview(attributes: [attribute], rarity: nil)
                            default:
                                break
                            }
                            i += 1
                        }
                    }
                }
                
                if let variant1, let variant2, let variant3 {
                    var buttonColor: UIColor = UIColor.white.withAlphaComponent(0.16)
                    if let backgroundColor = giftCompositionExternalState.backgroundColor {
                        buttonColor = backgroundColor.mixedWith(.white, alpha: 0.2)
                    }
                    
                    let upgradeDescriptionMeasure = upgradeDescriptionMeasure.update(
                        component: MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Upgrade_ViewAllVariants, font: Font.semibold(13.0), textColor: .clear))),
                        availableSize: context.availableSize,
                        transition: .immediate
                    )
                    context.add(upgradeDescriptionMeasure
                        .position(CGPoint(x: -10000.0, y: -10000.0))
                    )
                    
                    let variantsButtonSize = CGSize(width: upgradeDescriptionMeasure.size.width + 87.0, height: 24.0)
                       
                    let upgradeTitle = upgradeTitle.update(
                        component: MultilineTextComponent(
                            text: .plain(NSAttributedString(
                                string: title,
                                font: Font.bold(20.0),
                                textColor: .white,
                                paragraphAlignment: .center
                            )),
                            horizontalAlignment: .center,
                            maximumNumberOfLines: 1
                        ),
                        availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 60.0, height: CGFloat.greatestFiniteMagnitude),
                        transition: .immediate
                    )
                    let upgradeDescription = upgradeDescription.update(
                        component: GlassBarButtonComponent(
                            size: variantsButtonSize,
                            backgroundColor: buttonColor,
                            isDark: true,
                            state: .tintedGlass,
                            component: AnyComponentWithIdentity(id: "content", component: AnyComponent(
                                HStack([
                                    AnyComponentWithIdentity(id: "icon1", component: AnyComponent(
                                        GiftItemComponent(
                                            context: component.context,
                                            theme: theme,
                                            strings: strings,
                                            peer: nil,
                                            subject: variant1,
                                            isPlaceholder: false,
                                            mode: .tableIcon
                                        )
                                    )),
                                    AnyComponentWithIdentity(id: "icon2", component: AnyComponent(
                                        GiftItemComponent(
                                            context: component.context,
                                            theme: theme,
                                            strings: strings,
                                            peer: nil,
                                            subject: variant2,
                                            isPlaceholder: false,
                                            mode: .tableIcon
                                        )
                                    )),
                                    AnyComponentWithIdentity(id: "icon3", component: AnyComponent(
                                        GiftItemComponent(
                                            context: component.context,
                                            theme: theme,
                                            strings: strings,
                                            peer: nil,
                                            subject: variant3,
                                            isPlaceholder: false,
                                            mode: .tableIcon
                                        )
                                    )),
                                    AnyComponentWithIdentity(id: "text", component: AnyComponent(
                                        MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Upgrade_ViewAllVariants, font: Font.semibold(13.0), textColor: .white)))
                                    )),
                                    AnyComponentWithIdentity(id: "arrow", component: AnyComponent(
                                        BundleIconComponent(name: "Item List/InlineTextRightArrow", tintColor: .white)
                                    ))
                                ], spacing: 3.0)
                            )),
                            action: { [weak state] _ in
                                state?.openUpgradeVariants()
                            }
                        ),
                        availableSize: variantsButtonSize,
                        transition: context.transition
                    )
                  
                    let spacing: CGFloat = 6.0
                    let totalHeight: CGFloat = upgradeTitle.size.height + spacing + upgradeDescription.size.height
                    
                    headerComponents.append({
                        context.add(upgradeTitle
                            .position(CGPoint(x: context.availableSize.width / 2.0, y: floor(194.0 - totalHeight / 2.0 + upgradeTitle.size.height / 2.0)))
                            .appear(.default(alpha: true))
                            .disappear(.default(alpha: true))
                        )
                        
                        context.add(upgradeDescription
                            .position(CGPoint(x: context.availableSize.width / 2.0, y: floor(198.0 + totalHeight / 2.0 - upgradeDescription.size.height / 2.0)))
                            .appear(.default(alpha: true))
                            .disappear(.default(alpha: true))
                        )
                    })
                }
                originY += 24.0
                
                let textColor = theme.actionSheet.primaryTextColor
                let secondaryTextColor = theme.actionSheet.secondaryTextColor
                let linkColor = theme.actionSheet.controlAccentColor
                
                var items: [AnyComponentWithIdentity<Empty>] = []
                items.append(
                    AnyComponentWithIdentity(
                        id: "unique",
                        component: AnyComponent(InfoParagraphComponent(
                            title: strings.Gift_Upgrade_Unique_Title,
                            titleColor: textColor,
                            text: uniqueText,
                            textColor: secondaryTextColor,
                            accentColor: linkColor,
                            iconName: "Premium/Collectible/Unique",
                            iconColor: linkColor
                        ))
                    )
                )
                items.append(
                    AnyComponentWithIdentity(
                        id: "tradable",
                        component: AnyComponent(InfoParagraphComponent(
                            title: strings.Gift_Upgrade_Tradable_Title,
                            titleColor: textColor,
                            text: tradableText,
                            textColor: secondaryTextColor,
                            accentColor: linkColor,
                            iconName: "Premium/Collectible/Tradable",
                            iconColor: linkColor
                        ))
                    )
                )
                items.append(
                    AnyComponentWithIdentity(
                        id: "wearable",
                        component: AnyComponent(InfoParagraphComponent(
                            title: strings.Gift_Upgrade_Wearable_Title,
                            titleColor: textColor,
                            text: strings.Gift_Upgrade_Wearable_Text,
                            textColor: secondaryTextColor,
                            accentColor: linkColor,
                            iconName: "Premium/Collectible/Wearable",
                            iconColor: linkColor
                        ))
                    )
                )
                
                let perksSideInset = sideInset + 16.0
                let upgradePerks = upgradePerks.update(
                    component: List(items),
                    availableSize: CGSize(width: context.availableSize.width - perksSideInset * 2.0, height: 10000.0),
                    transition: context.transition
                )
                context.add(upgradePerks
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: originY + upgradePerks.size.height / 2.0))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
                originY += upgradePerks.size.height
                originY += 16.0
                
                if case .upgradePreview = component.subject {
                } else if !incoming {
                } else {
                    let checkTheme = CheckComponent.Theme(
                        backgroundColor: theme.list.itemCheckColors.fillColor,
                        strokeColor: theme.list.itemCheckColors.foregroundColor,
                        borderColor: theme.list.itemCheckColors.strokeColor,
                        overlayBorder: false,
                        hasInset: false,
                        hasShadow: false
                    )
                    let keepInfoText: String
                    if let nameHidden = subject.arguments?.nameHidden, nameHidden {
                        keepInfoText = isChannelGift ? strings.Gift_Upgrade_AddChannelName : strings.Gift_Upgrade_AddMyName
                    } else {
                        keepInfoText = text != nil ? strings.Gift_Upgrade_AddNameAndComment : strings.Gift_Upgrade_AddName
                    }
                    let upgradeKeepName = upgradeKeepName.update(
                        component: PlainButtonComponent(
                            content: AnyComponent(HStack([
                                AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(CheckComponent(
                                    theme: checkTheme,
                                    size: CGSize(width: 18.0, height: 18.0),
                                    selected: state.keepOriginalInfo
                                ))),
                                AnyComponentWithIdentity(id: AnyHashable(1), component: AnyComponent(MultilineTextComponent(
                                    text: .plain(NSAttributedString(string: keepInfoText, font: Font.regular(13.0), textColor: theme.list.itemSecondaryTextColor))
                                )))
                            ],
                            spacing: 10.0
                            )),
                            effectAlignment: .center,
                            action: { [weak state] in
                                guard let state else {
                                    return
                                }
                                state.keepOriginalInfo = !state.keepOriginalInfo
                                state.updated(transition: .easeInOut(duration: 0.2))
                            },
                            animateAlpha: false,
                            animateScale: false
                        ),
                        availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: 1000.0),
                        transition: context.transition
                    )
                    context.add(upgradeKeepName
                        .position(CGPoint(x: context.availableSize.width / 2.0, y: originY + upgradeKeepName.size.height / 2.0))
                        .appear(.default(alpha: true))
                        .disappear(.default(alpha: true))
                    )
                    originY += upgradeKeepName.size.height
                    originY += 18.0
                }
            } else {
                var descriptionText: String
                var hasDescriptionButton = false
                if let uniqueGift {
                    titleString = uniqueGift.title + " **#\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: environment.dateTimeFormat))**"
                    descriptionText = "\(strings.Gift_Unique_Collectible)"
                    for attribute in uniqueGift.attributes {
                        if case let .model(name, _, _, _) = attribute {
                            descriptionText = name
                        }
                    }
                    if let releasedBy = uniqueGift.releasedBy, let peer = state.peerMap[releasedBy], let addressName = peer.addressName {
                        descriptionText = strings.Gift_View_ReleasedBy("[@\(addressName)]()").string
                        hasDescriptionButton = true
                        releasedByPeer = peer
                    }
                    if hasGiftMessage && !giftMessageNameHidden {
                        let senderName = giftMessagePeer?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? ""
                        descriptionText = "\(strings.Gift_View_From.lowercased()) **\(senderName)**"
                        hasDescriptionButton = false
                    }
                } else if soldOut {
                    descriptionText = strings.Gift_View_UnavailableDescription
                } else if upgraded {
                    descriptionText = strings.Gift_View_UpgradedDescription
                } else if incoming {
                    if let _ = upgradeStars {
                        descriptionText = strings.Gift_View_FreeUpgradeDescription
                    } else if let gift = subject.arguments?.gift, case let .generic(gift) = gift, gift.availability != nil, !upgraded {
                        if canUpgrade || upgradeStars != nil {
                            if let upgradeStars, upgradeStars > 0 {
                                descriptionText = strings.Gift_View_UpgradeFreeDescription
                            } else {
                                descriptionText = strings.Gift_View_UpgradeDescription
                            }
                        } else {
                            descriptionText = strings.Gift_View_NoConvertDescription
                        }
                    } else if let convertStars, !upgraded {
                        if !converted {
                            descriptionText = isChannelGift ? strings.Gift_View_KeepOrConvertDescription_Channel(strings.Gift_View_KeepOrConvertDescription_Stars(Int32(clamping: convertStars))).string : strings.Gift_View_KeepOrConvertDescription(strings.Gift_View_KeepOrConvertDescription_Stars(Int32(clamping: convertStars))).string
                        } else {
                            descriptionText = strings.Gift_View_ConvertedDescription(strings.Gift_View_ConvertedDescription_Stars(Int32(clamping: convertStars))).string
                        }
                    } else {
                        descriptionText = strings.Gift_View_NoConvertDescription
                    }
                } else {
                    let recipientPeerId: EnginePeer.Id?
                    if let toPeerId = subject.arguments?.auctionToPeerId {
                        recipientPeerId = toPeerId
                    } else if let peerId = subject.arguments?.peerId {
                        recipientPeerId = peerId
                    } else {
                        recipientPeerId = nil
                    }
                    
                    if let recipientPeerId, let peer = state.peerMap[recipientPeerId] {
                        if let _ = upgradeStars {
                            descriptionText = strings.Gift_View_FreeUpgradeOtherDescription(peer.compactDisplayTitle).string
                        } else if case .message = subject {
                            if let gift = subject.arguments?.gift, case let .generic(gift) = gift, gift.availability != nil {
                                descriptionText = strings.Gift_View_OtherNoConvertDescription(peer.compactDisplayTitle).string
                            } else if let convertStars {
                                descriptionText = strings.Gift_View_OtherDescription(peer.compactDisplayTitle, strings.Gift_View_OtherDescription_Stars(Int32(clamping: convertStars))).string
                            } else {
                                descriptionText = ""
                            }
                        } else {
                            descriptionText = ""
                        }
                    } else {
                        descriptionText = ""
                    }
                }
                if let spaceRegex {
                    let nsRange = NSRange(descriptionText.startIndex..., in: descriptionText)
                    let matches = spaceRegex.matches(in: descriptionText, options: [], range: nsRange)
                    var modifiedString = descriptionText
                    
                    for match in matches.reversed() {
                        let matchRange = Range(match.range, in: descriptionText)!
                        let matchedSubstring = String(descriptionText[matchRange])
                        let replacedSubstring = matchedSubstring.replacingOccurrences(of: " ", with: "\u{00A0}")
                        modifiedString.replaceSubrange(matchRange, with: replacedSubstring)
                    }
                    descriptionText = modifiedString
                }
                
                let titleFont = Font.bold(20.0)
                let smallTitleFont = Font.bold(15.0)
                let numberFont: UIFont
                if let number = context.component.subject.arguments?.giftNumber, number < 1000 {
                    numberFont = titleFont
                } else {
                    numberFont = smallTitleFont
                }
                let titleAttributedString: NSAttributedString
                if let _ = uniqueGift {
                    titleAttributedString = parseMarkdownIntoAttributedString(titleString, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: titleFont, textColor: .white), bold: MarkdownAttributeSet(font: numberFont, textColor: vibrantColor), link: MarkdownAttributeSet(font: titleFont, textColor: .white), linkAttribute: { _ in return nil }), textAlignment: .center)
                } else {
                    titleAttributedString = parseMarkdownIntoAttributedString(titleString, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: titleFont, textColor: theme.actionSheet.primaryTextColor), bold: MarkdownAttributeSet(font: numberFont, textColor: theme.actionSheet.secondaryTextColor), link: MarkdownAttributeSet(font: titleFont, textColor: theme.actionSheet.primaryTextColor), linkAttribute: { _ in return nil }), textAlignment: .center)
                }
                
                let title = title.update(
                    component: MultilineTextComponent(
                        text: .plain(titleAttributedString),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 1
                    ),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 60.0, height: CGFloat.greatestFiniteMagnitude),
                    transition: .immediate
                )
                headerComponents.append({
                    context.add(title
                        .position(CGPoint(x: context.availableSize.width / 2.0, y: uniqueGift != nil ? 190.0 : 173.0))
                        .appear(.default(alpha: true))
                        .disappear(.default(alpha: true))
                    )
                })
                
                var descriptionOffset: CGFloat = 0.0
                if let subtitleString {
                    let textColor = theme.actionSheet.secondaryTextColor
                    let textFont = Font.regular(13.0)
                    let subtitleAttributedString = parseMarkdownIntoAttributedString(
                        subtitleString,
                        attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: textFont, textColor: textColor), bold: MarkdownAttributeSet(font: textFont, textColor: textColor), link: MarkdownAttributeSet(font: textFont, textColor: theme.actionSheet.controlAccentColor), linkAttribute: { contents in
                            return (TelegramTextAttributes.URL, contents)
                        }),
                        textAlignment: .center
                    )
                    
                    let subtitle = subtitle.update(
                        component: MultilineTextComponent(
                            text: .plain(subtitleAttributedString),
                            horizontalAlignment: .center,
                            maximumNumberOfLines: 1,
                            highlightColor: theme.actionSheet.controlAccentColor.withAlphaComponent(0.1),
                            highlightAction: { attributes in
                                if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                    return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                                } else {
                                    return nil
                                }
                            },
                            tapAction: { [weak state] attributes, _ in
                                if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] as? String, let peer = releasedByPeer {
                                    state?.openPeer(peer)
                                }
                            }
                        ),
                        availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 60.0, height: CGFloat.greatestFiniteMagnitude),
                        transition: .immediate
                    )
                    headerComponents.append({
                        context.add(subtitle
                            .position(CGPoint(x: context.availableSize.width / 2.0, y: uniqueGift != nil ? 210.0 : 196.0))
                            .appear(.default(alpha: true))
                            .disappear(.default(alpha: true))
                        )
                    })
                    descriptionOffset += subtitle.size.height
                }
                
                if let resellAmount {
                    if incoming || ownerPeerId == component.context.account.peerId {
                        var valueString = formatCurrencyAmountText(resellAmount, dateTimeFormat: environment.dateTimeFormat)
                        switch resellAmount.currency {
                        case .stars:
                            valueString = "⭐️\(valueString)"
                        case .ton:
                            valueString = "💎\(valueString)"
                        }
                        let priceButtonAttributedString = NSMutableAttributedString(string: strings.Gift_View_OnSale(valueString).string, font: Font.regular(13.0), textColor: .white)
                        let starRange = (priceButtonAttributedString.string as NSString).range(of: "⭐️")
                        if starRange.location != NSNotFound {
                            priceButtonAttributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: true)), range: starRange)
                            priceButtonAttributedString.addAttribute(.baselineOffset, value: 1.0, range: starRange)
                        }
                        let tonRange = (priceButtonAttributedString.string as NSString).range(of: "💎")
                        if tonRange.location != NSNotFound {
                            priceButtonAttributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 1, file: nil, custom: .ton(tinted: true)), range: tonRange)
                            priceButtonAttributedString.addAttribute(.baselineOffset, value: 1.0, range: tonRange)
                        }

                        let priceButtonMeasure = priceButtonMeasure.update(
                            component: MultilineTextWithEntitiesComponent(
                                context: component.context,
                                animationCache: component.context.animationCache,
                                animationRenderer: component.context.animationRenderer,
                                placeholderColor: .white,
                                text: .plain(priceButtonAttributedString)
                            ),
                            availableSize: context.availableSize,
                            transition: context.transition
                        )
                        context.add(priceButtonMeasure
                            .position(CGPoint(x: -10000.0, y: -10000.0))
                        )
                        
                        var buttonColor: UIColor = UIColor(rgb: 0xffffff, alpha: 0.1)
                        if case let .color(color) = buttonsBackground {
                            buttonColor = color
                        }

                        let priceButtonSize = CGSize(width: priceButtonMeasure.size.width + 18.0, height: 19.0)
                        let priceButton = priceButton.update(
                            component: GlassBarButtonComponent(
                                size: priceButtonSize,
                                backgroundColor: buttonColor,
                                isDark: true,
                                state: .tintedGlass,
                                component: AnyComponentWithIdentity(id: "label", component: AnyComponent(
                                    MultilineTextWithEntitiesComponent(
                                        context: component.context,
                                        animationCache: component.context.animationCache,
                                        animationRenderer: component.context.animationRenderer,
                                        placeholderColor: .white,
                                        text: .plain(priceButtonAttributedString)
                                    )
                                )),
                                action: { [weak state] _ in
                                    state?.resellGift(update: true)
                                }
                            ),
                            availableSize: priceButtonSize,
                            transition: context.transition
                        )
                        headerComponents.append({
                            context.add(priceButton
                                .position(CGPoint(x: context.availableSize.width / 2.0, y: 207.0 + descriptionOffset + priceButton.size.height / 2.0))
                                .appear(.default(scale: true, alpha: true))
                                .disappear(.default(scale: true, alpha: true))
                            )
                        })
                        
                        descriptionText = ""
                        originY += 7.0
                    }
                    if case let .uniqueGift(_, recipientPeerId) = component.subject, recipientPeerId != nil {
                    } else if let uniqueGift, isMyWalletGift || state.isMyListedOnchainSale(uniqueGift) {
                        // The user's own lot (in their wallet, or in the sale contract): nobody else is selling it.
                    } else if ownerPeerId != component.context.account.peerId, let uniqueGift, !uniqueGiftSellerName(uniqueGift, peerMap: state.peerMap).isEmpty {
                        // "X is selling this gift" is shown only with a name to put in it.
                        selling = true
                    }
                }
                
                var useDescriptionTint = false
                if !descriptionText.isEmpty {
                    var linkColor = theme.actionSheet.controlAccentColor
                    if hasDescriptionButton {
                        linkColor = UIColor.white
                    }
                    
                    if state.cachedSmallStarImage == nil || state.cachedSmallStarImage?.1 !== environment.theme {
                        state.cachedSmallStarImage = (generateTintedImage(image: UIImage(bundleImageName: "Premium/Stars/ButtonStar"), color: .white)!, theme)
                    }
                    if state.cachedChevronImage == nil || state.cachedChevronImage?.1 !== environment.theme {
                        state.cachedChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Settings/TextArrowRight"), color: linkColor)!, theme)
                    }
                    
                    let textFont: UIFont
                    let textColor: UIColor
                    
                    if let _ = uniqueGift {
                        textFont = Font.regular(13.0)
                        if hasDescriptionButton {
                            textColor = vibrantColor.mixedWith(UIColor.white, alpha: 0.4)
                        } else {
                            textColor = vibrantColor
                            useDescriptionTint = true
                        }
                    } else {
                        textFont = soldOut ? Font.medium(15.0) : Font.regular(15.0)
                        textColor = soldOut ? theme.list.itemDestructiveColor : theme.list.itemPrimaryTextColor
                    }
                    let boldTextFont = hasGiftMessage ? Font.semibold(13.0) : textFont
                    let markdownAttributes = MarkdownAttributes(body: MarkdownAttributeSet(font: textFont, textColor: useDescriptionTint ? .white : textColor), bold: MarkdownAttributeSet(font: boldTextFont, textColor: useDescriptionTint ? .white : textColor), link: MarkdownAttributeSet(font: textFont, textColor: linkColor), linkAttribute: { contents in
                        return (TelegramTextAttributes.URL, contents)
                    })
                    
                    descriptionText = descriptionText.replacingOccurrences(of: " >]", with: "\u{00A0}>]")
                    let attributedString = parseMarkdownIntoAttributedString(descriptionText, attributes: markdownAttributes, textAlignment: .center).mutableCopy() as! NSMutableAttributedString
                    if let range = attributedString.string.range(of: "*"), let starImage = state.cachedSmallStarImage?.0 {
                        attributedString.addAttribute(.font, value: Font.regular(13.0), range: NSRange(range, in: attributedString.string))
                        attributedString.addAttribute(.attachment, value: starImage, range: NSRange(range, in: attributedString.string))
                        attributedString.addAttribute(.baselineOffset, value: 1.0, range: NSRange(range, in: attributedString.string))
                    }
                    if let range = attributedString.string.range(of: ">"), let chevronImage = state.cachedChevronImage?.0 {
                        attributedString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: attributedString.string))
                    }
                    
                    var descriptionSize = CGSize()
                    if !"".isEmpty, state.justUpgraded {
                        var items: [AnyComponentWithIdentity<Empty>] = [
                            AnyComponentWithIdentity(id: "label", component: AnyComponent(Text(text: "\(strings.Gift_Unique_Collectible) #", font: textFont, color: .white, tintColor: textColor)))
                        ]
                        
                        let numberFont = Font.with(size: 13.0, traits: .monospacedNumbers)
                        let spinningItems: [AnyComponentWithIdentity<Empty>] = [
                            AnyComponentWithIdentity(id: "0", component: AnyComponent(Text(text: "0", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "1", component: AnyComponent(Text(text: "1", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "2", component: AnyComponent(Text(text: "2", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "3", component: AnyComponent(Text(text: "3", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "4", component: AnyComponent(Text(text: "4", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "5", component: AnyComponent(Text(text: "5", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "6", component: AnyComponent(Text(text: "6", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "7", component: AnyComponent(Text(text: "7", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "8", component: AnyComponent(Text(text: "8", font: numberFont, color: textColor))),
                            AnyComponentWithIdentity(id: "9", component: AnyComponent(Text(text: "9", font: numberFont, color: textColor)))
                        ]
                        if let numberValue = uniqueGift?.number {
                            let numberString = formatCollectibleNumber(numberValue, dateTimeFormat: environment.dateTimeFormat)
                            var i = 0
                            var index = 0
                            for c in numberString {
                                let s = String(c)
                                if s == "\u{00A0}" {
                                    items.append(AnyComponentWithIdentity(id: "c\(i)", component: AnyComponent(Text(text: s, font: textFont, color: .white, tintColor: textColor)))
                                    )
                                } else if ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"].contains(s) {
                                    items.append(AnyComponentWithIdentity(id: "c\(i)", component: AnyComponent(SlotsComponent(
                                        item: AnyComponent(Text(text: String(c), font: numberFont, color: .white)),
                                        items: spinningItems,
                                        isAnimating: index > state.revealedNumberDigits,
                                        tintColor: textColor,
                                        verticalOffset: -1.0 - UIScreenPixel,
                                        motionBlur: false,
                                        size: CGSize(width: 8.0, height: 14.0))))
                                    )
                                    index += 1
                                } else {
                                    items.append(AnyComponentWithIdentity(id: "c\(i)", component: AnyComponent(Text(text: s, font: numberFont, color: .white, tintColor: textColor)))
                                    )
                                }
                                i += 1
                            }
                        }
                        let animatedDescription = animatedDescription.update(
                            component: HStack(items, spacing: 0.0),
                            availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 50.0, height: CGFloat.greatestFiniteMagnitude),
                            transition: context.transition
                        )
                        descriptionSize = animatedDescription.size
                        headerComponents.append({
                            context.add(animatedDescription
                                .position(CGPoint(x: context.availableSize.width / 2.0, y: 207.0 + descriptionOffset + animatedDescription.size.height / 2.0))
                                .appear(.default(alpha: true))
                                .disappear(.default(alpha: true))
                            )
                        })
                    } else {
                        let descriptionConstrainedWidth = hasDescriptionButton ? context.availableSize.width - sideInset : context.availableSize.width - sideInset * 2.0 - 50.0
                        let description = description.update(
                            component: MultilineTextComponent(
                                text: .plain(attributedString),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 5,
                                lineSpacing: 0.2,
                                tintColor: useDescriptionTint ? textColor : nil,
                                highlightColor: linkColor.withAlphaComponent(0.1),
                                highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                                highlightAction: { attributes in
                                    if !hasDescriptionButton, let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                        return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                                    } else {
                                        return nil
                                    }
                                },
                                tapAction: { [weak state] attributes, _ in
                                    if !hasDescriptionButton, let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] as? String {
                                        state?.openStarsIntro()
                                    }
                                }
                            ),
                            availableSize: CGSize(width: descriptionConstrainedWidth, height: CGFloat.greatestFiniteMagnitude),
                            transition: context.transition
                        )
                        descriptionSize = description.size
                        headerComponents.append({
                            context.add(description
                                .position(CGPoint(x: context.availableSize.width / 2.0, y: 207.0 + descriptionOffset + description.size.height / 2.0))
                                .appear(.default(alpha: true))
                                .disappear(.default(alpha: true))
                            )
                        })

                        if hasGiftMessage, !giftMessageNameHidden, let giftMessagePeer {
                            let giftMessageSenderButton = giftMessageSenderButtonChild.update(
                                component: PlainButtonComponent(
                                    content: AnyComponent(Rectangle(color: .clear)),
                                    minSize: description.size,
                                    action: { [weak state] in
                                        state?.openPeer(giftMessagePeer, profile: true)
                                    },
                                    animateAlpha: false,
                                    animateScale: false
                                ),
                                availableSize: description.size,
                                transition: .immediate
                            )
                            headerComponents.append({
                                context.add(giftMessageSenderButton
                                    .position(CGPoint(x: context.availableSize.width / 2.0, y: 207.0 + descriptionOffset + description.size.height / 2.0))
                                    .appear(.default(alpha: true))
                                    .disappear(.default(alpha: true))
                                )
                            })
                        }
                        
                        if hasDescriptionButton {
                            let descriptionButton = descriptionButton.update(
                                component: PlainButtonComponent(
                                    content: AnyComponent(
                                        RoundedRectangle(color: UIColor.white.withAlphaComponent(0.15), cornerRadius: 9.5)
                                    ),
                                    effectAlignment: .center,
                                    action: { [weak state] in
                                        if let releasedByPeer {
                                            state?.openPeer(releasedByPeer)
                                        }
                                    },
                                    animateScale: false
                                ),
                                environment: {},
                                availableSize: CGSize(width: description.size.width + 18.0, height: description.size.height + 1.0),
                                transition: .immediate
                            )
                            headerComponents.append({
                                context.add(descriptionButton
                                    .position(CGPoint(x: context.availableSize.width / 2.0, y: 207.0 + descriptionOffset + description.size.height / 2.0 - 1.0))
                                    .appear(.default(alpha: true))
                                    .disappear(.default(alpha: true))
                                )
                            })
                        }
                    }

                    if hasGiftMessage, let giftMessageTextComponent = giftMessageTextChild {
                        let avatarSize = CGSize(width: 22.0, height: 22.0)
                        var fillColor = vibrantColor.withAlphaComponent(0.3)
                        if let uniqueGift {
                            for attribute in uniqueGift.attributes {
                                if case let .backdrop(_, _, _, outerColor, _, _, _) = attribute {
                                    fillColor = vibrantColor.mixedWith(UIColor(rgb: UInt32(bitPattern: outerColor)), alpha: 0.55)
                                    break
                                }
                            }
                        }
                        let giftMessageBubbleSize = CGSize(
                            width: giftMessageTextComponent.size.width + 34.0,
                            height: max(giftMessageTextComponent.size.height + 14.0, 35.0)
                        )
                        if state.cachedGiftMessageBackgroundImage?.0.isEqual(fillColor) != true || state.cachedGiftMessageBackgroundImage?.1 != giftMessageBubbleSize {
                            if let image = generateGiftMessageBubbleBackgroundImage(
                                fillColor: fillColor,
                                wallpaper: component.context.sharedContext.currentPresentationData.with { $0 }.chatWallpaper,
                                size: giftMessageBubbleSize
                            ) {
                                state.cachedGiftMessageBackgroundImage = (fillColor, giftMessageBubbleSize, image)
                            } else {
                                state.cachedGiftMessageBackgroundImage = nil
                            }
                        }

                        if let giftMessageBackgroundImage = state.cachedGiftMessageBackgroundImage?.2 {
                            giftMessageTextIsDisplayed = true
                            let giftMessageBackground = giftMessageBackground.update(
                                component: Image(image: giftMessageBackgroundImage),
                                availableSize: giftMessageBubbleSize,
                                transition: context.transition
                            )
                            let giftMessageAvatar = giftMessageAvatar.update(
                                component: PlainButtonComponent(
                                    content: AnyComponent(AvatarComponent(
                                        context: component.context,
                                        theme: theme,
                                        peer: giftMessagePeer,
                                        overrideImage: nil
                                    )),
                                    minSize: avatarSize,
                                    action: { [weak state] in
                                        if let giftMessagePeer {
                                            state?.openPeer(giftMessagePeer, profile: true)
                                        }
                                    },
                                    isEnabled: giftMessagePeer != nil,
                                    animateAlpha: giftMessagePeer != nil,
                                    animateScale: giftMessagePeer != nil
                                ),
                                environment: {},
                                availableSize: avatarSize,
                                transition: context.transition
                            )

                            let rowWidth = avatarSize.width + giftMessageBubbleSize.width
                            let rowOriginX = floorToScreenPixels((context.availableSize.width - rowWidth) / 2.0)
                            let giftMessageBubbleOriginY = 207.0 + descriptionOffset + descriptionSize.height + 8.0
                            let giftMessageBubbleFrame = CGRect(
                                origin: CGPoint(x: rowOriginX + avatarSize.width, y: giftMessageBubbleOriginY),
                                size: giftMessageBubbleSize
                            )

                            headerComponents.append({
                                context.add(giftMessageBackground
                                    .position(CGPoint(x: giftMessageBubbleFrame.midX - 3.0, y: giftMessageBubbleFrame.midY))
                                    .appear(.default(alpha: true))
                                    .disappear(.default(alpha: true))
                                )
                                context.add(giftMessageAvatar
                                    .position(CGPoint(x: rowOriginX + avatarSize.width / 2.0 + 1.0, y: giftMessageBubbleFrame.maxY - avatarSize.height / 2.0 - 2.0))
                                    .appear(.default(alpha: true))
                                    .disappear(.default(alpha: true))
                                )
                                context.add(giftMessageTextComponent
                                    .position(CGPoint(x: giftMessageBubbleFrame.midX, y: giftMessageBubbleFrame.midY))
                                    .appear(.default(alpha: true))
                                    .disappear(.default(alpha: true))
                                )
                            })
                        }
                    }
                    
                    originY += descriptionOffset
                    
                    if uniqueGift != nil {
                        originY += 16.0
                    } else {
                        originY += descriptionSize.height + 21.0
                        if soldOut {
                            originY -= 7.0
                        }
                    }
                } else {
                    originY += 9.0
                }
                
                if nameHidden && uniqueGift == nil {
                    let textFont = Font.regular(13.0)
                    let textColor = theme.list.itemSecondaryTextColor
                    
                    let hiddenDescription: String
                    if incoming {
                        hiddenDescription = text != nil ? strings.Gift_View_NameAndMessageHidden : strings.Gift_View_NameHidden
                    } else if subject.arguments?.fromPeerId != nil {
                        var recipientPeerId: EnginePeer.Id?
                        if let toPeerId = subject.arguments?.auctionToPeerId {
                            recipientPeerId = toPeerId
                        } else if let peerId = subject.arguments?.peerId {
                            recipientPeerId = peerId
                        }
                        if let recipientPeerId, let peer = state.peerMap[recipientPeerId] {
                            var peerName = peer.compactDisplayTitle
                            if peerName.count > 30 {
                                peerName = "\(peerName.prefix(30))…"
                            }
                            hiddenDescription = text != nil ? strings.Gift_View_Outgoing_NameAndMessageHidden(peerName).string : strings.Gift_View_Outgoing_NameHidden(peerName).string
                        } else {
                            hiddenDescription = ""
                        }
                    } else {
                        hiddenDescription = ""
                    }

                    if !hiddenDescription.isEmpty {
                        let hiddenText = hiddenText.update(
                            component: MultilineTextComponent(
                                text: .plain(NSAttributedString(string: hiddenDescription, font: textFont, textColor: textColor)),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 2,
                                lineSpacing: 0.2
                            ),
                            availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 60.0, height: CGFloat.greatestFiniteMagnitude),
                            transition: .immediate
                        )
                        context.add(hiddenText
                            .position(CGPoint(x: context.availableSize.width / 2.0, y: originY))
                            .appear(.default(alpha: true))
                            .disappear(.default(alpha: true))
                        )
                        
                        originY += hiddenText.size.height
                        originY += 11.0
                    }
                }
                
                var tableItems: [TableComponent.Item] = []
                
                var isWearing = state.pendingWear
                if !isWearing, !state.pendingTakeOff, isChannelGift, let uniqueGift, let emojiStatus = state.peerMap[wearOwnerPeerId]?.emojiStatus, case let .starGift(id, _, _, _, _, _, _, _, _) = emojiStatus.content, id == uniqueGift.id {
                    isWearing = true
                }
                
                if !soldOut {
                    if let uniqueGift {
                        switch uniqueGift.owner {
                        case let .peerId(peerId):
                            if let peer = state.peerMap[peerId] {
                                let ownerComponent: AnyComponent<Empty>
                                if peer.id == component.context.account.peerId, peer.isPremium {
                                    let animationContent: EmojiStatusComponent.Content
                                    var color: UIColor?
                                    var statusId: Int64 = 1
                                    if state.pendingWear {
                                        var fileId: Int64?
                                        for attribute in uniqueGift.attributes {
                                            if case let .model(_, file, _, _) = attribute {
                                                fileId = file.fileId.id
                                            }
                                            if case let .backdrop(_, _, innerColor, _, _, _, _) = attribute {
                                                color = UIColor(rgb: UInt32(bitPattern: innerColor))
                                            }
                                        }
                                        if let fileId {
                                            statusId = fileId
                                            animationContent = .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: 18.0, height: 18.0), placeholderColor: theme.list.mediaPlaceholderColor, themeColor: tableLinkColor, loopMode: .count(2))
                                        } else {
                                            animationContent = .premium(color: tableLinkColor)
                                        }
                                    } else if let emojiStatus = peer.emojiStatus, !state.pendingTakeOff {
                                        animationContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 18.0, height: 18.0), placeholderColor: theme.list.mediaPlaceholderColor, themeColor: tableLinkColor, loopMode: .count(2))
                                        if case let .starGift(id, _, _, _, _, innerColor, _, _, _) = emojiStatus.content {
                                            color = UIColor(rgb: UInt32(bitPattern: innerColor))
                                            if id == uniqueGift.id {
                                                isWearing = true
                                                state.pendingWear = false
                                            }
                                        }
                                    } else {
                                        animationContent = .premium(color: tableLinkColor)
                                    }
                                    
                                    ownerComponent = AnyComponent(
                                        HStack([
                                            AnyComponentWithIdentity(
                                                id: AnyHashable(0),
                                                component: AnyComponent(Button(
                                                    content: AnyComponent(
                                                        PeerTableCellComponent(
                                                            context: component.context,
                                                            theme: theme,
                                                            strings: strings,
                                                            peer: peer
                                                        )
                                                    ),
                                                    action: { [weak state] in
                                                        state?.openPeer(peer)
                                                    }
                                                ))
                                            ),
                                            AnyComponentWithIdentity(
                                                id: AnyHashable(statusId),
                                                component: AnyComponent(EmojiStatusComponent(
                                                    context: component.context,
                                                    animationCache: component.context.animationCache,
                                                    animationRenderer: component.context.animationRenderer,
                                                    content: animationContent,
                                                    particleColor: color,
                                                    size: CGSize(width: 18.0, height: 18.0),
                                                    isVisibleForAnimations: true,
                                                    action: {
                                                        
                                                    },
                                                    tag: state.statusTag
                                                ))
                                            )
                                        ], spacing: 2.0)
                                    )
                                } else {
                                    ownerComponent = AnyComponent(Button(
                                        content: AnyComponent(
                                            PeerTableCellComponent(
                                                context: component.context,
                                                theme: theme,
                                                strings: strings,
                                                peer: peer
                                            )
                                        ),
                                        action: { [weak state] in
                                            state?.openPeer(peer)
                                        }
                                    ))
                                }
                                tableItems.append(.init(
                                    id: "owner",
                                    title: strings.Gift_Unique_Owner,
                                    component: ownerComponent
                                ))
                            }
                        case let .name(name):
                            tableItems.append(.init(
                                id: "name_owner",
                                title: strings.Gift_Unique_Owner,
                                component: AnyComponent(
                                    MultilineTextComponent(text: .plain(NSAttributedString(string: name, font: tableFont, textColor: tableTextColor)))
                                )
                            ))
                        case let .address(address):
                            exported = true
                            
                            tableItems.append(.init(
                                id: "address_owner",
                                title: strings.Gift_Unique_Owner,
                                component: AnyComponent(
                                    Button(
                                        content: AnyComponent(
                                            MultilineTextComponent(text: .plain(NSAttributedString(string: address, font: tableLargeMonospaceFont, textColor: tableLinkColor)), truncationType: .middle, maximumNumberOfLines: 1, lineSpacing: 0.2)
                                        ),
                                        action: { [weak state] in
                                            state?.copyAddress(address)
                                        }
                                    )
                                )
                            ))
                        default:
                            break
                        }
                        
                        if let peerId = uniqueGift.hostPeerId, let peer = state.peerMap[peerId] {
                            tableItems.append(.init(
                                id: "telegram",
                                title: strings.Gift_Unique_Telegram,
                                component: AnyComponent(Button(
                                    content: AnyComponent(
                                        PeerTableCellComponent(
                                            context: component.context,
                                            theme: theme,
                                            strings: strings,
                                            peer: peer
                                        )
                                    ),
                                    action: { [weak state] in
                                        state?.openPeer(peer)
                                    }
                                ))
                            ))
                        }
                        
                    } else if let peerId = subject.arguments?.fromPeerId, var peer = state.peerMap[peerId] {
                        if let toPeerId = subject.arguments?.auctionToPeerId, toPeerId != component.context.account.peerId, let selfPeer =  state.peerMap[component.context.account.peerId] {
                            peer = selfPeer
                        }
                        var isBot = false
                        if case let .user(user) = peer, user.botInfo != nil {
                            isBot = true
                        }
                        let fromComponent: AnyComponent<Empty>
                        if incoming && !peer.isDeleted && !isBot && !isChannelGift {
                            fromComponent = AnyComponent(
                                HStack([
                                    AnyComponentWithIdentity(
                                        id: AnyHashable(0),
                                        component: AnyComponent(Button(
                                            content: AnyComponent(
                                                PeerTableCellComponent(
                                                    context: component.context,
                                                    theme: theme,
                                                    strings: strings,
                                                    peer: peer
                                                )
                                            ),
                                            action: { [weak state] in
                                                state?.openPeer(peer)
                                            }
                                        ))
                                    ),
                                    AnyComponentWithIdentity(
                                        id: AnyHashable(1),
                                        component: AnyComponent(Button(
                                            content: AnyComponent(ButtonContentComponent(
                                                context: component.context,
                                                text: strings.Gift_View_Send,
                                                color: theme.list.itemAccentColor
                                            )),
                                            action: { [weak state] in
                                                state?.sendGift(peerId: peerId)
                                            }
                                        ))
                                    )
                                ], spacing: 4.0)
                            )
                        } else {
                            fromComponent = AnyComponent(Button(
                                content: AnyComponent(
                                    PeerTableCellComponent(
                                        context: component.context,
                                        theme: theme,
                                        strings: strings,
                                        peer: peer
                                    )
                                ),
                                action: { [weak state] in
                                    state?.openPeer(peer)
                                }
                            ))
                        }
                        if !isSelfGift {
                            tableItems.append(.init(
                                id: "from",
                                title: strings.Gift_View_From,
                                component: fromComponent
                            ))
                        }
                    } else {
                        if !isSelfGift {
                            tableItems.append(.init(
                                id: "from_anon",
                                title: strings.Gift_View_From,
                                component: AnyComponent(
                                    PeerTableCellComponent(
                                        context: component.context,
                                        theme: theme,
                                        strings: strings,
                                        peer: nil
                                    )
                                )
                            ))
                        }
                    }
                }
                
                if let uniqueGift {
                    if displaysHeaderButtons {
                        var canTransfer = true
                        var canResell = true
                        
                        if case let .peerId(peerId) = uniqueGift.owner, let peer = state.peerMap[peerId], case let .channel(channel) = peer {
                            if !channel.flags.contains(.isCreator) {
                                canTransfer = false
                            }
                            canResell = false
                        } else if subject.arguments?.transferStars == nil && !isMyWalletGift {
                            canTransfer = false
                        }
                        
                        var buttonsCount = 1
                        if canTransfer {
                            buttonsCount += 1
                        }
                        if canResell {
                            buttonsCount += 1
                        }
                        
                        let buttonSpacing: CGFloat = 10.0
                        let buttonWidth = floor(context.availableSize.width - sideInset * 2.0 - buttonSpacing * CGFloat(buttonsCount - 1)) / CGFloat(buttonsCount)
                        let buttonHeight = headerButtonHeight
                        
                        var buttonColor: UIColor = UIColor(rgb: 0xffffff, alpha: 0.1)
                        if case let .color(color) = buttonsBackground {
                            buttonColor = color
                        }
                        
                        var buttonOriginX = sideInset
                        if canTransfer {
                            let transferButton = transferButton.update(
                                component: HeaderButtonComponent(
                                    title: strings.Gift_View_Header_Transfer,
                                    buttonColor: buttonColor,
                                    iconName: "Premium/Collectible/Transfer",
                                    isLocked: (isMyHostedUniqueGift && !isMyWalletGift) || state.isMyListedOnchainSale(uniqueGift),
                                    action: { [weak state] in
                                        state?.transferGift()
                                    }
                                ),
                                environment: {},
                                availableSize: CGSize(width: buttonWidth, height: buttonHeight),
                                transition: context.transition
                            )
                            let buttonPosition = buttonOriginX + buttonWidth / 2.0
                            headerComponents.append({
                                context.add(transferButton
                                    .position(CGPoint(x: buttonPosition, y: headerHeight - buttonHeight / 2.0 - headerButtonsBottomInset))
                                    .appear(.default(scale: true, alpha: true))
                                    .disappear(.default(scale: true, alpha: true))
                                )
                            })
                            buttonOriginX += buttonWidth + buttonSpacing
                        }
                        
                        let wearButton = wearButton.update(
                            component: HeaderButtonComponent(
                                title: isWearing ? strings.Gift_View_Header_TakeOff : strings.Gift_View_Header_Wear,
                                buttonColor: buttonColor,
                                iconName: isWearing ? "Premium/Collectible/Unwear" : "Premium/Collectible/Wear",
                                action: { [weak state] in
                                    if let state {
                                        if isWearing {
                                            state.commitTakeOff()
                                            
                                            state.showAttributeInfo(tag: state.statusTag, text: strings.Gift_View_TookOff("\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: environment.dateTimeFormat))").string)
                                        } else {
                                            if let controller = controller() as? GiftViewScreen {
                                                controller.dismissAllTooltips()
                                            }
                                            
                                            let canWear: Bool
                                            if isChannelGift, case let .channel(channel) = state.peerMap[wearOwnerPeerId] {
                                                let premiumConfiguration = PremiumConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
                                                let requiredLevel = Int(BoostSubject.wearGift.requiredLevel(group: false, context: component.context, configuration: premiumConfiguration))
                                                if let boostLevel = channel.approximateBoostLevel {
                                                    canWear = boostLevel >= requiredLevel
                                                } else {
                                                    canWear = false
                                                }
                                            } else {
                                                canWear = component.context.isPremium
                                            }
                                            let _ = (ApplicationSpecificNotice.getStarGiftWearTips(accountManager: component.context.sharedContext.accountManager)
                                                     |> deliverOnMainQueue).start(next: { [weak state] count in
                                                guard let state else {
                                                    return
                                                }
                                                if !canWear || count < 3 {
                                                    state.requestWearPreview()
                                                } else {
                                                    state.commitWear(uniqueGift)
                                                    state.showAttributeInfo(tag: state.statusTag, text: strings.Gift_View_PutOn("\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: environment.dateTimeFormat))").string)
                                                }
                                            })
                                        }
                                    }
                                }
                            ),
                            environment: {},
                            availableSize: CGSize(width: buttonWidth, height: buttonHeight),
                            transition: context.transition
                        )
                        let buttonPosition = buttonOriginX + buttonWidth / 2.0
                        headerComponents.append({
                            context.add(wearButton
                                .position(CGPoint(x: buttonPosition, y: headerHeight - buttonHeight / 2.0 - headerButtonsBottomInset))
                                .appear(.default(scale: true, alpha: true))
                                .disappear(.default(scale: true, alpha: true))
                            )
                        })
                        buttonOriginX += buttonWidth + buttonSpacing
                        
                        if canResell {
                            let resellButton = resellButton.update(
                                component: HeaderButtonComponent(
                                    title: (uniqueGift.resellAmounts ?? []).isEmpty ? strings.Gift_View_Sell : strings.Gift_View_Unlist,
                                    buttonColor: buttonColor,
                                    iconName: (uniqueGift.resellAmounts ?? []).isEmpty ? "Premium/Collectible/Sell" : "Premium/Collectible/Unlist",
                                    isLocked: isMyHostedUniqueGift && !state.canSellOnchain(uniqueGift),
                                    action: { [weak state] in
                                        state?.resellGift()
                                    }
                                ),
                                environment: {},
                                availableSize: CGSize(width: buttonWidth, height: buttonHeight),
                                transition: context.transition
                            )
                            let buttonPosition = buttonOriginX + buttonWidth / 2.0
                            headerComponents.append({
                                context.add(resellButton
                                    .position(CGPoint(x: buttonPosition, y: headerHeight - buttonHeight / 2.0 - headerButtonsBottomInset))
                                    .appear(.default(scale: true, alpha: true))
                                    .disappear(.default(scale: true, alpha: true))
                                )
                            })
                        }
                    }
                    
                    if isMyHostedUniqueGift, let address = uniqueGift.giftAddress {
                        let textFont = Font.regular(13.0)
                        let textColor = theme.list.itemSecondaryTextColor
                        let linkColor = theme.actionSheet.controlAccentColor
                        
                        if state.cachedSmallChevronImage == nil || state.cachedSmallChevronImage?.1 !== environment.theme {
                            state.cachedSmallChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: linkColor)!, theme)
                        }
                        
                        let addressToOpen = address
                        var descriptionText = strings.Gift_View_TonGiftAddressInfo
                         
                        let markdownAttributes = MarkdownAttributes(body: MarkdownAttributeSet(font: textFont, textColor: textColor), bold: MarkdownAttributeSet(font: textFont, textColor: textColor), link: MarkdownAttributeSet(font: textFont, textColor: linkColor), linkAttribute: { contents in
                            return (TelegramTextAttributes.URL, contents)
                        })
                        
                        descriptionText = descriptionText.replacingOccurrences(of: " >]", with: "\u{00A0}>]")
                        let attributedString = parseMarkdownIntoAttributedString(descriptionText, attributes: markdownAttributes, textAlignment: .center).mutableCopy() as! NSMutableAttributedString
                        if let range = attributedString.string.range(of: ">"), let chevronImage = state.cachedSmallChevronImage?.0 {
                            attributedString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: attributedString.string))
                        }
                        
                        originY += 1.0
                        let hostedDescription = hostedDescription.update(
                            component: MultilineTextComponent(
                                text: .plain(attributedString),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 5,
                                lineSpacing: 0.2,
                                insets: UIEdgeInsets(top: 0.0, left: 2.0, bottom: 0.0, right: 2.0),
                                highlightColor: linkColor.withAlphaComponent(0.1),
                                highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                                highlightAction: { attributes in
                                    if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                        return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                                    } else {
                                        return nil
                                    }
                                },
                                tapAction: { [weak state] attributes, _ in
                                    if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] as? String {
                                        state?.openAddress(addressToOpen)
                                    }
                                }
                            ),
                            availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 60.0, height: CGFloat.greatestFiniteMagnitude),
                            transition: .immediate
                        )
                        context.add(hostedDescription
                            .position(CGPoint(x: context.availableSize.width / 2.0, y: originY + hostedDescription.size.height / 2.0))
                            .appear(.default(alpha: true))
                            .disappear(.default(alpha: true))
                        )
                        originY += hostedDescription.size.height
                        originY += 14.0
                    }
                                 
                    let order: [StarGift.UniqueGift.Attribute.AttributeType] = [
                        .model, .pattern, .backdrop, .originalInfo
                    ]
                    
                    var attributeMap: [StarGift.UniqueGift.Attribute.AttributeType: StarGift.UniqueGift.Attribute] = [:]
                    for attribute in uniqueGift.attributes {
                        attributeMap[attribute.attributeType] = attribute
                    }
                    
                    var hasOriginalInfo = false
                    for type in order {
                        if let attribute = attributeMap[type] {
                            var id: String
                            let title: String?
                            let value: NSAttributedString
                            let rarity: StarGift.UniqueGift.Attribute.Rarity?
                            let tag: AnyObject?
                            var hasBackground = false
                            
                            var otherValuesAndPercentages: [(value: String, percentage: Float)] = []
                            
                            switch attribute {
                            case let .model(name, _, rarityValue, _):
                                id = "model"
                                title = strings.Gift_Unique_Model
                                value = NSAttributedString(string: name, font: tableFont, textColor: tableTextColor)
                                rarity = rarityValue
                                tag = state.modelButtonTag
                                
                                if state.justUpgraded, let sampleAttributes = state.upgradePreview?.attributes {
                                    for sampleAttribute in sampleAttributes {
                                        if case let .model(name, _, rarity, _) = sampleAttribute {
                                            otherValuesAndPercentages.append((name, Float(rarity.permilleValue) * 0.1))
                                        }
                                    }
                                }
                            case let .backdrop(name, _, _, _, _, _, rarityValue):
                                id = "backdrop"
                                title = strings.Gift_Unique_Backdrop
                                value = NSAttributedString(string: name, font: tableFont, textColor: tableTextColor)
                                rarity = rarityValue
                                tag = state.backdropButtonTag
                                
                                if state.justUpgraded, let sampleAttributes = state.upgradePreview?.attributes {
                                    for sampleAttribute in sampleAttributes {
                                        if case let .backdrop(name, _, _, _, _, _, rarity) = sampleAttribute {
                                            otherValuesAndPercentages.append((name, Float(rarity.permilleValue) * 0.1))
                                        }
                                    }
                                }
                            case let .pattern(name, _, rarityValue):
                                id = "pattern"
                                title = strings.Gift_Unique_Symbol
                                value = NSAttributedString(string: name, font: tableFont, textColor: tableTextColor)
                                rarity = rarityValue
                                tag = state.symbolButtonTag
                                
                                if state.justUpgraded, let sampleAttributes = state.upgradePreview?.attributes {
                                    for sampleAttribute in sampleAttributes {
                                        if case let .pattern(name, _, rarity) = sampleAttribute {
                                            otherValuesAndPercentages.append((name, Float(rarity.permilleValue) * 0.1))
                                        }
                                    }
                                }
                            case let .originalInfo(senderPeerId, recipientPeerId, date, text, entities):
                                id = "originalInfo"
                                title = nil
                                hasBackground = false
                                
                                let tableFont = Font.regular(13.0)
                                let tableBoldFont = Font.semibold(13.0)
                                let tableItalicFont = Font.italic(13.0)
                                let tableBoldItalicFont = Font.semiboldItalic(13.0)
                                let tableMonospaceFont = Font.monospace(13.0)
                                
                                let senderName = (senderPeerId.flatMap { state.peerMap[$0]?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) })
                                let recipientName = state.peerMap[recipientPeerId]?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? ""
                                
                                let dateString = stringForMediumDate(timestamp: date, strings: strings, dateTimeFormat: dateTimeFormat, withTime: false)
                                if let text {
                                    let attributedText = stringWithAppliedEntities(text, entities: entities ?? [], baseColor: tableTextColor, linkColor: tableLinkColor, baseFont: tableFont, linkFont: tableFont, boldFont: tableBoldFont, italicFont: tableItalicFont, boldItalicFont: tableBoldItalicFont, fixedFont: tableMonospaceFont, blockQuoteFont: tableFont, message: nil)
                                    
                                    let format = senderName != nil ? strings.Gift_Unique_OriginalInfoSenderWithText(senderName!, recipientName, dateString, "") : strings.Gift_Unique_OriginalInfoWithText(recipientName, dateString, "")
                                    let string = NSMutableAttributedString(string: format.string, font: tableFont, textColor: tableTextColor)
                                    string.replaceCharacters(in: format.ranges[format.ranges.count - 1].range, with: attributedText)
                                    if let senderPeerId {
                                        string.addAttribute(.foregroundColor, value: tableLinkColor, range: format.ranges[0].range)
                                        string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: senderPeerId, mention: ""), range: format.ranges[0].range)
                                        string.addAttribute(.foregroundColor, value: tableLinkColor, range: format.ranges[1].range)
                                        string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: recipientPeerId, mention: ""), range: format.ranges[1].range)
                                    } else {
                                        string.addAttribute(.foregroundColor, value: tableLinkColor, range: format.ranges[0].range)
                                        string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: recipientPeerId, mention: ""), range: format.ranges[0].range)
                                    }
                                    value = string
                                } else {
                                    let format = senderName != nil ? strings.Gift_Unique_OriginalInfoSender(senderName!, recipientName, dateString) : strings.Gift_Unique_OriginalInfo(recipientName, dateString)
                                    let string = NSMutableAttributedString(string: format.string, font: tableFont, textColor: tableTextColor)
                                    if let senderPeerId {
                                        string.addAttribute(.foregroundColor, value: tableLinkColor, range: format.ranges[0].range)
                                        string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: senderPeerId, mention: ""), range: format.ranges[0].range)
                                        string.addAttribute(.foregroundColor, value: tableLinkColor, range: format.ranges[1].range)
                                        string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: recipientPeerId, mention: ""), range: format.ranges[1].range)
                                    } else {
                                        string.addAttribute(.foregroundColor, value: tableLinkColor, range: format.ranges[0].range)
                                        string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: recipientPeerId, mention: ""), range: format.ranges[0].range)
                                    }
                                    
                                    value = string
                                }
                                rarity = nil
                                tag = nil
                                hasOriginalInfo = true
                            }
                            
                            if !otherValuesAndPercentages.isEmpty {
                                id += "_reel"
                            }
                            
                            var items: [AnyComponentWithIdentity<Empty>] = []
                            items.append(
                                AnyComponentWithIdentity(
                                    id: AnyHashable(0),
                                    component: AnyComponent(
                                        MultilineTextWithEntitiesComponent(
                                            context: component.context,
                                            animationCache: component.context.animationCache,
                                            animationRenderer: component.context.animationRenderer,
                                            placeholderColor: theme.list.mediaPlaceholderColor,
                                            text: .plain(value),
                                            horizontalAlignment: .left,
                                            maximumNumberOfLines: 0,
                                            insets: id == "originalInfo" ? UIEdgeInsets(top: 2.0, left: 0.0, bottom: 2.0, right: 0.0) : .zero,
                                            spoilerColor: tableTextColor,
                                            highlightColor: tableLinkColor.withAlphaComponent(0.1),
                                            handleSpoilers: true,
                                            maxWidth: id == "originalInfo" ? context.availableSize.width - sideInset * 2.0 - 68.0 : nil,
                                            highlightAction: { attributes in
                                                if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention)] {
                                                    return NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention)
                                                } else {
                                                    return nil
                                                }
                                            },
                                            tapAction: { [weak state] attributes, _ in
                                                guard let state else {
                                                    return
                                                }
                                                if let mention = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention)] as? TelegramPeerMention, let peer = state.peerMap[mention.peerId] {
                                                    state.openPeer(peer)
                                                }
                                            }
                                        )
                                    )
                                )
                            )
                            if let rarity, let tag {
                                let badgeString: String
                                var badgeColor: UIColor = theme.list.itemAccentColor
                                switch rarity {
                                case let .permille(value):
                                    if value == 0 {
                                        badgeString = "<\(formatPercentage(0.1))"
                                    } else {
                                        badgeString = formatPercentage(Float(value) * 0.1)
                                    }
                                case .epic:
                                    badgeString = strings.Gift_Attribute_Epic
                                    badgeColor = UIColor(rgb: 0xaf52de)
                                case .legendary:
                                    badgeString = strings.Gift_Attribute_Legendary
                                    badgeColor = UIColor(rgb: 0xd57e32)
                                case .rare:
                                    badgeString = strings.Gift_Attribute_Rare
                                    badgeColor = UIColor(rgb: 0x25a3b9)
                                case .uncommon:
                                    badgeString = strings.Gift_Attribute_Uncommon
                                    badgeColor = UIColor(rgb: 0x22b447)
                                }
                                items.append(AnyComponentWithIdentity(
                                    id: AnyHashable(1),
                                    component: AnyComponent(Button(
                                        content: AnyComponent(ButtonContentComponent(
                                            context: component.context,
                                            text: badgeString,
                                            color: badgeColor
                                        )),
                                        action: { [weak state] in
                                            state?.openUpgradeVariants(attribute: attribute)
                                        }
                                    ).tagged(tag))
                                ))
                            }
                            
                            var itemAlignment: HStackAlignment = .left
                            var itemSpacing: CGFloat = 4.0
                            
                            // Model, symbol and backdrop open the Gift Market on the gift's collection with that
                            // attribute, through the `tg://gifts` parameters (the collection matches by name).
                            var marketParameters: [String: String]?
                            if otherValuesAndPercentages.isEmpty {
                                switch attribute {
                                case let .model(_, file, _, _):
                                    marketParameters = ["collection": uniqueGift.title, "model": "\(file.fileId.id)"]
                                case let .backdrop(_, backdropId, _, _, _, _, _):
                                    marketParameters = ["collection": uniqueGift.title, "backdrop": "\(backdropId)"]
                                case let .pattern(_, file, _):
                                    marketParameters = ["collection": uniqueGift.title, "symbol": "\(file.fileId.id)"]
                                default:
                                    break
                                }
                            }
                            if let marketParameters {
                                items.insert(AnyComponentWithIdentity(
                                    id: AnyHashable(2),
                                    // The icon is taller than the row's text: it must not make the row taller.
                                    component: AnyComponent(HeightNeutralComponent(
                                        content: AnyComponent(Button(
                                            content: AnyComponent(BundleIconComponent(name: "Components/Search Bar/Loupe", tintColor: tableLinkColor, maxSize: CGSize(width: 22.0, height: 22.0))),
                                            action: { [weak state] in
                                                state?.openMarket(parameters: marketParameters)
                                            }
                                        )),
                                        height: 16.0
                                    ))
                                ), at: 1)
                                itemAlignment = .alternatingLeftRight
                            }
                            
                            if id == "originalInfo", let _ = subject.arguments?.dropOriginalDetailsStars {
                                items.append(AnyComponentWithIdentity(
                                    id: AnyHashable(1),
                                    component: AnyComponent(Button(
                                        content: AnyComponent(BundleIconComponent(name: "Chat/Context Menu/Delete", tintColor: tableLinkColor)),
                                        action: { [weak state] in
                                            state?.openDropOriginalDetails()
                                        }
                                    ))
                                ))
                                itemAlignment = .alternatingLeftRight
                                itemSpacing = 8.0
                            }
                            
                            var itemComponent = AnyComponent(
                                HStack(items, spacing: itemSpacing, alignment: itemAlignment)
                            )
                            
                            if !otherValuesAndPercentages.isEmpty {
                                var subitems: [AnyComponentWithIdentity<Empty>] = []
                                var index = 0
                                
                                for (title, percentage) in otherValuesAndPercentages {
                                    subitems.append(
                                        AnyComponentWithIdentity(id: "anim_\(index)", component: AnyComponent(
                                            HStack([
                                                AnyComponentWithIdentity(id: "label", component: AnyComponent(Text(text: title, font: tableFont, color: tableTextColor))),
                                                AnyComponentWithIdentity(id: "rarity", component: AnyComponent(ButtonContentComponent(
                                                    context: component.context,
                                                    text: formatPercentage(percentage),
                                                    color: theme.list.itemAccentColor
                                                )))
                                            ], spacing: 4.0)
                                        ))
                                    )
                                    index += 1
                                }
                                
                                itemComponent = AnyComponent(
                                    SlotsComponent(
                                        item: itemComponent,
                                        items: subitems,
                                        isAnimating: !state.revealedAttributes.contains(type),
                                        motionBlur: false,
                                        size:  CGSize(width: 160.0, height: 18.0)
                                    )
                                )
                            }
                            
                            tableItems.append(.init(
                                id: id,
                                title: title,
                                hasBackground: hasBackground,
                                component: itemComponent
                            ))
                        }
                    }
                    
                    let issuedString = presentationStringsFormattedNumber(uniqueGift.availability.issued, environment.dateTimeFormat.groupingSeparator)
                    let totalString = presentationStringsFormattedNumber(uniqueGift.availability.total, environment.dateTimeFormat.groupingSeparator)
                    tableItems.insert(.init(
                        id: "availability",
                        title: strings.Gift_Unique_Availability,
                        component: AnyComponent(
                            MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Unique_Issued("\(issuedString)/\(totalString)").string, font: tableFont, textColor: tableTextColor)))
                        )
                    ), at: hasOriginalInfo ? tableItems.count - 1 : tableItems.count)
                    
                    if let valueAmount = uniqueGift.valueAmount, let valueCurrency = uniqueGift.valueCurrency, !isDismantled {
                        // The valuation's change over the week, on sale or not. Without the week-ago value: on sale, the
                        // price against the valuation (a discount, green, or an overpayment, red); otherwise the valuation.
                        let valueString: NSAttributedString
                        func percentageString(_ percentage: Int, format: (String) -> String) -> NSAttributedString {
                            let percentageColor: UIColor
                            let percentageText: String
                            if percentage > 0 {
                                percentageColor = UIColor(rgb: 0x22b447)
                                percentageText = "+\(percentage)%"
                            } else if percentage < 0 {
                                percentageColor = theme.list.itemDestructiveColor
                                percentageText = "\u{2212}\(-percentage)%"
                            } else {
                                percentageColor = tableTextColor
                                percentageText = "0%"
                            }
                            return NSAttributedString(string: format(percentageText), font: tableFont, textColor: percentageColor)
                        }
                        if let percentage = giftValueWeekChangePercentage(valueUsdAmount: uniqueGift.valueUsdAmount, valueWeekAgoUsdAmount: uniqueGift.valueWeekAgoUsdAmount) {
                            valueString = percentageString(percentage, format: { strings.Gift_Unique_ValueThisWeek($0).string })
                        } else if let resellAmount, let percentage = giftValuePercentage(context: component.context, valueUsdAmount: uniqueGift.valueUsdAmount, price: resellAmount) {
                            valueString = percentageString(percentage, format: { $0 })
                        } else {
                            valueString = NSAttributedString(string: "~\(formatCurrencyAmount(valueAmount, currency: valueCurrency))", font: tableFont, textColor: tableTextColor)
                        }
                        tableItems.insert(.init(
                            id: "fiatValue",
                            title: strings.Gift_Unique_Value,
                            component: AnyComponent(
                                HStack([
                                    AnyComponentWithIdentity(
                                        id: AnyHashable(0),
                                        component: AnyComponent(MultilineTextComponent(text: .plain(valueString)))
                                    ),
                                    AnyComponentWithIdentity(
                                        id: AnyHashable(1),
                                        component: AnyComponent(Button(
                                            content: AnyComponent(ButtonContentComponent(
                                                context: component.context,
                                                text: strings.Gift_Unique_LearnMore,
                                                color: theme.list.itemAccentColor
                                            )),
                                            action: { [weak state] in
                                                state?.openValue()
                                            }
                                        ))
                                    )
                                ], spacing: 4.0)
                            ),
                            insets: UIEdgeInsets(top: 0.0, left: 10.0, bottom: 0.0, right: 12.0)
                        ), at: hasOriginalInfo ? tableItems.count - 1 : tableItems.count)
                    }
                } else {
                    if case let .soldOutGift(gift) = subject, let soldOut = gift.soldOut {
                        tableItems.append(.init(
                            id: "firstDate",
                            title: strings.Gift_View_FirstSale,
                            component: AnyComponent(
                                MultilineTextComponent(text: .plain(NSAttributedString(string: stringForMediumDate(timestamp: soldOut.firstSale, strings: strings, dateTimeFormat: dateTimeFormat), font: tableFont, textColor: tableTextColor)))
                            )
                        ))
                        
                        tableItems.append(.init(
                            id: "lastDate",
                            title: strings.Gift_View_LastSale,
                            component: AnyComponent(
                                MultilineTextComponent(text: .plain(NSAttributedString(string: stringForMediumDate(timestamp: soldOut.lastSale, strings: strings, dateTimeFormat: dateTimeFormat), font: tableFont, textColor: tableTextColor)))
                            )
                        ))
                    } else if let date {
                        tableItems.append(.init(
                            id: "date",
                            title: strings.Gift_View_Date,
                            component: AnyComponent(
                                MultilineTextComponent(text: .plain(NSAttributedString(string: stringForMediumDate(timestamp: date, strings: strings, dateTimeFormat: dateTimeFormat), font: tableFont, textColor: tableTextColor)))
                            )
                        ))
                    }
                    
                    var finalStars = stars
                    if let upgradeStars, upgradeStars > 0 {
                        finalStars += upgradeStars
                    }
                    let valueString = "\(presentationStringsFormattedNumber(abs(Int32(clamping: finalStars)), dateTimeFormat.groupingSeparator))⭐️"
                    let valueAttributedString = NSMutableAttributedString(string: valueString, font: tableFont, textColor: tableTextColor)
                    let range = (valueAttributedString.string as NSString).range(of: "⭐️")
                    if range.location != NSNotFound {
                        valueAttributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: range)
                        valueAttributedString.addAttribute(.baselineOffset, value: 1.0, range: range)
                    }
                    
                    var canConvert = true
                    if let reference = subject.arguments?.reference, case let .peer(peerId, _) = reference {
                        if let peer = state.peerMap[peerId], case let .channel(channel) = peer, !channel.flags.contains(.isCreator) {
                            canConvert = false
                        }
                    }
                    
                    if canConvert, let date = subject.arguments?.date {
                        let configuration = GiftConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
                        let starsConvertMaxDate = date + configuration.convertToStarsPeriod
                        
                        let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                        if currentTime > starsConvertMaxDate {
                            canConvert = false
                        }
                    }
                    
                    if let convertStars, incoming && !converted && canConvert {
                        tableItems.append(.init(
                            id: "value_convert",
                            title: strings.Gift_View_Value,
                            component: AnyComponent(
                                HStack([
                                    AnyComponentWithIdentity(
                                        id: AnyHashable(0),
                                        component: AnyComponent(MultilineTextWithEntitiesComponent(
                                            context: component.context,
                                            animationCache: component.context.animationCache,
                                            animationRenderer: component.context.animationRenderer,
                                            placeholderColor: theme.list.mediaPlaceholderColor,
                                            text: .plain(valueAttributedString),
                                            maximumNumberOfLines: 0
                                        ))
                                    ),
                                    AnyComponentWithIdentity(
                                        id: AnyHashable(1),
                                        component: AnyComponent(Button(
                                            content: AnyComponent(ButtonContentComponent(
                                                context: component.context,
                                                text: strings.Gift_View_Sale(strings.Gift_View_Sale_Stars(Int32(clamping: convertStars))).string,
                                                color: theme.list.itemAccentColor
                                            )),
                                            action: { [weak state] in
                                                state?.convertToStars()
                                            }
                                        ))
                                    )
                                ], spacing: 4.0)
                            ),
                            insets: UIEdgeInsets(top: 0.0, left: 10.0, bottom: 0.0, right: 12.0)
                        ))
                    } else {
                        tableItems.append(.init(
                            id: "value",
                            title: strings.Gift_View_Value,
                            component: AnyComponent(MultilineTextWithEntitiesComponent(
                                context: component.context,
                                animationCache: component.context.animationCache,
                                animationRenderer: component.context.animationRenderer,
                                placeholderColor: theme.list.mediaPlaceholderColor,
                                text: .plain(valueAttributedString),
                                maximumNumberOfLines: 0
                            )),
                            insets: UIEdgeInsets(top: 0.0, left: 10.0, bottom: 0.0, right: 12.0)
                        ))
                    }
                                        
                    if let limitTotal {
                        var remains: Int32 = limitRemains ?? 0
                        if let gift = state.starGiftsMap[giftId], let availability = gift.availability {
                            remains = availability.remains
                        }
                        let remainsString = presentationStringsFormattedNumber(remains, environment.dateTimeFormat.groupingSeparator)
                        let totalString = presentationStringsFormattedNumber(limitTotal, environment.dateTimeFormat.groupingSeparator)
                        tableItems.append(.init(
                            id: "availability",
                            title: strings.Gift_View_Availability,
                            component: AnyComponent(
                                MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_View_Availability_NewOf("\(remainsString)", "\(totalString)").string, font: tableFont, textColor: tableTextColor)))
                            )
                        ))
                    }
                    
                    if !soldOut && canUpgrade {
                        tableItems.append(.init(
                            id: "status",
                            title: strings.Gift_View_Status,
                            component: AnyComponent(
                                MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_View_Status_NonUnique, font: tableFont, textColor: tableTextColor)))
                            ),
                            insets: UIEdgeInsets(top: 0.0, left: 10.0, bottom: 0.0, right: 12.0)
                        ))
                    }
                                        
                    if let text {
                        let attributedText = stringWithAppliedEntities(text, entities: entities ?? [], baseColor: tableTextColor, linkColor: tableLinkColor, baseFont: tableFont, linkFont: tableFont, boldFont: tableBoldFont, italicFont: tableItalicFont, boldItalicFont: tableBoldItalicFont, fixedFont: tableMonospaceFont, blockQuoteFont: tableFont, message: nil)
                        
                        tableItems.append(.init(
                            id: "text",
                            title: nil,
                            component: AnyComponent(
                                MultilineTextWithEntitiesComponent(
                                    context: component.context,
                                    animationCache: component.context.animationCache,
                                    animationRenderer: component.context.animationRenderer,
                                    placeholderColor: theme.list.mediaPlaceholderColor,
                                    text: .plain(attributedText),
                                    maximumNumberOfLines: 0,
                                    insets: UIEdgeInsets(top: 1.0, left: 0.0, bottom: 1.0, right: 0.0),
                                    handleSpoilers: true
                                )
                            )
                        ))
                    }
                }
                
                let table = table.update(
                    component: TableComponent(
                        theme: theme,
                        items: tableItems
                    ),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                    transition: context.transition
                )
                context.add(table
                    .clipsToBounds(true)
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: originY + table.size.height / 2.0))
                    .appear(.default(alpha: true))
                    .disappear(ComponentTransition.Disappear({ view, transition, completion in
                        view.superview?.insertSubview(view, at: 0)
                        transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                            completion()
                        })
                    }))
                )
                originY += table.size.height + 23.0
            }
            
            for component in headerComponents {
                component()
            }
            if let giftMessageTextChild, !giftMessageTextIsDisplayed {
                context.add(giftMessageTextChild
                    .position(CGPoint(x: -10000.0, y: -10000.0))
                )
            }
                        
            var isChatTheme = false
            if let controller = controller() as? GiftViewScreen, controller.openChatTheme != nil {
                isChatTheme = true
            }
            // The user's own lot on sale that no profile shows: neither "selling" nor "on the TON Blockchain" applies.
            var isMyUndisplayedOnchainSale = false
            if let uniqueGift, state.isMyListedOnchainSale(uniqueGift), state.onchainProfileDisplayState(uniqueGift) == nil {
                isMyUndisplayedOnchainSale = true
            }
            if ((incoming && !converted && !upgraded) || exported || selling || isChatTheme) && (!showUpgradePreview && !showWearPreview && !isDismantled) && !isMyUndisplayedOnchainSale {
                let textFont = Font.regular(13.0)
                let textColor = theme.list.itemSecondaryTextColor
                let linkColor = theme.actionSheet.controlAccentColor
                
                if state.cachedSmallChevronImage == nil || state.cachedSmallChevronImage?.1 !== environment.theme {
                    state.cachedSmallChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: linkColor)!, theme)
                }
                if state.cachedHiddenImage == nil || state.cachedHiddenImage?.1 !== environment.theme {
                    state.cachedHiddenImage = (generateTintedImage(image: UIImage(bundleImageName: "Premium/Collectible/Hidden"), color: textColor)!, theme)
                }
                
                var addressToOpen: String?
                var toggledSavedToProfile = !savedToProfile
                var descriptionText: String
                if isChatTheme {
                    descriptionText = strings.Gift_View_OpenChatTheme
                } else if let uniqueGift, selling {
                    descriptionText = strings.Gift_View_SellingGiftInfo(uniqueGiftSellerName(uniqueGift, peerMap: state.peerMap)).string
                } else if let uniqueGift, let displayed = state.onchainProfileDisplayState(uniqueGift) {
                    toggledSavedToProfile = !displayed
                    descriptionText = displayed ? strings.Gift_View_DisplayedInfoNew : strings.Gift_View_HiddenInfoNew
                    if !displayed {
                        descriptionText = "#   \(descriptionText)"
                    }
                } else if let uniqueGift, let address = uniqueGift.giftAddress, case .address = uniqueGift.owner, !isMyHostedUniqueGift {
                    addressToOpen = address
                    descriptionText = strings.Gift_View_TonGiftAddressInfo
                } else {
                    if canUpgrade || savedToProfile {
                        if isChannelGift {
                            descriptionText = savedToProfile ? strings.Gift_View_DisplayedInfoChannelNew : strings.Gift_View_HiddenInfoChannelNew
                        } else {
                            descriptionText = savedToProfile ? strings.Gift_View_DisplayedInfoNew : strings.Gift_View_HiddenInfoNew
                        }
                    } else {
                        descriptionText = isChannelGift ? strings.Gift_View_UniqueHiddenInfo_Channel : strings.Gift_View_UniqueHiddenInfo
                    }
                    if !savedToProfile {
                        descriptionText = "#   \(descriptionText)"
                    }
                }
                
                let markdownAttributes = MarkdownAttributes(body: MarkdownAttributeSet(font: textFont, textColor: textColor), bold: MarkdownAttributeSet(font: textFont, textColor: textColor), link: MarkdownAttributeSet(font: textFont, textColor: linkColor), linkAttribute: { contents in
                    return (TelegramTextAttributes.URL, contents)
                })
                
                descriptionText = descriptionText.replacingOccurrences(of: " >]", with: "\u{00A0}>]")
                let attributedString = parseMarkdownIntoAttributedString(descriptionText, attributes: markdownAttributes, textAlignment: .center).mutableCopy() as! NSMutableAttributedString
                if let range = attributedString.string.range(of: ">"), let chevronImage = state.cachedSmallChevronImage?.0 {
                    attributedString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: attributedString.string))
                }
                if let range = attributedString.string.range(of: "#"), let hiddenImage = state.cachedHiddenImage?.0 {
                    attributedString.addAttribute(.attachment, value: hiddenImage, range: NSRange(range, in: attributedString.string))
                    attributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedString.string))
                }
                
                originY -= 5.0
                let additionalText = additionalText.update(
                    component: MultilineTextComponent(
                        text: .plain(attributedString),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 5,
                        lineSpacing: 0.2,
                        insets: UIEdgeInsets(top: 0.0, left: 2.0, bottom: 0.0, right: 2.0),
                        highlightColor: linkColor.withAlphaComponent(0.1),
                        highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                        highlightAction: { attributes in
                            if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                            } else {
                                return nil
                            }
                        },
                        tapAction: { [weak state] attributes, _ in
                            if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] as? String {
                                if isChatTheme, let controller = controller() as? GiftViewScreen {
                                    state?.dismiss(animated: true)
                                    controller.openChatTheme?()
                                } else if let addressToOpen {
                                    state?.openAddress(addressToOpen)
                                } else {
                                    state?.updateSavedToProfile(toggledSavedToProfile)
                                    Queue.mainQueue().after(0.6, {
                                        state?.dismiss(animated: false)
                                    })
                                }
                            }
                        }
                    ),
                    availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0 - 60.0, height: CGFloat.greatestFiniteMagnitude),
                    transition: .immediate
                )
                context.add(additionalText
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: originY + additionalText.size.height / 2.0))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
                originY += additionalText.size.height
                originY += 16.0
            }
            
            let buttonBackground = ButtonComponent.Background(
                style: .glass,
                color: theme.list.itemCheckColors.fillColor,
                foreground: theme.list.itemCheckColors.foregroundColor,
                pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
            )
                        
            let buttonComponent: ButtonComponent
            var secondaryButtonComponent: ButtonComponent?
            var buttonTransition = context.transition
            if let controller = controller() as? GiftViewScreen, let customAction = controller.customAction {
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("custom"),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: customAction.title, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                        ),
                        isEnabled: true,
                        displaysProgress: state.inProgress,
                        action: { [weak state] in
                            if let state {
                                customAction.action()
                                state.dismiss(animated: true)
                            }
                        })
            } else if state.canSkip {
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("skip"),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Upgrade_Skip, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                        ),
                        isEnabled: true,
                        displaysProgress: state.inProgress,
                        action: { [weak state] in
                            if let state {
                                state.skipAnimation()
                            }
                        })
            } else if showWearPreview, let uniqueGift {
                let buttonContent: AnyComponentWithIdentity<Empty>
                
                let premiumConfiguration = PremiumConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
                let requiredLevel = Int(BoostSubject.wearGift.requiredLevel(group: false, context: component.context, configuration: premiumConfiguration))
                
                var canWear = true
                if isChannelGift, case let .channel(channel) = state.peerMap[wearOwnerPeerId], (channel.approximateBoostLevel ?? 0) < requiredLevel {
                    canWear = false
                    buttonContent = AnyComponentWithIdentity(
                        id: AnyHashable("wear_channel"),
                        component: AnyComponent(
                            VStack([
                                AnyComponentWithIdentity(
                                    id: AnyHashable("label"),
                                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Wear_Start, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                                ),
                                AnyComponentWithIdentity(
                                    id: AnyHashable("level"),
                                    component: AnyComponent(PremiumLockButtonSubtitleComponent(
                                        count: requiredLevel,
                                        theme: theme,
                                        strings: strings
                                    ))
                                )
                            ], spacing: 3.0)
                        )
                    )
                } else if !isChannelGift && !component.context.isPremium {
                    canWear = false
                    buttonContent = AnyComponentWithIdentity(
                        id: AnyHashable("wear_premium"),
                        component: AnyComponent(
                            HStack([
                                AnyComponentWithIdentity(
                                    id: AnyHashable("icon"),
                                    component: AnyComponent(BundleIconComponent(name: "Chat/Stickers/Lock", tintColor: theme.list.itemCheckColors.foregroundColor))
                                ),
                                AnyComponentWithIdentity(
                                    id: AnyHashable("label"),
                                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Wear_Start, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                                )
                            ], spacing: 3.0)
                        )
                    )
                } else {
                    buttonContent = AnyComponentWithIdentity(
                        id: AnyHashable("wear"),
                        component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Wear_Start, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                    )
                }
                
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: buttonContent,
                        isEnabled: true,
                        displaysProgress: false,
                        action: { [weak state] in
                            if let state {
                                let context = component.context
                                if !canWear, let controller = controller() as? GiftViewScreen {
                                    controller.dismissAllTooltips()
                                    
                                    if isChannelGift {
                                        state.levelsDisposable.set(combineLatest(
                                            queue: Queue.mainQueue(),
                                            context.engine.peers.getChannelBoostStatus(peerId: wearOwnerPeerId),
                                            context.engine.peers.getMyBoostStatus()
                                        ).startStandalone(next: { [weak controller, weak state] boostStatus, myBoostStatus in
                                            guard let controller, let state, let boostStatus, let myBoostStatus else {
                                                return
                                            }
                                            state.dismiss(animated: true)
                                            
                                            let levelsController = context.sharedContext.makePremiumBoostLevelsController(context: context, peerId: wearOwnerPeerId, subject: .wearGift, boostStatus: boostStatus, myBoostStatus: myBoostStatus, forceDark: false, openStats: nil)
                                            controller.push(levelsController)
                                            
                                            HapticFeedback().impact(.light)
                                        }))
                                    } else {
                                        let isTablet = environment.metrics.isTablet
                                        
                                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                        let text = strings.Gift_View_TooltipPremiumWearing
                                        let tooltipController = UndoOverlayController(
                                            presentationData: presentationData,
                                            content: .premiumPaywall(title: nil, text: text, customUndoText: nil, timeout: nil, linkAction: nil),
                                            position: .bottom,
                                            animateInAsReplacement: false,
                                            appearance: isTablet ? nil : UndoOverlayController.Appearance(sideInset: 16.0, bottomInset: 62.0),
                                            action: { [weak controller, weak state] action in
                                                if case .info = action {
                                                    controller?.dismissAllTooltips()
                                                    let premiumController = context.sharedContext.makePremiumIntroController(context: context, source: .messageEffects, forceDark: false, dismissed: nil)
                                                    controller?.push(premiumController)
                                                    
                                                    Queue.mainQueue().after(0.6, {
                                                        state?.dismiss(animated: false)
                                                    })
                                                }
                                                return false
                                            }
                                        )
                                        controller.present(tooltipController, in: isTablet ? .current : .window(.root))
                                    }
                                } else {
                                    state.commitWear(uniqueGift)
                                    if case .wearPreview = component.subject {
                                        state.dismiss(animated: true)
                                    } else {
                                        Queue.mainQueue().after(0.2) {
                                            state.showAttributeInfo(tag: state.statusTag, text: strings.Gift_View_PutOn("\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: environment.dateTimeFormat))").string)
                                        }
                                    }
                                }
                            }
                        })
            } else if state.inUpgradePreview {
                if state.cachedStarImage == nil || state.cachedStarImage?.1 !== theme {
                    state.cachedStarImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/PremiumIcon"), color: theme.list.itemCheckColors.foregroundColor)!, theme)
                }
                var buttonTitleItems: [AnyComponentWithIdentity<Empty>] = []
                var upgradeString = strings.Gift_Upgrade_Upgrade
                if !incoming {
                    let upgradeStars: Int64?
                    if let stars = state.effectiveUpgradePrice?.stars {
                        upgradeStars = stars
                    } else if let gift = state.starGiftsMap[giftId], let stars = gift.upgradeStars {
                        upgradeStars = stars
                    } else {
                        upgradeStars = nil
                    }
                    if let upgradeStars {
                        let priceString = presentationStringsFormattedNumber(Int32(clamping: upgradeStars), environment.dateTimeFormat.groupingSeparator)
                        upgradeString = strings.Gift_Upgrade_GiftUpgrade(" # \(priceString)").string
                    }
                } else if let upgradeStars = state.effectiveUpgradePrice?.stars {
                    let priceString = presentationStringsFormattedNumber(Int32(clamping: upgradeStars), environment.dateTimeFormat.groupingSeparator)
                    upgradeString = strings.Gift_Upgrade_GiftUpgrade(" # \(priceString)").string
                } else if let upgradeForm = state.upgradeForm, let upgradeStars = upgradeForm.invoice.prices.first?.amount {
                    let priceString = presentationStringsFormattedNumber(Int32(clamping: upgradeStars), environment.dateTimeFormat.groupingSeparator)
                    upgradeString = strings.Gift_Upgrade_UpgradeFor(" # \(priceString)").string
                }
                let buttonTitle = subject.arguments?.upgradeStars != nil ? strings.Gift_Upgrade_Confirm : upgradeString
                let buttonAttributedString = NSMutableAttributedString(string: buttonTitle, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)
                if let range = buttonAttributedString.string.range(of: "#"), let starImage = state.cachedStarImage?.0 {
                    buttonAttributedString.addAttribute(.attachment, value: starImage, range: NSRange(range, in: buttonAttributedString.string))
                    buttonAttributedString.addAttribute(.foregroundColor, value: theme.list.itemCheckColors.foregroundColor, range: NSRange(range, in: buttonAttributedString.string))
                    buttonAttributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: buttonAttributedString.string))
                    buttonAttributedString.addAttribute(.kern, value: 2.0, range: NSRange(range, in: buttonAttributedString.string))
                }
                
                if let nextUpgradePrice = state.nextUpgradePrice {
                    let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                    let upgradeTimeout = nextUpgradePrice.date - currentTime
                    
                    if let hashIndex = buttonTitle.firstIndex(of: "#") {
                        var buttonAnimatedTitleItems: [AnimatedTextComponent.Item] = []
                        
                        var prefix = String(buttonTitle[..<hashIndex])
                        if !prefix.isEmpty {
                            prefix.removeLast()
                            buttonAnimatedTitleItems.append(
                                AnimatedTextComponent.Item(
                                    id: AnyHashable(buttonAnimatedTitleItems.count),
                                    content: .text(prefix)
                                )
                            )
                        }
                        
                        buttonAnimatedTitleItems.append(
                            AnimatedTextComponent.Item(
                                id: AnyHashable(buttonAnimatedTitleItems.count),
                                content: .icon("Item List/PremiumIcon", tint: true, offset: CGPoint(x: 1.0, y: 2.0 + UIScreenPixel))
                            )
                        )
                        
                        let suffixStart = buttonTitle.index(after: hashIndex)
                        let suffix = buttonTitle[suffixStart...]
                        
                        var i = suffix.startIndex
                        while i < suffix.endIndex {
                            if suffix[i].isNumber {
                                var j = i
                                while j < suffix.endIndex, suffix[j].isNumber {
                                    j = suffix.index(after: j)
                                }
                                let string = suffix[i..<j]
                                if let value = Int(string) {
                                    buttonAnimatedTitleItems.append(
                                        AnimatedTextComponent.Item(
                                            id: AnyHashable(buttonAnimatedTitleItems.count),
                                            content: .number(value, minDigits: string.count)
                                        )
                                    )
                                }
                                i = j
                            } else {
                                var j = i
                                while j < suffix.endIndex, !suffix[j].isNumber {
                                    j = suffix.index(after: j)
                                }
                                let textRun = String(suffix[i..<j])
                                if !textRun.isEmpty {
                                    buttonAnimatedTitleItems.append(
                                        AnimatedTextComponent.Item(
                                            id: AnyHashable(buttonAnimatedTitleItems.count),
                                            content: .text(textRun)
                                        )
                                    )
                                }
                                i = j
                            }
                        }
                        
                        buttonTitleItems.append(AnyComponentWithIdentity(id: "animated_label", component: AnyComponent(AnimatedTextComponent(
                            font: Font.with(size: 17.0, weight: .semibold, traits: .monospacedNumbers),
                            color: theme.list.itemCheckColors.foregroundColor,
                            items: buttonAnimatedTitleItems,
                            noDelay: true,
                            blur: true
                        ))))
                    } else {
                        buttonTitleItems.append(AnyComponentWithIdentity(id: "static_label", component: AnyComponent(MultilineTextComponent(text: .plain(buttonAttributedString)))))
                    }
                    
                    let minutes = Int(upgradeTimeout / 60)
                    let seconds = Int(upgradeTimeout % 60)
                    
                    let rawString = strings.Gift_Upgrade_PriceWillDecrease
                    var buttonAnimatedTitleItems: [AnimatedTextComponent.Item] = []
                    var startIndex = rawString.startIndex
                    while true {
                        if let range = rawString.range(of: "{", range: startIndex ..< rawString.endIndex) {
                            if range.lowerBound != startIndex {
                                buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: AnyHashable(buttonAnimatedTitleItems.count), content: .text(String(rawString[startIndex ..< range.lowerBound]))))
                            }
                            
                            startIndex = range.upperBound
                            if let endRange = rawString.range(of: "}", range: startIndex ..< rawString.endIndex) {
                                let controlString = rawString[range.upperBound ..< endRange.lowerBound]
                                if controlString == "m" {
                                    buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: AnyHashable(buttonAnimatedTitleItems.count), content: .number(minutes, minDigits: 2)))
                                } else if controlString == "s" {
                                    buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: AnyHashable(buttonAnimatedTitleItems.count), content: .number(seconds, minDigits: 2)))
                                }
                                
                                startIndex = endRange.upperBound
                            }
                        } else {
                            break
                        }
                    }
                    if startIndex != rawString.endIndex {
                        buttonAnimatedTitleItems.append(AnimatedTextComponent.Item(id: AnyHashable(buttonAnimatedTitleItems.count), content: .text(String(rawString[startIndex ..< rawString.endIndex]))))
                    }
                    
                    buttonTitleItems.append(AnyComponentWithIdentity(id: "timer", component: AnyComponent(AnimatedTextComponent(
                        font: Font.with(size: 11.0, weight: .medium, traits: .monospacedNumbers),
                        color: environment.theme.list.itemCheckColors.foregroundColor.withAlphaComponent(0.7),
                        items: buttonAnimatedTitleItems,
                        noDelay: true
                    ))))
                } else {
                    buttonTitleItems.append(AnyComponentWithIdentity(id: "static_label", component: AnyComponent(MultilineTextComponent(text: .plain(buttonAttributedString)))))
                }
                
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("upgrade"),
                            component: AnyComponent(VStack(buttonTitleItems, spacing: 1.0))
                        ),
                        isEnabled: true,
                        displaysProgress: state.inProgress,
                        action: { [weak state] in
                            if canGiftUpgrade {
                                state?.commitPrepaidUpgrade()
                            } else {
                                state?.commitUpgrade()
                            }
                        })
                buttonTransition = .spring(duration: 0.2)
            } else if upgraded, let arguments = subject.arguments, let upgradeMessageIdId = arguments.upgradeMessageId, let originalMessageId = arguments.messageId, !arguments.upgradeSeparate {
                var delay = false
                var peerId: EnginePeer.Id = originalMessageId.peerId
                if peerId.isTelegramNotifications {
                    peerId = component.context.account.peerId
                    delay = true
                }
                
                let upgradeMessageId = EngineMessage.Id(peerId: peerId, namespace: originalMessageId.namespace, id: upgradeMessageIdId)
                let buttonTitle = strings.Gift_View_ViewUpgraded
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("button"),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: buttonTitle, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                        ),
                        isEnabled: true,
                        displaysProgress: false,
                        action: { [weak state] in
                            state?.dismiss(animated: true)
                            state?.viewUpgradedGift(messageId: upgradeMessageId, delay: delay)
                        })
            } else if (incoming && !converted && !upgraded && canUpgrade) || canGiftUpgrade {
                let buttonTitle: String
                if canGiftUpgrade {
                    buttonTitle = strings.Gift_View_GiftUpgrade
                } else if let upgradeStars, upgradeStars > 0 {
                    buttonTitle = strings.Gift_View_UpgradeForFree
                } else {
                    buttonTitle = strings.Gift_View_Upgrade
                }
                buttonComponent = ButtonComponent(
                        background: buttonBackground.withIsShimmering(true),
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("previewUpgrade"),
                            component: AnyComponent(HStack([
                                AnyComponentWithIdentity(id: 0, component: AnyComponent(
                                    MultilineTextComponent(text: .plain(NSAttributedString(string: buttonTitle, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))
                                ))),
                                AnyComponentWithIdentity(id: 1, component: AnyComponent(
                                    LottieComponent(
                                        content: LottieComponent.AppBundleContent(
                                            name: "GiftUpgrade"
                                        ),
                                        size: CGSize(width: 30.0, height: 30.0),
                                        loop: true
                                    )
                                ))
                            ], spacing: 5.0))
                        ),
                        isEnabled: true,
                        displaysProgress: state.inProgress,
                        action: { [weak state] in
                            state?.requestUpgradePreview()
                        }
                )
            } else if incoming && !converted && !savedToProfile && !isDismantled {
                let buttonTitle = isChannelGift ? strings.Gift_View_Display_Channel : strings.Gift_View_Display
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("button"),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: buttonTitle, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                        ),
                        isEnabled: true,
                        displaysProgress: state.inProgress,
                        action: { [weak state] in
                            state?.updateSavedToProfile(!savedToProfile)
                        })
            } else if !incoming, resellAmount != nil, let uniqueGift, isMyOwnedUniqueGift || isMyWalletGift || state.isMyListedOnchainSale(uniqueGift) {
                // The user's own listing, opened from the store: it can only be taken off sale.
                buttonComponent = ButtonComponent(
                    background: buttonBackground,
                    content: AnyComponentWithIdentity(
                        id: AnyHashable("unlist"),
                        component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_View_Resale_Unlist_Unlist, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                    ),
                    isEnabled: true,
                    displaysProgress: state.inProgress,
                    action: { [weak state] in
                        state?.resellGift()
                    }
                )
            } else if !incoming, let resellAmount, !isMyOwnedUniqueGift, !isMyWalletGift {
                if state.cachedStarImage == nil || state.cachedStarImage?.1 !== theme {
                    state.cachedStarImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/PremiumIcon"), color: theme.list.itemCheckColors.foregroundColor)!, theme)
                }
                if state.cachedTonImage == nil || state.cachedTonImage?.1 !== theme {
                    state.cachedTonImage = (generateTintedImage(image: UIImage(bundleImageName: "Ads/TonAbout"), color: theme.list.itemCheckColors.foregroundColor)!, theme)
                }
                if state.cachedSubtitleStarImage == nil || state.cachedSubtitleStarImage?.1 !== environment.theme {
                    state.cachedSubtitleStarImage = (generateTintedImage(image: UIImage(bundleImageName: "Chat/Message/StarsCount"), color: .white)!, theme)
                }
                var buyString = strings.Gift_View_BuyFor
                
                var buttonAttributedSubtitleString: NSMutableAttributedString?
                let currencySymbol: String
                let currencyAmount: String
                switch resellAmount.currency {
                case .stars:
                    currencySymbol = "#"
                    currencyAmount = formatStarsAmountText(resellAmount.amount, dateTimeFormat: environment.dateTimeFormat)
                case .ton:
                    currencySymbol = "$"
                    currencyAmount = formatTonAmountText(resellAmount.amount.value, dateTimeFormat: environment.dateTimeFormat, maxDecimalPositions: nil)
                    
                    if let starsAmount = uniqueGift?.resellAmounts?.first(where: { $0.currency == .stars }) {
                        buttonAttributedSubtitleString = NSMutableAttributedString(string: strings.Gift_View_EqualsTo(" # \(formatStarsAmountText(starsAmount.amount, dateTimeFormat: environment.dateTimeFormat))").string, font: Font.medium(11.0), textColor: theme.list.itemCheckColors.foregroundColor.withAlphaComponent(0.7), paragraphAlignment: .center)
                    }
                }
                buyString += "  \(currencySymbol) \(currencyAmount)"
                
                let buttonTitle = subject.arguments?.upgradeStars != nil ? strings.Gift_Upgrade_Confirm : buyString
                let buttonAttributedString = NSMutableAttributedString(string: buttonTitle, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)
                
                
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
                if let buttonAttributedSubtitleString, let range = buttonAttributedSubtitleString.string.range(of: "#"), let starImage = state.cachedSubtitleStarImage?.0 {
                    buttonAttributedSubtitleString.addAttribute(.attachment, value: starImage, range: NSRange(range, in: buttonAttributedSubtitleString.string))
                    buttonAttributedSubtitleString.addAttribute(.foregroundColor, value: theme.list.itemCheckColors.foregroundColor.withAlphaComponent(0.7), range: NSRange(range, in: buttonAttributedSubtitleString.string))
                    buttonAttributedSubtitleString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: buttonAttributedSubtitleString.string))
                    buttonAttributedSubtitleString.addAttribute(.kern, value: 2.0, range: NSRange(range, in: buttonAttributedSubtitleString.string))
                }
                
                var items: [AnyComponentWithIdentity<Empty>] = [
                    AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(text: .plain(buttonAttributedString))))
                ]
                
                if let buttonAttributedSubtitleString {
                    items.append(AnyComponentWithIdentity(id: AnyHashable(1), component: AnyComponent(MultilineTextComponent(text: .plain(buttonAttributedSubtitleString)))))
                }
                
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("buy"),
                            component: AnyComponent(VStack(items, spacing: 1.0))
                        ),
                        isEnabled: true,
                        displaysProgress: state.inProgress,
                        action: { [weak state] in
                            state?.commitBuy()
                        })
                if let controller = controller() as? GiftViewScreen, controller.isMarket {
                    secondaryButtonComponent = ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.1),
                            foreground: theme.list.itemPrimaryTextColor,
                            pressedColor: theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.16)
                        ),
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("sendAsGift"),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_View_SendAsGift, font: Font.semibold(17.0), textColor: theme.list.itemPrimaryTextColor, paragraphAlignment: .center))))
                        ),
                        isEnabled: !state.inProgress,
                        action: { [weak state] in
                            state?.sendAsGift()
                        }
                    )
                }
            } else if !incoming, resellAmount == nil, let uniqueGift, !isMyOwnedUniqueGift, !isMyWalletGift, let controller = controller() as? GiftViewScreen, controller.isMarket, case let .peerId(ownerPeerId) = uniqueGift.owner, ownerPeerId != component.context.account.peerId, uniqueGift.minOfferStars != nil {
                // A gift off the market, opened from the market's "Not for Sale" list: its owner takes offers.
                buttonComponent = ButtonComponent(
                    background: buttonBackground,
                    content: AnyComponentWithIdentity(
                        id: AnyHashable("offer"),
                        component: AnyComponent(HStack([
                            AnyComponentWithIdentity(id: AnyHashable("icon"), component: AnyComponent(BundleIconComponent(name: "Premium/OfferToBuy", tintColor: theme.list.itemCheckColors.foregroundColor))),
                            AnyComponentWithIdentity(id: AnyHashable("label"), component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_View_OfferToBuy, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)))))
                        ], spacing: 8.0))
                    ),
                    isEnabled: true,
                    displaysProgress: state.inProgress,
                    action: { [weak state] in
                        state?.openGiftBuyOffer()
                    }
                )
            } else if !incoming, resellAmount == nil, let uniqueGift, let controller = controller() as? GiftViewScreen, controller.isMarket, canMakeStarGiftOnchainOffer(context: component.context, gift: uniqueGift) {
                // The same for a gift held in a wallet: a direct on-chain offer to its owner.
                buttonComponent = ButtonComponent(
                    background: buttonBackground,
                    content: AnyComponentWithIdentity(
                        id: AnyHashable("offer"),
                        component: AnyComponent(HStack([
                            AnyComponentWithIdentity(id: AnyHashable("icon"), component: AnyComponent(BundleIconComponent(name: "Premium/OfferToBuy", tintColor: theme.list.itemCheckColors.foregroundColor))),
                            AnyComponentWithIdentity(id: AnyHashable("label"), component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_View_OfferToBuy, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)))))
                        ], spacing: 8.0))
                    ),
                    isEnabled: true,
                    displaysProgress: state.inProgress,
                    action: { [weak state] in
                        state?.openGiftOnchainBuyOffer()
                    }
                )
            } else {
                buttonComponent = ButtonComponent(
                        background: buttonBackground,
                        content: AnyComponentWithIdentity(
                            id: AnyHashable("ok"),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Common_OK, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                        ),
                        isEnabled: true,
                        displaysProgress: state.inProgress,
                        action: { [weak state] in
                            if let state {
                                state.dismiss(animated: true)
                            }
                        })
            }
            var upgradeNextButtonComponent: PlainButtonComponent?
            if let nextGiftToUpgrade = state.nextGiftToUpgrade, case let .generic(gift) = nextGiftToUpgrade.gift, !state.canSkip {
                upgradeNextButtonComponent = PlainButtonComponent(
                    content: AnyComponent(
                        HStack([
                            AnyComponentWithIdentity(id: "label", component: AnyComponent(
                                MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Gift_Upgrade_UpgradeNext, font: Font.regular(17.0), textColor: theme.actionSheet.controlAccentColor)))
                            )),
                            AnyComponentWithIdentity(id: "icon", component: AnyComponent(
                                GiftItemComponent(
                                    context: component.context,
                                    theme: theme,
                                    strings: strings,
                                    peer: nil,
                                    subject: .starGift(gift: gift, price: ""),
                                    mode: .buttonIcon
                                )
                            )),
                        ], spacing: 5.0)
                    ),
                    action: { [weak state] in
                        state?.switchToNextUpgradable()
                    },
                    animateScale: false
                )
            }
            
            var upgradePriceButtonComponent: PlainButtonComponent?
            if showUpgradePreview, let _ = state.nextUpgradePrice {
                if state.cachedSmallChevronImage == nil || state.cachedSmallChevronImage?.1 !== environment.theme {
                    state.cachedSmallChevronImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: theme.actionSheet.controlAccentColor)!, theme)
                }
                let attributedString = NSMutableAttributedString(string: strings.Gift_Upgrade_SeePriceDecrease, font: Font.regular(13.0), textColor: theme.actionSheet.controlAccentColor)
                if let range = attributedString.string.range(of: ">"), let chevronImage = state.cachedSmallChevronImage?.0 {
                    attributedString.addAttribute(.attachment, value: chevronImage, range: NSRange(range, in: attributedString.string))
                }
                
                upgradePriceButtonComponent = PlainButtonComponent(
                    content: AnyComponent(
                        MultilineTextComponent(text: .plain(attributedString))
                    ),
                    action: { [weak state] in
                        state?.openUpgradePricePreview()
                    },
                    animateScale: false
                )
            }

            component.externalState.button = buttonComponent
            component.externalState.buttonTransition = buttonTransition
            component.externalState.upgradeNextButton = upgradeNextButtonComponent
            component.externalState.upgradePriceButton = upgradePriceButtonComponent
            component.externalState.secondaryButton = secondaryButtonComponent
                        
            var isBackButton = false
            if state.inWearPreview || state.inUpgradePreview {
                isBackButton = true
            }
            var leftControlItems: [GlassControlGroupComponent.Item] = []
            leftControlItems.append(GlassControlGroupComponent.Item(
                id: AnyHashable("close"),
                content: .icon(isBackButton ? "Navigation/Back" : "Navigation/Close"),
                action: { [weak state] in
                    guard let state else {
                        return
                    }
                    if state.inWearPreview {
                        if let controller = controller() as? GiftViewScreen {
                            controller.dismissAllTooltips()
                        }
                        state.inWearPreview = false
                        state.updated(transition: .spring(duration: 0.4))
                    } else if state.inUpgradePreview {
                        state.cancelUpgradePreview()
                    } else {
                        state.dismiss(animated: true)
                    }
                }
            ))
            
            var rightControlItems: [GlassControlGroupComponent.Item] = []
            if uniqueGift != nil && !showWearPreview && !isDismantled {
                if let arguments = component.subject.arguments, state.canCraft(gift: arguments.gift, canCraftDate: arguments.canCraftDate) {
                    rightControlItems.append(GlassControlGroupComponent.Item(
                        id: AnyHashable("craft"),
                        content: .icon("Premium/Craft"),
                        action: { [weak state] in
                            guard let state else {
                                return
                            }
                            state.craftGift()
                        }
                    ))
                }

                rightControlItems.append(GlassControlGroupComponent.Item(
                    id: AnyHashable("more"),
                    content: .animation("anim_morewide"),
                    action: { [weak state] in
                        guard let state else {
                            return
                        }
                        state.openMore()
                    }
                ))
            }
            if uniqueGift == nil && !showUpgradePreview && state.canDeleteGift {
                rightControlItems.append(GlassControlGroupComponent.Item(
                    id: AnyHashable("more"),
                    content: .animation("anim_morewide"),
                    action: { [weak state] in
                        guard let state else {
                            return
                        }
                        state.openMore()
                    }
                ))
            }
            
            var buttonsIsDark = theme.overallDarkAppearance
            if case .color = buttonsBackground {
                buttonsIsDark = true
            }

            component.externalState.leftControlButton = GiftViewLeftControlButtonComponent(
                isBackButton: isBackButton,
                content: GlassControlPanelComponent(
                    theme: theme,
                    leftItem: GlassControlPanelComponent.Item(
                        items: leftControlItems,
                        background: buttonsBackground
                    ),
                    centralItem: nil,
                    rightItem: nil,
                    isDark: buttonsIsDark
                )
            )
            
            component.externalState.controlPanel = GlassControlPanelComponent(
                theme: theme,
                leftItem: nil,
                centralItem: nil,
                rightItem: rightControlItems.isEmpty ? nil : GlassControlPanelComponent.Item(
                    items: rightControlItems,
                    background: buttonsBackground
                ),
                centerAlignmentIfPossible: true,
                isDark: buttonsIsDark,
                tag: state.controlButtonsTag
            )
            component.externalState.controlPanelTransition = context.transition
            component.externalState.topOverscrollBackgroundColor = giftCompositionExternalState.backgroundColor ?? theme.actionSheet.opaqueItemBackgroundColor
            component.externalState.topOverscrollBackgroundTransition = context.transition

            return CGSize(width: context.availableSize.width, height: originY)
        }
    }
}

private final class GiftViewSheetContentContainer: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let subject: GiftViewScreen.Subject
    let animateOut: ActionSlot<Action<()>>
    let getController: () -> ViewController?
    let maximumHeight: CGFloat

    init(
        context: AccountContext,
        subject: GiftViewScreen.Subject,
        animateOut: ActionSlot<Action<()>>,
        getController: @escaping () -> ViewController?,
        maximumHeight: CGFloat
    ) {
        self.context = context
        self.subject = subject
        self.animateOut = animateOut
        self.getController = getController
        self.maximumHeight = maximumHeight
    }

    static func ==(lhs: GiftViewSheetContentContainer, rhs: GiftViewSheetContentContainer) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.subject != rhs.subject {
            return false
        }
        if lhs.maximumHeight != rhs.maximumHeight {
            return false
        }
        return true
    }

    final class View: UIView {
        private final class ScrollView: UIScrollView {
            override func touchesShouldCancel(in view: UIView) -> Bool {
                return true
            }
        }

        private let scrollView: ScrollView
        private let topOverscrollBackgroundView: UIView
        private let content = ComponentView<EnvironmentType>()
        private let bottomEdgeEffectView: EdgeEffectView
        private let controlPanel = ComponentView<Empty>()
        private let leftControlButton = ComponentView<Empty>()
        private let button = ComponentView<Empty>()
        private let upgradeNextButton = ComponentView<Empty>()
        private let upgradePriceButton = ComponentView<Empty>()
        private let secondaryButton = ComponentView<Empty>()
        private let contentExternalState = GiftViewSheetContent.ExternalState()

        override init(frame: CGRect) {
            self.scrollView = ScrollView()
            self.topOverscrollBackgroundView = UIView()
            self.bottomEdgeEffectView = EdgeEffectView()

            super.init(frame: frame)

            self.clipsToBounds = true

            self.scrollView.delaysContentTouches = false
            self.scrollView.canCancelContentTouches = true
            self.scrollView.showsVerticalScrollIndicator = false
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.alwaysBounceHorizontal = false
            self.scrollView.alwaysBounceVertical = false
            self.scrollView.scrollsToTop = false
            self.scrollView.contentInsetAdjustmentBehavior = .never
            self.addSubview(self.scrollView)

            self.topOverscrollBackgroundView.isUserInteractionEnabled = false
            self.scrollView.addSubview(self.topOverscrollBackgroundView)

            self.bottomEdgeEffectView.isUserInteractionEnabled = false
            self.addSubview(self.bottomEdgeEffectView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func layoutOptionalButton(
            componentView: ComponentView<Empty>,
            frame: CGRect?,
            transition: ComponentTransition
        ) {
            guard let frame else {
                if let view = componentView.view, view.superview != nil {
                    transition.setAlpha(view: view, alpha: 0.0, completion: { finished in
                        if finished {
                            view.removeFromSuperview()
                            view.alpha = 1.0
                            view.layer.transform = CATransform3DIdentity
                        }
                    })
                    transition.setScale(layer: view.layer, scale: 0.001)
                }
                return
            }
            guard let view = componentView.view else {
                return
            }
            let animateIn = view.superview == nil
            if animateIn {
                view.alpha = 0.0
                view.layer.transform = CATransform3DMakeScale(0.001, 0.001, 1.0)
                self.addSubview(view)
            }
            // The view is scaled while it appears and disappears, and `frame` is undefined under a transform:
            // setting it at scale 0.001 inflates the bounds 1000x and the content ends up off screen.
            let bounds = CGRect(origin: .zero, size: frame.size)
            let position = CGPoint(x: frame.midX, y: frame.midY)
            if animateIn {
                view.bounds = bounds
                view.center = position
            } else {
                transition.setBounds(view: view, bounds: bounds)
                transition.setPosition(view: view, position: position)
            }
            transition.setAlpha(view: view, alpha: 1.0)
            transition.setScale(layer: view.layer, scale: 1.0)
        }

        func update(
            component: GiftViewSheetContentContainer,
            availableSize: CGSize,
            state: EmptyComponentState,
            environment: Environment<EnvironmentType>,
            transition: ComponentTransition
        ) -> CGSize {
            let environmentValue = environment[EnvironmentType.self].value

            self.content.parentState = state
            let contentSize = self.content.update(
                transition: transition,
                component: AnyComponent(GiftViewSheetContent(
                    context: component.context,
                    subject: component.subject,
                    animateOut: component.animateOut,
                    getController: component.getController,
                    externalState: self.contentExternalState
                )),
                environment: {
                    environment[EnvironmentType.self]
                },
                containerSize: CGSize(width: availableSize.width, height: .greatestFiniteMagnitude)
            )
            if let contentView = self.content.view {
                if contentView.superview == nil {
                    self.scrollView.addSubview(contentView)
                }
                transition.setFrame(view: contentView, frame: CGRect(origin: .zero, size: contentSize))
            }

            transition.setFrame(
                view: self.topOverscrollBackgroundView,
                frame: CGRect(x: 0.0, y: -giftViewTopOverscrollBackgroundHeight, width: availableSize.width, height: giftViewTopOverscrollBackgroundHeight + UIScreenPixel)
            )
            self.contentExternalState.topOverscrollBackgroundTransition.setBackgroundColor(
                view: self.topOverscrollBackgroundView,
                color: self.contentExternalState.topOverscrollBackgroundColor ?? environmentValue.theme.actionSheet.opaqueItemBackgroundColor
            )

            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environmentValue.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            let buttonAvailableSize = CGSize(width: availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0)
            var buttonSize = buttonAvailableSize
            if let buttonComponent = self.contentExternalState.button {
                buttonSize = self.button.update(
                    transition: self.contentExternalState.buttonTransition,
                    component: AnyComponent(buttonComponent),
                    environment: {},
                    containerSize: buttonAvailableSize
                )
            }

            var footerContentHeight = buttonSize.height + 7.0
            let secondaryButtonSpacing: CGFloat = 8.0
            var secondaryButtonSize: CGSize?
            if let secondaryButtonComponent = self.contentExternalState.secondaryButton {
                let size = self.secondaryButton.update(
                    transition: self.contentExternalState.buttonTransition,
                    component: AnyComponent(secondaryButtonComponent),
                    environment: {},
                    containerSize: buttonAvailableSize
                )
                secondaryButtonSize = size
                footerContentHeight += secondaryButtonSpacing + size.height
            }
            var upgradePriceButtonSize: CGSize?
            if let upgradePriceButtonComponent = self.contentExternalState.upgradePriceButton {
                footerContentHeight += 20.0
                upgradePriceButtonSize = self.upgradePriceButton.update(
                    transition: .immediate,
                    component: AnyComponent(upgradePriceButtonComponent),
                    environment: {},
                    containerSize: buttonSize
                )
                if let upgradePriceButtonSize {
                    footerContentHeight += upgradePriceButtonSize.height
                }
            }
            let effectiveBottomInset: CGFloat = environmentValue.metrics.isTablet ? 0.0 : environmentValue.safeInsets.bottom
            let footerHeight = footerContentHeight + 5.0 + effectiveBottomInset

            let intrinsicHeight = contentSize.height + footerHeight
            let visibleHeight = min(intrinsicHeight, max(0.0, component.maximumHeight))
            let needsScrolling = intrinsicHeight > visibleHeight + UIScreenPixel

            let scrollFrame = CGRect(origin: .zero, size: CGSize(width: availableSize.width, height: visibleHeight))
            transition.setFrame(view: self.scrollView, frame: scrollFrame)
            let scrollContentSize = CGSize(width: availableSize.width, height: intrinsicHeight)
            let scrollContentSizeChanged = self.scrollView.contentSize != scrollContentSize
            if scrollContentSizeChanged {
                self.scrollView.contentSize = scrollContentSize
            }
            self.scrollView.isScrollEnabled = needsScrolling

            let maximumContentOffset = max(0.0, intrinsicHeight - visibleHeight)
            if !needsScrolling {
                if self.scrollView.contentOffset != .zero {
                    self.scrollView.contentOffset = .zero
                }
            } else if scrollContentSizeChanged || (!self.scrollView.isDragging && !self.scrollView.isDecelerating) {
                let clampedOffset = max(0.0, min(maximumContentOffset, self.scrollView.contentOffset.y))
                if self.scrollView.contentOffset.y != clampedOffset {
                    self.scrollView.contentOffset = CGPoint(x: 0.0, y: clampedOffset)
                }
            }

            let footerOriginY = visibleHeight - footerHeight
            let footerFrame = CGRect(origin: CGPoint(x: 0.0, y: footerOriginY), size: CGSize(width: availableSize.width, height: footerHeight))
            transition.setFrame(view: self.bottomEdgeEffectView, frame: footerFrame)
            self.bottomEdgeEffectView.update(
                content: environmentValue.theme.actionSheet.opaqueItemBackgroundColor,
                blur: true,
                alpha: 1.0,
                rect: footerFrame,
                edge: .bottom,
                edgeSize: footerHeight,
                transition: transition
            )

            let buttonFrame = CGRect(origin: CGPoint(x: buttonInsets.left, y: footerOriginY), size: buttonSize)
            if let buttonView = self.button.view {
                if buttonView.superview == nil {
                    self.addSubview(buttonView)
                }
                transition.setFrame(view: buttonView, frame: buttonFrame)
                transition.setAlpha(view: buttonView, alpha: self.contentExternalState.upgradeNextButton == nil ? 1.0 : 0.0)
            }

            if let secondaryButtonSize {
                let secondaryButtonFrame = CGRect(origin: CGPoint(x: buttonInsets.left, y: buttonFrame.maxY + secondaryButtonSpacing), size: secondaryButtonSize)
                self.layoutOptionalButton(
                    componentView: self.secondaryButton,
                    frame: secondaryButtonFrame,
                    transition: transition
                )
            } else {
                self.layoutOptionalButton(
                    componentView: self.secondaryButton,
                    frame: nil,
                    transition: transition
                )
            }

            if let upgradeNextButtonComponent = self.contentExternalState.upgradeNextButton {
                let upgradeNextButtonSize = self.upgradeNextButton.update(
                    transition: .immediate,
                    component: AnyComponent(upgradeNextButtonComponent),
                    environment: {},
                    containerSize: buttonSize
                )
                let upgradeNextButtonFrame = CGRect(
                    origin: CGPoint(x: floorToScreenPixels((availableSize.width - upgradeNextButtonSize.width) * 0.5), y: floorToScreenPixels(buttonFrame.midY - upgradeNextButtonSize.height * 0.5)),
                    size: upgradeNextButtonSize
                )
                self.layoutOptionalButton(
                    componentView: self.upgradeNextButton,
                    frame: upgradeNextButtonFrame,
                    transition: transition
                )
            } else {
                self.layoutOptionalButton(
                    componentView: self.upgradeNextButton,
                    frame: nil,
                    transition: transition
                )
            }

            if self.contentExternalState.upgradePriceButton != nil, let upgradePriceButtonSize {
                let upgradePriceButtonCenterY = buttonFrame.maxY + 7.0 + 20.0
                let upgradePriceButtonFrame = CGRect(
                    origin: CGPoint(x: floorToScreenPixels((availableSize.width - upgradePriceButtonSize.width) * 0.5), y: floorToScreenPixels(upgradePriceButtonCenterY - upgradePriceButtonSize.height * 0.5)),
                    size: upgradePriceButtonSize
                )
                self.layoutOptionalButton(
                    componentView: self.upgradePriceButton,
                    frame: upgradePriceButtonFrame,
                    transition: transition
                )
            } else {
                self.layoutOptionalButton(
                    componentView: self.upgradePriceButton,
                    frame: nil,
                    transition: transition
                )
            }

            if let controlPanelComponent = self.contentExternalState.controlPanel {
                // Beside a side strip (iPhone Duo, folded portrait, where the sheet spans the screen) the close and
                // "..." buttons keep the side insets: this sheet is tall enough for its top to rise beside the 84x170
                // status corner. Equal insets, and the band a landscape sheet keeps to, change nothing.
                var controlPanelStripInsets: (left: CGFloat, right: CGFloat) = environmentValue.safeInsets.left != environmentValue.safeInsets.right ? (environmentValue.safeInsets.left, environmentValue.safeInsets.right) : (0.0, 0.0)
                // On the unfolded screen in portrait the "..." button likewise keeps clear of the status island, when
                // the sheet is tall enough for its top to rise beside it (the sheet ends at the screen's bottom and is
                // at most `maximumHeight`, which leaves `statusBarHeight + 10` above it).
                if environmentValue.navigationBarTrailingButtonsInset > 0.0, let island = environmentValue.reservedCorners.topRight {
                    let sheetMinY = environmentValue.statusBarHeight + 10.0 + max(0.0, component.maximumHeight - visibleHeight)
                    if sheetMinY + 16.0 < island.height {
                        controlPanelStripInsets.right += environmentValue.navigationBarTrailingButtonsInset
                    }
                }
                let controlPanelSize = self.controlPanel.update(
                    transition: self.contentExternalState.controlPanelTransition,
                    component: AnyComponent(controlPanelComponent),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - 16.0 * 2.0 - controlPanelStripInsets.left - controlPanelStripInsets.right, height: 44.0)
                )
                if let controlPanelView = self.controlPanel.view {
                    if controlPanelView.superview == nil {
                        self.addSubview(controlPanelView)
                    }
                    transition.setFrame(
                        view: controlPanelView,
                        frame: CGRect(
                            origin: CGPoint(x: controlPanelStripInsets.left + floorToScreenPixels((availableSize.width - controlPanelStripInsets.left - controlPanelStripInsets.right - controlPanelSize.width) * 0.5), y: 16.0),
                            size: controlPanelSize
                        )
                    )
                }
            }

            if let leftControlButtonComponent = self.contentExternalState.leftControlButton {
                let leftControlButtonSize = self.leftControlButton.update(
                    transition: self.contentExternalState.controlPanelTransition,
                    component: AnyComponent(leftControlButtonComponent),
                    environment: {},
                    containerSize: CGSize(width: 44.0, height: 44.0)
                )
                if let leftControlButtonView = self.leftControlButton.view {
                    if leftControlButtonView.superview == nil {
                        self.addSubview(leftControlButtonView)
                    }
                    transition.setFrame(
                        view: leftControlButtonView,
                        frame: CGRect(origin: CGPoint(x: 16.0, y: 16.0), size: leftControlButtonSize)
                    )
                }
            }

            return CGSize(width: availableSize.width, height: visibleHeight)
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(
        view: View,
        availableSize: CGSize,
        state: EmptyComponentState,
        environment: Environment<EnvironmentType>,
        transition: ComponentTransition
    ) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

final class GiftViewSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let subject: GiftViewScreen.Subject
    
    init(
        context: AccountContext,
        subject: GiftViewScreen.Subject
    ) {
        self.context = context
        self.subject = subject
    }
    
    static func ==(lhs: GiftViewSheetComponent, rhs: GiftViewSheetComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.subject != rhs.subject {
            return false
        }
        return true
    }
    
    static var body: Body {
        let sheet = Child(SheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)
        
        let sheetExternalState = SheetComponent<EnvironmentType>.ExternalState()
        
        return { context in
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller
            
            var headerContent: AnyComponent<Empty>?
            if let arguments = context.component.subject.arguments, case .unique = arguments.gift, let fromPeerId = arguments.fromPeerId, var fromPeerName = arguments.fromPeerName, arguments.fromPeerId != context.component.context.account.peerId && !(arguments.fromPeerId?.isTelegramNotifications ?? false) {
                var showSenderInfo = false
                if arguments.incoming {
                    showSenderInfo = true
                } else if arguments.peerId == context.component.context.account.peerId {
                    showSenderInfo = true
                }
                if showSenderInfo {
                    let dateString = stringForMediumDate(timestamp: arguments.date, strings: environment.strings, dateTimeFormat: environment.dateTimeFormat, withTime: false)
                    
                    if fromPeerName.count > 25 {
                        fromPeerName = "\(fromPeerName.prefix(25))…"
                    }
                    let rawString = environment.strings.Gift_View_SenderInfo(fromPeerName, dateString).string
                    let attributedString = parseMarkdownIntoAttributedString(rawString, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: Font.regular(13.0), textColor: .white), bold: MarkdownAttributeSet(font: Font.semibold(13.0), textColor: .white), link: MarkdownAttributeSet(font: Font.regular(13.0), textColor: .white), linkAttribute: { _ in return nil }))
                    
                    let context = context.component.context
                    headerContent = AnyComponent(
                        PlainButtonComponent(content: AnyComponent(HeaderContentComponent(attributedText: attributedString)), action: {
                            if let controller = controller(), let navigationController = controller.navigationController as? NavigationController {
                                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: fromPeerId))
                                         |> deliverOnMainQueue).start(next: { [weak navigationController] peer in
                                    guard let peer, let navigationController else {
                                        return
                                    }
                                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                                        navigationController: navigationController,
                                        chatController: nil,
                                        context: context,
                                        chatLocation: .peer(peer),
                                        subject: nil,
                                        botStart: nil,
                                        updateTextInputState: nil,
                                        keepStack: .always,
                                        useExisting: true,
                                        purposefulAction: nil,
                                        scrollToEndIfExists: false,
                                        activateMessageSearch: nil,
                                        animated: true
                                    ))
                                })
                            }
                        })
                    )
                }
            }

            let maximumContentHeight: CGFloat
            if environment.metrics.widthClass == .regular {
                maximumContentHeight = max(0.0, min(900.0, context.availableSize.height - 88.0))
            } else {
                maximumContentHeight = max(0.0, context.availableSize.height - environment.statusBarHeight - 10.0)
            }
            
            let sheet = sheet.update(
                component: SheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(GiftViewSheetContentContainer(
                        context: context.component.context,
                        subject: context.component.subject,
                        animateOut: animateOut,
                        getController: controller,
                        maximumHeight: maximumContentHeight
                    )),
                    headerContent: headerContent,
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    followContentSizeChanges: true,
                    clipsContent: true,
                    hasDimView: false,
                    autoAnimateOut: false,
                    externalState: sheetExternalState,
                    animateOut: animateOut,
                    onPan: {
                        if let controller = controller() as? GiftViewScreen {
                            controller.dismissAllTooltips()
                        }
                    },
                    willDismiss: {
                        if let controller = controller() as? GiftViewScreen {
                            controller.dismissBalanceOverlay()
                            controller.requestLayout(forceUpdate: true, transition: .easeInOut(duration: 0.3).withUserData(ViewControllerComponentContainer.AnimateOutTransition()))
                        }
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
                                if let controller = controller() as? GiftViewScreen {
                                    controller.requestLayout(forceUpdate: true, transition: .easeInOut(duration: 0.3).withUserData(ViewControllerComponentContainer.AnimateOutTransition()))
                                    controller.dismissAllTooltips()
                                    controller.dismissBalanceOverlay()
                                    animateOut.invoke(Action { _ in
                                        controller.dismiss(completion: nil)
                                    })
                                }
                            } else {
                                if let controller = controller() as? GiftViewScreen {
                                    controller.dismissAllTooltips()
                                    controller.dismissBalanceOverlay()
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

public class GiftViewScreen: ViewControllerComponentContainer {
    public enum Subject: Equatable {
        case message(EngineMessage)
        case uniqueGift(StarGift.UniqueGift, EnginePeer.Id?)
        case profileGift(EnginePeer.Id, ProfileGiftsContext.State.StarGift)
        case soldOutGift(StarGift.Gift)
        case upgradePreview(StarGift.Gift, [StarGift.UniqueGift.Attribute], String)
        case wearPreview(StarGift, [StarGift.UniqueGift.Attribute]?)

        var messageGiftSenderPeerId: EnginePeer.Id? {
            guard case let .message(message) = self else {
                return nil
            }
            guard let action = message.media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction else {
                return nil
            }
            if case let .starGiftUnique(_, _, _, _, _, _, _, _, _, senderId, _, _, _, _, _, _, _, _, _, _, _, _) = action.action {
                return senderId ?? message.author?.id
            }
            return nil
        }
        
        var arguments: (
            peerId: EnginePeer.Id?,
            fromPeerId: EnginePeer.Id?,
            fromPeerName: String?,
            fromPeerCompactName: String?,
            messageId: EngineMessage.Id?,
            reference: StarGiftReference?,
            incoming: Bool,
            gift: StarGift,
            date: Int32,
            convertStars: Int64?,
            text: String?,
            entities: [MessageTextEntity]?,
            nameHidden: Bool,
            savedToProfile: Bool,
            pinnedToTop: Bool?,
            converted: Bool,
            upgraded: Bool,
            refunded: Bool,
            canUpgrade: Bool,
            upgradeStars: Int64?,
            transferStars: Int64?,
            resellAmounts: [CurrencyAmount]?,
            canExportDate: Int32?,
            upgradeMessageId: Int32?,
            canTransferDate: Int32?,
            canResaleDate: Int32?,
            prepaidUpgradeHash: String?,
            upgradeSeparate: Bool,
            dropOriginalDetailsStars: Int64?,
            auctionToPeerId: EnginePeer.Id?,
            giftNumber: Int32?,
            canCraftDate: Int32?
        )? {
            switch self {
            case let .message(message):
                if let action = message.media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction {
                    switch action.action {
                    case let .starGift(gift, convertStars, text, entities, nameHidden, savedToProfile, converted, upgraded, canUpgrade, upgradeStars, isRefunded, _, upgradeMessageId, peerId, senderId, savedId, prepaidUpgradeHash, giftMessageId, upgradeSeparate, _, toPeerId, number):
                        var reference: StarGiftReference
                        if let peerId, let giftMessageId {
                            reference = .message(messageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: giftMessageId))
                        } else if let peerId, let savedId {
                            reference = .peer(peerId: peerId, id: savedId)
                        } else {
                            reference = .message(messageId: message.id)
                        }
                        
                        let fromPeerId = senderId ?? message.author?.id
                        return (message.id.peerId, fromPeerId, message.author?.debugDisplayTitle, message.author?.compactDisplayTitle, message.id, reference, message.flags.contains(.Incoming), gift, message.timestamp, convertStars, text, entities, nameHidden, savedToProfile, nil, converted, upgraded, isRefunded, canUpgrade, upgradeStars, nil, nil, nil, upgradeMessageId, nil, nil, prepaidUpgradeHash, upgradeSeparate, nil, toPeerId, number, nil)
                    case let .starGiftUnique(gift, isUpgrade, isTransferred, savedToProfile, canExportDate, transferStars, _, _, peerId, senderId, savedId, _, canTransferDate, canResaleDate, dropOriginalDetailsStars, _, _, canCraftDate, _, text, entities, nameHidden):
                        var reference: StarGiftReference
                        if let peerId, let savedId {
                            reference = .peer(peerId: peerId, id: savedId)
                        } else {
                            reference = .message(messageId: message.id)
                        }
                        var incoming = false
                        if isUpgrade {
                            if message.author?.id != message.id.peerId {
                                incoming = true
                            }
                        } else if isTransferred {
                            if message.author?.id != message.id.peerId {
                                incoming = true
                            }
                        } else {
                            incoming = message.flags.contains(.Incoming)
                        }
                        
                        var resellAmounts: [CurrencyAmount]?
                        var number: Int32?
                        if case let .unique(uniqueGift) = gift {
                            resellAmounts = uniqueGift.resellAmounts
                            number = uniqueGift.number
                        }
                        let fromPeerId = nameHidden ? nil : senderId ?? message.author?.id
                        return (message.id.peerId, fromPeerId, nameHidden ? nil : message.author?.debugDisplayTitle, nameHidden ? nil : message.author?.compactDisplayTitle, message.id, reference, incoming, gift, message.timestamp, nil, text, entities, nameHidden, savedToProfile, nil, false, false, false, false, nil, transferStars, resellAmounts, canExportDate, nil, canTransferDate, canResaleDate, nil, false, dropOriginalDetailsStars, nil, number, canCraftDate)
                    case let .starGiftPurchaseOffer(gift, _, _, _, _), let .starGiftPurchaseOfferDeclined(gift, _, _):
                        if case let .unique(gift) = gift {
                            return (nil, nil, nil, nil, nil, nil, false, .unique(gift), 0, nil, nil, nil, false, false, nil, false, false, false, false, nil, nil, gift.resellAmounts, nil, nil, nil, nil, nil, false, nil, nil, nil, nil)
                        } else {
                            return nil
                        }
                    default:
                        return nil
                    }
                }
            case let .uniqueGift(gift, _):
                return (nil, nil, nil, nil, nil, nil, false, .unique(gift), 0, nil, nil, nil, false, false, nil, false, false, false, false, nil, nil, gift.resellAmounts, nil, nil, nil, nil, nil, false, nil, nil, gift.number, nil)
            case let .profileGift(peerId, gift):
                var messageId: EngineMessage.Id?
                if case let .message(messageIdValue) = gift.reference {
                    messageId = messageIdValue
                }
                var resellAmounts: [CurrencyAmount]?
                if case let .unique(uniqueGift) = gift.gift {
                    resellAmounts = uniqueGift.resellAmounts
                }
                
                var number: Int32?
                if case let .unique(uniqueGift) = gift.gift {
                    number = uniqueGift.number
                } else if let numberValue = gift.number {
                    number = numberValue
                }
                let fromPeerId = gift.nameHidden ? nil : gift.fromPeer?.id
                let fromPeerName = gift.nameHidden ? nil : gift.fromPeer?.debugDisplayTitle
                let fromPeerCompactName = gift.nameHidden ? nil : gift.fromPeer?.compactDisplayTitle
                return (peerId, fromPeerId, fromPeerName, fromPeerCompactName, messageId, gift.reference, false, gift.gift, gift.date, gift.convertStars, gift.text, gift.entities, gift.nameHidden, gift.savedToProfile, gift.pinnedToTop, false, false, false, gift.canUpgrade, gift.upgradeStars, gift.transferStars, resellAmounts, gift.canExportDate, nil, gift.canTransferDate, gift.canResaleDate, gift.prepaidUpgradeHash, gift.upgradeSeparate, gift.dropOriginalDetailsStars, nil, number, gift.canCraftAt)
            case .soldOutGift:
                return nil
            case .upgradePreview:
                return nil
            case let .wearPreview(gift, _):
                return (nil, nil, nil, nil, nil, nil, false, gift, 0, nil, nil, nil, false, false, nil, false, false, false, false, nil, nil, nil, nil, nil, nil, nil, nil, false, nil, nil, nil, nil)
            }
            return nil
        }
    }
    
    public struct CustomAction {
        public let title: String
        public let action: () -> Void
        
        public init(title: String, action: @escaping () -> Void) {
            self.title = title
            self.action = action
        }
    }
    
    private let context: AccountContext
    private let subject: GiftViewScreen.Subject
    
    private var upgradableGiftsContext: ProfileGiftsContext?
    fileprivate private(set) var upgradableGifts: [ProfileGiftsContext.State.StarGift]?
    fileprivate var upgradedGiftReferences = Set<StarGiftReference>()
    private var upgradableDisposable: Disposable?
    
    /// The pages the pager swipes between, when opened from a list.
    private var pagerItems: [GiftPagerComponent.Item] = []
    private let pagerItemsIndex: Int
    /// The opening list's later pages: appended to `pagerItems` as the list loads them.
    private var allSubjectsDisposable: Disposable?
    private let loadMoreSubjects: (() -> Void)?
    /// Set once the pager shows the gifts left to upgrade instead of the opening list.
    private var isShowingUpgradableGifts = false
    fileprivate var nextUpgradableGift: ProfileGiftsContext.State.StarGift? {
        if let upgradableGifts = self.upgradableGifts {
            return upgradableGifts.first(where: { gift in
                if let reference = gift.reference {
                    if !self.upgradedGiftReferences.contains(reference) {
                        return true
                    }
                }
                return false
            })
        }
        return nil
    }
    
    fileprivate var showBalance = false {
        didSet {
            self.requestLayout(transition: .immediate)
        }
    }
    fileprivate var balanceCurrency: CurrencyAmount.Currency
    
    fileprivate let balanceOverlay = ComponentView<Empty>()
    
    fileprivate let profileGiftsContext: ProfileGiftsContext?
    fileprivate let updateSavedToProfile: ((StarGiftReference, Bool) -> Void)?
    fileprivate let convertToStars: ((StarGiftReference) -> Void)?
    fileprivate let deleteGift: ((StarGiftReference) -> Void)?
    fileprivate var actionsAfterDismiss: [() -> Void] = []
    fileprivate let dropOriginalDetails: ((StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError>)?
    fileprivate let transferGift: ((Bool, StarGiftReference, EnginePeer.Id) -> Signal<Never, TransferStarGiftError>)?
    fileprivate let upgradeGift: ((Int64?, StarGiftReference, Bool) -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError>)?
    fileprivate let buyGift: ((String, EnginePeer.Id, CurrencyAmount?, Bool, String?, [MessageTextEntity]?) -> Signal<Never, BuyStarGiftError>)?
    fileprivate let updateResellStars: ((StarGiftReference, CurrencyAmount?) -> Signal<Never, UpdateStarGiftPriceError>)?
    /// Shows an on-chain listing or cancellation on the screen that opened this one, before the server reports it.
    fileprivate let updateGiftLocally: ((StarGiftReference, StarGift.UniqueGift) -> Void)?
    fileprivate let togglePinnedToTop: ((StarGiftReference, Bool) -> Bool)?
    fileprivate let shareStory: ((StarGift.UniqueGift) -> Void)?
    fileprivate let openChatTheme: (() -> Void)?
    fileprivate let customAction: CustomAction?
    
    public var disposed: () -> Void = {}
    /// An on-chain lot was bought from this page (the wallet has sent the transaction): the screen that listed it
    /// takes it off its list, as `buyGift` does for a resale purchase.
    public var onchainPurchaseSent: ((StarGift.UniqueGift) -> Void)?
    /// Opened from the Gift Market: "Buy" confirms at once, for the user, and "Send as a Gift" buys for someone else.
    public var isMarket: Bool = false
    
    public init(
        context: AccountContext,
        subject: GiftViewScreen.Subject,
        allSubjects: [GiftViewScreen.Subject]? = nil,
        index: Int? = nil,
        allSubjectsUpdates: Signal<[GiftViewScreen.Subject], NoError>? = nil,
        loadMoreSubjects: (() -> Void)? = nil,
        forceDark: Bool = false,
        profileGiftsContext: ProfileGiftsContext? = nil,
        updateSavedToProfile: ((StarGiftReference, Bool) -> Void)? = nil,
        convertToStars: ((StarGiftReference) -> Void)? = nil,
        deleteGift: ((StarGiftReference) -> Void)? = nil,
        dropOriginalDetails: ((StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError>)? = nil,
        transferGift: ((Bool, StarGiftReference, EnginePeer.Id) -> Signal<Never, TransferStarGiftError>)? = nil,
        upgradeGift: ((Int64?, StarGiftReference, Bool) -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError>)? = nil,
        buyGift: ((String, EnginePeer.Id, CurrencyAmount?, Bool, String?, [MessageTextEntity]?) -> Signal<Never, BuyStarGiftError>)? = nil,
        updateResellStars: ((StarGiftReference, CurrencyAmount?) -> Signal<Never, UpdateStarGiftPriceError>)? = nil,
        updateGiftLocally: ((StarGiftReference, StarGift.UniqueGift) -> Void)? = nil,
        togglePinnedToTop: ((StarGiftReference, Bool) -> Bool)? = nil,
        shareStory: ((StarGift.UniqueGift) -> Void)? = nil,
        openChatTheme: (() -> Void)? = nil,
        customAction: CustomAction? = nil
    ) {
        self.context = context
        self.subject = subject
        
        self.profileGiftsContext = profileGiftsContext
        self.updateSavedToProfile = updateSavedToProfile
        self.convertToStars = convertToStars
        self.deleteGift = deleteGift
        self.dropOriginalDetails = dropOriginalDetails
        self.transferGift = transferGift
        self.upgradeGift = upgradeGift
        self.buyGift = buyGift
        self.updateResellStars = updateResellStars
        self.updateGiftLocally = updateGiftLocally
        self.togglePinnedToTop = togglePinnedToTop
        self.shareStory = shareStory
        self.openChatTheme = openChatTheme
        self.customAction = customAction
        
        if case let .unique(gift) = subject.arguments?.gift, gift.resellForTonOnly {
            self.balanceCurrency = .ton
        } else {
            self.balanceCurrency = .stars
        }
        
        var items: [GiftPagerComponent.Item] = [GiftPagerComponent.Item(id: 0, subject: subject)]
        if let allSubjects, !allSubjects.isEmpty {
            items = GiftViewScreen.pagerItems(subjects: allSubjects)
        }
        self.pagerItems = items
        self.pagerItemsIndex = index ?? 0
        self.loadMoreSubjects = allSubjectsUpdates != nil ? loadMoreSubjects : nil
        
        var dismissTooltipsImpl: (() -> Void)?
        var centeredIndexUpdatedImpl: ((Int) -> Void)?
        super.init(
            context: context,
            component: GiftPagerComponent(
                context: context,
                items: items,
                index: index ?? 0,
                itemSpacing: 10.0,
                updated: { _, _ in
                    dismissTooltipsImpl?()
                },
                centeredIndexUpdated: { index in
                    centeredIndexUpdatedImpl?(index)
                }
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: forceDark ? .dark : .default
        )
        dismissTooltipsImpl = { [weak self] in
            self?.dismissAllTooltips()
        }
        centeredIndexUpdatedImpl = { [weak self] index in
            self?.pagerCenteredIndexUpdated(index)
        }
        
        if let allSubjectsUpdates, allSubjects != nil {
            self.allSubjectsDisposable = (allSubjectsUpdates
            |> deliverOnMainQueue).start(next: { [weak self] subjects in
                self?.appendPagerSubjects(subjects)
            })
        }
        
        self.navigationPresentation = .flatModal
        self.automaticallyControlPresentationContextLayout = false
        
        if let gift = subject.arguments?.gift, case .generic = gift {
            let upgradableGiftsContext = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, collectionId: nil, sorting: .date, filter: [.displayed, .hidden, .limitedUpgradable], limit: 50)
            self.upgradableDisposable = (upgradableGiftsContext.state
            |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self else {
                    return
                }
                self.upgradableGifts = state.filteredGifts
            })
            self.upgradableGiftsContext = upgradableGiftsContext
        }
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.disposed()
        self.upgradableDisposable?.dispose()
        self.allSubjectsDisposable?.dispose()
        self.performActionsAfterDismiss()
    }
    
    private func performActionsAfterDismiss() {
        let actions = self.actionsAfterDismiss
        self.actionsAfterDismiss.removeAll()
        for action in actions {
            action()
        }
    }
    
    override public func dismiss(completion: (() -> Void)? = nil) {
        super.dismiss(completion: completion)
        self.performActionsAfterDismiss()
    }
    
    private static func pagerItemId(subject: GiftViewScreen.Subject, index: Int) -> AnyHashable {
        switch subject {
        case let .profileGift(_, starGift):
            if let reference = starGift.reference {
                return reference.stringValue
            }
        case let .uniqueGift(gift, _):
            return gift.slug
        default:
            break
        }
        return index
    }
    
    private static func pagerItems(subjects: [GiftViewScreen.Subject]) -> [GiftPagerComponent.Item] {
        var items: [GiftPagerComponent.Item] = []
        for i in 0 ..< subjects.count {
            items.append(GiftPagerComponent.Item(id: GiftViewScreen.pagerItemId(subject: subjects[i], index: i), subject: subjects[i]))
        }
        return items
    }
    
    private func makePagerComponent(items: [GiftPagerComponent.Item], index: Int) -> GiftPagerComponent {
        return GiftPagerComponent(
            context: self.context,
            items: items,
            index: index,
            itemSpacing: 10.0,
            updated: { [weak self] _, _ in
                self?.dismissAllTooltips()
            },
            centeredIndexUpdated: { [weak self] index in
                self?.pagerCenteredIndexUpdated(index)
            }
        )
    }
    
    /// Pages left before the end of the loaded list at which the next one is requested.
    private static let loadMoreThreshold = 5
    
    private func pagerCenteredIndexUpdated(_ index: Int) {
        guard let loadMoreSubjects = self.loadMoreSubjects, !self.isShowingUpgradableGifts else {
            return
        }
        if index >= self.pagerItems.count - GiftViewScreen.loadMoreThreshold {
            // Out of the pager's layout pass: a context may publish its loading state synchronously.
            DispatchQueue.main.async {
                loadMoreSubjects()
            }
        }
    }
    
    /// Takes the opening list's newly loaded gifts. Only gifts the pager does not have are appended, at the end: the
    /// pages already there stay as they are (a gift bought, sold or removed on its page keeps that page).
    private func appendPagerSubjects(_ subjects: [GiftViewScreen.Subject]) {
        guard !self.isShowingUpgradableGifts else {
            return
        }
        let existingIds = Set(self.pagerItems.map(\.id))
        var appended: [GiftPagerComponent.Item] = []
        for (i, subject) in subjects.enumerated() {
            let id = GiftViewScreen.pagerItemId(subject: subject, index: i)
            if case .some = id.base as? Int {
                // No stable id: such a list cannot be merged.
                return
            }
            if !existingIds.contains(id) {
                appended.append(GiftPagerComponent.Item(id: id, subject: subject))
            }
        }
        guard !appended.isEmpty else {
            return
        }
        self.pagerItems.append(contentsOf: appended)
        self.updateComponent(component: AnyComponent(self.makePagerComponent(items: self.pagerItems, index: self.pagerItemsIndex)), transition: .immediate)
    }
    
    fileprivate func switchToNextUpgradable() {
        guard let upgradableGifts = self.upgradableGifts else {
            return
        }
        let peerId: EnginePeer.Id
        if case let .profileGift(peerIdValue, _) = self.subject {
            peerId = peerIdValue
        } else {
            peerId = self.context.account.peerId
        }
        var effectiveUpgradableGifts: [ProfileGiftsContext.State.StarGift] = []
        for gift in upgradableGifts {
            if let reference = gift.reference {
                if !self.upgradedGiftReferences.contains(reference) {
                    effectiveUpgradableGifts.append(gift)
                }
            }
        }
        
        guard !effectiveUpgradableGifts.isEmpty else {
            return
        }
        
        var items: [GiftPagerComponent.Item] = []
        for i in 0 ..< effectiveUpgradableGifts.count {
            let gift = effectiveUpgradableGifts[i]
            var id: AnyHashable
            if let reference = gift.reference {
                id = reference.stringValue
            } else {
                id = i
            }
            items.append(GiftPagerComponent.Item(id: id, subject: .profileGift(peerId, gift)))
        }
        
        self.isShowingUpgradableGifts = true
        self.updateComponent(
            component: AnyComponent(self.makePagerComponent(items: items, index: 0)),
            transition: .spring(duration: 0.3)
        )
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        self.view.disablesInteractiveModalDismiss = true
                
        if let arguments = self.subject.arguments, let resellAmounts = self.subject.arguments?.resellAmounts, !resellAmounts.isEmpty {
            if case let .unique(uniqueGift) = arguments.gift, case .peerId(self.context.account.peerId) = uniqueGift.owner {
            } else if case let .unique(uniqueGift) = arguments.gift, isUniqueGiftOwnedByMyWallet(context: self.context, gift: uniqueGift) {
            } else {
                self.showBalance = true
            }
        }
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.dismissAllTooltips()
    }
    
    fileprivate func animateSuccess() {
        self.navigationController?.view.addSubview(ConfettiView(frame: self.view.bounds))
        
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        self.present(UndoOverlayController(presentationData: presentationData, content: .universal(
            animation: "GiftUpgraded",
            scale: 0.066,
            colors: [:],
            title: presentationData.strings.Gift_Upgrade_Succeed_Title,
            text: presentationData.strings.Gift_Upgrade_Succeed_Text,
            customUndoText: nil,
            timeout: 4.0
        ), elevatedLayout: false, position: .bottom, action: { _ in return true }), in: .current)
    }
    
    public func dismissAnimated() {
        self.dismissAllTooltips()

        let sheetTag = SheetComponent<ViewControllerComponentContainer.Environment>.View.Tag()
        if let pagerView = self.node.hostView.componentView as? GiftPagerComponent.View, let view = pagerView.centeredItemView?.findTaggedView(tag: sheetTag) as? SheetComponent<ViewControllerComponentContainer.Environment>.View {
            view.dismissAnimated()
        } else if let view = self.node.hostView.findTaggedView(tag: sheetTag) as? SheetComponent<ViewControllerComponentContainer.Environment>.View {
            view.dismissAnimated()
        }
        
        self.dismissBalanceOverlay()
    }
    
    fileprivate func dismissBalanceOverlay() {
        if let view = self.balanceOverlay.view, view.superview != nil {
            view.layer.animateScale(from: 1.0, to: 0.8, duration: 0.4, removeOnCompletion: false)
            view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        }
    }
        
    fileprivate func dismissAllTooltips() {
        self.window?.forEachController({ controller in
            if let controller = controller as? TooltipScreen {
                controller.dismiss(inPlace: false)
            }
            if let controller = controller as? UndoOverlayController {
                controller.dismiss()
            }
        })
        self.forEachController({ controller in
            if let controller = controller as? TooltipScreen {
                controller.dismiss(inPlace: false)
            }
            if let controller = controller as? UndoOverlayController {
                controller.dismiss()
            }
            return true
        })
    }
        
    public override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        
        if self.showBalance {
            let context = self.context
            let insets = layout.insets(options: .statusBar)
            // A Fragment lot shows the Grams balance: the built-in wallet plus the Gram earnings available to withdraw.
            var isOnchainSale = false
            if case let .unique(uniqueGift) = self.subject.arguments?.gift, uniqueGift.flags.contains(.isOnchainSale) {
                isOnchainSale = true
            }
            let walletBalance: Signal<Int64, NoError>? = isOnchainSale ? giftGramsBalance(context: context) : nil
            let balanceSize = self.balanceOverlay.update(
                transition: .immediate,
                component: AnyComponent(
                    StarsBalanceOverlayComponent(
                        context: context,
                        peerId: context.account.peerId,
                        theme: context.sharedContext.currentPresentationData.with { $0 }.theme,
                        currency: self.balanceCurrency,
                        tonBalance: walletBalance,
                        action: { [weak self] in
                            guard let self, let starsContext = context.starsContext, let navigationController = self.navigationController as? NavigationController else {
                                return
                            }
                            if isOnchainSale {
                                navigationController.pushViewController(context.sharedContext.makeWalletScreen(context: context))
                                self.dismissAnimated()
                                return
                            }
                            switch self.balanceCurrency {
                            case .stars:
                                let _ = (context.engine.payments.starsTopUpOptions()
                                |> take(1)
                                |> deliverOnMainQueue).startStandalone(next: { options in
                                    let controller = context.sharedContext.makeStarsPurchaseScreen(
                                        context: context,
                                        starsContext: starsContext,
                                        options: options,
                                        purpose: .generic,
                                        targetPeerId: nil,
                                        customTheme: nil,
                                        completion: { _ in }
                                    )
                                    navigationController.pushViewController(controller)
                                })
                            case .ton:
                                var fragmentUrl = "https://fragment.com/ads/topup"
                                if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["ton_topup_url"] as? String {
                                    fragmentUrl = value
                                }
                                context.sharedContext.applicationBindings.openUrl(fragmentUrl)
                            }
                            self.dismissAnimated()
                        }
                    )
                ),
                environment: {},
                containerSize: layout.size
            )
            if let view = self.balanceOverlay.view {
                if view.superview == nil {
                    self.view.addSubview(view)
                    
                    view.layer.animatePosition(from: CGPoint(x: 0.0, y: -64.0), to: .zero, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
                    view.layer.animateSpring(from: 0.8 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, initialVelocity: 0.0, removeOnCompletion: true, additive: false, completion: nil)
                    view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                }
                view.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((layout.size.width - balanceSize.width) / 2.0), y: insets.top + 5.0), size: balanceSize)
            }
        } else if let view = self.balanceOverlay.view, view.superview != nil {
            view.alpha = 0.0
            view.layer.animateScale(from: 1.0, to: 0.8, duration: 0.4)
            view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, completion: { _ in
                view.removeFromSuperview()
                view.alpha = 1.0
            })
        }
    }
}

func formatPercentage(_ value: Float) -> String {
    return String(format: "%0.1f", value).replacingOccurrences(of: ".0", with: "").replacingOccurrences(of: ",0", with: "") + "%"
}

final class HeaderContentComponent: Component {
    let attributedText: NSAttributedString
    
    init(
        attributedText: NSAttributedString
    ) {
        self.attributedText = attributedText
    }

    static func ==(lhs: HeaderContentComponent, rhs: HeaderContentComponent) -> Bool {
        if lhs.attributedText != rhs.attributedText {
            return false
        }
        return true
    }

    final class View: UIView {
        private var component: HeaderContentComponent?
        
        private let backgroundView: BlurredBackgroundView
        private let title = ComponentView<Empty>()
                
        override init(frame: CGRect) {
            self.backgroundView = BlurredBackgroundView(color: UIColor.black.withAlphaComponent(0.2))
            
            super.init(frame: frame)
            
            self.addSubview(self.backgroundView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: HeaderContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
                        
            let padding: CGFloat = 10.0
            
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    MultilineTextComponent(
                        text: .plain(component.attributedText),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 2
                    )
                ),
                environment: {},
                containerSize: CGSize(width: availableSize.width - padding * 4.0, height: availableSize.height)
            )
            
            let size = CGSize(width: titleSize.width + padding * 2.0, height: titleSize.height + 4.0)
                        
            let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - titleSize.width) / 2.0), y: floorToScreenPixels((size.height - titleSize.height) / 2.0) - UIScreenPixel), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: titleFrame)
            }
            
            self.backgroundView.update(size: size, cornerRadius: 9.5, transition: transition.containedViewLayoutTransition)
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: .zero, size: size))
                        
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

final class ButtonContentComponent: Component {
    let context: AccountContext
    let text: String
    let color: UIColor
    
    init(
        context: AccountContext,
        text: String,
        color: UIColor
    ) {
        self.context = context
        self.text = text
        self.color = color
    }

    static func ==(lhs: ButtonContentComponent, rhs: ButtonContentComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.color != rhs.color {
            return false
        }
        return true
    }

    final class View: UIView {
        private var component: ButtonContentComponent?
        private weak var componentState: EmptyComponentState?
        
        private let backgroundLayer = SimpleLayer()
        private let title = ComponentView<Empty>()
                
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.layer.addSublayer(self.backgroundLayer)
            self.backgroundLayer.masksToBounds = true
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: ButtonContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.componentState = state
                        
            let attributedText = NSAttributedString(string: component.text, font: Font.regular(11.0), textColor: component.color)
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    MultilineTextWithEntitiesComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        placeholderColor: .white,
                        text: .plain(attributedText)
                    )
                ),
                environment: {},
                containerSize: availableSize
            )
            
            let padding: CGFloat = 6.0
            let size = CGSize(width: titleSize.width + padding * 2.0, height: 18.0)
                        
            let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - titleSize.width) / 2.0), y: floorToScreenPixels((size.height - titleSize.height) / 2.0)), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: titleFrame)
            }
            
            let backgroundColor = component.color.withAlphaComponent(0.1)
            self.backgroundLayer.backgroundColor = backgroundColor.cgColor
            transition.setFrame(layer: self.backgroundLayer, frame: CGRect(origin: .zero, size: size))
            self.backgroundLayer.cornerRadius = size.height / 2.0
                        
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

private final class GiftViewContextReferenceContentSource: ContextReferenceContentSource {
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

private final class HeaderButtonComponent: Component {
    let title: String
    let buttonColor: UIColor
    let iconName: String
    let isLocked: Bool
    let action: () -> Void
    
    public init(
        title: String,
        buttonColor: UIColor,
        iconName: String,
        isLocked: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.buttonColor = buttonColor
        self.iconName = iconName
        self.isLocked = isLocked
        self.action = action
    }
    
    static func ==(lhs: HeaderButtonComponent, rhs: HeaderButtonComponent) -> Bool {
        if lhs.title != rhs.title {
            return false
        }
        if lhs.buttonColor != rhs.buttonColor {
            return false
        }
        if lhs.iconName != rhs.iconName {
            return false
        }
        if lhs.isLocked != rhs.isLocked {
            return false
        }
        return true
    }
    
    final class View: UIView {
        private var component: HeaderButtonComponent?
        private weak var componentState: EmptyComponentState?
        
        private let backgroundView = GlassBackgroundView()
        private let title = ComponentView<Empty>()
        private let icon = ComponentView<Empty>()
        private let lockIcon = ComponentView<Empty>()
        private let button = HighlightTrackingButton()
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.addSubview(self.backgroundView)
            self.backgroundView.contentView.addSubview(self.button)
            
            self.button.addTarget(self, action: #selector(self.buttonPressed), for: .touchUpInside)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc private func buttonPressed() {
            if let component = self.component {
                component.action()
            }
        }
        
        func update(component: HeaderButtonComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.componentState = state
            
            let bounds = CGRect(origin: .zero, size: availableSize)
            
            self.backgroundView.update(size: bounds.size, cornerRadius: 16.0, isDark: true, tintColor: .init(kind: .custom(style: .default, color: component.buttonColor)), isInteractive: true, transition: transition)
            transition.setFrame(view: self.backgroundView, frame: bounds)
            
            let iconSize = self.icon.update(
                transition: transition,
                component: AnyComponent(
                    BundleIconComponent(
                        name: component.iconName,
                        tintColor: UIColor.white
                    )
                ),
                environment: {},
                containerSize: availableSize
            )
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    iconView.isUserInteractionEnabled = false
                    self.backgroundView.contentView.addSubview(iconView)
                }
                iconView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - iconSize.width) / 2.0), y: floorToScreenPixels(22.0 - iconSize.height * 0.5)), size: iconSize)
            }
            
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: component.title,
                            font: Font.regular(11.0),
                            textColor: UIColor.white,
                            paragraphAlignment: .natural
                        )),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 1
                    )
                ),
                environment: {},
                containerSize: CGSize(width: availableSize.width - 16.0, height: availableSize.height)
            )
            
            var totalTitleWidth = titleSize.width
            var titleOriginX = availableSize.width / 2.0 - totalTitleWidth / 2.0
            if component.isLocked {
                let titleSpacing: CGFloat = 3.0
                
                let lockIconSize = self.lockIcon.update(
                    transition: transition,
                    component: AnyComponent(
                        BundleIconComponent(
                            name: "Chat List/StatusLockIcon",
                            tintColor: .white
                        )
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                totalTitleWidth += lockIconSize.width + titleSpacing
                titleOriginX = availableSize.width / 2.0 - totalTitleWidth / 2.0
                
                if let lockIconView = self.lockIcon.view {
                    if lockIconView.superview == nil {
                        lockIconView.isUserInteractionEnabled = false
                        self.backgroundView.contentView.addSubview(lockIconView)
                    }
                    lockIconView.frame = CGRect(origin: CGPoint(x: titleOriginX, y: floorToScreenPixels(42.0 - lockIconSize.height * 0.5)), size: lockIconSize)
                }
                titleOriginX += lockIconSize.width + titleSpacing
            }
            
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    titleView.isUserInteractionEnabled = false
                    self.backgroundView.contentView.addSubview(titleView)
                }
                titleView.frame = CGRect(origin: CGPoint(x: titleOriginX, y: floorToScreenPixels(42.0 - titleSize.height * 0.5)), size: titleSize)
            }
            
            self.button.frame = bounds
        
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

struct GiftViewConfiguration {
    public static var defaultValue: GiftViewConfiguration {
        return GiftViewConfiguration(explorerUrl: "https://tonviewer.com", craftMintedFirstSource: false)
    }
    
    public let explorerUrl: String
    public let craftMintedFirstSource: Bool
    
    fileprivate init(explorerUrl: String, craftMintedFirstSource: Bool) {
        self.explorerUrl = explorerUrl
        self.craftMintedFirstSource = craftMintedFirstSource
    }
    
    public static func with(appConfiguration: AppConfiguration) -> GiftViewConfiguration {
        guard let data = appConfiguration.data else {
            return .defaultValue
        }
        return GiftViewConfiguration(
            explorerUrl: (data["ton_blockchain_explorer_url"] as? String) ?? GiftViewConfiguration.defaultValue.explorerUrl,
            craftMintedFirstSource: (data["stargifts_craft_minted_first_source"] as? Bool) ?? false
        )
    }
}

private extension StarGiftReference {
    var stringValue: String {
        switch self {
        case let .message(messageId):
            return "m_\(messageId.id)"
        case let .peer(peerId, id):
            return "p_\(peerId.toInt64())_\(id)"
        case let .slug(slug):
            return "s_\(slug)"
        }
    }
}

/// Whether the unique gift is held in the user's own wallet: its on-chain owner address is the wallet's address, or it
/// is an on-chain gift (`onchain_sale`) shown on the user's own profile. The flag covers an owner the server gives as
/// a TON DNS name (`name.ton`), which cannot be compared with the wallet's address.
public func isUniqueGiftOwnedByMyWallet(context: AccountContext, gift: StarGift.UniqueGift) -> Bool {
    guard case let .address(address) = gift.owner, let walletAddress = context.walletContext?.stateValue.walletAddress else {
        return false
    }
    if WalletContext.isSelfTransfer(recipient: address, walletAddress: walletAddress) {
        return true
    }
    return gift.flags.contains(.isOnchainSale) && gift.hostPeerId == context.account.peerId
}

/// The seller's name for "X is selling this gift": the owner's, when the owner is a known peer or the server gave a
/// name; empty for a gift owned by an address, which has none.
private func uniqueGiftSellerName(_ gift: StarGift.UniqueGift, peerMap: [EnginePeer.Id: EnginePeer]) -> String {
    switch gift.owner {
    case let .peerId(peerId):
        return peerMap[peerId]?.compactDisplayTitle ?? ""
    case let .name(name):
        return name
    default:
        return ""
    }
}

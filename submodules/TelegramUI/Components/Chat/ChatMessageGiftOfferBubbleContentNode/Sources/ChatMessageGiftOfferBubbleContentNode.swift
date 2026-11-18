import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import AccountContext
import TelegramPresentationData
import TelegramUIPreferences
import TextFormat
import LocalizedPeerData
import UrlEscaping
import TelegramStringFormatting
import WallpaperBackgroundNode
import ReactionSelectionNode
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import ChatControllerInteraction
import ShimmerEffect
import Markdown
import ChatMessageBubbleContentNode
import ChatMessageItemCommon
import TextNodeWithEntities
import GiftItemComponent
import TextLoadingEffect

private func attributedServiceMessageString(theme: ChatPresentationThemeData, strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder, dateTimeFormat: PresentationDateTimeFormat, message: EngineMessage, accountPeerId: EnginePeer.Id) -> NSAttributedString? {
    return universalServiceMessageString(presentationData: (theme.theme, theme.wallpaper), strings: strings, nameDisplayOrder: nameDisplayOrder, dateTimeFormat: dateTimeFormat, message: message, accountPeerId: accountPeerId, forChatList: false, forForumOverview: false, forAdditionalServiceMessage: true)
}

public class ChatMessageGiftOfferBubbleContentNode: ChatMessageBubbleContentNode {
    private var mediaBackgroundContent: WallpaperBubbleBackgroundNode?
    private let titleNode: TextNode
    private let subtitleNode: TextNodeWithEntities
    private let giftIcon = ComponentView<Empty>()
    
    private let buttonNode: HighlightTrackingButtonNode
    private let buttonStarsNode: PremiumStarsNode
    private let buttonTitleNode: TextNode
    /// The shimmer over the button while the card's action is being prepared (an on-chain offer's withdrawal), the
    /// one inline keyboard buttons show while they load.
    private var buttonLoadingEffectView: TextLoadingEffectView?
    
    /// The outcome of an on-chain offer (accepted, declined, withdrawn, expired): service lines under the card, drawn
    /// as the line above a gift's card is. The offer is one message that changes state, so no service message
    /// follows it. The owner's accepted offer has two: "you accepted the offer" and what the gift sold for.
    private let outcomeLines: [OfferOutcomeLine] = [OfferOutcomeLine(), OfferOutcomeLine()]
        
    private var absoluteRect: (CGRect, CGSize)?
    
    private var isPlaying: Bool = false
    
    /// An active on-chain offer counts down to its expiry once a second; the status is laid out again on each tick.
    private var countdownTimer: SwiftSignalKit.Timer?
    private var countdownExpiresAt: Int32?
    private var countdownTextColor: UIColor?
    
    override public var disablesClipping: Bool {
        return true
    }
    
    override public var visibility: ListViewItemNodeVisibility {
        didSet {
            let wasVisible = oldValue != .none
            let isVisible = self.visibility != .none
            
            if wasVisible != isVisible {
                self.visibilityStatus = isVisible
                
                switch self.visibility {
                case .none:
                    self.subtitleNode.visibilityRect = nil
                case let .visible(_, subRect):
                    var subRect = subRect
                    subRect.origin.x = 0.0
                    subRect.size.width = 10000.0
                    self.subtitleNode.visibilityRect = subRect
                }
            }
        }
    }
    
    private var visibilityStatus: Bool? {
        didSet {
            if self.visibilityStatus != oldValue {
                self.updateVisibility()
            }
        }
    }
    
    private var fetchDisposable: Disposable?
    private var setupTimestamp: Double?
    
    private var cachedTonImage: (UIImage, UIColor)?
    
    required public init() {
        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.displaysAsynchronously = false
        
        self.subtitleNode = TextNodeWithEntities()
        self.subtitleNode.textNode.isUserInteractionEnabled = false
        self.subtitleNode.textNode.displaysAsynchronously = false
        
        self.buttonNode = HighlightTrackingButtonNode()
        self.buttonNode.clipsToBounds = true
        self.buttonNode.cornerRadius = 17.0
        self.buttonNode.isHidden = true
        
        self.buttonStarsNode = PremiumStarsNode()
        self.buttonStarsNode.isUserInteractionEnabled = false
        
        self.buttonTitleNode = TextNode()
        self.buttonTitleNode.isUserInteractionEnabled = false
        self.buttonTitleNode.displaysAsynchronously = false
        
        super.init()
        
        self.addSubnode(self.titleNode)
        self.addSubnode(self.subtitleNode.textNode)
        for outcomeLine in self.outcomeLines {
            self.addSubnode(outcomeLine.labelNode)
        }
        self.addSubnode(self.buttonNode)
        self.buttonNode.addSubnode(self.buttonStarsNode)
        self.buttonNode.addSubnode(self.buttonTitleNode)
        
        self.buttonNode.highligthedChanged = { [weak self] highlighted in
            if let self {
                // While its action is being prepared the button shimmers and does not react to touches.
                if let item = self.item, item.controllerInteraction.onchainOfferMessageIdsInProgress.contains(item.message.id) {
                    self.buttonNode.layer.removeAnimation(forKey: "opacity")
                    self.buttonNode.alpha = 1.0
                    return
                }
                if highlighted {
                    self.buttonNode.layer.removeAnimation(forKey: "opacity")
                    self.buttonNode.alpha = 0.4
                } else {
                    self.buttonNode.alpha = 1.0
                    self.buttonNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                }
            }
        }
        self.buttonNode.addTarget(self, action: #selector(self.buttonPressed), forControlEvents: .touchUpInside)
    }
    
    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.fetchDisposable?.dispose()
        self.countdownTimer?.invalidate()
    }
    
    @objc private func buttonPressed() {
        guard let item = self.item else {
            return
        }
        if item.controllerInteraction.onchainOfferMessageIdsInProgress.contains(item.message.id) {
            return
        }
        let _ = item.controllerInteraction.openMessage(item.message, OpenMessageParams(mode: .default))
    }
    
    private static func countdownString(_ value: Int32) -> String {
        let value = max(0, value)
        return String(format: "%02d:%02d:%02d", Int(value / 3600), Int((value % 3600) / 60), Int(value % 60))
    }
    
    private static func countdownStatusString(strings: PresentationStrings, delta: Int32, textColor: UIColor) -> NSAttributedString {
        let string = NSMutableAttributedString()
        string.append(NSAttributedString(string: strings.Notification_StarGiftOnchainOffer_Status_Expires + "\n", font: Font.regular(13.0), textColor: textColor))
        string.append(NSAttributedString(string: ChatMessageGiftOfferBubbleContentNode.countdownString(delta), font: Font.with(size: 13.0, weight: .semibold, traits: .monospacedNumbers), textColor: textColor))
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        string.addAttribute(.paragraphStyle, value: paragraphStyle, range: NSRange(location: 0, length: string.length))
        return string
    }
    
    private func updateCountdown() {
        guard let item = self.item, let expiresAt = self.countdownExpiresAt, let textColor = self.countdownTextColor else {
            return
        }
        let currentTimestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        let delta = expiresAt - currentTimestamp
        if delta <= 0 {
            self.countdownTimer?.invalidate()
            self.countdownTimer = nil
            self.countdownExpiresAt = nil
            // Lay the card out again: the offer has run out locally, its final state comes with the card's update.
            item.controllerInteraction.requestMessageUpdate(item.message.id, false, nil)
            return
        }
        let previousFrame = self.titleNode.frame
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: ChatMessageGiftOfferBubbleContentNode.countdownStatusString(strings: item.presentationData.strings, delta: delta, textColor: textColor), backgroundColor: nil, maximumNumberOfLines: 0, truncationType: .end, constrainedSize: CGSize(width: max(previousFrame.width, 200.0), height: CGFloat.greatestFiniteMagnitude), alignment: .center, cutout: nil, insets: UIEdgeInsets()))
        let _ = titleApply()
        self.titleNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(previousFrame.midX - titleLayout.size.width / 2.0), y: previousFrame.minY), size: titleLayout.size)
    }
        
    override public func asyncLayoutContent() -> (_ item: ChatMessageBubbleContentItem, _ layoutConstants: ChatMessageItemLayoutConstants, _ preparePosition: ChatMessageBubblePreparePosition, _ messageSelection: Bool?, _ constrainedSize: CGSize, _ avatarInset: CGFloat) -> (ChatMessageBubbleContentProperties, unboundSize: CGSize?, maxWidth: CGFloat, layout: (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeSubtitleLayout = TextNodeWithEntities.asyncLayout(self.subtitleNode)
        let makeButtonTitleLayout = TextNode.asyncLayout(self.buttonTitleNode)
        let makeOutcomeLabelLayouts = self.outcomeLines.map { TextNode.asyncLayout($0.labelNode) }
        let cachedOutcomeMaskImages = self.outcomeLines.map { $0.cachedMaskImage }
                            
        return { [weak self] item, layoutConstants, _, _, _, _ in
            let contentProperties = ChatMessageBubbleContentProperties(hidesSimpleAuthorHeader: true, headerSpacing: 0.0, hidesBackground: .always, forceFullCorners: false, forceAlignment: .center)
                        
            return (contentProperties, nil, CGFloat.greatestFiniteMagnitude, { [weak self] constrainedSize, position in
                var giftSize = CGSize(width: 260.0, height: 240.0)
                var uniqueGift: StarGift.UniqueGift?
                
                let incoming: Bool
                if item.message.id.peerId == item.context.account.peerId && item.message.forwardInfo == nil {
                    incoming = true
                } else {
                    incoming = item.message.effectivelyIncoming(item.context.account.peerId)
                }
                
                let textColor = serviceMessageColorComponents(theme: item.presentationData.theme.theme, wallpaper: item.presentationData.theme.wallpaper).primaryText
                let currentTimestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
                
                let text: String
                var additionalText: String = ""
                var countdownExpiresAt: Int32?
                var buttonTitle: String?
                var isSold = false
                var isOnchainOffer = false
                var outcomeTexts: [String] = []
                
                var hasActionButtons = false
                if let action = item.message.media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction, case let .starGiftPurchaseOffer(gift, amount, expireDate, isAccepted, isDeclined) = action.action {
                    let priceString: String
                    switch amount.currency {
                    case .stars:
                        priceString = item.presentationData.strings.Notification_StarGiftOffer_Offer_Stars(Int32(clamping: amount.amount.value))
                    case .ton:
                        priceString = formatTonAmountText(amount.amount.value, dateTimeFormat: item.presentationData.dateTimeFormat, formatString: item.presentationData.strings.Currency_Grams)
                    }
                    
                    let peerName = item.message.peers[item.message.id.peerId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                    let giftTitle: String
                    if case let .unique(gift) = gift {
                        giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: item.presentationData.dateTimeFormat))"
                        uniqueGift = gift
                    } else {
                        giftTitle = ""
                    }
                    
                    if incoming {
                        text = item.presentationData.strings.Notification_StarGiftOffer_Offer(peerName, priceString, giftTitle).string
                    } else {
                        text = item.presentationData.strings.Notification_StarGiftOffer_OfferYou(peerName, priceString, giftTitle).string
                    }
                    
                    if isAccepted {
                        additionalText = item.presentationData.strings.Notification_StarGiftOffer_Status_Accepted
                    } else if isDeclined {
                        additionalText = item.presentationData.strings.Notification_StarGiftOffer_Status_Rejected
                    } else if expireDate > currentTimestamp {
                        func textForTimeout(_ value: Int32) -> String {
                            if value < 3600 {
                                let minutes = value / 60
                                return item.presentationData.strings.Notification_StarGiftOffer_Expiration_Minutes(minutes)
                            } else {
                                let hours = value / 3600
                                let minutes = (value % 3600) / 60
                                return item.presentationData.strings.Notification_StarGiftOffer_Expiration_Hours(hours) + item.presentationData.strings.Notification_StarGiftOffer_Expiration_Delimiter + item.presentationData.strings.Notification_StarGiftOffer_Expiration_Minutes(minutes)
                            }
                        }
                        let delta = expireDate - currentTimestamp
                        additionalText = item.presentationData.strings.Notification_StarGiftOffer_Status_Expires(textForTimeout(delta)).string

                        if incoming {
                            hasActionButtons = true
                        }
                    } else {
                        additionalText = item.presentationData.strings.Notification_StarGiftOffer_Status_Expired
                    }
                } else if let action = item.message.media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction, case let .starGiftOnchainOffer(offer) = action.action {
                    isOnchainOffer = true
                    giftSize.width = 220.0
                    let strings = item.presentationData.strings
                    let dateTimeFormat = item.presentationData.dateTimeFormat
                    let priceString = formatTonAmountText(offer.amount, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                    let giftTitle: String
                    if case let .unique(gift) = offer.gift {
                        giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                        uniqueGift = gift
                    } else {
                        giftTitle = ""
                    }
                    let isBuyer = offer.flags.contains(.buyer)
                    if isBuyer {
                        text = strings.Notification_StarGiftOnchainOffer_OfferYou(priceString, giftTitle).string
                    } else {
                        let tonUsdRate = StarsSubscriptionConfiguration.with(appConfiguration: item.context.currentAppConfiguration.with { $0 }).tonUsdRate
                        if tonUsdRate > 0.0 {
                            let usdString = formatTonUsdValue(offer.amount, rate: tonUsdRate, maxDecimalPositions: 0, dateTimeFormat: dateTimeFormat)
                            text = strings.Notification_StarGiftOnchainOffer_Offer(priceString, usdString, giftTitle).string
                        } else {
                            text = strings.Notification_StarGiftOnchainOffer_OfferNoValue(priceString, giftTitle).string
                        }
                    }
                    
                    // The amount and the gift's name stay whole when the line under the card wraps.
                    let outcomePriceString = priceString.replacingOccurrences(of: " ", with: "\u{00a0}")
                    let outcomeGiftTitle = giftTitle.replacingOccurrences(of: " ", with: "\u{00a0}")
                    if offer.flags.contains(.accepted) {
                        // Accepted, as declined, is told by the line under the card only.
                        if isBuyer {
                            outcomeTexts = [strings.Notification_StarGiftOnchainOffer_Outcome_AcceptedYou(outcomePriceString, outcomeGiftTitle).string]
                        } else {
                            isSold = true
                            outcomeTexts = [
                                strings.Notification_StarGiftOnchainOffer_Outcome_Accepted,
                                strings.Notification_StarGiftOnchainOffer_Outcome_Sold(outcomeGiftTitle, outcomePriceString).string
                            ]
                        }
                    } else if offer.flags.contains(.settled) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Settling
                        isSold = !isBuyer
                    } else if offer.flags.contains(.declined) {
                        // Declined is told by the line under the card only.
                        if isBuyer {
                            outcomeTexts = [strings.Notification_StarGiftOnchainOffer_Outcome_DeclinedYou(outcomePriceString, outcomeGiftTitle).string]
                        } else {
                            outcomeTexts = [strings.Notification_StarGiftOnchainOffer_Outcome_Declined]
                        }
                    } else if offer.flags.contains(.cancelled) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Withdrawn
                        if isBuyer {
                            outcomeTexts = [strings.Notification_StarGiftOnchainOffer_Outcome_WithdrawnYou(outcomePriceString, outcomeGiftTitle).string]
                        } else {
                            outcomeTexts = [strings.Notification_StarGiftOnchainOffer_Outcome_Withdrawn(outcomePriceString, outcomeGiftTitle).string]
                        }
                    } else if offer.flags.contains(.expired) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Expired
                        if isBuyer {
                            outcomeTexts = [strings.Notification_StarGiftOnchainOffer_Outcome_ExpiredYou(outcomePriceString, outcomeGiftTitle).string]
                        } else {
                            outcomeTexts = [strings.Notification_StarGiftOnchainOffer_Outcome_Expired(outcomePriceString, outcomeGiftTitle).string]
                        }
                    } else if offer.flags.contains(.cancelling) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Cancelling
                    } else if offer.expiresAt > currentTimestamp {
                        countdownExpiresAt = offer.expiresAt
                        buttonTitle = isBuyer ? strings.Notification_StarGiftOnchainOffer_Withdraw : strings.Notification_StarGiftOnchainOffer_Review
                    } else {
                        // Past `expires_at` the backend still has to confirm the expiry and the refund on-chain.
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Expired
                    }
                } else {
                    text = ""
                }
                
                let titleAttributedString: NSAttributedString
                if let countdownExpiresAt {
                    titleAttributedString = ChatMessageGiftOfferBubbleContentNode.countdownStatusString(strings: item.presentationData.strings, delta: countdownExpiresAt - currentTimestamp, textColor: textColor)
                } else {
                    titleAttributedString = NSAttributedString(string: additionalText, font: Font.regular(13.0), textColor: textColor, paragraphAlignment: .center)
                }
              
                let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: titleAttributedString, backgroundColor: nil, maximumNumberOfLines: 0, truncationType: .end, constrainedSize: CGSize(width: giftSize.width - 32.0, height: CGFloat.greatestFiniteMagnitude), alignment: .center, cutout: nil, insets: UIEdgeInsets()))
                
                let attributedText = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
                    body: MarkdownAttributeSet(font: Font.regular(13.0), textColor: textColor),
                    bold: MarkdownAttributeSet(font: Font.semibold(13.0), textColor: textColor),
                    link: MarkdownAttributeSet(font: Font.regular(13.0), textColor: textColor),
                    linkAttribute: { url in
                        return ("URL", url)
                    }
                ), textAlignment: .center)
                
                let textConstrainedSize = CGSize(width: giftSize.width - 32.0, height: CGFloat.greatestFiniteMagnitude)
                let (subtitleLayout, subtitleApply) = makeSubtitleLayout(TextNodeLayoutArguments(attributedString: attributedText, backgroundColor: nil, maximumNumberOfLines: 0, truncationType: .end, constrainedSize: textConstrainedSize, alignment: .center, cutout: nil, insets: UIEdgeInsets()))
                
                let (buttonTitleLayout, buttonTitleApply) = makeButtonTitleLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: buttonTitle ?? "", font: Font.semibold(15.0), textColor: textColor, paragraphAlignment: .center), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: giftSize.width - 32.0, height: CGFloat.greatestFiniteMagnitude), alignment: .center, cutout: nil, insets: UIEdgeInsets()))
                let buttonSize = CGSize(width: buttonTitleLayout.size.width + 38.0, height: 34.0)
                
                if isOnchainOffer {
                    // Offer text, then the status (separated by a blank line's height), then the action button.
                    var height: CGFloat = 126.0 + subtitleLayout.size.height
                    if titleLayout.size.height > 0.0 && !(additionalText.isEmpty && countdownExpiresAt == nil) {
                        height += 14.0 + titleLayout.size.height
                    }
                    if buttonTitle != nil {
                        height += 12.0 + buttonSize.height
                    }
                    height += 16.0
                    giftSize.height = height
                } else {
                    giftSize.height = titleLayout.size.height + subtitleLayout.size.height + 162.0
                }
                
                let outcomeMarkdownAttributes = MarkdownAttributes(
                    body: MarkdownAttributeSet(font: Font.regular(13.0), textColor: textColor),
                    bold: MarkdownAttributeSet(font: Font.semibold(13.0), textColor: textColor),
                    link: MarkdownAttributeSet(font: Font.regular(13.0), textColor: textColor),
                    linkAttribute: { _ in
                        return nil
                    }
                )
                let outcomeMaxWidth = min(270.0, constrainedSize.width - 32.0)
                var outcomeLayouts: [OfferOutcomeLineLayout?] = []
                for index in 0 ..< makeOutcomeLabelLayouts.count {
                    if index < outcomeTexts.count {
                        outcomeLayouts.append(layoutOfferOutcomeLine(
                            text: parseMarkdownIntoAttributedString(outcomeTexts[index], attributes: outcomeMarkdownAttributes, textAlignment: .center),
                            maxWidth: outcomeMaxWidth,
                            makeLayout: makeOutcomeLabelLayouts[index],
                            cachedMaskImage: cachedOutcomeMaskImages[index]
                        ))
                    } else {
                        outcomeLayouts.append(nil)
                    }
                }
                
                var backgroundSize = CGSize(width: giftSize.width, height: giftSize.height + 4.0)
                for case let outcomeLayout? in outcomeLayouts {
                    // A gap, the line's plate (3pt taller than the text on each side), and the space under it.
                    backgroundSize.height += outcomeLayout.layout.size.height + offerOutcomeLineSpacing
                }
                
                return (backgroundSize.width, { [weak self] boundingWidth in
                    return (backgroundSize, { [weak self] animation, synchronousLoads, info in
                        if let strongSelf = self {
                            strongSelf.item = item
                                                              
                            let imageFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((boundingWidth - giftSize.width) / 2.0), y: 0.0), size: giftSize)
                            let mediaBackgroundFrame = imageFrame.insetBy(dx: -2.0, dy: -2.0)
                                                    
                            strongSelf.updateVisibility()
                            
                            let _ = titleApply()
                            let _ = subtitleApply(TextNodeWithEntities.Arguments(
                                context: item.context,
                                cache: item.controllerInteraction.presentationContext.animationCache,
                                renderer: item.controllerInteraction.presentationContext.animationRenderer,
                                placeholderColor: item.presentationData.theme.theme.chat.message.freeform.withWallpaper.reactionInactiveBackground,
                                attemptSynchronous: synchronousLoads
                            ))
                            let _ = buttonTitleApply()
                            
                            var outcomeOriginY = mediaBackgroundFrame.maxY + 11.0
                            for index in 0 ..< strongSelf.outcomeLines.count {
                                let outcomeLayout = outcomeLayouts[index]
                                applyOfferOutcomeLine(strongSelf.outcomeLines[index], layout: outcomeLayout, parent: strongSelf, item: item, boundingWidth: boundingWidth, originY: outcomeOriginY, animation: animation)
                                if let outcomeLayout {
                                    outcomeOriginY += outcomeLayout.layout.size.height + offerOutcomeLineSpacing
                                }
                            }
                                                        
                            let textFrame = CGRect(origin: CGPoint(x: mediaBackgroundFrame.minX + floorToScreenPixels((mediaBackgroundFrame.width - subtitleLayout.size.width) / 2.0), y: mediaBackgroundFrame.minY + 126.0), size: subtitleLayout.size)
                            strongSelf.subtitleNode.textNode.frame = textFrame
                            
                            let titleFrame = CGRect(origin: CGPoint(x: mediaBackgroundFrame.minX + floorToScreenPixels((mediaBackgroundFrame.width - titleLayout.size.width) / 2.0) , y: textFrame.maxY + (isOnchainOffer ? 14.0 : 23.0)), size: titleLayout.size)
                            strongSelf.titleNode.frame = titleFrame
                            
                            strongSelf.countdownExpiresAt = countdownExpiresAt
                            strongSelf.countdownTextColor = textColor
                            if countdownExpiresAt != nil {
                                if strongSelf.countdownTimer == nil {
                                    let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: { [weak strongSelf] in
                                        strongSelf?.updateCountdown()
                                    }, queue: Queue.mainQueue())
                                    strongSelf.countdownTimer = timer
                                    timer.start()
                                }
                            } else if let countdownTimer = strongSelf.countdownTimer {
                                strongSelf.countdownTimer = nil
                                countdownTimer.invalidate()
                            }
                            
                            let overlayColor = item.presentationData.theme.theme.overallDarkAppearance ? UIColor(rgb: 0xffffff, alpha: 0.12) : UIColor(rgb: 0x000000, alpha: 0.12)
                            strongSelf.buttonNode.isHidden = buttonTitle == nil
                            strongSelf.buttonNode.backgroundColor = overlayColor
                            let buttonFrame = CGRect(origin: CGPoint(x: mediaBackgroundFrame.minX + floorToScreenPixels((mediaBackgroundFrame.width - buttonSize.width) / 2.0), y: titleFrame.maxY + 12.0), size: buttonSize)
                            animation.animator.updateFrame(layer: strongSelf.buttonNode.layer, frame: buttonFrame, completion: nil)
                            strongSelf.buttonStarsNode.frame = CGRect(origin: .zero, size: buttonSize)
                            strongSelf.buttonTitleNode.frame = CGRect(origin: CGPoint(x: 19.0, y: 8.0), size: buttonTitleLayout.size)
                            
                            let buttonInProgress = buttonTitle != nil && item.controllerInteraction.onchainOfferMessageIdsInProgress.contains(item.message.id)
                            if buttonInProgress {
                                let loadingEffectView: TextLoadingEffectView
                                if let current = strongSelf.buttonLoadingEffectView {
                                    loadingEffectView = current
                                } else {
                                    loadingEffectView = TextLoadingEffectView(frame: CGRect())
                                    loadingEffectView.isUserInteractionEnabled = false
                                    strongSelf.buttonLoadingEffectView = loadingEffectView
                                    strongSelf.buttonNode.view.insertSubview(loadingEffectView, at: 0)
                                }
                                let loadingRect = CGRect(origin: .zero, size: buttonSize)
                                loadingEffectView.frame = loadingRect
                                loadingEffectView.update(color: UIColor(white: 1.0, alpha: 1.0), rect: loadingRect, path: UIBezierPath(roundedRect: loadingRect, cornerRadius: buttonSize.height / 2.0).cgPath)
                            } else if let loadingEffectView = strongSelf.buttonLoadingEffectView {
                                strongSelf.buttonLoadingEffectView = nil
                                loadingEffectView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak loadingEffectView] _ in
                                    loadingEffectView?.removeFromSuperview()
                                })
                            }
                            
                            if strongSelf.mediaBackgroundContent == nil, let backgroundContent = item.controllerInteraction.presentationContext.backgroundNode?.makeBubbleBackground(for: .free) {
                                backgroundContent.clipsToBounds = true
                                backgroundContent.cornerRadius = 24.0
                                
                                strongSelf.mediaBackgroundContent = backgroundContent
                                strongSelf.insertSubnode(backgroundContent, at: 0)
                            }
                            
                            if let backgroundContent = strongSelf.mediaBackgroundContent {
                                animation.animator.updateFrame(layer: backgroundContent.layer, frame: mediaBackgroundFrame, completion: nil)
                                backgroundContent.clipsToBounds = true
                                
                                if hasActionButtons {
                                    backgroundContent.cornerRadius = 0.0
                                    if backgroundContent.view.mask == nil {
                                        backgroundContent.view.mask = UIImageView(image: generateImage(mediaBackgroundFrame.size, rotatedContext: { size, context in
                                            context.clear(CGRect(origin: .zero, size: size))
                                            context.setFillColor(UIColor.white.cgColor)
                                            
                                            context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.5), cornerWidth: 24.0, cornerHeight: 24.0, transform: nil))
                                            context.addPath(CGPath(roundedRect: CGRect(x: 0, y: size.height * 0.5 - 30.0, width: size.width, height: size.height * 0.5 + 30.0), cornerWidth: 8.0, cornerHeight: 8.0, transform: nil))
                                            context.fillPath()
                                        }))
                                    }
                                } else {
                                    backgroundContent.view.mask = nil
                                    backgroundContent.cornerRadius = 24.0
                                }
                            }
                            
                            if let uniqueGift {
                                var ribbon: GiftItemComponent.Ribbon?
                                if isOnchainOffer {
                                    if isSold {
                                        ribbon = GiftItemComponent.Ribbon(text: item.presentationData.strings.Notification_StarGiftOnchainOffer_Sold, color: .red)
                                    } else {
                                        var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                                        for attribute in uniqueGift.attributes {
                                            if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                                                ribbonColor = .custom(outerColor, innerColor)
                                                break
                                            }
                                        }
                                        ribbon = GiftItemComponent.Ribbon(text: "#\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: item.presentationData.dateTimeFormat))", font: .monospaced, color: ribbonColor)
                                    }
                                }
                                let iconSize = CGSize(width: 94.0, height: 94.0)
                                let _ = strongSelf.giftIcon.update(
                                    transition: .immediate,
                                    component: AnyComponent(GiftItemComponent(
                                        context: item.context,
                                        theme: item.presentationData.theme.theme,
                                        strings: item.presentationData.strings,
                                        peer: nil,
                                        subject: .uniqueGift(gift: uniqueGift, price: nil),
                                        ribbon: ribbon,
                                        mode: .thumbnail
                                    )),
                                    environment: {},
                                    containerSize: iconSize
                                )
                                if let giftIconView = strongSelf.giftIcon.view {
                                    if giftIconView.superview == nil {
                                        strongSelf.view.addSubview(giftIconView)
                                    }
                                    giftIconView.frame = CGRect(origin: CGPoint(x: mediaBackgroundFrame.minX + floorToScreenPixels((mediaBackgroundFrame.width - iconSize.width) / 2.0), y: mediaBackgroundFrame.minY + 17.0), size: iconSize)
                                }
                            }
                            
                            if let (rect, size) = strongSelf.absoluteRect {
                                strongSelf.updateAbsoluteRect(rect, within: size)
                            }
                             
                            switch strongSelf.visibility {
                            case .none:
                                strongSelf.subtitleNode.visibilityRect = nil
                            case let .visible(_, subRect):
                                var subRect = subRect
                                subRect.origin.x = 0.0
                                subRect.size.width = 10000.0
                                strongSelf.subtitleNode.visibilityRect = subRect
                            }
                        }
                    })
                })
            })
        }
    }

    override public func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize) {
        self.absoluteRect = (rect, containerSize)
        
    }

    override public func unreadMessageRangeUpdated() {
        self.updateVisibility()
    }
    
    override public func tapActionAtPoint(_ point: CGPoint, gesture: TapLongTapOrDoubleTapGesture, isEstimating: Bool) -> ChatMessageBubbleContentTapAction {
        if !self.buttonNode.isHidden && self.buttonNode.frame.contains(point) {
            return ChatMessageBubbleContentTapAction(content: .ignore)
        } else if self.mediaBackgroundContent?.frame.contains(point) == true {
            return ChatMessageBubbleContentTapAction(content: .openMessage)
        } else {
            return ChatMessageBubbleContentTapAction(content: .none)
        }
    }
    
    private func updateVisibility() {
    }
}

/// From one outcome line's text to the next one's: 3pt of plate under the text, an 8pt gap, 3pt of plate above.
private let offerOutcomeLineSpacing: CGFloat = 14.0

/// A service line under the offer's card and its plate.
private final class OfferOutcomeLine {
    let labelNode: TextNode
    var backgroundNode: WallpaperBubbleBackgroundNode?
    let backgroundMaskNode: ASImageNode
    var cachedMaskImage: (CGPoint, UIImage, [CGRect])?
    
    init() {
        self.labelNode = TextNode()
        self.labelNode.isUserInteractionEnabled = false
        self.labelNode.displaysAsynchronously = false
        
        self.backgroundMaskNode = ASImageNode()
    }
}

private struct OfferOutcomeLineLayout {
    let layout: TextNodeLayout
    let apply: () -> TextNode
    let rects: [CGRect]
    let maskImage: (CGPoint, UIImage)
    let maskUpdated: Bool
}

private func layoutOfferOutcomeLine(text: NSAttributedString, maxWidth: CGFloat, makeLayout: (TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode), cachedMaskImage: (CGPoint, UIImage, [CGRect])?) -> OfferOutcomeLineLayout? {
    func layoutText(_ width: CGFloat) -> (TextNodeLayout, () -> TextNode) {
        return makeLayout(TextNodeLayoutArguments(attributedString: text, backgroundColor: nil, maximumNumberOfLines: 0, truncationType: .end, constrainedSize: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude), alignment: .center, cutout: nil, insets: UIEdgeInsets()))
    }
    var (layout, apply) = layoutText(maxWidth)
    if layout.numberOfLines > 1 {
        // Lines of even length rather than a full line and a stray word: the narrowest width that keeps the line count.
        let lineCount = layout.numberOfLines
        var lowWidth = floor(maxWidth / CGFloat(lineCount))
        var highWidth = maxWidth
        for _ in 0 ..< 6 {
            if highWidth - lowWidth < 4.0 {
                break
            }
            let width = floor((lowWidth + highWidth) / 2.0)
            let (narrowerLayout, narrowerApply) = layoutText(width)
            if narrowerLayout.numberOfLines <= lineCount {
                highWidth = width
                layout = narrowerLayout
                apply = narrowerApply
            } else {
                lowWidth = width
            }
        }
    }
    
    // The plate: one rounded rect per line, as a service message's.
    var rects = layout.linesRects()
    if rects.count > 1 {
        let sortedIndices = (0 ..< rects.count).sorted(by: { rects[$0].width > rects[$1].width })
        for i in 0 ..< sortedIndices.count {
            let index = sortedIndices[i]
            for j in -1 ... 1 {
                if j != 0 && index + j >= 0 && index + j < sortedIndices.count {
                    if abs(rects[index + j].width - rects[index].width) < 40.0 {
                        rects[index + j].size.width = max(rects[index + j].width, rects[index].width)
                        rects[index].size.width = rects[index + j].size.width
                    }
                }
            }
        }
    }
    for i in 0 ..< rects.count {
        rects[i] = rects[i].insetBy(dx: -7.0, dy: floor((rects[i].height - 22.0) / 2.0))
        rects[i].size.height = 22.0
        rects[i].origin.x = floor((layout.size.width - rects[i].width) / 2.0)
    }
    if let (currentOffset, currentImage, currentRects) = cachedMaskImage, currentRects == rects {
        return OfferOutcomeLineLayout(layout: layout, apply: apply, rects: rects, maskImage: (currentOffset, currentImage), maskUpdated: false)
    } else if let maskImage = LinkHighlightingNode.generateImage(color: .black, inset: 0.0, innerRadius: 11.0, outerRadius: 11.0, rects: rects, useModernPathCalculation: false) {
        return OfferOutcomeLineLayout(layout: layout, apply: apply, rects: rects, maskImage: maskImage, maskUpdated: true)
    } else {
        return nil
    }
}

/// Places the line with its text's top at `originY`, or hides it when the card has no such line.
private func applyOfferOutcomeLine(_ line: OfferOutcomeLine, layout: OfferOutcomeLineLayout?, parent: ASDisplayNode, item: ChatMessageBubbleContentItem, boundingWidth: CGFloat, originY: CGFloat, animation: ListViewItemUpdateAnimation) {
    guard let layout else {
        line.labelNode.isHidden = true
        if let backgroundNode = line.backgroundNode {
            line.backgroundNode = nil
            backgroundNode.removeFromSupernode()
        }
        line.cachedMaskImage = nil
        return
    }
    let _ = layout.apply()
    let labelFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((boundingWidth - layout.layout.size.width) / 2.0), y: originY), size: layout.layout.size)
    line.labelNode.frame = labelFrame
    line.labelNode.isHidden = false
    
    var maskUpdated = layout.maskUpdated
    if line.backgroundNode == nil, let backgroundNode = item.controllerInteraction.presentationContext.backgroundNode?.makeBubbleBackground(for: .free) {
        line.backgroundNode = backgroundNode
        parent.insertSubnode(backgroundNode, at: 0)
        maskUpdated = true
    }
    let (offset, image) = layout.maskImage
    if let backgroundNode = line.backgroundNode {
        if maskUpdated {
            if layout.rects.count == 1 {
                backgroundNode.clipsToBounds = true
                backgroundNode.cornerRadius = layout.rects[0].height / 2.0
                backgroundNode.view.mask = nil
            } else {
                backgroundNode.clipsToBounds = false
                backgroundNode.cornerRadius = 0.0
                backgroundNode.view.mask = line.backgroundMaskNode.view
            }
        }
        let baseFrame = labelFrame.offsetBy(dx: 0.0, dy: -11.0)
        animation.animator.updateFrame(layer: backgroundNode.layer, frame: CGRect(origin: CGPoint(x: baseFrame.minX + offset.x, y: baseFrame.minY + offset.y), size: image.size), completion: nil)
    }
    line.backgroundMaskNode.image = image
    line.backgroundMaskNode.frame = CGRect(origin: CGPoint(), size: image.size)
    line.cachedMaskImage = (offset, image, layout.rects)
}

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
                    
                    if offer.flags.contains(.accepted) {
                        if isBuyer {
                            additionalText = strings.Notification_StarGiftOnchainOffer_Status_Accepted
                        } else {
                            isSold = true
                        }
                    } else if offer.flags.contains(.settled) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Settling
                        isSold = !isBuyer
                    } else if offer.flags.contains(.declined) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Declined
                    } else if offer.flags.contains(.cancelled) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Withdrawn
                    } else if offer.flags.contains(.expired) {
                        additionalText = strings.Notification_StarGiftOnchainOffer_Status_Expired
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
                
                let backgroundSize = CGSize(width: giftSize.width, height: giftSize.height + 4.0)
                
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

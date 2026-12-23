import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TextFormat
import AccountContext
import TemporaryCachedPeerDataManager
import LocalizedPeerData
import ContextUI
import TelegramUniversalVideoContent
import MosaicLayout
import TextSelectionNode
import PlatformRestrictionMatching
import Emoji
import PersistentStringHash
import GridMessageSelectionNode
import AppBundle
import Markdown
import TelegramStringFormatting
import WallpaperBackgroundNode
import ChatPresentationInterfaceState
import ChatMessageBackground
import AnimationCache
import MultiAnimationRenderer
import ComponentFlow
import EmojiStatusComponent
import ChatControllerInteraction
import ChatMessageForwardInfoNode
import ChatMessageDateAndStatusNode
import ChatMessageBubbleContentNode
import ChatHistoryEntry
import ChatMessageTextBubbleContentNode
import ChatMessageRichDataBubbleContentNode
import ChatMessageItemCommon
import ChatMessageReplyInfoNode
import ChatMessageCallBubbleContentNode
import ChatMessageInteractiveFileNode
import ChatMessageFileBubbleContentNode
import ChatMessageWebpageBubbleContentNode
import ChatMessagePollBubbleContentNode
import ChatMessageTodoBubbleContentNode
import ChatMessageItem
import ChatMessageItemView
import ChatMessageSwipeToReplyNode
import ChatMessageSelectionNode
import ChatMessageDeliveryFailedNode
import ChatMessageShareButton
import ChatMessageThreadInfoNode
import ChatMessageActionButtonsNode
import ChatSwipeToReplyRecognizer
import ChatMessageReactionsFooterContentNode
import ChatMessageInstantVideoBubbleContentNode
import ChatMessageCommentFooterContentNode
import ChatMessageActionBubbleContentNode
import ChatMessageContactBubbleContentNode
import ChatMessageEventLogPreviousDescriptionContentNode
import ChatMessageEventLogPreviousLinkContentNode
import ChatMessageEventLogPreviousMessageContentNode
import ChatMessageGameBubbleContentNode
import ChatMessageInvoiceBubbleContentNode
import ChatMessageMapBubbleContentNode
import ChatMessageMediaBubbleContentNode
import ChatMessageProfilePhotoSuggestionContentNode
import ChatMessageCommunityChangedBubbleContentNode
import ChatMessageBirthdateSuggestionContentNode
import ChatMessageRestrictedBubbleContentNode
import ChatMessageStoryMentionContentNode
import ChatMessageUnsupportedBubbleContentNode
import ChatMessageWidgetBubbleContentNode
import ChatMessageWallpaperBubbleContentNode
import ChatMessageGiftBubbleContentNode
import ChatMessageGiftOfferBubbleContentNode
import ChatMessageDisableCopyProtectionBubbleContentNode
import ChatMessageGiveawayBubbleContentNode
import ChatMessageJoinedChannelBubbleContentNode
import ChatMessageFactCheckBubbleContentNode
import ChatMessageTrailingTagsBubbleContentNode
import ChatMessageTransferBubbleContentNode
import ChatMessageUnlockMediaNode
import ChatMessageStarsMediaInfoNode
import UIKitRuntimeUtils
import ChatMessageTransitionNode
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import AvatarNode
import ChatMessageSuggestedPostInfoNode
import PremiumAlertController

/// Without bubbles, the time after the author's name (and a post's views after it), as offsets from the end of the name.
private struct BubblelessHeaderTime {
    var dateSize: CGSize
    var dateOffset: CGPoint
    var dateApply: () -> TextNode
    var views: (icon: UIImage, iconOrigin: CGPoint, size: CGSize, origin: CGPoint, apply: () -> TextNode)?
}

private struct BubbleItemAttributes {
    var index: Int?
    var isAttachment: Bool
    var neighborType: ChatMessageBubbleRelativePosition.NeighbourType
    var neighborSpacing: ChatMessageBubbleRelativePosition.NeighbourSpacing
    
    init(index: Int? = nil, isAttachment: Bool, neighborType: ChatMessageBubbleRelativePosition.NeighbourType, neighborSpacing: ChatMessageBubbleRelativePosition.NeighbourSpacing) {
        self.index = index
        self.isAttachment = isAttachment
        self.neighborType = neighborType
        self.neighborSpacing = neighborSpacing
    }
}

private final class ChatMessageBubbleClippingNode: ASDisplayNode {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = self.view.hitTest(point, with: event)
        if result === self.view {
            return nil
        } else {
            return result
        }
    }
}

private func contentNodeMessagesAndClassesForItem(_ item: ChatMessageItem) -> ([(Message, AnyClass, ChatMessageEntryAttributes, BubbleItemAttributes)], Bool, Bool, Bool) {
    var result: [(Message, AnyClass, ChatMessageEntryAttributes, BubbleItemAttributes)] = []
    var skipText = false
    var messageWithCaptionToAdd: (Message, ChatMessageEntryAttributes)?
    var messageWithFactCheckToAdd: (Message, ChatMessageEntryAttributes)?
    var isUnsupportedMedia = false
    var isStoryWithText = false
    var isAction = false
    
    var previousItemIsFile = false
    var hasFiles = false
    
    var needReactions = true
    
    let hideAllAdditionalInfo = item.presentationData.isPreview
    
    var hasSeparateCommentsButton = false
    
    var addedPriceInfo = false
    var addedPollMedia = false
    var addedQuizAnswer = false
    
    outer: for (message, itemAttributes) in item.content {
        for attribute in message.attributes {
            if let attribute = attribute as? RestrictedContentMessageAttribute, attribute.platformText(platform: "ios", contentSettings: item.context.currentContentSettings.with { $0 }) != nil {
                result.append((message, ChatMessageRestrictedBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
                break outer
            } else if let _ = attribute as? PaidStarsMessageAttribute, !addedPriceInfo, message.id.peerId.namespace == Namespaces.Peer.CloudUser {
                result.append((message, ChatMessageActionBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                addedPriceInfo = true
            }
        }
        
        var messageMedia = message.media
        if let updatingMedia = itemAttributes.updatingMedia, messageMedia.isEmpty, case let .update(media) = updatingMedia.media {
            messageMedia.append(media.media)
        }
        
        var isFile = false
        inner: for media in messageMedia {
            if let media = media as? TelegramMediaPaidContent {
                var index = 0
                for _ in media.extendedMedia {
                    result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(index: index, isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                    index += 1
                }
            } else if let _ = media as? TelegramMediaImage {
                if let forwardInfo = message.forwardInfo, forwardInfo.flags.contains(.isImported), message.text.isEmpty {
                    messageWithCaptionToAdd = (message, itemAttributes)
                }
                result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
            } else if let _ = media as? TelegramMediaWebFile {
                result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
            } else if let story = media as? TelegramMediaStory {
                if story.isMention {
                    if let storyItem = message.associatedStories[story.storyId], storyItem.data.isEmpty {
                        result.append((message, ChatMessageActionBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    } else {
                        result.append((message, ChatMessageStoryMentionContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    }
                } else {
                    var hideStory = false
                    if let peer = message.peers[story.storyId.peerId] as? TelegramChannel, peer.username == nil, peer.usernames.isEmpty {
                        switch peer.participationStatus {
                        case .member:
                            break
                        case .kicked, .left:
                            hideStory = true
                        }
                    }
                    
                    if !hideStory {
                        if let storyItem = message.associatedStories[story.storyId], storyItem.data.isEmpty {
                        } else {
                            result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                        }
                        
                        if let storyItem = message.associatedStories[story.storyId], let storedItem = storyItem.get(Stories.StoredItem.self), case let .item(item) = storedItem {
                            if !item.text.isEmpty {
                                isStoryWithText = true
                            }
                        }
                    }
                }
            } else if let file = media as? TelegramMediaFile {
                let isVideo = file.isVideo || (file.isAnimated && file.dimensions != nil)
                if isVideo {
                    if file.isInstantVideo {
                        hasSeparateCommentsButton = true
                        result.append((message, ChatMessageInstantVideoBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    } else {
                        if let forwardInfo = message.forwardInfo, forwardInfo.flags.contains(.isImported), message.text.isEmpty {
                            messageWithCaptionToAdd = (message, itemAttributes)
                        }
                        result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                    }
                } else if file.isDisplayablePass && message.groupingKey == nil {
                    result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                } else {
                    var neighborSpacing: ChatMessageBubbleRelativePosition.NeighbourSpacing = .default
                    if previousItemIsFile {
                        // Without bubbles the files of an album are as far apart as files sent one by one, a track
                        // included.
                        neighborSpacing = item.bubbleStyle == .bubbleless ? .default : .overlap(file.isMusic ? 14.0 : 4.0)
                    }
                    isFile = true
                    hasFiles = true
                    result.append((message, ChatMessageFileBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: neighborSpacing)))
                    needReactions = false
                }
            } else if let action = media as? TelegramMediaAction {
                isAction = true
                if case .phoneCall = action.action {
                    result.append((message, ChatMessageCallBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .conferenceCall = action.action {
                    result.append((message, ChatMessageCallBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .giftPremium = action.action {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .giftStars = action.action {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .giftTon = action.action {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .gramTransfer = action.action {
                    result.append((message, ChatMessageTransferBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    skipText = true
                } else if case .starGift = action.action {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    skipText = true
                } else if case .starGiftUnique = action.action {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    skipText = true
                } else if case .suggestedProfilePhoto = action.action {
                    result.append((message, ChatMessageProfilePhotoSuggestionContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case let .communityChanged(communityId) = action.action, let communityId, message.peers[communityId] is TelegramCommunity {
                    result.append((message, ChatMessageCommunityChangedBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .setChatWallpaper = action.action {
                    result.append((message, ChatMessageWallpaperBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .giftCode = action.action {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .prizeStars = action.action {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .joinedChannel = action.action {
                    result.append((message, ChatMessageJoinedChannelBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    needReactions = false
                } else if case let .setChatTheme(chatTheme) = action.action, case .gift = chatTheme {
                    result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .suggestedBirthday = action.action {
                    result.append((message, ChatMessageBirthdateSuggestionContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case .starGiftPurchaseOffer = action.action {
                    result.append((message, ChatMessageGiftOfferBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else if case let .starGiftOnchainOffer(offer) = action.action {
                    if message.attributes.contains(where: { $0 is ReplyMessageAttribute }) {
                        // The offer's status: when an offer ends the server sends a message in reply to the offer's own
                        // one. An accepted offer of the user's is the gift they bought; every other status is a
                        // service line.
                        if offer.statusShowsBoughtGift {
                            result.append((message, ChatMessageGiftBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                        } else {
                            if !canAddMessageReactions(message: EngineMessage(message)) {
                                needReactions = false
                            }
                            result.append((message, ChatMessageActionBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                        }
                    } else {
                        // The offer's own message is its card in every state.
                        result.append((message, ChatMessageGiftOfferBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    }
                } else if case .copyProtectionRequest = action.action {
                    result.append((message, ChatMessageDisableCopyProtectionBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                } else {
                    if !canAddMessageReactions(message: EngineMessage(message)) {
                        needReactions = false
                    }
                    result.append((message, ChatMessageActionBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                }
            } else if let _ = media as? TelegramMediaMap {
                result.append((message, ChatMessageMapBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
            } else if let _ = media as? TelegramMediaGame {
                skipText = true
                result.append((message, ChatMessageGameBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
                break inner
            } else if let invoice = media as? TelegramMediaInvoice {
                if let _ = invoice.extendedMedia {
                    result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                } else {
                    skipText = true
                    result.append((message, ChatMessageInvoiceBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                }
                needReactions = false
                break inner
            } else if let _ = media as? TelegramMediaContact {
                result.append((message, ChatMessageContactBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            } else if let _ = media as? TelegramMediaExpiredContent {
                result.removeAll()
                result.append((message, ChatMessageActionBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                return (result, false, true, false)
            } else if let poll = media as? TelegramMediaPoll {
                if item.controllerInteraction.currentPollMessageWithTooltip == item.message.id, let _ = poll.results.solution {
                    result.append((message, ChatMessageQuizAnswerBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                    addedQuizAnswer = true
                }
                
                if let attachedMedia = poll.attachedMedia {
                    if let _ = attachedMedia as? TelegramMediaImage {
                        result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                    } else if let file = attachedMedia as? TelegramMediaFile {
                        let isVideo = file.isVideo || (file.isAnimated && file.dimensions != nil)
                        if isVideo {
                            result.append((message, ChatMessageMediaBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                        } else {
                            result.append((message, ChatMessageFileBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                        }
                    } else if let _ =  attachedMedia as? TelegramMediaMap {
                        result.append((message, ChatMessageMapBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
                    }
                    addedPollMedia = true
                }
                result.append((message, ChatMessagePollBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            } else if let _ = media as? TelegramMediaTodo {
                result.append((message, ChatMessageTodoBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            } else if let _ = media as? TelegramMediaGiveaway {
                result.append((message, ChatMessageGiveawayBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            } else if let _ = media as? TelegramMediaGiveawayResults {
                result.append((message, ChatMessageGiveawayBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            } else if let _ = media as? TelegramMediaWidget {
                // The widget node draws the unsupported pill itself when the widget cannot run, inside a normal bubble,
                // so the caption keeps its bubble either way (not `isUnsupportedMedia`, which drops the caption).
                result.append((message, ChatMessageWidgetBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .media, neighborSpacing: .default)))
            } else if let _ = media as? TelegramMediaUnsupported {
                isUnsupportedMedia = true
                needReactions = false
            }
            previousItemIsFile = isFile
        }

        var messageText = message.text
        if let updatingMedia = itemAttributes.updatingMedia {
            messageText = updatingMedia.text
        }
        
        var richText: RichTextMessageAttribute?
        if let updatingMedia = itemAttributes.updatingMedia {
            richText = updatingMedia.richText
        } else {
            for attribute in item.message.attributes {
                if let attribute = attribute as? RichTextMessageAttribute {
                    richText = attribute
                    break
                }
            }
        }
        
        if (!messageText.isEmpty || (message.attributes.contains(where: { $0 is TypingDraftMessageAttribute }) && richText == nil) || isStoryWithText) && !isUnsupportedMedia {
            if !skipText {
                if case .group = item.content, !isFile {
                    messageWithCaptionToAdd = (message, itemAttributes)
                    skipText = true
                } else {
                    var isMediaInverted = false
                    if let updatingMedia = itemAttributes.updatingMedia {
                        isMediaInverted = updatingMedia.invertMediaAttribute != nil
                    } else if let _ = message.attributes.first(where: { $0 is InvertMediaMessageAttribute }) {
                        isMediaInverted = true
                    } else if let _ = message.media.first(where: { $0 is TelegramMediaPoll }) {
                        isMediaInverted = true
                    }
                    
                    if isMediaInverted {
                        var targetIndex = 0
                        if addedPriceInfo || addedPollMedia {
                            targetIndex += 1
                        }
                        if addedQuizAnswer {
                            targetIndex += 1
                        }
                        result.insert((message, ChatMessageTextBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: isFile ? .condensed : .default)), at: targetIndex)
                    } else {
                        result.append((message, ChatMessageTextBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: isFile ? .condensed : .default)))
                        needReactions = false
                    }
                }
            } else {
                if case .group = item.content {
                    messageWithCaptionToAdd = nil
                }
            }
        }
        
        if let attribute = message.factCheckAttribute, case .Loaded = attribute.content, messageWithFactCheckToAdd == nil {
            messageWithFactCheckToAdd = (message, itemAttributes)
        }
        
        inner: for media in message.media {
            if let webpage = media as? TelegramMediaWebpage {
                if case let .Loaded(content) = webpage.content {
                    if let story = content.story {
                        if let storyItem = message.associatedStories[story.storyId], !storyItem.data.isEmpty {
                        } else {
                            break inner
                        }
                    }
                    
                    if let attribute = message.attributes.first(where: { $0 is WebpagePreviewMessageAttribute }) as? WebpagePreviewMessageAttribute, attribute.leadingPreview {
                        result.insert((message, ChatMessageWebpageBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)), at: addedPriceInfo ? 1 : 0)
                    } else {
                        result.append((message, ChatMessageWebpageBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                    }
                    needReactions = false
                }
                break inner
            }
        }
        
        if richText != nil && !skipText {
            result.append((message, ChatMessageRichDataBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
            needReactions = false
        }
        
        if message.adAttribute != nil {
            result.removeAll()

            result.append((message, ChatMessageWebpageBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
            needReactions = false
        }
        
        if isUnsupportedMedia {
            result.append((message, ChatMessageUnsupportedBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
            needReactions = false
        }
    }
    
    if let (messageWithCaptionToAdd, itemAttributes) = messageWithCaptionToAdd {
        var isMediaInverted = false
        if let updatingMedia = itemAttributes.updatingMedia {
            isMediaInverted = updatingMedia.invertMediaAttribute != nil
        } else if let _ = messageWithCaptionToAdd.attributes.first(where: { $0 is InvertMediaMessageAttribute }) {
            isMediaInverted = true
        }
        
        if isMediaInverted {
            if result.isEmpty {
                needReactions = false
            }
            result.insert((messageWithCaptionToAdd, ChatMessageTextBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)), at: addedPriceInfo ? 1 : 0)
        } else {
            result.append((messageWithCaptionToAdd, ChatMessageTextBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
            needReactions = false
        }
    }
    
    if item.context.supportContext?.currentTrailingTags == true, !item.associatedData.isSuspiciousPeer, item.controllerInteraction.searchTextHighightState == nil, let textIndex = result.lastIndex(where: { $0.1 == ChatMessageTextBubbleContentNode.self }) {
        let textEntry = result[textIndex]
        if textEntry.0.effectivelyIncoming(item.context.account.peerId), let footer = trailingHashtagFooter(text: textEntry.0.text, entities: textEntry.0.textEntitiesAttribute?.entities ?? [], isCaption: !textEntry.0.media.isEmpty) {
            let tagsEntry: (Message, AnyClass, ChatMessageEntryAttributes, BubbleItemAttributes) = (textEntry.0, ChatMessageTrailingTagsBubbleContentNode.self, textEntry.2, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default))
            if footer.textEnd == 0 {
                result[textIndex] = tagsEntry
            } else {
                result.insert(tagsEntry, at: textIndex + 1)
            }
        }
    }
    
    if let (messageWithFactCheckToAdd, itemAttributes) = messageWithFactCheckToAdd, !hasSeparateCommentsButton {
        result.append((messageWithFactCheckToAdd, ChatMessageFactCheckBubbleContentNode.self, itemAttributes, BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
        needReactions = false
    }
    
    if let additionalContent = item.additionalContent {
        switch additionalContent {
            case let .eventLogPreviousMessage(previousMessage):
                result.append((previousMessage, ChatMessageEventLogPreviousMessageContentNode.self, ChatMessageEntryAttributes(), BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            case let .eventLogPreviousDescription(previousMessage):
                result.append((previousMessage, ChatMessageEventLogPreviousDescriptionContentNode.self, ChatMessageEntryAttributes(), BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            case let .eventLogPreviousLink(previousMessage):
                result.append((previousMessage, ChatMessageEventLogPreviousLinkContentNode.self, ChatMessageEntryAttributes(), BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)))
                needReactions = false
            case .eventLogGroupedMessages:
                break
        }
    }
    
    let firstMessage = item.content.firstMessage
    
    let reactionsAreInline: Bool
    reactionsAreInline = shouldDisplayInlineDateReactions(message: EngineMessage(firstMessage), isPremium: item.associatedData.isPremium, forceInline: item.associatedData.forceInlineReactions)
    if reactionsAreInline {
        needReactions = false
    }
    
    if !isAction && !hasSeparateCommentsButton && !Namespaces.Message.allNonRegular.contains(firstMessage.id.namespace) && !hideAllAdditionalInfo {
        if hasCommentButton(item: item) {
            result.append((firstMessage, ChatMessageCommentFooterContentNode.self, ChatMessageEntryAttributes(), BubbleItemAttributes(isAttachment: true, neighborType: .footer, neighborSpacing: .default)))
        }
    }
    
    if !reactionsAreInline && !hideAllAdditionalInfo, let reactionsAttribute = mergedMessageReactions(attributes: firstMessage.attributes, isTags: firstMessage.areReactionsTags(accountPeerId: item.context.account.peerId)), !reactionsAttribute.reactions.isEmpty {
        if result.last?.1 == ChatMessageTextBubbleContentNode.self {
        } else if item.bubbleStyle == .bubblelessCard && result.last?.1 != ChatMessageCommentFooterContentNode.self {
            // Without bubbles a card keeps its reactions under its outline, as a message without a card does.
            needReactions = true
        } else {
            if result.last?.1 == ChatMessagePollBubbleContentNode.self ||
               result.last?.1 == ChatMessageTodoBubbleContentNode.self ||
               result.last?.1 == ChatMessageContactBubbleContentNode.self ||
               result.last?.1 == ChatMessageGameBubbleContentNode.self ||
               result.last?.1 == ChatMessageInvoiceBubbleContentNode.self ||
               result.last?.1 == ChatMessageGiveawayBubbleContentNode.self {
                result.append((firstMessage, ChatMessageReactionsFooterContentNode.self, ChatMessageEntryAttributes(), BubbleItemAttributes(isAttachment: true, neighborType: .reactions, neighborSpacing: .default)))
                needReactions = false
            } else if result.last?.1 == ChatMessageCommentFooterContentNode.self {
                if result.count >= 2 {
                    if result[result.count - 2].1 == ChatMessagePollBubbleContentNode.self ||
                       result[result.count - 2].1 == ChatMessageTodoBubbleContentNode.self ||
                       result[result.count - 2].1 == ChatMessageContactBubbleContentNode.self ||
                       result[result.count - 2].1 == ChatMessageGiveawayBubbleContentNode.self {
                        result.insert((firstMessage, ChatMessageReactionsFooterContentNode.self, ChatMessageEntryAttributes(), BubbleItemAttributes(isAttachment: true, neighborType: .reactions, neighborSpacing: .default)), at: result.count - 1)
                    }
                }
            }
        }
    }
    
    var needSeparateContainers = false
    if case .group = item.content, hasFiles {
        needSeparateContainers = true
        needReactions = false
    }
    
    // Without bubbles incoming messages show no status, which is where text, captions, link previews, rich pages, fact
    // checks, files, games, invoices and restricted messages keep their reactions: those go under the message instead, or
    // into a reactions footer above a comments row or after an album of files.
    if item.bubbleStyle.isBubbleless && !reactionsAreInline && !isAction && !hideAllAdditionalInfo {
        let statusReactionClasses: [AnyClass] = [ChatMessageTextBubbleContentNode.self, ChatMessageWebpageBubbleContentNode.self, ChatMessageRichDataBubbleContentNode.self, ChatMessageFactCheckBubbleContentNode.self, ChatMessageFileBubbleContentNode.self, ChatMessageGameBubbleContentNode.self, ChatMessageInvoiceBubbleContentNode.self, ChatMessageRestrictedBubbleContentNode.self]
        let hasReactions = mergedMessageReactions(attributes: firstMessage.attributes, isTags: firstMessage.areReactionsTags(accountPeerId: item.context.account.peerId))?.reactions.isEmpty == false
        let endsWithComments = result.last?.1 == ChatMessageCommentFooterContentNode.self
        switch chatMessageBubblelessReactionsPlacement(
            style: item.bubbleStyle,
            hasReactions: hasReactions,
            statusHeldReactions: result.contains(where: { entry in statusReactionClasses.contains(where: { $0 == entry.1 }) }),
            hasReactionsFooter: result.contains(where: { $0.1 == ChatMessageReactionsFooterContentNode.self }),
            endsWithComments: endsWithComments,
            hasSeparateContainers: needSeparateContainers
        ) {
        case .unchanged:
            break
        case .row:
            needReactions = true
        case .footer:
            let footer: (Message, AnyClass, ChatMessageEntryAttributes, BubbleItemAttributes) = (firstMessage, ChatMessageReactionsFooterContentNode.self, ChatMessageEntryAttributes(), BubbleItemAttributes(isAttachment: true, neighborType: .reactions, neighborSpacing: .default))
            if endsWithComments {
                result.insert(footer, at: result.count - 1)
            } else {
                result.append(footer)
            }
        }
    }
    
    // The last element reports unsupported content, which the caller needs before it can decide
    // bubble width and share-button visibility.
    return (result, needSeparateContainers, needReactions, isUnsupportedMedia)
}

private enum ContentNodeOperation {
    case remove(index: Int)
    case insert(index: Int, node: ChatMessageBubbleContentNode)
}

private func mapVisibility(_ visibility: ListViewItemNodeVisibility, boundsSize: CGSize, insets: UIEdgeInsets, to contentNode: ChatMessageBubbleContentNode) -> ListViewItemNodeVisibility {
    switch visibility {
    case .none:
        return .none
    case let .visible(fraction, subRect):
        var subRect = subRect
        subRect.origin.x = 0.0
        subRect.size.width = 10000.0
        
        subRect.origin.y = boundsSize.height - insets.bottom - (subRect.origin.y + subRect.height)
        
        let contentNodeFrame = contentNode.frame
        if contentNodeFrame.intersects(subRect) {
            let intersectionRect = contentNodeFrame.intersection(subRect)
            return .visible(fraction, intersectionRect.offsetBy(dx: 0.0, dy: -contentNodeFrame.minY))
        } else {
            return .visible(fraction, CGRect())
        }
    }
}

public class ChatMessageBubbleItemNode: ChatMessageItemView, ChatMessagePreviewItemNode {
    public class ContentContainer {
        public let contentMessageStableId: UInt32
        public let sourceNode: ContextExtractedContentContainingNode
        public let containerNode: ContextControllerSourceNode
        public var backgroundWallpaperNode: ChatMessageBubbleBackdrop?
        public var backgroundNode: ChatMessageBackground?
        public var selectionBackgroundNode: ASDisplayNode?
        
        private var currentParams: (size: CGSize, contentOrigin: CGPoint, presentationData: ChatPresentationData, graphics: PrincipalThemeEssentialGraphics, backgroundType: ChatMessageBackgroundType, presentationContext: ChatPresentationContext, mediaBox: MediaBox, messageSelection: Bool?, selectionInsets: UIEdgeInsets)?
        
        public init(contentMessageStableId: UInt32) {
            self.contentMessageStableId = contentMessageStableId
            
            self.sourceNode = ContextExtractedContentContainingNode()
            self.containerNode = ContextControllerSourceNode()
        }
        
        fileprivate var absoluteRect: (CGRect, CGSize)?
        fileprivate func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize) {
            self.absoluteRect = (rect, containerSize)
        }
        
        fileprivate func willUpdateIsExtractedToContextPreview(isExtractedToContextPreview: Bool, transition: ContainedViewLayoutTransition) {
            // Without bubbles an album item lifted alone uses the same card as a whole message (3.3 #7), not a bubble.
            if let currentParams = self.currentParams, case .none = currentParams.backgroundType, !currentParams.presentationData.chatBubbleCorners.bubbleMode {
                if isExtractedToContextPreview, self.liftsOnBubblelessCard {
                    let cardNode: ASDisplayNode
                    if let current = self.liftCardNode {
                        cardNode = current
                    } else {
                        cardNode = ASDisplayNode()
                        cardNode.isLayerBacked = true
                        cardNode.alpha = 0.0
                        self.sourceNode.contentNode.insertSubnode(cardNode, at: 0)
                        self.liftCardNode = cardNode
                    }
                    let theme = currentParams.presentationData.theme.theme
                    let rect = self.sourceNode.contentRect
                    cardNode.backgroundColor = chatMessageBubblelessLiftColor(dark: theme.overallDarkAppearance, pageColor: bubblelessPageColor(theme))
                    cardNode.frame = rect
                    cardNode.cornerRadius = chatMessageBubblelessLiftCornerRadius(mainRadius: currentParams.presentationData.chatBubbleCorners.mainRadius, height: rect.height)
                    transition.updateAlpha(node: cardNode, alpha: 1.0)
                } else if let cardNode = self.liftCardNode {
                    self.liftCardNode = nil
                    transition.updateAlpha(node: cardNode, alpha: 0.0, completion: { [weak cardNode] _ in
                        cardNode?.removeFromSupernode()
                    })
                }
                return
            }
            if isExtractedToContextPreview {
                var offset: CGFloat = 0.0
                var inset: CGFloat = 0.0
                var type: ChatMessageBackgroundType
                if let currentParams = self.currentParams, case .incoming = currentParams.backgroundType {
                    type = .incoming(.Extracted)
                    offset = -5.0
                    inset = 5.0
                } else {
                    type = .outgoing(.Extracted)
                    inset = 5.0
                }
                
                if let _ = self.backgroundNode {
                } else if let currentParams = self.currentParams {
                    let backgroundWallpaperNode = ChatMessageBubbleBackdrop()
                    backgroundWallpaperNode.alpha = 0.0
                    
                    let backgroundNode = ChatMessageBackground()
                    backgroundNode.alpha = 0.0
                                        
                    self.sourceNode.contentNode.insertSubnode(backgroundNode, at: 0)
                    self.sourceNode.contentNode.insertSubnode(backgroundWallpaperNode, at: 0)
                    
                    self.backgroundWallpaperNode = backgroundWallpaperNode
                    self.backgroundNode = backgroundNode
                    
                    transition.updateAlpha(node: backgroundNode, alpha: 1.0)
                    transition.updateAlpha(node: backgroundWallpaperNode, alpha: 1.0)
                    
                    backgroundNode.setType(type: type, highlighted: false, graphics: currentParams.graphics, maskMode: true, hasWallpaper: currentParams.presentationData.theme.wallpaper.hasWallpaper, transition: .immediate, backgroundNode: currentParams.presentationContext.backgroundNode)
                    backgroundWallpaperNode.setType(type: type, theme: currentParams.presentationData.theme, essentialGraphics: currentParams.graphics, maskMode: true, backgroundNode: currentParams.presentationContext.backgroundNode)
                }
                
                if let currentParams = self.currentParams {
                    let backgroundFrame = CGRect(x: currentParams.contentOrigin.x + offset, y: 0.0, width: currentParams.size.width + inset, height: currentParams.size.height)
                    self.backgroundNode?.updateLayout(size: backgroundFrame.size, transition: .immediate)
                    self.backgroundNode?.frame = backgroundFrame
                    self.backgroundWallpaperNode?.frame = backgroundFrame
                }
            } else {
                if let backgroundNode = self.backgroundNode {
                    self.backgroundNode = nil
                    transition.updateAlpha(node: backgroundNode, alpha: 0.0, completion: { [weak backgroundNode] _ in
                        backgroundNode?.removeFromSupernode()
                    })
                }
                if let backgroundWallpaperNode = self.backgroundWallpaperNode {
                    self.backgroundWallpaperNode = nil
                    transition.updateAlpha(node: backgroundWallpaperNode, alpha: 0.0, completion: { [weak backgroundWallpaperNode] _ in
                        backgroundWallpaperNode?.removeFromSupernode()
                    })
                }
            }
        }
        
        fileprivate func isExtractedToContextPreviewUpdated(_ isExtractedToContextPreview: Bool) {
        }
        
        // Whether the selection plate took the bubble-free look (its radius is undone when bubbles come back).
        private var selectionBackgroundIsBubbleless = false
        // Without bubbles: whether this album item lifts on a card of its own, and that card while lifted.
        var liftsOnBubblelessCard = false
        private var liftCardNode: ASDisplayNode?
        
        fileprivate func update(size: CGSize, contentOrigin: CGPoint, selectionInsets: UIEdgeInsets, index: Int, presentationData: ChatPresentationData, graphics: PrincipalThemeEssentialGraphics, backgroundType: ChatMessageBackgroundType, presentationContext: ChatPresentationContext, mediaBox: MediaBox, messageSelection: Bool?) {
            self.currentParams = (size, contentOrigin, presentationData, graphics, backgroundType, presentationContext, mediaBox, messageSelection, selectionInsets)
            let bounds = CGRect(origin: CGPoint(), size: size)
            
            var incoming: Bool = false
            if case .incoming = backgroundType {
                incoming = true
            }
            
            let messageTheme = incoming ? presentationData.theme.theme.chat.message.incoming : presentationData.theme.theme.chat.message.outgoing
            
            if let messageSelection = messageSelection, messageSelection {
                if let _ = self.selectionBackgroundNode {
                } else {
                    let selectionBackgroundNode = ASDisplayNode()
                    self.containerNode.insertSubnode(selectionBackgroundNode, at: 0)
                    self.selectionBackgroundNode = selectionBackgroundNode
                }
                
                var selectionBackgroundFrame = bounds.offsetBy(dx: contentOrigin.x, dy: 0.0)
                if index == 0 && contentOrigin.y > 0.0 {
                    selectionBackgroundFrame.origin.y -= contentOrigin.y
                    selectionBackgroundFrame.size.height += contentOrigin.y
                }
                selectionBackgroundFrame = selectionBackgroundFrame.inset(by: selectionInsets)
                
                let selectionColor: UIColor
                if case .none = backgroundType, !presentationData.chatBubbleCorners.bubbleMode {
                    // Without bubbles a selected album item gets its own plate: the page with a little accent, 8pt wider
                    // on each side, rounded like media (spec 5.8).
                    selectionColor = bubblelessPageColor(presentationData.theme.theme).mixedWith(presentationData.theme.theme.chat.message.incoming.accentTextColor.withAlphaComponent(1.0), alpha: chatMessageBubblelessAlbumItemPlateAccentFraction)
                    selectionBackgroundFrame = selectionBackgroundFrame.insetBy(dx: -8.0, dy: 0.0)
                    self.selectionBackgroundNode?.cornerRadius = presentationData.chatBubbleCorners.mainRadius
                    self.selectionBackgroundIsBubbleless = true
                } else {
                    let bubbleColor = graphics.hasWallpaper ? messageTheme.bubble.withWallpaper.fill : messageTheme.bubble.withoutWallpaper.fill
                    selectionColor = bubbleColor[0].withAlphaComponent(1.0).mixedWith(messageTheme.accentTextColor.withAlphaComponent(1.0), alpha: 0.08)
                    if self.selectionBackgroundIsBubbleless {
                        self.selectionBackgroundIsBubbleless = false
                        self.selectionBackgroundNode?.cornerRadius = 0.0
                    }
                }
                
                self.selectionBackgroundNode?.backgroundColor = selectionColor
                self.selectionBackgroundNode?.frame = selectionBackgroundFrame
            } else if let selectionBackgroundNode = self.selectionBackgroundNode {
                self.selectionBackgroundNode = nil
                self.selectionBackgroundIsBubbleless = false
                selectionBackgroundNode.removeFromSupernode()
            }
        }
    }
     
    public let mainContextSourceNode: ContextExtractedContentContainingNode
    private let mainContainerNode: ContextControllerSourceNode

    /// The vertical offset the LIST last asked this node to hold, via `updateTrailingItemSpace`.
    ///
    /// Remembered because the layout apply rewrites `mainContainerNode.frame` — it is the only place
    /// the container's SIZE is set — and would otherwise discard the offset on every re-layout. The
    /// list does re-issue the value at the end of the same pass, so the discard is invisible while
    /// that re-issue is immediate; on a pass whose transition is animated it is not, and the bubble
    /// springs from the discarded zero back to the position it never actually left.
    ///
    /// Unlike the info items, which opt in once in `init`, this node sets
    /// `wantsTrailingItemSpaceUpdates` per layout — so the apply that clears the flag must also clear
    /// this, since no further call will arrive to reset it.
    private var trailingItemSpaceOffset: CGFloat = 0.0
    private let backgroundWallpaperNode: ChatMessageBubbleBackdrop
    private let backgroundNode: ChatMessageBackground
    private var backgroundHighlightNode: ChatMessageBackground?
    private let shadowNode: ChatMessageShadowNode
    private var clippingNode: ChatMessageBubbleClippingNode
    /// Without bubbles, a card's outline (polls, checklists, giveaways, calls); nil for every other message.
    private var bubblelessCardOutlineNode: ASImageNode?
    /// Without bubbles, the torn edges of the strip the chat tears around content this build cannot show (see
    /// `updateBubblelessTear`); nil for every other message.
    private var bubblelessTearLayer: SimpleShapeLayer?
    private var bubblelessTearPathKey: (zones: [CGRect], width: CGFloat)?
    
    private var suggestedPostInfoNode: ChatMessageSuggestedPostInfoNode?
    
    override public var extractedBackgroundNode: ASDisplayNode? {
        return self.shadowNode
    }
    
    private var selectionNode: ChatMessageSelectionNode?
    // Without bubbles: where the selection checkmark centres, from the last layout (nil with bubbles).
    private var bubblelessSelectionCheckCenterY: CGFloat?
    // Without bubbles: the rect and card the message lifts on for its menu, from its last layout (spec 5.9); nil with bubbles.
    private var bubblelessLift: ChatMessageBubblelessLift?
    private var bubblelessLiftHidesHeader = false
    private var bubblelessLiftCardNode: ASDisplayNode?
    // Bubble mode off: your own gray message comes out for its menu on a fill as light as the menu, in its bubble's
    // shape (`updateBubblelessContextLift`).
    private var bubblelessContextLiftView: ChatMessageBubblelessPaneView?
    // What a lift hid of the header, so that the end of the lift restores exactly that, whatever a layout meanwhile decided.
    private var bubblelessLiftHiddenHeader: (nodes: [ASDisplayNode], layers: [CALayer])?
    private var deliveryFailedNode: ChatMessageDeliveryFailedNode?
    private var swipeToReplyNode: ChatMessageSwipeToReplyNode?
    private var swipeToReplyFeedback: HapticFeedback?
    
    private var nameAvatarNode: AvatarNode?
    private var nameNode: TextNode?
    private var bubblelessHeaderDateNode: TextNode?
    private var bubblelessHeaderViewsIconNode: ASImageNode?
    private var bubblelessHeaderViewsNode: TextNode?
    private var nameButtonNode: HighlightTrackingButtonNode?
    private var nameHighlightNode: ASImageNode?
    private var viaMeasureNode: TextNode?
    private var nameNavigateButton: NameNavigateButton?
    
    private var rankButtonNode: HighlightTrackingButtonNode?
    private var rankBackgroundNode: ASImageNode?
    private var rankBadgeNode: TextNode?
    
    private var ephemeralBadgeBackgroundNode: ASImageNode?
    private var ephemeralBadgeTextNode: TextNode?
    private var ephemeralBadgeIconNode: UIImageView?

    private var credibilityIconView: ComponentHostView<Empty>?
    private var credibilityIconComponent: EmojiStatusComponent?
    private var credibilityIconContent: EmojiStatusComponent.Content?
    private var credibilityButtonNode: HighlightTrackingButtonNode?
    private var credibilityHighlightNode: ASImageNode?
    
    // The author's third-party verification icon, left of the name.
    private var verificationIconView: ComponentHostView<Empty>?
    private var verificationIconComponent: EmojiStatusComponent?
    
    private var boostBadgeNode: TextNode?
    private var boostIconNode: UIImageView?
    private var boostCount: Int = 0
    
    private var boostButtonNode: HighlightTrackingButtonNode?
    private var boostHighlightNode: ASImageNode?
    
    private var closeButtonNode: HighlightTrackingButtonNode?
    private var closeIconNode: ASImageNode?
    
    private var forwardInfoNode: ChatMessageForwardInfoNode?
    public var forwardInfoReferenceNode: ASDisplayNode? {
        return self.forwardInfoNode
    }
    
    private var threadInfoNode: ChatMessageThreadInfoNode?
    private var replyInfoNode: ChatMessageReplyInfoNode?
    
    private var contentContainersWrapperNode: ASDisplayNode
    private var contentContainers: [ContentContainer] = []
    public private(set) var contentNodes: [ChatMessageBubbleContentNode] = [] {
        didSet {
            for case let contentNode as ChatMessageTransferBubbleContentNode in oldValue {
                contentNode.scrollTiltProvider = nil
            }
            self.updateScrollTiltProvider()
        }
    }

    override public var scrollTiltProvider: ((CFTimeInterval) -> Float)? {
        didSet {
            self.updateScrollTiltProvider()
        }
    }

    private func updateScrollTiltProvider() {
        for case let contentNode as ChatMessageTransferBubbleContentNode in self.contentNodes {
            contentNode.scrollTiltProvider = self.scrollTiltProvider
        }
    }

    private var mosaicStatusNode: ChatMessageDateAndStatusNode?
    private var actionButtonsNode: ChatMessageActionButtonsNode?
    private var reactionButtonsNode: ChatMessageReactionButtonsNode?
    
    private var unlockButtonNode: ChatMessageUnlockMediaNode?
    private var mediaInfoNode: ChatMessageStarsMediaInfoNode?
    
    private var summarizeButtonNode: ChatMessageShareButton?
    private var shareButtonNode: ChatMessageShareButton?
    
    private let messageAccessibilityArea: AccessibilityAreaNode

    private var backgroundType: ChatMessageBackgroundType?
    
    private struct HighlightedState: Equatable {
        var quote: ChatInterfaceHighlightedState.Quote?
        var subject: EngineMessageReplyInnerSubject?
    }
    private var highlightedState: HighlightedState?
    
    private weak var activationProgressMosaicNode: ChatMessageMediaBubbleContentNode?
    
    private var backgroundFrameTransition: (CGRect, CGRect)?
    
    private var currentSwipeToReplyTranslation: CGFloat = 0.0
    
    private var appliedItem: ChatMessageItem?
    private var appliedForwardInfo: ChatMessageAppliedForwardInfo?
    private var disablesComments = true
    
    private var wasPending: Bool = false
    private var didChangeFromPendingToSent: Bool = false
    
    private var authorNameColor: UIColor?
    private var authorRank: CachedChannelAdminRank?
    
    private var tapRecognizer: TapLongTapOrDoubleTapGestureRecognizer?
    
    private var replyRecognizer: ChatSwipeToReplyRecognizer?
    private var currentSwipeAction: ChatControllerInteractionSwipeAction?
    
    override public var visibility: ListViewItemNodeVisibility {
        didSet {
            if self.visibility != oldValue {
                self.visibilityStatus = self.visibility != .none
                
                self.updateVisibility(isScroll: true)
            }
        }
    }
    
    private var visibilityStatus: Bool = false {
        didSet {
            if self.visibilityStatus != oldValue {
                if let credibilityIconView = self.credibilityIconView, let credibilityIconComponent = self.credibilityIconComponent {
                    let _ = credibilityIconView.update(
                        transition: .immediate,
                        component: AnyComponent(credibilityIconComponent.withVisibleForAnimations(self.visibilityStatus)),
                        environment: {},
                        containerSize: credibilityIconView.bounds.size
                    )
                }
                if let verificationIconView = self.verificationIconView, let verificationIconComponent = self.verificationIconComponent {
                    let _ = verificationIconView.update(
                        transition: .immediate,
                        component: AnyComponent(verificationIconComponent.withVisibleForAnimations(self.visibilityStatus)),
                        environment: {},
                        containerSize: verificationIconView.bounds.size
                    )
                }
            }
        }
    }
    
    private var forceStopAnimations: Bool = false
    
    typealias Params = (item: ChatMessageItem, params: ListViewItemLayoutParams, mergedTop: ChatMessageMerge, mergedBottom: ChatMessageMerge, dateHeaderAtBottom: ChatMessageHeaderSpec)
    private var currentInputParams: Params?
    private var currentApplyParams: ListViewItemApply?
    private var contentLayoutInsets = UIEdgeInsets()

    private func isQuickReplyMessageInputCustomContents() -> Bool {
        guard let item = self.item else {
            return false
        }
        if case let .customChatContents(contents) = item.associatedData.subject {
            switch contents.kind {
            case .quickReplyMessageInput, .welcomeMessages:
                return true
            case .businessLinkSetup, .hashTagSearch:
                break
            }
        }
        return false
    }

    required public init(rotated: Bool) {
        self.mainContextSourceNode = ContextExtractedContentContainingNode()
        self.mainContainerNode = ContextControllerSourceNode()
        self.backgroundWallpaperNode = ChatMessageBubbleBackdrop()
        self.contentContainersWrapperNode = ASDisplayNode()
        
        self.backgroundNode = ChatMessageBackground()
        self.backgroundNode.backdropNode = self.backgroundWallpaperNode
        self.shadowNode = ChatMessageShadowNode()

        self.clippingNode = ChatMessageBubbleClippingNode()
        self.clippingNode.clipsToBounds = false

        self.messageAccessibilityArea = AccessibilityAreaNode()
        
        //self.debugNode = ASDisplayNode()
        //self.debugNode.backgroundColor = .blue
        
        super.init(rotated: rotated)
        
        //self.addSubnode(self.debugNode)
        
        self.mainContainerNode.shouldBeginWithCustomActivationProcess = { [weak self] location in
            guard let strongSelf = self else {
                return .none
            }
            strongSelf.updateMainContainerActivationTarget(mosaicNode: nil)
            if !strongSelf.pressFrame().contains(location) {
                return .none
            }
            if strongSelf.selectionNode != nil {
                return .none
            }
            if let item = strongSelf.item, item.controllerInteraction.focusedPollAddOptionMessageId != nil {
                return .none
            }

            let resolveLongTapAction: (InternalBubbleTapAction) -> ContextControllerSourceNode.ShouldBegin = { action in
                switch action {
                case .action:
                    return .none
                case .optionalAction:
                    return .none
                case let .openContextMenu(openContextMenu):
                    if openContextMenu.selectAll || strongSelf.contentContainers.count < 2 {
                        if openContextMenu.disableDefaultPressAnimation {
                            return .customActivationProcess
                        } else {
                            if !openContextMenu.selectAll {
                                strongSelf.updateMainContainerActivationTarget(mosaicNode: strongSelf.mosaicContentNode(at: location, message: openContextMenu.tapMessage))
                            }
                            return .default
                        }
                    } else {
                        return .none
                    }
                }
            }

            let isQuickReplyMessageInputCustomContents = strongSelf.isQuickReplyMessageInputCustomContents()
            if isQuickReplyMessageInputCustomContents, let action = strongSelf.gestureRecognized(gesture: .longTap, location: location, recognizer: nil) {
                return resolveLongTapAction(action)
            }
            if let action = strongSelf.gestureRecognized(gesture: .tap, location: location, recognizer: nil) {
                if case let .action(action) = action, !action.contextMenuOnLongPress {
                    return .none
                }
            }
            if !isQuickReplyMessageInputCustomContents, let action = strongSelf.gestureRecognized(gesture: .longTap, location: location, recognizer: nil) {
                return resolveLongTapAction(action)
            }
            return .default
        }
        
        self.mainContainerNode.activated = { [weak self] gesture, location in
            guard let strongSelf = self, let item = strongSelf.item else {
                return
            }
            
            if let action = strongSelf.gestureRecognized(gesture: .longTap, location: location, recognizer: nil) {
                switch action {
                case .action, .optionalAction:
                    break
                case let .openContextMenu(openContextMenu):
                    var tapMessage = openContextMenu.tapMessage
                    if openContextMenu.selectAll, case let .group(messages) = item.content, tapMessage.text.isEmpty {
                        for message in messages {
                            if !message.0.text.isEmpty {
                                tapMessage = message.0
                                break
                            }
                        }
                    }
                    item.controllerInteraction.openMessageContextMenu(tapMessage, openContextMenu.selectAll, strongSelf, openContextMenu.subFrame, gesture, nil)
                }
            }
        }
        
        self.mainContainerNode.addSubnode(self.mainContextSourceNode)
        self.mainContainerNode.targetNodeForActivationProgress = self.mainContextSourceNode.contentNode
        self.addSubnode(self.mainContainerNode)
        
        self.mainContextSourceNode.contentNode.addSubnode(self.backgroundWallpaperNode)
        self.mainContextSourceNode.contentNode.addSubnode(self.backgroundNode)
        self.mainContextSourceNode.contentNode.addSubnode(self.clippingNode)
        self.clippingNode.addSubnode(self.contentContainersWrapperNode)
        self.addSubnode(self.messageAccessibilityArea)
        
        self.messageAccessibilityArea.activate = { [weak self] in
            guard let strongSelf = self, let accessibilityData = strongSelf.accessibilityData else {
                return false
            }
            
            for node in strongSelf.contentNodes {
                if node.accessibilityActivate() {
                    return true
                }
            }
            
            if let singleUrl = accessibilityData.singleUrl {
                strongSelf.item?.controllerInteraction.openUrl(ChatControllerInteraction.OpenUrl(url: singleUrl, concealed: accessibilityData.singleUrlConcealed, external: false, message: strongSelf.item?.content.firstMessage))
                return true
            }
            
            return false
        }
        
        self.messageAccessibilityArea.focused = { [weak self] in
            self?.accessibilityElementDidBecomeFocused()
        }
        
        self.mainContextSourceNode.willUpdateIsExtractedToContextPreview = { [weak self] isExtractedToContextPreview, transition in
            guard let self, let item = self.item else {
                return
            }
            for contentNode in self.contentNodes {
                contentNode.willUpdateIsExtractedToContextPreview(isExtractedToContextPreview)
            }
            if self.bubblelessLift != nil || self.bubblelessLiftCardNode != nil || self.bubblelessLiftHiddenHeader != nil {
                self.updateBubblelessLiftCard(isExtracted: isExtractedToContextPreview, item: item, transition: transition)
            }
            if !item.presentationData.chatBubbleCorners.bubbleMode || self.bubblelessContextLiftView != nil {
                self.updateBubblelessContextLift(isExtracted: isExtractedToContextPreview, item: item, transition: transition)
            }
        }
        self.mainContextSourceNode.isExtractedToContextPreviewUpdated = { [weak self] isExtractedToContextPreview in
            guard let self else {
                return
            }
            self.backgroundWallpaperNode.setMaskMode(self.backgroundMaskMode)
            self.backgroundNode.setMaskMode(self.backgroundMaskMode)
            if !isExtractedToContextPreview, let (rect, size) = self.absoluteRect {
                self.updateAbsoluteRect(rect, within: size)
            }
              
            for contentNode in self.contentNodes {
                contentNode.updateIsExtractedToContextPreview(isExtractedToContextPreview)
            }
            
            if !isExtractedToContextPreview {
                if let item = self.item {
                    item.controllerInteraction.forceUpdateWarpContents()
                }
            }
        }
        
        self.mainContextSourceNode.updateAbsoluteRect = { [weak self] rect, size in
            guard let strongSelf = self, strongSelf.mainContextSourceNode.isExtractedToContextPreview else {
                return
            }
            strongSelf.updateAbsoluteRectInternal(rect, within: size)
        }
    }
        
    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
    }

    override public func updateTrailingItemSpace(_ height: CGFloat, transition: ContainedViewLayoutTransition) {
        self.trailingItemSpaceOffset = height.isLessThanOrEqualTo(0.0) ? 0.0 : -floorToScreenPixels(height / 2.0)
        transition.updateFrame(node: self.mainContainerNode, frame: CGRect(origin: CGPoint(x: 0.0, y: self.trailingItemSpaceOffset), size: self.mainContainerNode.bounds.size))
    }
    
    override public func cancelInsertionAnimations() {
        self.shadowNode.layer.removeAllAnimations()

        func process(node: ASDisplayNode) {
            if node === self.accessoryItemNode {
                return
            }

            if node !== self {
                switch node {
                case let node as ContextExtractedContentContainingNode:
                    process(node: node.contentNode)
                    return
                case _ as ContextControllerSourceNode, _ as ContextExtractedContentNode:
                    break
                default:
                    node.layer.removeAllAnimations()
                    node.layer.allowsGroupOpacity = false
                    return
                }
            }

            guard let subnodes = node.subnodes else {
                return
            }

            for subnode in subnodes {
                process(node: subnode)
            }
        }

        process(node: self)
    }
    
    override public func insertionAnimationDuration() -> Double? {
        return nil
    }
    
    override public func updateAnimationDuration() -> Double? {
        return nil
    }
    
    override public func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        super.animateInsertion(currentTimestamp, duration: duration, options: options)
        
        self.shadowNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        
        func process(node: ASDisplayNode) {
            if node === self.accessoryItemNode {
                return
            }
            
            if node !== self {
                switch node {
                case _ as ContextExtractedContentContainingNode, _ as ContextControllerSourceNode, _ as ContextExtractedContentNode:
                    break
                default:
                    node.layer.allowsGroupOpacity = true
                    node.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2, completion: { [weak node] _ in
                        node?.layer.allowsGroupOpacity = false
                    })
                    return
                }
            }
            
            guard let subnodes = node.subnodes else {
                return
            }
            
            for subnode in subnodes {
                process(node: subnode)
            }
        }
        
        process(node: self)
    }
    
    override public func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        super.animateRemoved(currentTimestamp, duration: duration)
        
        self.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { [weak self] _ in
            self?.allowsGroupOpacity = false
        })
        self.shadowNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
        self.layer.animateScale(from: 1.0, to: 0.1, duration: 0.15, removeOnCompletion: false)
        self.layer.animatePosition(from: CGPoint(), to: CGPoint(x: self.bounds.width / 2.0 - self.backgroundNode.frame.midX, y: self.backgroundNode.frame.midY), duration: 0.15, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true)
    }
    
    override public func animateAdded(_ currentTimestamp: Double, duration: Double) {
        super.animateAdded(currentTimestamp, duration: duration)
        
        if let subnodes = self.subnodes {
            for subnode in subnodes {
                let layer = subnode.layer
                layer.allowsGroupOpacity = true
                layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2, completion: { [weak layer] _ in
                    layer?.allowsGroupOpacity = false
                })
            }
        }
    }
    
    public func animateFromLoadingPlaceholder(delay: Double, transition: ContainedViewLayoutTransition) {
        guard let item = self.item else {
            return
        }
                        
        let incoming = item.message.effectivelyIncoming(item.context.account.peerId)
        transition.animatePositionAdditive(node: self, offset: CGPoint(x: incoming ? 30.0 : -30.0, y: -30.0), delay: delay)
        transition.animateTransformScale(node: self, from: CGPoint(x: 0.85, y: 0.85), delay: delay)
    }
    
    public final class AnimationTransitionTextInput {
        let backgroundView: UIView
        let contentView: UIView
        let sourceRect: CGRect
        let scrollOffset: CGFloat

        public init(backgroundView: UIView, contentView: UIView, sourceRect: CGRect, scrollOffset: CGFloat) {
            self.backgroundView = backgroundView
            self.contentView = contentView
            self.sourceRect = sourceRect
            self.scrollOffset = scrollOffset
        }
    }

    public func animateContentFromTextInputField(textInput: AnimationTransitionTextInput, transition: CombinedTransition) {
        let widthDifference = self.backgroundNode.frame.width - textInput.backgroundView.frame.width
        let heightDifference = self.backgroundNode.frame.height - textInput.backgroundView.frame.height

        if let type = self.backgroundNode.type {
            if case .none = type {
            } else {
                self.clippingNode.clipsToBounds = true
            }
        }
        transition.animateFrame(layer: self.clippingNode.layer, from: CGRect(origin: CGPoint(x: self.clippingNode.frame.minX, y: textInput.backgroundView.frame.minY), size: textInput.backgroundView.frame.size), completion: { [weak self] _ in
            guard let strongSelf = self else {
                return
            }
            strongSelf.clippingNode.clipsToBounds = false
        })

        transition.vertical.animateOffsetAdditive(layer: self.clippingNode.layer, offset: textInput.backgroundView.frame.minY - self.clippingNode.frame.minY)

        self.backgroundWallpaperNode.animateFrom(sourceView: textInput.backgroundView, transition: transition)
        self.backgroundNode.animateFrom(sourceView: textInput.backgroundView, transition: transition)
        
        if let suggestedPostInfoNode = self.suggestedPostInfoNode {
            transition.horizontal.animatePositionAdditive(layer: suggestedPostInfoNode.layer, offset: CGPoint(x: -widthDifference, y: 0.0))
            transition.horizontal.animateTransformScale(view: suggestedPostInfoNode.view, from: 0.001)
            suggestedPostInfoNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
        }

        for contentNode in self.contentNodes {
            if let contentNode = contentNode as? ChatMessageTextBubbleContentNode {
                let localSourceContentFrame = self.mainContextSourceNode.contentNode.view.convert(textInput.contentView.frame.offsetBy(dx: self.mainContextSourceNode.contentRect.minX, dy: self.mainContextSourceNode.contentRect.minY), to: contentNode.view)
                textInput.contentView.frame = localSourceContentFrame
                contentNode.animateFrom(sourceView: textInput.contentView, scrollOffset: textInput.scrollOffset, widthDifference: widthDifference, transition: transition)
            } else if let contentNode = contentNode as? ChatMessageWebpageBubbleContentNode {
                transition.vertical.animatePositionAdditive(node: contentNode, offset: CGPoint(x: 0.0, y: heightDifference))
            }
        }
    }
    
    public final class AnimationTransitionReplyPanel {
        public let titleView: UIView
        public let textView: UIView
        public let lineView: UIView
        public let imageView: UIView?
        public let relativeSourceRect: CGRect
        public let relativeTargetRect: CGRect

        public init(titleView: UIView, textView: UIView, lineView: UIView, imageView: UIView?, relativeSourceRect: CGRect, relativeTargetRect: CGRect) {
            self.titleView = titleView
            self.textView = textView
            self.lineView = lineView
            self.imageView = imageView
            self.relativeSourceRect = relativeSourceRect
            self.relativeTargetRect = relativeTargetRect
        }
    }

    public func animateReplyPanel(sourceReplyPanel: AnimationTransitionReplyPanel, transition: CombinedTransition) {
        if let replyInfoNode = self.replyInfoNode {
            let localRect = self.mainContextSourceNode.contentNode.view.convert(sourceReplyPanel.relativeSourceRect, to: replyInfoNode.view)
            let mappedPanel = ChatMessageReplyInfoNode.TransitionReplyPanel(
                titleView: sourceReplyPanel.titleView,
                textView: sourceReplyPanel.textView,
                lineView: sourceReplyPanel.lineView,
                imageView: sourceReplyPanel.imageView,
                relativeSourceRect: sourceReplyPanel.relativeSourceRect,
                relativeTargetRect: sourceReplyPanel.relativeTargetRect
            )
            let _ = replyInfoNode.animateFromInputPanel(sourceReplyPanel: mappedPanel, unclippedTransitionNode: self.mainContextSourceNode.contentNode, localRect: localRect, transition: transition)
        }
    }

    /// The voice message's play button, flying in from the recording blob the same way the blob flies: the caller
    /// moves it along the blob's path, and it shrinks from the blob's centre circle (`sourceSize`) to its own size on
    /// the same curve, appearing quickly as the blob fades out. So it animates from where the blob was even when the
    /// blob does not fly.
    public func animateFromMicInput(sourceSize: CGSize, transition: CombinedTransition) -> ContextExtractedContentContainingNode? {
        for contentNode in self.contentNodes {
            if let contentNode = contentNode as? ChatMessageFileBubbleContentNode {
                let statusContainerNode = contentNode.interactiveFileNode.statusContainerNode
                if sourceSize.width > 0.0, statusContainerNode.contentRect.width > 0.0 {
                    transition.vertical.animateTransformScale(node: statusContainerNode.contentNode, from: sourceSize.width / statusContainerNode.contentRect.width)
                }
                statusContainerNode.contentNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.06)
                
                contentNode.interactiveFileNode.animateSent()

                return statusContainerNode
            }
        }
        return nil
    }

    public func animateContentFromMediaInput(snapshotView: UIView, transition: CombinedTransition) {
        self.mainContextSourceNode.contentNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
    }
    
    public func animateContentFromGroupedMediaInput(transition: CombinedTransition) -> [CGRect] {
        self.mainContextSourceNode.contentNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
        
        var rects: [CGRect] = []
        for contentNode in self.contentNodes {
            if let contentNode = contentNode as? ChatMessageMediaBubbleContentNode {
                rects.append(contentNode.frame.offsetBy(dx: -self.clippingNode.frame.minX, dy: 0.0))
            }
        }
        return rects
    }
    
    public func animateInstantVideoFromSnapshot(snapshotView: UIView, transition: CombinedTransition) {
        for contentNode in self.contentNodes {
            if let contentNode = contentNode as? ChatMessageInstantVideoBubbleContentNode {
                snapshotView.frame = contentNode.interactiveVideoNode.view.convert(snapshotView.frame, from: self.view)
                contentNode.interactiveVideoNode.animateFromSnapshot(snapshotView: snapshotView, transition: transition)
                return
            }
        }
    }
    
    override public func didLoad() {
        super.didLoad()
        
        let recognizer = TapLongTapOrDoubleTapGestureRecognizer(target: self, action: #selector(self.tapLongTapOrDoubleTapGesture(_:)))
        recognizer.tapActionAtPoint = { [weak self] point in
            if let strongSelf = self {
                if let item = strongSelf.item, let subject = item.associatedData.subject, case let .messageOptions(_, _, info) = subject {
                    if case let .link(link) = info {
                        let options = Atomic<ChatControllerSubject.LinkOptions?>(value: nil)
                        link.options.start(next: { value in
                            let _ = options.swap(value)
                        }).dispose()
                        guard let options = options.with({ $0 }) else {
                            return .fail
                        }
                        if !options.hasAlternativeLinks {
                            return .fail
                        }
                        
                        for contentNode in strongSelf.contentNodes {
                            let contentNodePoint = strongSelf.view.convert(point, to: contentNode.view)
                            let tapAction = contentNode.tapActionAtPoint(contentNodePoint, gesture: .tap, isEstimating: true)
                            switch tapAction.content {
                            case .none:
                                break
                            case .ignore:
                                return .fail
                            case .url:
                                return .waitForSingleTap
                            default:
                                break
                            }
                        }
                    }
                    
                    return .fail
                }

                if let closeButtonNode = strongSelf.closeButtonNode {
                    if let _ = closeButtonNode.hitTest(strongSelf.view.convert(point, to: closeButtonNode.view), with: nil) {
                        return .fail
                    }
                }
                
                if let summarizeButtonNode = strongSelf.summarizeButtonNode, summarizeButtonNode.frame.contains(point) {
                    return .fail
                }
                
                if let shareButtonNode = strongSelf.shareButtonNode, shareButtonNode.frame.contains(point) {
                    return .fail
                }
                
                if let actionButtonsNode = strongSelf.actionButtonsNode {
                    if let _ = actionButtonsNode.hitTest(strongSelf.view.convert(point, to: actionButtonsNode.view), with: nil) {
                        return .fail
                    }
                }
                
                if let reactionButtonsNode = strongSelf.reactionButtonsNode {
                    if let _ = reactionButtonsNode.hitTest(strongSelf.view.convert(point, to: reactionButtonsNode.view), with: nil) {
                        return .fail
                    }
                }
                
                if let nameButtonNode = strongSelf.nameButtonNode, nameButtonNode.frame.contains(point) {
                    return .fail
                }
                
                if let credibilityButtonNode = strongSelf.credibilityButtonNode, credibilityButtonNode.frame.contains(point) {
                    return .fail
                }
                
                if let boostButtonNode = strongSelf.boostButtonNode, boostButtonNode.frame.contains(point) {
                    return .fail
                }
                
                if let rankButtonNode = strongSelf.rankButtonNode, rankButtonNode.frame.contains(point) {
                    return .fail
                }
                                                
                if let nameNode = strongSelf.nameNode, nameNode.frame.contains(point) {
                    if let item = strongSelf.item {
                        for attribute in item.message.attributes {
                            if let _ = attribute as? InlineBotMessageAttribute {
                                return .waitForSingleTap
                            }
                        }
                    }
                }
                if let threadInfoNode = strongSelf.threadInfoNode, threadInfoNode.frame.contains(point) {
                    if let _ = threadInfoNode.hitTest(strongSelf.view.convert(point, to: threadInfoNode.view), with: nil) {
                        return .fail
                    }
                }
                if let replyInfoNode = strongSelf.replyInfoNode, replyInfoNode.frame.contains(point) {
                    return .waitForSingleTap
                }
                if let unlockButtonNode = strongSelf.unlockButtonNode, unlockButtonNode.frame.contains(point) {
                    if let _ = unlockButtonNode.hitTest(strongSelf.view.convert(point, to: unlockButtonNode.view), with: nil) {
                        return .fail
                    }
                }
                if let forwardInfoNode = strongSelf.forwardInfoNode, forwardInfoNode.frame.contains(point) {
                    if forwardInfoNode.hasAction(at: strongSelf.view.convert(point, to: forwardInfoNode.view)) {
                        return .fail
                    } else {
                        return .waitForSingleTap
                    }
                }
                for contentNode in strongSelf.contentNodes {
                    let contentNodePoint = strongSelf.view.convert(point, to: contentNode.view)
                    let tapAction = contentNode.tapActionAtPoint(contentNodePoint, gesture: .tap, isEstimating: true)
                    switch tapAction.content {
                    case .none:
                        if let _ = strongSelf.item?.controllerInteraction.tapMessage {
                            return .waitForSingleTap
                        }
                        break
                    case .ignore:
                        return .fail
                    case .url, .phone, .peerMention, .textMention, .botCommand, .hashtag, .instantPage, .wallpaper, .theme, .call, .conferenceCall, .openMessage, .timecode, .bankCard, .tonAddress, .tooltip, .openPollResults, .copy, .largeEmoji, .customEmoji, .date, .custom, .externalInstantPage:
                        return .waitForSingleTap
                    }
                }
                
                // Nothing of the bubble's own under the finger: a host taking such taps gets them at once, with
                // this recogniser out of the way (it would otherwise begin on the lift, waiting for a double tap).
                if strongSelf.item?.associatedData.hostHandlesGestures == true {
                    return .fail
                }
                
                if !strongSelf.pressFrame().contains(point) {
                    return .waitForDoubleTap
                }
                
                if strongSelf.currentMessageEffect() != nil {
                    return .waitForDoubleTap
                }
            }
            
            return .waitForDoubleTap
        }
        recognizer.longTap = { [weak self] point, recognizer in
            guard let strongSelf = self else {
                return
            }

            if let action = strongSelf.gestureRecognized(gesture: .longTap, location: point, recognizer: recognizer) {
                switch action {
                case let .action(f):
                    if let actionWithLongTapRecognizer = f.actionWithLongTapRecognizer {
                        actionWithLongTapRecognizer(recognizer)
                    } else {
                        f.action()
                    }
                case let .optionalAction(f):
                    f()
                    recognizer.cancel()
                case .openContextMenu:
                    break
                }
            }
        }
        recognizer.secondaryTap = { [weak self] point, recognizer in
            self?.secondaryTapped(at: point, recognizer: recognizer)
        }
        recognizer.highlight = { [weak self] point in
            if let strongSelf = self, strongSelf.selectionNode == nil {
                if let replyInfoNode = strongSelf.replyInfoNode {
                    var translatedPoint: CGPoint?
                    let convertedNodeFrame = replyInfoNode.view.convert(replyInfoNode.bounds, to: strongSelf.view)
                    if let point = point, convertedNodeFrame.insetBy(dx: -4.0, dy: -4.0).contains(point) {
                        translatedPoint = strongSelf.view.convert(point, to: replyInfoNode.view)
                    }
                    replyInfoNode.updateTouchesAtPoint(translatedPoint)
                }
                if let forwardInfoNode = strongSelf.forwardInfoNode {
                    var translatedPoint: CGPoint?
                    let convertedNodeFrame = forwardInfoNode.view.convert(forwardInfoNode.bounds, to: strongSelf.view)
                    if let point = point, convertedNodeFrame.insetBy(dx: -4.0, dy: -4.0).contains(point) {
                        translatedPoint = strongSelf.view.convert(point, to: forwardInfoNode.view)
                    }
                    forwardInfoNode.updateTouchesAtPoint(translatedPoint)
                }
                for contentNode in strongSelf.contentNodes {
                    var translatedPoint: CGPoint?
                    let convertedNodeFrame = contentNode.view.convert(contentNode.bounds, to: strongSelf.view)
                    if let point = point, convertedNodeFrame.insetBy(dx: -4.0, dy: -4.0).contains(point) {
                        translatedPoint = strongSelf.view.convert(point, to: contentNode.view)
                    }
                    contentNode.updateTouchesAtPoint(translatedPoint)
                }
            }
        }
        self.tapRecognizer = recognizer
        self.view.addGestureRecognizer(recognizer)
        self.view.isExclusiveTouch = true

        let replyRecognizer = ChatSwipeToReplyRecognizer(target: self, action: #selector(self.swipeToReplyGesture(_:)))
        if let item = self.item {
            let _ = item
            replyRecognizer.allowBothDirections = false//!item.context.sharedContext.immediateExperimentalUISettings.unidirectionalSwipeToReply
            self.view.disablesInteractiveTransitionGestureRecognizer = false//!item.context.sharedContext.immediateExperimentalUISettings.unidirectionalSwipeToReply
        }
        replyRecognizer.shouldBegin = { [weak self, weak replyRecognizer] in
            if let strongSelf = self, let item = strongSelf.item {
                if strongSelf.selectionNode != nil {
                    return false
                }
                // A drag the content claims for itself (a message widget's touch-action) is not a swipe.
                if let location = replyRecognizer?.location(in: strongSelf.view), strongSelf.contentNodes.contains(where: { $0.claimsHorizontalDrag(at: strongSelf.view.convert(location, to: $0.view)) }) {
                    return false
                }
                for media in item.content.firstMessage.media {
                    if let _ = media as? TelegramMediaExpiredContent {
                        return false
                    }
                    else if let media = media as? TelegramMediaAction {
                        if case .phoneCall = media.action {
                        } else if case .conferenceCall = media.action {
                        } else if case .gramTransfer = media.action {
                        } else {
                            return false
                        }
                    }
                }
                
                if case let .replyThread(replyThreadMessage) = item.chatLocation, replyThreadMessage.isChannelPost, replyThreadMessage.peerId != item.content.firstMessage.id.peerId {
                    return false
                }
                
                let action = item.controllerInteraction.canSetupReply(item.message)
                strongSelf.currentSwipeAction = action
                if case .none = action {
                    return false
                } else {
                    return true
                }
            }
            return false
        }
        self.replyRecognizer = replyRecognizer
        self.view.addGestureRecognizer(replyRecognizer)
        
        if let item = self.item, let subject = item.associatedData.subject, case let .messageOptions(_, _, info) = subject {
            if case .link = info {
            } else {
                self.tapRecognizer?.isEnabled = false
            }
            self.replyRecognizer?.isEnabled = false
        }
    }
    
    private func internalUpdateLayout() {
        if let inputParams = self.currentInputParams, self.currentApplyParams != nil {
            let (_, applyLayout) = self.asyncLayout()(inputParams.item, inputParams.params, inputParams.mergedTop, inputParams.mergedBottom, inputParams.dateHeaderAtBottom)
            applyLayout(.None, ListViewItemApply(timestamp: nil), false)
        }
    }
    
    override public func asyncLayout() -> (_ item: ChatMessageItem, _ params: ListViewItemLayoutParams, _ mergedTop: ChatMessageMerge, _ mergedBottom: ChatMessageMerge, _ dateHeaderAtBottom: ChatMessageHeaderSpec) -> (ListViewItemNodeLayout, (ListViewItemUpdateAnimation, ListViewItemApply, Bool) -> Void) {
        var currentContentClassesPropertiesAndLayouts: [(Message, AnyClass, Bool, Int?, (_ item: ChatMessageBubbleContentItem, _ layoutConstants: ChatMessageItemLayoutConstants, _ preparePosition: ChatMessageBubblePreparePosition, _ messageSelection: Bool?, _ constrainedSize: CGSize, _ avatarInset: CGFloat) -> (ChatMessageBubbleContentProperties, CGSize?, CGFloat, (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))))] = []
        for contentNode in self.contentNodes {
            if let message = contentNode.item?.message {
                currentContentClassesPropertiesAndLayouts.append((message, type(of: contentNode) as AnyClass, contentNode.supportsMosaic, contentNode.index, contentNode.asyncLayoutContent()))
            } else {
                assertionFailure()
            }
        }
        
        let authorNameLayout = TextNode.asyncLayout(self.nameNode)
        let bubblelessHeaderDateLayout = self.bubblelessHeaderDateNode.map { TextNode.asyncLayout($0) }
        let bubblelessHeaderViewsLayout = self.bubblelessHeaderViewsNode.map { TextNode.asyncLayout($0) }
        let viaMeasureLayout = TextNode.asyncLayout(self.viaMeasureNode)
        let rankBadgeLayout = TextNode.asyncLayout(self.rankBadgeNode)
        let ephemeralBadgeLayout = TextNode.asyncLayout(self.ephemeralBadgeTextNode)
        let boostBadgeLayout = TextNode.asyncLayout(self.boostBadgeNode)
        let threadInfoLayout = ChatMessageThreadInfoNode.asyncLayout(self.threadInfoNode)
        let forwardInfoLayout = ChatMessageForwardInfoNode.asyncLayout(self.forwardInfoNode)
        let replyInfoLayout = ChatMessageReplyInfoNode.asyncLayout(self.replyInfoNode)
        let actionButtonsLayout = ChatMessageActionButtonsNode.asyncLayout(self.actionButtonsNode)
        let reactionButtonsLayout = ChatMessageReactionButtonsNode.asyncLayout(self.reactionButtonsNode)
        let unlockButtonLayout = ChatMessageUnlockMediaNode.asyncLayout(self.unlockButtonNode)
        let mediaInfoLayout = ChatMessageStarsMediaInfoNode.asyncLayout(self.mediaInfoNode)
        
        let mosaicStatusLayout = ChatMessageDateAndStatusNode.asyncLayout(self.mosaicStatusNode)
        
        let layoutConstants = self.layoutConstants
        
        let currentItem = self.appliedItem
        let currentForwardInfo = self.appliedForwardInfo
        
        let isSelected = self.selectionNode?.selected
        // Without bubbles a round video playing at full size takes the avatar column unless its transcription is
        // expanded; read only while the node shows a message without a bubble.
        let hasExpandedInstantVideoTranscription = self.item?.bubbleStyle.isBubbleless == true && self.contentNodes.contains(where: { ($0 as? ChatMessageInstantVideoBubbleContentNode)?.hasExpandedAudioTranscription == true })
        
        let weakSelf = Weak(self)
        
        let makeSuggestedPostInfoNodeLayout: ChatMessageSuggestedPostInfoNode.AsyncLayout = ChatMessageSuggestedPostInfoNode.asyncLayout(self.suggestedPostInfoNode)
        
        return { item, params, mergedTop, mergedBottom, dateHeaderAtBottom in
            let layoutConstants = chatMessageItemLayoutConstants(layoutConstants, params: params, presentationData: item.presentationData)
            return ChatMessageBubbleItemNode.beginLayout(
                selfReference: weakSelf,
                item: item,
                params: params,
                mergedTop: mergedTop,
                mergedBottom: mergedBottom,
                dateHeaderAtBottom: dateHeaderAtBottom,
                currentContentClassesPropertiesAndLayouts: currentContentClassesPropertiesAndLayouts,
                authorNameLayout: authorNameLayout,
                bubblelessHeaderDateLayout: bubblelessHeaderDateLayout,
                bubblelessHeaderViewsLayout: bubblelessHeaderViewsLayout,
                viaMeasureLayout: viaMeasureLayout,
                rankBadgeLayout: rankBadgeLayout,
                ephemeralBadgeLayout: ephemeralBadgeLayout,
                boostBadgeLayout: boostBadgeLayout,
                threadInfoLayout: threadInfoLayout,
                forwardInfoLayout: forwardInfoLayout,
                replyInfoLayout: replyInfoLayout,
                actionButtonsLayout: actionButtonsLayout,
                reactionButtonsLayout: reactionButtonsLayout,
                unlockButtonLayout: unlockButtonLayout,
                mediaInfoLayout: mediaInfoLayout,
                mosaicStatusLayout: mosaicStatusLayout,
                makeSuggestedPostInfoNodeLayout: makeSuggestedPostInfoNodeLayout,
                layoutConstants: layoutConstants,
                currentItem: currentItem,
                currentForwardInfo: currentForwardInfo,
                isSelected: isSelected,
                hasExpandedInstantVideoTranscription: hasExpandedInstantVideoTranscription
            )
        }
    }
    
    private static func beginLayout(
        selfReference: Weak<ChatMessageBubbleItemNode>,
        item: ChatMessageItem,
        params: ListViewItemLayoutParams,
        mergedTop: ChatMessageMerge,
        mergedBottom: ChatMessageMerge,
        dateHeaderAtBottom: ChatMessageHeaderSpec,
        currentContentClassesPropertiesAndLayouts: [(Message, AnyClass, Bool, Int?, (_ item: ChatMessageBubbleContentItem, _ layoutConstants: ChatMessageItemLayoutConstants, _ preparePosition: ChatMessageBubblePreparePosition, _ messageSelection: Bool?, _ constrainedSize: CGSize, _ avatarInset: CGFloat) -> (ChatMessageBubbleContentProperties, CGSize?, CGFloat, (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))))],
        authorNameLayout: (TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode),
        bubblelessHeaderDateLayout: ((TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode))?,
        bubblelessHeaderViewsLayout: ((TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode))?,
        viaMeasureLayout: (TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode),
        rankBadgeLayout: (TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode),
        ephemeralBadgeLayout: (TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode),
        boostBadgeLayout: (TextNodeLayoutArguments) -> (TextNodeLayout, () -> TextNode),
        threadInfoLayout: (ChatMessageThreadInfoNode.Arguments) -> (CGSize, (Bool) -> ChatMessageThreadInfoNode),
        forwardInfoLayout: (AccountContext, ChatPresentationData, PresentationStrings, ChatMessageForwardInfoType, EnginePeer?, String?, String?, String?, ChatMessageForwardInfoNode.StoryData?, CGSize) -> (CGSize, (CGFloat) -> ChatMessageForwardInfoNode),
        replyInfoLayout: (ChatMessageReplyInfoNode.Arguments) -> (CGSize, (CGSize, Bool, ListViewItemUpdateAnimation) -> ChatMessageReplyInfoNode),
        actionButtonsLayout: (AccountContext, ChatPresentationThemeData, PresentationChatBubbleCorners, PresentationStrings, WallpaperBackgroundNode?, ReplyMarkupMessageAttribute, [EngineMemoryBuffer: ChatMessageActionButtonsNode.CustomInfo], EngineMessage, CGFloat) -> (minWidth: CGFloat, layout: (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageActionButtonsNode)),
        reactionButtonsLayout: (ChatMessageReactionButtonsNode.Arguments) -> (minWidth: CGFloat, layout: (CGFloat) -> (size: CGSize, apply: (ListViewItemUpdateAnimation) -> ChatMessageReactionButtonsNode)),
        unlockButtonLayout: (ChatMessageUnlockMediaNode.Arguments) -> (CGSize, (Bool) -> ChatMessageUnlockMediaNode),
        mediaInfoLayout: (ChatMessageStarsMediaInfoNode.Arguments) -> (CGSize, (Bool) -> ChatMessageStarsMediaInfoNode),
        mosaicStatusLayout: (ChatMessageDateAndStatusNode.Arguments) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageDateAndStatusNode)),
        makeSuggestedPostInfoNodeLayout: ChatMessageSuggestedPostInfoNode.AsyncLayout,
        layoutConstants: ChatMessageItemLayoutConstants,
        currentItem: ChatMessageItem?,
        currentForwardInfo: ChatMessageAppliedForwardInfo?,
        isSelected: Bool?,
        hasExpandedInstantVideoTranscription: Bool
    ) -> (ListViewItemNodeLayout, (ListViewItemUpdateAnimation, ListViewItemApply, Bool) -> Void) {
        let isPreview = item.presentationData.isPreview
        let accessibilityData = ChatMessageAccessibilityData(item: item, isSelected: isSelected)
        let isSidePanelOpen = item.controllerInteraction.isSidePanelOpen
        
        let fontSize = floor(item.presentationData.fontSize.baseDisplaySize * 14.0 / 17.0)
        let nameFont = Font.semibold(fontSize)
        let regularFont = Font.regular(fontSize)

        let inlineBotPrefixFont = Font.regular(fontSize - 1.0)
        let boostBadgeFont = Font.regular(fontSize - 1.0)
        
        let baseWidth = params.width - params.leftInset - params.rightInset
        
        let content = item.content
        let firstMessage = content.firstMessage
        let incoming = item.content.effectivelyIncoming(item.context.account.peerId, associatedData: item.associatedData)
        
        let bubbleStyle = item.bubbleStyle
        var layoutConstants = bubbleStyle.isBubbleless ? chatMessageBubblelessLayoutConstants(layoutConstants, mainRadius: item.presentationData.chatBubbleCorners.mainRadius, isCard: bubbleStyle == .bubblelessCard) : layoutConstants
        // Without bubbles a channel without profiles has no avatar column to carry a follow-up post's time, so its posts
        // keep their header on every post.
        var isBubblelessChannelPost = false
        if bubbleStyle.isBubbleless {
            isBubblelessChannelPost = chatMessageBubblelessIsChannelPostWithoutProfiles(chatPeer: firstMessage.peers[firstMessage.id.peerId].flatMap({ EnginePeer($0) }))
        }
        
        let messageTheme = incoming ? item.presentationData.theme.theme.chat.message.incoming : item.presentationData.theme.theme.chat.message.outgoing
        let ephemeralBadgeMessage = content.first(where: { message, _ in
            return Namespaces.Message.allEphemeral.contains(message.id.namespace) || Namespaces.Message.allWelcomeMessages.contains(message.id.namespace)
        })?.0
        let isEphemeralMessage = ephemeralBadgeMessage != nil
        let isEphemeralBroadcastMessage: Bool
        if isEphemeralMessage, let channel = firstMessage.peers[firstMessage.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
            isEphemeralBroadcastMessage = true
        } else {
            isEphemeralBroadcastMessage = false
        }
        let ephemeralBadgeHeight: CGFloat = 17.0
        let ephemeralBadgeHorizontalInset: CGFloat = 5.0
        let ephemeralBadgeIconSize = CGSize(width: 14.0, height: 17.0)
        let ephemeralBadgeIconSpacing: CGFloat = 3.0

        let ephemeralBadgeText: String?
        if let subject = item.associatedData.subject, case let .messageOptions(_, _, info) = subject, case .forward = info {
            ephemeralBadgeText = nil
        } else if isEphemeralMessage {
            if incoming {
                ephemeralBadgeText = item.presentationData.strings.Chat_EphemeralMessage_BadgeYou
            } else {
                var botPeerId: PeerId?
                let ephemeralMessage = ephemeralBadgeMessage ?? firstMessage
                for attribute in ephemeralMessage.attributes {
                    if let attribute = attribute as? EphemeralOutgoingMessageAttribute {
                        botPeerId = attribute.botPeerId
                        break
                    } else if let attribute = attribute as? EphemeralMessageAttribute {
                        botPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(attribute.receiverId))
                    } else if let attribute = attribute as? EphemeralReplacementMessageAttribute {
                        botPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(attribute.receiverId))
                    }
                }

                let botPeer = botPeerId.flatMap { ephemeralMessage.peers[$0] }
                let botName: String
                if let addressName = botPeer?.addressName, !addressName.isEmpty {
                    botName = "@\(addressName)"
                } else if let botPeer {
                    botName = EnginePeer(botPeer).compactDisplayTitle
                } else {
                    botName = "bot"
                }
                ephemeralBadgeText = item.presentationData.strings.Chat_EphemeralMessage_Badge(botName).string
            }
        } else {
            ephemeralBadgeText = nil
        }
        
        var sourceReference: SourceReferenceMessageAttribute?
        for attribute in item.content.firstMessage.attributes {
            if let attribute = attribute as? SourceReferenceMessageAttribute {
                sourceReference = attribute
                break
            }
        }
        let sourceAuthorInfo = item.content.firstMessage.sourceAuthorInfo
        
        var isCrosspostFromChannel = false
        if let _ = sourceReference {
            if !firstMessage.id.peerId.isRepliesOrSavedMessages(accountPeerId: item.context.account.peerId) {
                isCrosspostFromChannel = true
            }
        }
        
        var effectiveAuthor: Peer?
        var overrideEffectiveAuthor = false
        var ignoreForward = false
        var displayAuthorInfo: Bool
        var ignoreNameHiding = false
        
        var avatarInset: CGFloat
        var hasAvatar = false
        
        var allowFullWidth = false
        let chatLocationPeerId: PeerId = item.chatLocation.peerId ?? item.content.firstMessage.id.peerId
        
        /*let isInlinePage = false
        for attribute in item.message.attributes {
            if attribute is RichTextMessageAttribute {
                allowFullWidth = true
                isInlinePage = true
                break
            }
        }*/
                
        do {
            let peerId = chatLocationPeerId
            
            if let subject = item.associatedData.subject, case let .messageOptions(_, _, info) = subject, case .forward = info {
                displayAuthorInfo = false
            } else if item.message.id.peerId.isRepliesOrSavedMessages(accountPeerId: item.context.account.peerId) {
                if let forwardInfo = item.content.firstMessage.forwardInfo {
                    effectiveAuthor = forwardInfo.author
                    
                    if let sourceAuthorInfo, let originalAuthorId = sourceAuthorInfo.originalAuthor, let peer = item.message.peers[originalAuthorId] {
                        effectiveAuthor = peer
                    } else if let sourceAuthorInfo, let originalAuthorName = sourceAuthorInfo.originalAuthorName {
                        effectiveAuthor = TelegramUser(id: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(Int64(originalAuthorName.persistentHashValue % 32))), accessHash: nil, firstName: originalAuthorName, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                    } else {
                        ignoreForward = true
                        if effectiveAuthor == nil, let authorSignature = forwardInfo.authorSignature {
                            effectiveAuthor = TelegramUser(id: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(Int64(authorSignature.persistentHashValue % 32))), accessHash: nil, firstName: authorSignature, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                        }
                    }
                }
                displayAuthorInfo = !mergedTop.merged && incoming && effectiveAuthor != nil
            } else if isCrosspostFromChannel, let sourceReference = sourceReference, let source = firstMessage.peers[sourceReference.messageId.peerId] {
                if firstMessage.forwardInfo?.author?.id == source.id {
                    ignoreForward = true
                }
                effectiveAuthor = source
                displayAuthorInfo = !mergedTop.merged && incoming && effectiveAuthor != nil
            } else if let forwardInfo = item.content.firstMessage.forwardInfo, forwardInfo.flags.contains(.isImported), let author = forwardInfo.author {
                ignoreForward = true
                effectiveAuthor = author
                displayAuthorInfo = !mergedTop.merged && incoming
            } else if let forwardInfo = item.content.firstMessage.forwardInfo, forwardInfo.flags.contains(.isImported), let authorSignature = forwardInfo.authorSignature {
                ignoreForward = true
                effectiveAuthor = TelegramUser(id: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(Int64(authorSignature.persistentHashValue % 32))), accessHash: nil, firstName: authorSignature, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                displayAuthorInfo = !mergedTop.merged && incoming
            } else if let _ = item.content.firstMessage.adAttribute, let author = item.content.firstMessage.author {
                ignoreForward = true
                effectiveAuthor = author
                displayAuthorInfo = !mergedTop.merged && incoming
            } else if let _ = item.content.firstMessage.guestChatAttribute {
                effectiveAuthor = firstMessage.author
                displayAuthorInfo = !mergedTop.merged && incoming
                hasAvatar = true
            } else {
                effectiveAuthor = firstMessage.author
                
                var allowAuthor = incoming
                
                if let author = firstMessage.author, author is TelegramChannel, !incoming || item.presentationData.isPreview {
                    allowAuthor = true
                    ignoreNameHiding = true
                }
                
                if let subject = item.associatedData.subject, case let .customChatContents(contents) = subject, case .hashTagSearch = contents.kind {
                    ignoreNameHiding = true
                }
                
                if bubbleStyle.isBubbleless {
                    // Without bubbles every incoming run is headed by its author, in a chat with a person too.
                    displayAuthorInfo = chatMessageBubblelessHeadsRow(isMergedWithPrevious: mergedTop.merged, isChannelPostWithoutProfiles: isBubblelessChannelPost, chatPeerId: peerId) && allowAuthor && effectiveAuthor != nil
                } else {
                    displayAuthorInfo = !mergedTop.merged && allowAuthor && peerId.isGroupOrChannel && effectiveAuthor != nil
                }
                if let forwardInfo = firstMessage.forwardInfo, forwardInfo.psaType != nil {
                    displayAuthorInfo = false
                }
                
                var isMonoForum = false
                if let peer = firstMessage.peers[firstMessage.id.peerId] as? TelegramChannel {
                    if peer.isMonoForum {
                        isMonoForum = true
                    }
                }
                if isMonoForum {
                    if case let .replyThread(replyThreadMessage) = item.chatLocation, firstMessage.effectivelyIncoming(item.context.account.peerId), item.effectiveAuthorId == PeerId(replyThreadMessage.threadId) {
                        displayAuthorInfo = false
                    }
                }
            }
            
            if let channel = firstMessage.peers[firstMessage.id.peerId] as? TelegramChannel, case let .broadcast(info) = channel.info {
                if isEphemeralMessage {
                    overrideEffectiveAuthor = true
                } else if info.flags.contains(.messagesShouldHaveProfiles) && !item.presentationData.isPreview {
                    var allowAuthor = incoming
                    overrideEffectiveAuthor = true
                    
                    if let author = firstMessage.author, author is TelegramChannel, !incoming {
                        allowAuthor = true
                        ignoreNameHiding = true
                    }
                    
                    if let subject = item.associatedData.subject, case let .customChatContents(contents) = subject, case .hashTagSearch = contents.kind {
                        ignoreNameHiding = true
                    }
                    
                    displayAuthorInfo = !mergedTop.merged && allowAuthor && peerId.isGroupOrChannel && effectiveAuthor != nil
                    if let forwardInfo = firstMessage.forwardInfo, forwardInfo.psaType != nil {
                        displayAuthorInfo = false
                    }
                }
            }
        
            if !peerId.isRepliesOrSavedMessages(accountPeerId: item.context.account.peerId) {
                if peerId.isGroupOrChannel && effectiveAuthor != nil {
                    var isBroadcastChannel = false
                    var isMonoForum = false
                    if let peer = firstMessage.peers[firstMessage.id.peerId] as? TelegramChannel {
                        if case .broadcast = peer.info {
                            isBroadcastChannel = true
                            allowFullWidth = true
                        } else if peer.isMonoForum {
                            isMonoForum = true
                        }
                    }
                    
                    if case let .replyThread(replyThreadMessage) = item.chatLocation, replyThreadMessage.isChannelPost, replyThreadMessage.effectiveTopId == firstMessage.id {
                        isBroadcastChannel = true
                    }
                    
                    if !isBroadcastChannel {
                        hasAvatar = incoming
                    } else if case .customChatContents = item.chatLocation {
                        hasAvatar = false
                    } else if overrideEffectiveAuthor {
                        hasAvatar = true
                    }
                    
                    if isMonoForum {
                        if case .replyThread = item.chatLocation {
                            hasAvatar = false
                        }
                    }
                }
            } else if incoming {
                hasAvatar = true
            }
            // Without bubbles a person's messages in a chat with them carry their avatar (see `ChatMessageItemImpl`); a
            // bot's do not.
            if bubbleStyle.isBubbleless, effectiveAuthor != nil, chatMessageBubblelessPrivateChatHasAvatar(style: bubbleStyle, isPreview: isPreview, chatPeer: firstMessage.peers[peerId].flatMap({ EnginePeer($0) })) {
                hasAvatar = true
            }
            
            if let subject = item.associatedData.subject, case let .customChatContents(contents) = subject, case .hashTagSearch = contents.kind {
                hasAvatar = true
            }
        }
        
        if isPreview, let peer = firstMessage.peers[firstMessage.id.peerId] as? TelegramUser, peer.firstName == nil {
            hasAvatar = false
            effectiveAuthor = nil
        }
        if isEphemeralBroadcastMessage {
            hasAvatar = false
        }
        
        var isInstantVideo = false
        if let forwardInfo = item.content.firstMessage.forwardInfo, forwardInfo.source == nil, forwardInfo.author?.id.namespace == Namespaces.Peer.CloudUser {
            for media in item.content.firstMessage.media {
                if let file = media as? TelegramMediaFile {
                    if file.isInstantVideo {
                        isInstantVideo = true
                    }
                    break
                }
            }
        }
        
        avatarInset = hasAvatar ? layoutConstants.avatarInset : 0.0
        if isSidePanelOpen {
            avatarInset = 0.0
        }
        
        let isFailed = item.content.firstMessage.effectivelyFailed(timestamp: item.context.account.network.getApproximateRemoteTimestamp())

        // Resolved here rather than at its point of use below, because allowFullWidth and
        // needsShareButton are both consumed before the bubble width is computed. The function
        // depends only on `item`, so hoisting it is safe.
        let (contentNodeMessagesAndClasses, needSeparateContainers, needReactions, isUnsupportedContent) = contentNodeMessagesAndClassesForItem(item)

        var needsShareButton = false
        var needsSummarizeButton = false
    
        if incoming, case let .customChatContents(contents) = item.associatedData.subject, case .hashTagSearch = contents.kind {
            needsShareButton = true
        } else if case .pinnedMessages = item.associatedData.subject {
            needsShareButton = true
            for media in item.message.media {
                if let _ = media as? TelegramMediaExpiredContent {
                    needsShareButton = false
                    break
                }
            }
        } else if case let .replyThread(replyThreadMessage) = item.chatLocation, replyThreadMessage.effectiveTopId == item.message.id {
            needsShareButton = false
            allowFullWidth = true
        } else if isFailed || Namespaces.Message.allNonRegular.contains(item.message.id.namespace) {
            needsShareButton = false
        } else if item.message.id.peerId == item.context.account.peerId {
            if let _ = sourceReference {
                needsShareButton = true
            }
        } else if item.message.id.peerId.isRepliesOrVerificationCodes {
            needsShareButton = false
        } else if incoming {
            if let _ = sourceReference {
                needsShareButton = true
            }
            
            if let _ = item.message.attributes.first(where: { $0 is SummarizationMessageAttribute }) {
                needsSummarizeButton = true
            }
            
            if let peer = item.message.peers[item.message.id.peerId] {
                if let channel = peer as? TelegramChannel {
                    if case .broadcast = channel.info {
                        needsShareButton = true
                    }
                }
            }
            
            if let info = item.message.forwardInfo {
                if let author = info.author as? TelegramUser, let _ = author.botInfo, !item.message.media.isEmpty && !(item.message.media.first is TelegramMediaAction) {
                    needsShareButton = true
                } else if let author = info.author as? TelegramChannel, case .broadcast = author.info {
                    needsShareButton = true
                }
            }
            
            if !needsShareButton, let author = item.message.author as? TelegramUser, let _ = author.botInfo {
                if !item.message.media.isEmpty && !(item.message.media.first is TelegramMediaAction) {
                    needsShareButton = true
                } else if author.id == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(92386307)) || author.id == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(6435149744)) {
                    needsShareButton = true
                }
            }
            var mayHaveSeparateCommentsButton = false
            if !needsShareButton {
                loop: for media in item.message.media {
                    if media is TelegramMediaGame || media is TelegramMediaInvoice {
                        needsShareButton = true
                        break loop
                    } else if let media = media as? TelegramMediaWebpage, case .Loaded = media.content {
                        needsShareButton = true
                        break loop
                    }
                }
            } else {
                loop: for media in item.message.media {
                    if media is TelegramMediaAction {
                        needsShareButton = false
                        needsSummarizeButton = false
                        break loop
                    } else if let media = media as? TelegramMediaFile, media.isInstantVideo {
                        mayHaveSeparateCommentsButton = true
                        break loop
                    }
                }
            }
            
            if item.associatedData.hidesShareButton {
                // A feed row: the host offers its own ways to share.
                needsShareButton = false
                needsSummarizeButton = false
            }
            
            if (item.associatedData.isCopyProtectionEnabled || item.message.isCopyProtected() || item.message.containsSecretMedia) {
                if mayHaveSeparateCommentsButton && hasCommentButton(item: item) {
                } else {
                    needsShareButton = false
                    needsSummarizeButton = false
                }
            }
        }
        
        if isPreview {
            needsShareButton = false
            needsSummarizeButton = false
        }
        let isAd = item.content.firstMessage.adAttribute != nil
        if isAd {
            needsShareButton = true
        }
        for attribute in item.content.firstMessage.attributes {
            if let attribute = attribute as? RestrictedContentMessageAttribute, attribute.platformText(platform: "ios", contentSettings: item.context.currentContentSettings.with { $0 }) != nil {
                needsShareButton = false
                needsSummarizeButton = false
            }
        }
        
        if let subject = item.associatedData.subject, case .messageOptions = subject {
            needsShareButton = false
        }
        if isEphemeralMessage {
            needsShareButton = false
        }
        
        /*if isInlinePage {
            needsShareButton = false
        }*/

        // Unsupported content draws a full-width service banner with no bubble behind it. There is
        // nothing to share or summarize in a message this client cannot decode, and the banner
        // reads as a strip across the line rather than a bubble sized to its text.
        if isUnsupportedContent {
            needsShareButton = false
            needsSummarizeButton = false
            allowFullWidth = true
        }

        // A widget message (messageMediaWidget) is an interactive surface of its own: no share button beside it (it is
        // shared from its menu), and it may take the full width, as a channel post does (a widget of width 0 is as wide
        // as its bubble).
        if item.message.media.contains(where: { $0 is TelegramMediaWidget }) {
            needsShareButton = false
            allowFullWidth = true
        }
        
        // Without bubbles there is no share button beside incoming messages: sharing stays in the context menu. An ad
        // keeps its close and more buttons there.
        if bubbleStyle.isBubbleless && !isAd {
            needsShareButton = false
        }

        var tmpWidth: CGFloat
        if allowFullWidth {
            tmpWidth = baseWidth
            if (needsShareButton && !isSidePanelOpen) || isAd {
                tmpWidth -= 45.0
            } else {
                tmpWidth -= 3.0
            }
        } else {
            tmpWidth = layoutConstants.bubble.maximumWidthFill.widthFor(baseWidth)
            if ((needsShareButton && !isSidePanelOpen) || isAd) && tmpWidth + 32.0 > baseWidth {
                tmpWidth = baseWidth - 32.0
            }
        }
        
        var deliveryFailedInset: CGFloat = 0.0
        if isFailed {
            // Without bubbles the icon stands where the bubble's edge would be, so the bubble moves in by the icon and a
            // gap. Your own messages keep their bubbles, so this reads the mode rather than the style.
            deliveryFailedInset += item.presentationData.chatBubbleCorners.bubbleMode ? 24.0 : chatMessageBubblelessDeliveryFailedInset
        }
        
        tmpWidth -= deliveryFailedInset

        var maximumContentWidth = floor(tmpWidth - layoutConstants.bubble.edgeInset * 3.0 - layoutConstants.bubble.contentInsets.left - layoutConstants.bubble.contentInsets.right - avatarInset)
        if (needsShareButton && !isSidePanelOpen) {
            maximumContentWidth -= 10.0
        }
        
        // Without a bubble the content sits on the text column. In selection mode the column makes room for the
        // checkmark, from the item's own selection state, so entering selection lays it out once.
        let bubblelessColumn: (originX: CGFloat, width: CGFloat)?
        if bubbleStyle.isBubbleless {
            var inSelection = false
            switch item.content {
            case let .message(_, _, selection, _, _):
                if case .selectable = selection {
                    inSelection = true
                }
            case let .group(messages):
                inSelection = messages.contains(where: { message in
                    if case .selectable = message.2 {
                        return true
                    } else {
                        return false
                    }
                })
            }
            // A round video playing at full size slides the run's avatar away and takes its column too.
            var videoTakesAvatarColumn = false
            if hasAvatar && !isSidePanelOpen && item.associatedData.currentlyPlayingMessageId == item.message.index && !hasExpandedInstantVideoTranscription && (item.message.minAutoremoveOrClearTimeout != viewOnceTimeout || item.associatedData.isStandalone) {
                videoTakesAvatarColumn = item.message.media.contains(where: { ($0 as? TelegramMediaFile)?.isInstantVideo == true })
            }
            bubblelessColumn = chatMessageBubblelessColumn(baseWidth: baseWidth, leftInset: params.leftInset, hasAvatarColumn: hasAvatar && !isSidePanelOpen && !videoTakesAvatarColumn, inSelection: inSelection, deliveryFailedInset: deliveryFailedInset, hasSideButtons: chatMessageBubblelessHasSideButtons(needsShareButton: needsShareButton, needsSummarizeButton: needsSummarizeButton, isAd: isAd, isSidePanelOpen: isSidePanelOpen), widthFill: layoutConstants.bubble.maximumWidthFill)
        } else {
            bubblelessColumn = nil
        }
        // The side buttons stand in one column past the widest the content can be, instead of following each message's
        // own width.
        var bubblelessSideButtonsX: CGFloat?
        if let bubblelessColumn {
            maximumContentWidth = bubblelessColumn.width
            bubblelessSideButtonsX = bubblelessColumn.originX + bubblelessColumn.width + 8.0
        }
        if let bubblelessColumn, bubbleStyle == .bubbleless, !item.message.media.contains(where: { ($0 as? TelegramMediaFile)?.isDisplayablePass == true }) {
            // Without bubbles media may span the text column, as text does; a wallet pass keeps its size in bubbles.
            layoutConstants.image.maxDimensions = chatMessageBubblelessMediaMaxDimensions(layoutConstants.image.maxDimensions, columnWidth: bubblelessColumn.width, isChannelPost: isBubblelessChannelPost, bubbleMaxWidth: layoutConstants.bubble.maximumWidthFill.widthFor(baseWidth))
        }
        
        var hasInstantVideo = false
        for contentNodeItemValue in contentNodeMessagesAndClasses {
            let contentNodeItem = contentNodeItemValue as (message: Message, type: AnyClass, attributes: ChatMessageEntryAttributes, bubbleAttributes: BubbleItemAttributes)
            if contentNodeItem.type == ChatMessageJoinedChannelBubbleContentNode.self {
                maximumContentWidth = baseWidth
                break
            }
            if contentNodeItem.type == ChatMessageGiveawayBubbleContentNode.self {
                maximumContentWidth = min(bubbleStyle == .bubble ? 305.0 : chatMessageBubblelessGiveawayMaxWidth, maximumContentWidth)
                break
            }
            if contentNodeItem.type == ChatMessageInstantVideoBubbleContentNode.self, !contentNodeItem.bubbleAttributes.isAttachment {
                // Without bubbles the video grows, while playing, to the margins it is laid out between rather than to
                // the screen's width.
                if !bubbleStyle.isBubbleless {
                    maximumContentWidth = baseWidth - 20.0
                }
                hasInstantVideo = true
                break
            }
        }
        maximumContentWidth = max(0.0, maximumContentWidth)
        
        var contentPropertiesAndPrepareLayouts: [(Message, Bool, ChatMessageEntryAttributes, BubbleItemAttributes, (_ item: ChatMessageBubbleContentItem, _ layoutConstants: ChatMessageItemLayoutConstants, _ preparePosition: ChatMessageBubblePreparePosition, _ messageSelection: Bool?, _ constrainedSize: CGSize, _ avatarInset: CGFloat) -> (ChatMessageBubbleContentProperties, CGSize?, CGFloat, (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))))] = []
        var addedContentNodes: [(Message, Bool, ChatMessageBubbleContentNode, Int?)]?
        for contentNodeItemValue in contentNodeMessagesAndClasses {
            let contentNodeItem = contentNodeItemValue as (message: Message, type: AnyClass, attributes: ChatMessageEntryAttributes, bubbleAttributes: BubbleItemAttributes)
            
            var found = false
            for currentNodeItemValue in currentContentClassesPropertiesAndLayouts {
                let currentNodeItem = currentNodeItemValue as (message: Message, type: AnyClass, supportsMosaic: Bool, index: Int?, currentLayout: (ChatMessageBubbleContentItem, ChatMessageItemLayoutConstants, ChatMessageBubblePreparePosition, Bool?, CGSize, CGFloat) -> (ChatMessageBubbleContentProperties, CGSize?, CGFloat, (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))))

                if currentNodeItem.type == contentNodeItem.type && currentNodeItem.index == contentNodeItem.bubbleAttributes.index && currentNodeItem.message.stableId == contentNodeItem.message.stableId {
                    contentPropertiesAndPrepareLayouts.append((contentNodeItem.message, currentNodeItem.supportsMosaic, contentNodeItem.attributes, contentNodeItem.bubbleAttributes, currentNodeItem.currentLayout))
                    found = true
                    break
                }
            }
            if !found {
                let contentNode = (contentNodeItem.type as! ChatMessageBubbleContentNode.Type).init()                
                contentNode.index = contentNodeItem.bubbleAttributes.index
                contentPropertiesAndPrepareLayouts.append((contentNodeItem.message, contentNode.supportsMosaic, contentNodeItem.attributes, contentNodeItem.bubbleAttributes, contentNode.asyncLayoutContent()))
                if addedContentNodes == nil {
                    addedContentNodes = []
                }
                addedContentNodes!.append((contentNodeItem.message, contentNodeItem.bubbleAttributes.isAttachment, contentNode, contentNodeItem.bubbleAttributes.index))
            }
        }
        
        var authorNameString: String?
        var authorRank: CachedChannelAdminRank?
        var authorIsChannel: Bool = false
        switch content {
            case let .message(message, _, _, attributes, _):
                if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                    if case .broadcast = peer.info {
                    } else {
                        if isCrosspostFromChannel, let sourceReference = sourceReference, let _ = firstMessage.peers[sourceReference.messageId.peerId] as? TelegramChannel {
                            authorIsChannel = true
                            authorRank = attributes.rank
                        } else {
                            authorRank = attributes.rank
                            if authorRank == nil && message.author?.id == peer.id {
                                authorRank = .admin(nil)
                            }
                        }
                    }
                } else {
                    if isCrosspostFromChannel, let _ = firstMessage.forwardInfo?.source as? TelegramChannel {
                        authorIsChannel = true
                    }
                    authorRank = attributes.rank
                }
            
                var enableAutoRank = false
                if case .admin = authorRank {
                } else if case .creator = authorRank {
                } else if authorRank == nil {
                    if case let .replyThread(replyThreadMessage) = item.chatLocation, replyThreadMessage.peerId == item.context.account.peerId {
                    } else {
                        enableAutoRank = true
                    }
                }
                if enableAutoRank {
                    if let topicAuthorId = item.associatedData.topicAuthorId, topicAuthorId == message.author?.id {
                        authorRank = .member(item.presentationData.strings.Chat_Message_TopicAuthorBadge)
                    }
                }
            
                if authorRank == nil {
                    if let rankAttribute = message.attributes.first(where: { $0 is ParticipantRankMessageAttribute }) as? ParticipantRankMessageAttribute, !rankAttribute.rank.isEmpty {
                        authorRank = .member(rankAttribute.rank)
                    }
                }
            case .group:
                break
        }
        
        var guestChatViaFromNameString: String?
        var inlineBotNameString: String?
        var replyMessage: Message?
        var replyForward: QuotedReplyMessageAttribute?
        var replyQuote: (quote: EngineMessageReplyQuote, isQuote: Bool)?
        var replyInnerSubject: EngineMessageReplyInnerSubject?
        var replyStory: StoryId?
        // The reply target or replied story is missing and being fetched: the header draws as a skeleton.
        var replyIsLoading = false
        var replyMarkup: ReplyMarkupMessageAttribute?
        var authorNameColor: UIColor?
        
        for attribute in firstMessage.attributes {
            if let attribute = attribute as? GuestChatMessageAttribute {
                if let peer = firstMessage.peers[attribute.peerId] {
                    guestChatViaFromNameString = EnginePeer(peer).compactDisplayTitle
                }
            } else if let attribute = attribute as? InlineBotMessageAttribute {
                if let peerId = attribute.peerId, let bot = firstMessage.peers[peerId] as? TelegramUser {
                    inlineBotNameString = bot.addressName
                } else {
                    inlineBotNameString = attribute.title
                }
            } else if let attribute = attribute as? ReplyMessageAttribute {
                if let threadId = firstMessage.threadId, Int32(clamping: threadId) == attribute.messageId.id, let peer = firstMessage.peers[firstMessage.id.peerId], peer.isForumOrMonoForum {
                } else {
                    replyMessage = firstMessage.associatedMessages[attribute.messageId]
                    if replyMessage == nil {
                        replyIsLoading = item.context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: firstMessage.id)
                    }
                }
                replyQuote = attribute.quote.flatMap { ($0, attribute.isQuote) }
                replyInnerSubject = attribute.innerSubject
            } else if let attribute = attribute as? QuotedReplyMessageAttribute {
                replyForward = attribute
            } else if let attribute = attribute as? ReplyStoryAttribute {
                replyStory = attribute.storyId
                if firstMessage.associatedStories[attribute.storyId] == nil {
                    replyIsLoading = item.context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: firstMessage.id)
                }
            } else if let attribute = attribute as? ReplyMarkupMessageAttribute, attribute.flags.contains(.inline), !attribute.rows.isEmpty && !isPreview {
                var isExtendedMedia = false
                for media in firstMessage.media {
                    if let invoice = media as? TelegramMediaInvoice, let _ = invoice.extendedMedia {
                        isExtendedMedia = true
                        break
                    }
                }
                if isExtendedMedia {
                    var updatedRows: [ReplyMarkupRow] = []
                    for row in attribute.rows {
                        let updatedButtons = row.buttons.filter { button in
                            if case .payment = button.action {
                                return false
                            } else {
                                return true
                            }
                        }
                        if !updatedButtons.isEmpty {
                            updatedRows.append(ReplyMarkupRow(buttons: updatedButtons))
                        }
                    }
                    if !updatedRows.isEmpty {
                        replyMarkup = ReplyMarkupMessageAttribute(rows: updatedRows, flags: attribute.flags, placeholder: attribute.placeholder)
                    }
                } else {
                    replyMarkup = attribute
                }
            } else if let attribute = attribute as? AuthorSignatureMessageAttribute {
                if let chatPeer = firstMessage.peers[firstMessage.id.peerId] as? TelegramChannel, case .group = chatPeer.info, firstMessage.author is TelegramChannel, !attribute.signature.isEmpty {
                    authorRank = .member(attribute.signature)
                }
            }
        }
        
        if firstMessage.isRestricted(platform: "ios", contentSettings: item.context.currentContentSettings.with { $0 }) {
            replyMarkup = nil
        }
        // A suspicious sender's buttons are not shown, as their links are not.
        if item.associatedData.isSuspiciousPeer && firstMessage.effectivelyIncoming(item.context.account.peerId) {
            replyMarkup = nil
        }
        
        if let forwardInfo = firstMessage.forwardInfo, forwardInfo.psaType != nil {
            inlineBotNameString = nil
        }
        
        var forwardInlineBotNameString: String?
        if !ignoreForward, !isInstantVideo, firstMessage.forwardInfo != nil {
            forwardInlineBotNameString = inlineBotNameString
            inlineBotNameString = nil
        }
        
        var contentPropertiesAndLayouts: [(CGSize?, ChatMessageBubbleContentProperties, ChatMessageBubblePreparePosition, BubbleItemAttributes, (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void)), UInt32?, Bool?)] = []
        
        var backgroundHiding: ChatMessageBubbleContentBackgroundHiding?
        var hasSolidWallpaper = false
        switch item.presentationData.theme.wallpaper {
        case .color:
            hasSolidWallpaper = true
        case let .gradient(gradient):
            hasSolidWallpaper = gradient.colors.count <= 2
        default:
            break
        }
        var alignment: ChatMessageBubbleContentAlignment = .none
        
        var maximumNodeWidth = maximumContentWidth
        
        let contentNodeCount = contentPropertiesAndPrepareLayouts.count
        
        let read: Bool
        var isItemPinned = false
        var isItemEdited = false
        
        switch item.content {
            case let .message(message, value, _, attributes, _):
                read = value
                isItemPinned = message.tags.contains(.pinned)
                if attributes.isCentered {
                    alignment = .center
                }
            case let .group(messages):
                read = messages[0].1
                for message in messages {
                    if message.0.tags.contains(.pinned) {
                        isItemPinned = true
                    }
                    for attribute in message.0.attributes {
                        if let attribute = attribute as? EditedMessageAttribute {
                            isItemEdited = !attribute.isHidden
                            break
                        }
                    }
                }
        }
        
        if case .replyThread = item.chatLocation {
            isItemPinned = false
        }
        
        var mosaicStartIndex: Int?
        var mosaicRange: Range<Int>?
        for i in 0 ..< contentPropertiesAndPrepareLayouts.count {
            if contentPropertiesAndPrepareLayouts[i].1 {
                if mosaicStartIndex == nil {
                    mosaicStartIndex = i
                }
            } else if let mosaicStartIndexValue = mosaicStartIndex {
                if mosaicStartIndexValue < i - 1 {
                    mosaicRange = mosaicStartIndexValue ..< i
                }
                mosaicStartIndex = nil
            }
        }
        if let mosaicStartIndex = mosaicStartIndex {
            if mosaicStartIndex < contentPropertiesAndPrepareLayouts.count - 1 {
                mosaicRange = mosaicStartIndex ..< contentPropertiesAndPrepareLayouts.count
            }
        }
        
        var hidesHeaders = false
        // Without bubbles, content that hides the bubble's header (a round video) or draws with no background (a large
        // sticker) keeps the author line other messages have, and only that line.
        var bubblelessAuthorOnlyHeader = false
        var forceReactionsOutside = false
        var bubbleFill: UIColor?
        var shareButtonOffset: CGPoint?
        var avatarOffset: CGFloat?
        var index = 0
        for (message, _, attributes, bubbleAttributes, prepareLayout) in contentPropertiesAndPrepareLayouts {
            let topPosition: ChatMessageBubbleRelativePosition
            let bottomPosition: ChatMessageBubbleRelativePosition
            
            var topBubbleAttributes = BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)
            var bottomBubbleAttributes = BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)
            if index != 0 {
                topBubbleAttributes = contentPropertiesAndPrepareLayouts[index - 1].3
            }
            if index != contentPropertiesAndPrepareLayouts.count - 1 {
                bottomBubbleAttributes = contentPropertiesAndPrepareLayouts[index + 1].3
            }
            
            topPosition = .Neighbour(topBubbleAttributes.isAttachment, topBubbleAttributes.neighborType, topBubbleAttributes.neighborSpacing)
            bottomPosition = .Neighbour(bottomBubbleAttributes.isAttachment, bottomBubbleAttributes.neighborType, bottomBubbleAttributes.neighborSpacing)
            
            let prepareContentPosition: ChatMessageBubblePreparePosition
            if let mosaicRange = mosaicRange, mosaicRange.contains(index) {
                let mosaicIndex = index - mosaicRange.lowerBound
                prepareContentPosition = .mosaic(top: .None(.None(.Incoming)), bottom: index == (mosaicRange.upperBound - 1) ? bottomPosition : .None(.None(.Incoming)), index: mosaicIndex)
            } else {
                let refinedBottomPosition: ChatMessageBubbleRelativePosition
                if index == contentPropertiesAndPrepareLayouts.count - 1 {
                    refinedBottomPosition = .None(.Left)
                } else if index == contentPropertiesAndPrepareLayouts.count - 2 && contentPropertiesAndPrepareLayouts[contentPropertiesAndPrepareLayouts.count - 1].3.isAttachment {
                    refinedBottomPosition = .None(.Left)
                } else {
                    refinedBottomPosition = bottomPosition
                }
                prepareContentPosition = .linear(top: topPosition, bottom: refinedBottomPosition)
            }
            
            let contentItem = ChatMessageBubbleContentItem(context: item.context, controllerInteraction: item.controllerInteraction, message: message, topMessage: item.content.firstMessage, content: item.content, read: read, chatLocation: item.chatLocation, presentationData: item.presentationData, associatedData: item.associatedData, attributes: attributes, isItemPinned: isItemPinned, isItemEdited: isItemEdited, bubbleStyle: item.bubbleStyle)
            
            var itemSelection: Bool?
            switch content {
                case .message:
                    break
                case let .group(messages):
                    for (m, _, selection, _, _) in messages {
                        if m.id == message.id {
                            switch selection {
                                case .none:
                                    break
                                case let .selectable(selected, _):
                                    itemSelection = selected
                            }
                            break
                        }
                    }
            }
            
            let (properties, unboundSize, maxNodeWidth, nodeLayout) = prepareLayout(contentItem, layoutConstants, prepareContentPosition, itemSelection, CGSize(width: maximumContentWidth, height: CGFloat.greatestFiniteMagnitude), bubbleStyle.isBubbleless ? 0.0 : avatarInset)
            // Without bubbles media does not set the message's width: a caption may run wider than its photo.
            if !(bubbleStyle == .bubbleless && bubbleAttributes.neighborType == .media) {
                maximumNodeWidth = min(maximumNodeWidth, maxNodeWidth)
            }
            
            if let offset = properties.shareButtonOffset {
                shareButtonOffset = offset
            }
            if properties.hidesHeaders {
                if bubbleStyle.isBubbleless {
                    bubblelessAuthorOnlyHeader = true
                } else {
                    hidesHeaders = true
                }
            }
            if properties.wantsReactionsOutside {
                forceReactionsOutside = true
            }
            if let offset = properties.avatarOffset {
                avatarOffset = offset
                if !offset.isZero {
                    avatarInset = 0.0
                }
            }
            
            contentPropertiesAndLayouts.append((unboundSize, properties, prepareContentPosition, bubbleAttributes, nodeLayout, needSeparateContainers && !bubbleAttributes.isAttachment ? message.stableId : nil, itemSelection))
            
            if !properties.isDetached {
                if let fill = properties.bubbleFill {
                    bubbleFill = fill
                }
                switch properties.hidesBackground {
                    case .never:
                        backgroundHiding = .never
                    case .emptyWallpaper:
                        if backgroundHiding == nil {
                            backgroundHiding = properties.hidesBackground
                        }
                    case .always:
                        backgroundHiding = .always
                }
            
                switch properties.forceAlignment {
                case .none:
                    break
                case .center:
                    alignment = .center
                }
            }
            
            index += 1
        }
        
        let topNodeMergeStatus: ChatMessageBubbleMergeStatus = mergedTop.merged ? (incoming ? .Left : .Right) : .None(incoming ? .Incoming : .Outgoing)
        var bottomNodeMergeStatus: ChatMessageBubbleMergeStatus = mergedBottom.merged ? (incoming ? .Left : .Right) : .None(incoming ? .Incoming : .Outgoing)
        
        let bubbleReactions: ReactionsMessageAttribute
        if needReactions || forceReactionsOutside {
            bubbleReactions = mergedMessageReactions(attributes: item.message.attributes, isTags: item.message.areReactionsTags(accountPeerId: item.context.account.peerId)) ?? ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [], topPeers: [])
        } else {
            bubbleReactions = ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [], topPeers: [])
        }
        if !bubbleReactions.reactions.isEmpty && !item.presentationData.isPreview {
            if incoming {
                bottomNodeMergeStatus = .Left
            } else {
                bottomNodeMergeStatus = .Right
            }
        }
        
        var currentCredibilityIcon: (EmojiStatusComponent.Content, UIColor?)?
        // The author's third-party verification icon, drawn left of the name. A channel's own posts carry no badges
        // beside its name (the chat header shows them), so it is the effective author's only.
        var authorVerificationIconFileId: Int64?
        var authorVerificationIcon: EmojiStatusComponent.Content?
        
        let displayEphemeralBadge: Bool
        if ephemeralBadgeText != nil && !mergedTop.merged && !hidesHeaders && item.message.adAttribute == nil {
            if let backgroundHiding, case .always = backgroundHiding {
                displayEphemeralBadge = false
            } else {
                displayEphemeralBadge = true
            }
        } else {
            displayEphemeralBadge = false
        }

        if bubbleStyle.isBubbleless {
            // Whatever a message starts with, its author line heads it: the run's avatar sits beside that line.
            ignoreNameHiding = true
        }
        var initialDisplayHeader = true
        if hidesHeaders || item.message.adAttribute != nil {
            initialDisplayHeader = false
        } else if let backgroundHiding, case .always = backgroundHiding {
            if bubbleStyle.isBubbleless {
                bubblelessAuthorOnlyHeader = true
            } else {
                initialDisplayHeader = false
            }
        } else {
            var hasForwardLikeContent = false
            if firstMessage.forwardInfo != nil {
                hasForwardLikeContent = true
            } else if firstMessage.media.contains(where: { $0 is TelegramMediaStory }) {
                hasForwardLikeContent = true
            }
            
            if inlineBotNameString == nil && (ignoreForward || !hasForwardLikeContent) && replyMessage == nil && replyForward == nil && replyStory == nil && !replyIsLoading {
                if let first = contentPropertiesAndLayouts.first, first.1.hidesSimpleAuthorHeader && !ignoreNameHiding {
                    if let author = firstMessage.author as? TelegramChannel, case .group = author.info, author.id == firstMessage.id.peerId, !incoming {
                    } else {
                        initialDisplayHeader = false
                    }
                }
            }
        }
        if displayEphemeralBadge {
            initialDisplayHeader = true
        }
        
        if let peer = firstMessage.peers[firstMessage.id.peerId] as? TelegramChannel, case .broadcast = peer.info, item.content.firstMessage.adAttribute == nil {
            let peer = (peer as Peer)
            let nameColors: PeerNameColors.Colors?
            switch peer.nameColor {
            case let .preset(nameColor):
                nameColors = item.context.peerNameColors.get(nameColor, dark: item.presentationData.theme.theme.overallDarkAppearance)
            case let .collectible(collectibleColor):
                nameColors = collectibleColor.peerNameColors(dark: item.presentationData.theme.theme.overallDarkAppearance)
            default:
                nameColors = nil
            }
            authorNameColor = nameColors?.main
        } else if let effectiveAuthor = effectiveAuthor {
            let nameColors: PeerNameColors.Colors
            switch effectiveAuthor.nameColor {
            case let .preset(nameColor):
                nameColors = item.context.peerNameColors.get(nameColor, dark: item.presentationData.theme.theme.overallDarkAppearance)
            case let .collectible(collectibleColor):
                nameColors = collectibleColor.peerNameColors(dark: item.presentationData.theme.theme.overallDarkAppearance)
            default:
                nameColors = item.context.peerNameColors.get(.blue, dark: item.presentationData.theme.theme.overallDarkAppearance)
            }
            let color: UIColor
            if incoming && isBubblelessBotAuthor(effectiveAuthor, bubbleMode: item.presentationData.chatBubbleCorners.bubbleMode) {
                color = item.presentationData.theme.theme.chat.message.incoming.primaryTextColor
            } else if incoming {
                color = nameColors.main
            } else {
                color = item.presentationData.theme.theme.chat.message.outgoing.accentTextColor
            }
            authorNameColor = color
        }
                
        if item.associatedData.hidesAuthorHeader {
            // The host draws the author line (a feed row).
            displayAuthorInfo = false
        }
        if initialDisplayHeader && displayAuthorInfo {
            if let peer = firstMessage.peers[firstMessage.id.peerId] as? TelegramChannel, case .broadcast = peer.info, item.content.firstMessage.adAttribute == nil, !overrideEffectiveAuthor {
                authorNameString = EnginePeer(peer).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                
                let peer = (peer as Peer)
                let nameColors: PeerNameColors.Colors?
                switch peer.nameColor {
                case let .preset(nameColor):
                    nameColors = item.context.peerNameColors.get(nameColor, dark: item.presentationData.theme.theme.overallDarkAppearance)
                case let .collectible(collectibleColor):
                    nameColors = collectibleColor.peerNameColors(dark: item.presentationData.theme.theme.overallDarkAppearance)
                default:
                    nameColors = nil
                }
                authorNameColor = nameColors?.main
            } else if let effectiveAuthor = effectiveAuthor {
                authorNameString = EnginePeer(effectiveAuthor).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                // Not when the author is the chat itself (an anonymous admin), which the chat header already badges, as
                // a broadcast channel's own posts above.
                if effectiveAuthor.id != item.message.id.peerId {
                    authorVerificationIconFileId = effectiveAuthor.verificationIconFileId
                }
                
                let nameColors: PeerNameColors.Colors
                switch effectiveAuthor.nameColor {
                case let .preset(nameColor):
                    nameColors = item.context.peerNameColors.get(nameColor, dark: item.presentationData.theme.theme.overallDarkAppearance)
                case let .collectible(collectibleColor):
                    nameColors = collectibleColor.peerNameColors(dark: item.presentationData.theme.theme.overallDarkAppearance)
                default:
                    nameColors = item.context.peerNameColors.get(.blue, dark: item.presentationData.theme.theme.overallDarkAppearance)
                }
                let color: UIColor
                if incoming && isBubblelessBotAuthor(effectiveAuthor, bubbleMode: item.presentationData.chatBubbleCorners.bubbleMode) {
                    color = item.presentationData.theme.theme.chat.message.incoming.primaryTextColor
                } else if incoming {
                    color = nameColors.main
                } else {
                    color = item.presentationData.theme.theme.chat.message.outgoing.accentTextColor
                }
                authorNameColor = color

                if case let .peer(peerId) = item.chatLocation, let authorPeerId = item.message.author?.id, authorPeerId == peerId {
                    if effectiveAuthor is TelegramChannel, let emojiStatus = effectiveAuthor.emojiStatus {
                        currentCredibilityIcon = (.animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 20.0, height: 20.0), placeholderColor: incoming ? item.presentationData.theme.theme.chat.message.incoming.mediaPlaceholderColor : item.presentationData.theme.theme.chat.message.outgoing.mediaPlaceholderColor, themeColor: color.withMultipliedAlpha(0.4), loopMode: .count(2)), nil)
                    }
                } else if effectiveAuthor.isScam {
                    currentCredibilityIcon = (.text(color: incoming ? item.presentationData.theme.theme.chat.message.incoming.scamColor : item.presentationData.theme.theme.chat.message.outgoing.scamColor, string: item.presentationData.strings.Message_ScamAccount.uppercased()), nil)
                } else if effectiveAuthor.isFake {
                    currentCredibilityIcon = (.text(color: incoming ? item.presentationData.theme.theme.chat.message.incoming.scamColor : item.presentationData.theme.theme.chat.message.outgoing.scamColor, string: item.presentationData.strings.Message_FakeAccount.uppercased()), nil)
                } else if let emojiStatus = effectiveAuthor.emojiStatus {
                    currentCredibilityIcon = (.animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 20.0, height: 20.0), placeholderColor: incoming ? item.presentationData.theme.theme.chat.message.incoming.mediaPlaceholderColor : item.presentationData.theme.theme.chat.message.outgoing.mediaPlaceholderColor, themeColor: color.withMultipliedAlpha(0.4), loopMode: .count(2)), emojiStatus.color.flatMap { UIColor(rgb: UInt32(bitPattern: $0)) })
                } else if effectiveAuthor.isVerified {
                    currentCredibilityIcon = (.verified(fillColor: item.presentationData.theme.theme.list.itemCheckColors.fillColor, foregroundColor: item.presentationData.theme.theme.list.itemCheckColors.foregroundColor, sizeType: .compact), nil)
                } else if effectiveAuthor.showsPremiumStar {
                    currentCredibilityIcon = (.premium(color: color.withMultipliedAlpha(0.4)), nil)
                }
            }
            if let rawAuthorNameColor = authorNameColor {
                var dimColors = false
                switch item.presentationData.theme.theme.name {
                    case .builtin(.nightAccent), .builtin(.night):
                        dimColors = true
                    default:
                        break
                }
                if dimColors {
                    var hue: CGFloat = 0.0
                    var saturation: CGFloat = 0.0
                    var brightness: CGFloat = 0.0
                    rawAuthorNameColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
                    authorNameColor = UIColor(hue: hue, saturation: saturation * 0.7, brightness: min(1.0, brightness * 1.2), alpha: 1.0)
                }
            }
            if let authorVerificationIconFileId {
                // A template emoji takes the colour the name is drawn in (the sender's name colour, the outgoing accent),
                // as the forward header tints the source's badges with its name's.
                let iconColor = authorNameColor ?? (incoming ? item.presentationData.theme.theme.chat.message.incoming.accentTextColor : item.presentationData.theme.theme.chat.message.outgoing.accentTextColor)
                authorVerificationIcon = .animation(content: .customEmoji(fileId: authorVerificationIconFileId), size: CGSize(width: 32.0, height: 32.0), placeholderColor: incoming ? item.presentationData.theme.theme.chat.message.incoming.mediaPlaceholderColor : item.presentationData.theme.theme.chat.message.outgoing.mediaPlaceholderColor, themeColor: iconColor, loopMode: .count(2))
            }
        }
        
        let translateToLanguage = item.associatedData.translateToLanguage
        var isSummarized = false
        if item.controllerInteraction.summarizedMessageIds.contains(item.message.id) {
            for attribute in item.message.attributes {
                if let attribute = attribute as? SummarizationMessageAttribute, attribute.summaryForLang(translateToLanguage) != nil {
                    initialDisplayHeader = true
                    isSummarized = true
                }
            }
        }
        
        var displayHeader = false
        if initialDisplayHeader {
            if authorNameString != nil {
                displayHeader = true
            }
            if guestChatViaFromNameString != nil {
                displayHeader = true
            }
            if inlineBotNameString != nil {
                displayHeader = true
            }
            if firstMessage.forwardInfo != nil {
                displayHeader = true
            }
            if firstMessage.media.contains(where: { $0 is TelegramMediaStory }) {
                displayHeader = true
            }
            if replyMessage != nil || replyForward != nil || replyStory != nil || replyIsLoading {
                displayHeader = true
            }
            if !displayHeader, case .peer = item.chatLocation, let channel = item.message.peers[item.message.id.peerId] as? TelegramChannel, channel.isForumOrMonoForum, item.message.associatedThreadInfo != nil {
                displayHeader = true
            }
            if case let .customChatContents(contents) = item.associatedData.subject, case .hashTagSearch = contents.kind, let peer = item.message.peers[item.message.id.peerId] {
                if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
                    
                } else {
                    displayHeader = true
                }
            }
            if isSummarized {
                displayHeader = true
            }
            if displayEphemeralBadge {
                displayHeader = true
            }
        }
        
        let firstNodeTopPosition: ChatMessageBubbleRelativePosition
        if displayHeader {
            firstNodeTopPosition = .Neighbour(false, .header, .default)
        } else {
            firstNodeTopPosition = .None(topNodeMergeStatus)
        }
        var lastNodeTopPosition: ChatMessageBubbleRelativePosition = .None(bottomNodeMergeStatus)
        
        var calculatedGroupFramesAndSize: ([(CGRect, MosaicItemPosition)], CGSize)?
        var mosaicStatusSizeAndApply: (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageDateAndStatusNode)?
        
        if let mosaicRange = mosaicRange {
            let maxSize = layoutConstants.image.maxDimensions.fittedToWidthOrSmaller(maximumContentWidth - layoutConstants.image.bubbleInsets.left - layoutConstants.image.bubbleInsets.right)
            let (innerFramesAndPositions, innerSize) = chatMessageBubbleMosaicLayout(maxSize: maxSize, itemSizes: contentPropertiesAndLayouts[mosaicRange].map { item in
                guard let size = item.0, size.width > 0.0, size.height > 0 else {
                    return CGSize(width: 256.0, height: 256.0)
                }
                return size
            })
            
            let framesAndPositions = innerFramesAndPositions.map { ($0.0.offsetBy(dx: layoutConstants.image.bubbleInsets.left, dy: layoutConstants.image.bubbleInsets.top), $0.1) }
            
            let size = CGSize(width: innerSize.width + layoutConstants.image.bubbleInsets.left + layoutConstants.image.bubbleInsets.right, height: innerSize.height + layoutConstants.image.bubbleInsets.top + layoutConstants.image.bubbleInsets.bottom)
            
            calculatedGroupFramesAndSize = (framesAndPositions, size)
            
            maximumNodeWidth = size.width
            
            var hasText = false
            for contentItem in contentNodeMessagesAndClasses {
                if let _ = contentItem.1 as? ChatMessageTextBubbleContentNode.Type {
                    hasText = true
                }
            }
                        
            if case .customChatContents = item.associatedData.subject {
            } else if !bubbleStyle.isBubbleless && (mosaicRange.upperBound == contentPropertiesAndLayouts.count || contentPropertiesAndLayouts[contentPropertiesAndLayouts.count - 1].3.isAttachment) && (!hasText || item.message.invertMedia) {
                let message = item.content.firstMessage
                
                var edited = false
                if item.content.firstMessageAttributes.updatingMedia != nil {
                    edited = true
                }
                var viewCount: Int?
                var dateReplies = 0
                var starsCount: Int64?
                var dateReactionsAndPeers = mergedMessageReactionsAndPeers(accountPeerId: item.context.account.peerId, accountPeer: item.associatedData.accountPeer, message: message)
                if message.isRestricted(platform: "ios", contentSettings: item.context.currentContentSettings.with { $0 }) {
                    dateReactionsAndPeers = ([], [])
                }
                for attribute in message.attributes {
                    if let attribute = attribute as? EditedMessageAttribute {
                        edited = !attribute.isHidden
                    } else if let attribute = attribute as? ViewCountMessageAttribute {
                        viewCount = attribute.count
                    } else if let attribute = attribute as? ReplyThreadMessageAttribute, case .peer = item.chatLocation {
                        dateReplies = chatMessageDateReplyCount(message: message, attribute: attribute)
                    } else if let attribute = attribute as? PaidStarsMessageAttribute, item.message.id.peerId.namespace == Namespaces.Peer.CloudChannel {
                        var messageCount: Int = 1
                        if case let .group(messages) = item.content {
                            messageCount = messages.count
                        }
                        starsCount = attribute.stars.value * Int64(messageCount)
                    }
                }
                
                let dateFormat: MessageTimestampStatusFormat
                if item.presentationData.isPreview {
                    dateFormat = .full
                } else if let subject = item.associatedData.subject, case let .messageOptions(_, _, info) = subject, case .forward = info {
                    dateFormat = .minimal
                } else {
                    dateFormat = .regular
                }
                let dateText = stringForMessageTimestampStatus(context: item.context, message: EngineMessage(message), dateTimeFormat: item.presentationData.dateTimeFormat, nameDisplayOrder: item.presentationData.nameDisplayOrder, strings: item.presentationData.strings, format: dateFormat, associatedData: item.associatedData)
                
                let statusType: ChatMessageDateAndStatusType
                if incoming {
                    statusType = .ImageIncoming
                } else {
                    if isFailed {
                        statusType = .ImageOutgoing(.Failed)
                    } else if (message.flags.isSending && !message.isSentOrAcknowledged) || item.content.firstMessageAttributes.updatingMedia != nil {
                        statusType = .ImageOutgoing(.Sending)
                    } else {
                        statusType = .ImageOutgoing(.Sent(read: item.read))
                    }
                }
                
                var isReplyThread = false
                if case .replyThread = item.chatLocation {
                    isReplyThread = true
                }
                
                let statusSuggestedWidthAndContinue = mosaicStatusLayout(ChatMessageDateAndStatusNode.Arguments(
                    context: item.context,
                    presentationData: item.presentationData,
                    edited: edited && !item.presentationData.isPreview,
                    impressionCount: !item.presentationData.isPreview ? viewCount : nil,
                    dateText: dateText,
                    type: statusType,
                    layoutInput: .standalone(reactionSettings: shouldDisplayInlineDateReactions(message: EngineMessage(item.message), isPremium: item.associatedData.isPremium, forceInline: item.associatedData.forceInlineReactions) ? ChatMessageDateAndStatusNode.StandaloneReactionSettings() : nil),
                    constrainedSize: CGSize(width: 200.0, height: CGFloat.greatestFiniteMagnitude),
                    availableReactions: item.associatedData.availableReactions,
                    savedMessageTags: item.associatedData.savedMessageTags,
                    reactions: dateReactionsAndPeers.reactions,
                    reactionPeers: dateReactionsAndPeers.peers,
                    displayAllReactionPeers: item.message.id.peerId.namespace == Namespaces.Peer.CloudUser,
                    areReactionsTags: item.message.areReactionsTags(accountPeerId: item.context.account.peerId),
                    areStarReactionsEnabled: item.associatedData.areStarReactionsEnabled,
                    messageEffect: item.message.messageEffect(availableMessageEffects: item.associatedData.availableMessageEffects),
                    replyCount: dateReplies,
                    starsCount: starsCount,
                    isPinned: message.tags.contains(.pinned) && !item.associatedData.isInPinnedListMode && !isReplyThread,
                    hasAutoremove: message.isSelfExpiring,
                    canViewReactionList: canViewMessageReactionList(message: EngineMessage(message)),
                    animationCache: item.controllerInteraction.presentationContext.animationCache,
                    animationRenderer: item.controllerInteraction.presentationContext.animationRenderer
                ))
                
                mosaicStatusSizeAndApply = statusSuggestedWidthAndContinue.1(statusSuggestedWidthAndContinue.0)
            }
        }
        
        var headerSize = CGSize()
        
        var nameNodeOriginY: CGFloat = 0.0
        var nameNodeSizeApply: (CGSize, () -> TextNode?) = (CGSize(), { nil })
        var bubblelessHeaderTime: BubblelessHeaderTime?
        var bubblelessHeaderRankOffset: CGFloat?
        var rankBadgeNodeSizeApply: (CGSize, () -> TextNode?, UIColor?) = (CGSize(), { nil }, nil)
        var ephemeralBadgeOriginY: CGFloat = 0.0
        var ephemeralBadgeNodeSizeApply: (CGSize, CGSize, () -> TextNode?) = (CGSize(), CGSize(), { nil })
        var boostNodeSizeApply: (CGSize, () -> TextNode?) = (CGSize(), { nil })
        var viaWidth: CGFloat = 0.0

        let threadInfoOriginY: CGFloat = 0.0
        let threadInfoSizeApply: (CGSize, (Bool) -> ChatMessageThreadInfoNode?) = (CGSize(), {  _ in nil })
        
        var replyInfoOriginY: CGFloat = 0.0
        var replyInfoSizeApply: (CGSize, (CGSize, Bool, ListViewItemUpdateAnimation) -> ChatMessageReplyInfoNode?) = (CGSize(), { _, _, _ in nil })
        
        var forwardInfoOriginY: CGFloat = 0.0
        var forwardInfoSizeApply: (CGSize, (CGFloat) -> ChatMessageForwardInfoNode?) = (CGSize(), { _ in nil })
        
        var forwardSource: EnginePeer?
        var forwardAuthorSignature: String?
        
        var unlockButtonSizeApply: (CGSize, (Bool) -> ChatMessageUnlockMediaNode?) = (CGSize(), {  _ in nil })
        var mediaInfoSizeApply: (CGSize, (Bool) -> ChatMessageStarsMediaInfoNode?) = (CGSize(), {  _ in nil })
        
        var hasTitleAvatar = false
        var hasTitleTopicNavigation = false
        
        if displayHeader {
            let bubbleWidthInsets: CGFloat = mosaicRange == nil ? layoutConstants.text.bubbleInsets.left + layoutConstants.text.bubbleInsets.right : 0.0
            if authorNameString != nil || inlineBotNameString != nil {
                if headerSize.height.isZero {
                    headerSize.height += 7.0
                }
                
                if isSidePanelOpen && incoming {
                    hasTitleAvatar = true
                    
                    if let channel = item.message.peers[item.message.id.peerId], channel.isMonoForum {
                    } else {
                        hasTitleTopicNavigation = item.chatLocation.threadId == nil
                    }
                }
                
                let inlineBotNameColor = messageTheme.accentTextColor
                
                let attributedString: NSAttributedString
                var rankBadgeString: NSAttributedString?
                var rankBadgeColor: UIColor?
                var boostBadgeString: NSAttributedString?
                if incoming {
                    if let authorRank = authorRank {
                        var defaultRankColor = messageTheme.secondaryTextColor
                        let string: String
                        switch authorRank {
                        case let .creator(rank):
                            if let rank, !rank.isEmpty {
                                string = rank
                            } else {
                                string = item.presentationData.strings.Conversation_Owner
                            }
                            rankBadgeColor = UIColor(rgb: 0x956ac8)
                        case let .admin(rank):
                            if let rank, !rank.isEmpty {
                                string = rank
                            } else {
                                string = item.presentationData.strings.Conversation_Admin
                            }
                            rankBadgeColor = UIColor(rgb: 0x49a355)
                        case let .member(rank):
                            if let rank, !rank.isEmpty {
                                if rank == "0️⃣" {
                                    string = item.presentationData.strings.Chat_TagPlaceholder
                                    defaultRankColor = defaultRankColor.withMultipliedAlpha(0.5)
                                } else {
                                    string = rank
                                }
                            } else {
                                string = ""
                            }
                        }
                        if !string.isEmpty {
                            rankBadgeString = NSAttributedString(string: "\(string)", font: inlineBotPrefixFont, textColor: rankBadgeColor ?? defaultRankColor)
                        }
                    } else if authorIsChannel, case .peer = item.chatLocation {
                        rankBadgeString = NSAttributedString(string: " \(item.presentationData.strings.Channel_Status)", font: inlineBotPrefixFont, textColor: messageTheme.secondaryTextColor)
                    }
                }
                
                var viaSuffix: NSAttributedString?
                if let authorNameString = authorNameString, let authorNameColor = authorNameColor, let inlineBotNameString = inlineBotNameString {
                    let mutableString = NSMutableAttributedString(string: "\(authorNameString) ", attributes: [NSAttributedString.Key.font: nameFont, NSAttributedString.Key.foregroundColor: authorNameColor])
                    let bodyAttributes = MarkdownAttributeSet(font: nameFont, textColor: inlineBotNameColor)
                    let boldAttributes = MarkdownAttributeSet(font: inlineBotPrefixFont, textColor: inlineBotNameColor)
                    let botString = addAttributesToStringWithRanges(item.presentationData.strings.Conversation_MessageViaUser("@\(inlineBotNameString)")._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    mutableString.append(botString)
                    attributedString = mutableString
                    viaSuffix = botString
                } else if let authorNameString = authorNameString, let authorNameColor = authorNameColor, let guestChatViaFromNameString = guestChatViaFromNameString {
                    let mutableString = NSMutableAttributedString(string: "\(authorNameString) ", attributes: [NSAttributedString.Key.font: nameFont, NSAttributedString.Key.foregroundColor: authorNameColor])
                    let bodyAttributes = MarkdownAttributeSet(font: regularFont, textColor: authorNameColor)
                    let botString = addAttributesToStringWithRanges(item.presentationData.strings.Conversation_MessageGuestChatForUser(guestChatViaFromNameString)._tuple, body: bodyAttributes, argumentAttributes: [:])
                    mutableString.append(botString)
                    attributedString = mutableString
                    viaSuffix = botString
                } else if let authorNameString = authorNameString, let authorNameColor = authorNameColor {
                    attributedString = NSAttributedString(string: authorNameString, font: nameFont, textColor: authorNameColor)
                } else if let inlineBotNameString = inlineBotNameString {
                    let bodyAttributes = MarkdownAttributeSet(font: inlineBotPrefixFont, textColor: inlineBotNameColor)
                    let boldAttributes = MarkdownAttributeSet(font: nameFont, textColor: inlineBotNameColor)
                    attributedString = addAttributesToStringWithRanges(item.presentationData.strings.Conversation_MessageViaUser("@\(inlineBotNameString)")._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    viaSuffix = attributedString
                } else {
                    attributedString = NSAttributedString(string: "", font: nameFont, textColor: inlineBotNameColor)
                }
                
                var credibilityIconWidth: CGFloat = 0.0
                if let (currentCredibilityIcon, _) = currentCredibilityIcon {
                    credibilityIconWidth += 4.0
                    switch currentCredibilityIcon {
                    case let .text(_, string):
                        let textString = NSAttributedString(string: string, font: Font.bold(10.0), textColor: .black, paragraphAlignment: .center)
                        let stringRect = textString.boundingRect(with: CGSize(width: 100.0, height: 16.0), options: .usesLineFragmentOrigin, context: nil)
                        credibilityIconWidth += floor(stringRect.width) + 11.0
                    default:
                        credibilityIconWidth += 20.0
                    }
                }
                
                let rankBadgeSizeAndApply = rankBadgeLayout(TextNodeLayoutArguments(attributedString: rankBadgeString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: max(0, maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                if rankBadgeSizeAndApply.0.size.width > 0.0 {
                    rankBadgeNodeSizeApply = (rankBadgeSizeAndApply.0.size, {
                        return rankBadgeSizeAndApply.1()
                    }, rankBadgeColor)
                }
                
                var boostCount: Int = 0
                if incoming {
                    for attribute in item.message.attributes {
                        if let attribute = attribute as? BoostCountMessageAttribute {
                            boostCount = attribute.count
                        }
                    }
                }
 
                if boostCount > 1, let authorNameColor = authorNameColor {
                    boostBadgeString = NSAttributedString(string: "\(boostCount)", font: boostBadgeFont, textColor: authorNameColor)
                }
                
                var boostBadgeWidth: CGFloat = 0.0
                let boostBadgeSizeAndApply = boostBadgeLayout(TextNodeLayoutArguments(attributedString: boostBadgeString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: max(0, maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                if boostBadgeSizeAndApply.0.size.width > 0.0 {
                    boostNodeSizeApply = (boostBadgeSizeAndApply.0.size, {
                        return boostBadgeSizeAndApply.1()
                    })
                    boostBadgeWidth += boostBadgeSizeAndApply.0.size.width + 19.0
                } else if boostCount == 1 {
                    boostBadgeWidth = 14.0
                }
                
                let closeButtonWidth: CGFloat = item.message.adAttribute != nil ? 18.0 : 0.0
                
                let verificationIconWidth = ChatMessageAuthorVerificationIcon.leadingWidth(iconSize: authorVerificationIcon != nil ? ChatMessageAuthorVerificationIcon.size : nil)
                
                var nameAvatarSpaceWidth: CGFloat = 0.0
                if hasTitleAvatar {
                    nameAvatarSpaceWidth += 26.0 + 5.0
                    if hasTitleTopicNavigation {
                        nameAvatarSpaceWidth += 4.0 + 26.0
                        if let channel = item.message.peers[item.message.id.peerId], channel.isForum {
                            nameAvatarSpaceWidth += 18.0
                        }
                    }
                }
                
                // Whatever stands on the name's line goes into its leading or trailing width, never into the header's
                // width alone.
                var nameTrailingWidth: CGFloat = 8.0 + credibilityIconWidth + boostBadgeWidth + closeButtonWidth
                if hasTitleTopicNavigation {
                } else if rankBadgeSizeAndApply.0.size.width > 0.0 {
                    nameTrailingWidth += rankBadgeSizeAndApply.0.size.width + 3.0
                }
                var bubblelessHeaderRunWidth: CGFloat = 0.0
                if bubbleStyle.isBubbleless {
                    // Without a bubble the time leaves the corner and follows the name and its rank badge, on the name's
                    // baseline. It is just the time: who signed a post and when a message was edited are at the top of
                    // its context menu. A post keeps its view count after it: an eye and a short number.
                    let dateFont = Font.regular(chatMessageBubblelessHeaderTimeFontSize(baseDisplaySize: item.presentationData.fontSize.baseDisplaySize))
                    let timeText = stringForMessageTimestampStatus(context: item.context, message: EngineMessage(firstMessage), dateTimeFormat: item.presentationData.dateTimeFormat, nameDisplayOrder: item.presentationData.nameDisplayOrder, strings: item.presentationData.strings, format: item.presentationData.isPreview ? .full : .regular, associatedData: item.associatedData, ignoreAuthor: true)
                    let dateLayout = bubblelessHeaderDateLayout ?? TextNode.asyncLayout(nil)
                    let dateSizeAndApply = dateLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: timeText, font: dateFont, textColor: messageTheme.secondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: max(0.0, maximumNodeWidth * 0.5), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                    var rankSpace: CGFloat = 0.0
                    if rankBadgeSizeAndApply.0.size.width > 0.0 {
                        bubblelessHeaderRankOffset = credibilityIconWidth + chatMessageBubblelessHeaderTimeSpacing + chatMessageBubblelessHeaderRankSpacing
                        rankSpace = rankBadgeSizeAndApply.0.size.width + chatMessageBubblelessHeaderRankTrailingSpacing + chatMessageBubblelessHeaderTimeSpacing
                    }
                    let dateOffset = CGPoint(x: credibilityIconWidth + chatMessageBubblelessHeaderTimeSpacing + rankSpace, y: floorToScreenPixels(nameFont.ascender - dateFont.ascender))
                    bubblelessHeaderRunWidth = dateOffset.x + dateSizeAndApply.0.size.width
                    
                    var views: (icon: UIImage, iconOrigin: CGPoint, size: CGSize, origin: CGPoint, apply: () -> TextNode)?
                    if let viewCount = firstMessage.attributes.first(where: { $0 is ViewCountMessageAttribute }) as? ViewCountMessageAttribute {
                        let viewsText = compactNumericCountString(viewCount.count, decimalSeparator: item.presentationData.dateTimeFormat.decimalSeparator)
                        let viewsLayout = bubblelessHeaderViewsLayout ?? TextNode.asyncLayout(nil)
                        let viewsSizeAndApply = viewsLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: viewsText, font: dateFont, textColor: messageTheme.secondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                        let viewsIcon = PresentationResourcesChat.principalGraphics(theme: item.presentationData.theme.theme, wallpaper: item.presentationData.theme.wallpaper, bubbleCorners: item.presentationData.chatBubbleCorners).incomingDateAndStatusImpressionIcon
                        let viewsIconOrigin = CGPoint(x: bubblelessHeaderRunWidth + chatMessageBubblelessHeaderViewsSpacing, y: dateOffset.y + 1.0 + floor((dateSizeAndApply.0.size.height - viewsIcon.size.height) * 0.5))
                        let viewsOrigin = CGPoint(x: viewsIconOrigin.x + viewsIcon.size.width + chatMessageBubblelessHeaderViewsIconSpacing, y: dateOffset.y)
                        views = (viewsIcon, viewsIconOrigin, viewsSizeAndApply.0.size, viewsOrigin, viewsSizeAndApply.1)
                        bubblelessHeaderRunWidth = viewsOrigin.x + viewsSizeAndApply.0.size.width
                    }
                    bubblelessHeaderTime = BubblelessHeaderTime(dateSize: dateSizeAndApply.0.size, dateOffset: dateOffset, dateApply: dateSizeAndApply.1, views: views)
                    
                    // The time's run follows the name on its line. The clipping node is as wide as the header, so it
                    // must hold the run.
                    nameTrailingWidth += max(0.0, bubblelessHeaderRunWidth - credibilityIconWidth)
                }
                
                // The header is the name's whole line, and the bubble is at least as wide as its header: the name takes
                // only what the rest of the line leaves, or the bubble outgrows the room it keeps for the share button.
                let nameLine = ChatMessageAuthorNameLine(leadingWidth: nameAvatarSpaceWidth + verificationIconWidth, trailingWidth: nameTrailingWidth, textInsets: layoutConstants.text.bubbleInsets.left + layoutConstants.text.bubbleInsets.right, headerInsets: bubbleWidthInsets)
                let sizeAndApply = authorNameLayout(TextNodeLayoutArguments(attributedString: attributedString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: nameLine.nameMaximumWidth(contentMaximumWidth: maximumNodeWidth), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                nameNodeSizeApply = (sizeAndApply.0.size, {
                    return sizeAndApply.1()
                })

                if let viaSuffix {
                    let (viaLayout, _) = viaMeasureLayout(TextNodeLayoutArguments(attributedString: viaSuffix, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: nameLine.nameMaximumWidth(contentMaximumWidth: maximumNodeWidth), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                    viaWidth = viaLayout.size.width + 3.0
                }
                
                nameNodeOriginY = headerSize.height
                
                if hasTitleAvatar {
                    headerSize.height += 12.0
                    nameNodeOriginY += 5.0
                }
                
                headerSize.width = max(headerSize.width, nameLine.headerWidth(nameWidth: nameNodeSizeApply.0.width))
                headerSize.height += nameNodeSizeApply.0.height
            }

            if displayEphemeralBadge, let ephemeralBadgeText {
                let textColor = incoming ? UIColor(rgb: 0x49a355) : messageTheme.secondaryTextColor
                let attributedString = NSAttributedString(string: ephemeralBadgeText, font: inlineBotPrefixFont, textColor: textColor)
                let reservedWidth = ephemeralBadgeIconSize.width + ephemeralBadgeIconSpacing + ephemeralBadgeHorizontalInset * 2.0
                let sizeAndApply = ephemeralBadgeLayout(TextNodeLayoutArguments(attributedString: attributedString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: max(0.0, maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right - reservedWidth), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                if sizeAndApply.0.size.width > 0.0 {
                    let backgroundSize = CGSize(width: sizeAndApply.0.size.width + ephemeralBadgeIconSize.width + ephemeralBadgeIconSpacing + ephemeralBadgeHorizontalInset * 2.0, height: ephemeralBadgeHeight)
                    ephemeralBadgeNodeSizeApply = (sizeAndApply.0.size, backgroundSize, {
                        return sizeAndApply.1()
                    })

                    if headerSize.height.isZero {
                        headerSize.height += 7.0
                    } else {
                        headerSize.height += 3.0
                    }
                    ephemeralBadgeOriginY = headerSize.height - 1.0
                    headerSize.width = max(headerSize.width, backgroundSize.width + bubbleWidthInsets)
                    headerSize.height += ephemeralBadgeHeight + 2.0
                }
            }

            if !ignoreForward && !isInstantVideo && !bubblelessAuthorOnlyHeader, let forwardInfo = firstMessage.forwardInfo {
                if headerSize.height.isZero {
                    headerSize.height += 5.0
                }
                
                let forwardPsaType: String? = forwardInfo.psaType
                
                let resolvedForwardInfo = chatMessageForwardInfoDisplay(forwardInfo: forwardInfo, messageId: firstMessage.id, previouslyApplied: currentForwardInfo, peerDisplayTitle: { peer in
                    return peer.displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                })
                forwardSource = resolvedForwardInfo.source
                forwardAuthorSignature = resolvedForwardInfo.authorSignature
                let sizeAndApply = forwardInfoLayout(item.context, item.presentationData, item.presentationData.strings, .bubble(incoming: incoming), forwardSource, forwardAuthorSignature, forwardInlineBotNameString, forwardPsaType, nil, CGSize(width: maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right, height: CGFloat.greatestFiniteMagnitude))
                forwardInfoSizeApply = (sizeAndApply.0, { width in sizeAndApply.1(width) })
                
                headerSize.height += 2.0
                forwardInfoOriginY = headerSize.height
                headerSize.width = max(headerSize.width, forwardInfoSizeApply.0.width + bubbleWidthInsets)
                headerSize.height += forwardInfoSizeApply.0.height
            } else if let storyMedia = firstMessage.media.first(where: { $0 is TelegramMediaStory }) as? TelegramMediaStory {
                let _ = storyMedia
                if headerSize.height.isZero {
                    headerSize.height += 5.0
                }
                
                forwardSource = firstMessage.peers[storyMedia.storyId.peerId].flatMap(EnginePeer.init)
                if forwardSource == nil, let currentForwardInfo, currentForwardInfo.messageId == firstMessage.id {
                    forwardSource = currentForwardInfo.source
                }

                var storyType: ChatMessageForwardInfoNode.StoryType = .regular
                if let storyItem = firstMessage.associatedStories[storyMedia.storyId], storyItem.data.isEmpty {
                    storyType = .expired
                }
                if let peer = firstMessage.peers[storyMedia.storyId.peerId] as? TelegramChannel, peer.username == nil, peer.usernames.isEmpty {
                    switch peer.participationStatus {
                    case .member:
                        break
                    case .kicked, .left:
                        storyType = .unavailable
                    }
                }
                
                let sizeAndApply = forwardInfoLayout(item.context, item.presentationData, item.presentationData.strings, .bubble(incoming: incoming), forwardSource, nil, nil, nil, ChatMessageForwardInfoNode.StoryData(storyType: storyType), CGSize(width: maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right, height: CGFloat.greatestFiniteMagnitude))
                forwardInfoSizeApply = (sizeAndApply.0, { width in sizeAndApply.1(width) })
                
                if storyType != .regular {
                    headerSize.height += 6.0
                } else {
                    headerSize.height += 2.0
                }
                
                forwardInfoOriginY = headerSize.height
                headerSize.width = max(headerSize.width, forwardInfoSizeApply.0.width + bubbleWidthInsets)
                headerSize.height += forwardInfoSizeApply.0.height
                
                if storyType != .regular {
                    headerSize.height += 16.0
                } else {
                    headerSize.height += 2.0
                }
            }
            
            let hasThreadInfo = !"".isEmpty
                        
            var hasReply = replyMessage != nil || replyForward != nil || replyStory != nil || replyIsLoading
            if !isInstantVideo && hasThreadInfo {
                if let threadId = item.message.threadId, let replyMessage = replyMessage, Int64(replyMessage.id.id) == threadId {
                    hasReply = false
                }
            }
            if !isInstantVideo, hasReply, let threadId = item.message.threadId, let replyMessage, replyQuote == nil, case let .replyThread(replyThread) = item.chatLocation, replyThread.isChannelPost, replyMessage.id.id == Int32(clamping: threadId) {
                hasReply = false
            }
            
            if isSummarized {
                hasReply = true
            }
                        
            if !isInstantVideo && !bubblelessAuthorOnlyHeader, hasReply, (replyMessage != nil || replyForward != nil || replyStory != nil || isSummarized || replyIsLoading) {
                if headerSize.height.isZero {
                    headerSize.height += 11.0
                } else {
                    headerSize.height += 2.0
                }
                let sizeAndApply = replyInfoLayout(ChatMessageReplyInfoNode.Arguments(
                    presentationData: item.presentationData,
                    strings: item.presentationData.strings,
                    context: item.context,
                    type: .bubble(incoming: incoming),
                    message: replyMessage,
                    replyForward: replyForward,
                    quote: replyQuote,
                    innerSubject: replyInnerSubject,
                    story: replyStory,
                    isSummarized: isSummarized,
                    isLoading: replyIsLoading,
                    parentMessage: item.message,
                    constrainedSize: CGSize(width: maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right - 6.0, height: CGFloat.greatestFiniteMagnitude),
                    animationCache: item.controllerInteraction.presentationContext.animationCache,
                    animationRenderer: item.controllerInteraction.presentationContext.animationRenderer,
                    associatedData: item.associatedData,
                    bubbleStyle: bubbleStyle
                ))
                replyInfoSizeApply = (sizeAndApply.0, { realSize, synchronousLoads, animation in sizeAndApply.1(realSize, synchronousLoads, animation) })
                
                replyInfoOriginY = headerSize.height
                headerSize.width = max(headerSize.width, replyInfoSizeApply.0.width + bubbleWidthInsets)
                headerSize.height += replyInfoSizeApply.0.height + 7.0
                
                if !headerSize.height.isZero {
                    headerSize.height -= 7.0
                }
            } else {
                if !headerSize.height.isZero {
                    headerSize.height -= 5.0
                }
            }
        }
        
        // Without bubbles the author's name and the first line under it lead a run: the run's sticky avatar centers on
        // that lead, as the selection checkmark will.
        var bubblelessLeadCenterY: CGFloat?
        if bubbleStyle.isBubbleless && !isSidePanelOpen && displayHeader && authorNameString != nil {
            bubblelessLeadCenterY = chatMessageBubblelessLeadCenterY(nameFont: nameFont, firstLineFont: item.presentationData.bubblelessIncomingBodyFont, nameHeight: nameNodeSizeApply.0.height)
        }
        
        // Without bubbles a card starts below its author header, which stays outside of it, where media under the
        // name does.
        var bubblelessCardTopInset: CGFloat?
        if bubbleStyle == .bubblelessCard {
            if !headerSize.height.isZero {
                headerSize.height += chatMessageBubblelessHeaderMediaSpacing
            }
            bubblelessCardTopInset = headerSize.height
        }
        
        var hideBackground: Bool
        if item.associatedData.hidesBubbleBackground {
            hideBackground = true
        } else if let backgroundHiding {
            switch backgroundHiding {
                case .never:
                    hideBackground = false
                case .emptyWallpaper:
                    hideBackground = hasSolidWallpaper && !displayHeader
                case .always:
                    hideBackground = true
            }
        } else {
            hideBackground = false
        }
        if bubbleStyle.isBubbleless, case .none = alignment {
            hideBackground = true
        }
        
        var removedContentNodeIndices: [Int]?
        findRemoved: for i in 0 ..< currentContentClassesPropertiesAndLayouts.count {
            let currentMessage = currentContentClassesPropertiesAndLayouts[i].0
            let currentClass: AnyClass = currentContentClassesPropertiesAndLayouts[i].1
            for contentItemValue in contentNodeMessagesAndClasses {
                let contentItem = contentItemValue as (message: Message, type: AnyClass, ChatMessageEntryAttributes, BubbleItemAttributes)

                if currentClass == contentItem.type && currentMessage.stableId == contentItem.message.stableId {
                    continue findRemoved
                }
            }
            if removedContentNodeIndices == nil {
                removedContentNodeIndices = [i]
            } else {
                removedContentNodeIndices!.append(i)
            }
        }
        
        var updatedContentNodeOrder = false
        if currentContentClassesPropertiesAndLayouts.count == contentNodeMessagesAndClasses.count {
            for i in 0 ..< currentContentClassesPropertiesAndLayouts.count {
                let currentClass: AnyClass = currentContentClassesPropertiesAndLayouts[i].1
                let contentItem = contentNodeMessagesAndClasses[i] as (message: Message, type: AnyClass, ChatMessageEntryAttributes, BubbleItemAttributes)
                if currentClass != contentItem.type {
                    updatedContentNodeOrder = true
                    break
                }
            }
        }
        
        var contentNodePropertiesAndFinalize: [(ChatMessageBubbleContentProperties, ChatMessageBubbleContentPosition?, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void), UInt32?, Bool?)] = []
        
        var maxContentWidth: CGFloat = headerSize.width
        
        var actionButtonsFinalize: ((CGFloat) -> (CGSize, (_ animation: ListViewItemUpdateAnimation) -> ChatMessageActionButtonsNode))?
        if let additionalContent = item.additionalContent, case let .eventLogGroupedMessages(messages, hasButton) = additionalContent, hasButton {
            let (minWidth, buttonsLayout) = actionButtonsLayout(
                item.context,
                item.presentationData.theme,
                item.presentationData.chatBubbleCorners,
                item.presentationData.strings,
                item.controllerInteraction.presentationContext.backgroundNode,
                ReplyMarkupMessageAttribute(
                    rows: [
                        ReplyMarkupRow(
                            buttons: [ReplyMarkupButton(title: item.presentationData.strings.Channel_AdminLog_ShowMoreMessages(Int32(messages.count - 1)), titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data())), style: nil)]
                        )
                    ],
                    flags: [],
                    placeholder: nil
            ), [:], EngineMessage(item.message), maximumNodeWidth)
            maxContentWidth = max(maxContentWidth, minWidth)
            actionButtonsFinalize = buttonsLayout
            
            lastNodeTopPosition = .None(.Both)
        } else if incoming, let action = item.message.media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction, case let .copyProtectionRequest(isExpired, _, _) = action.action, !isExpired {
            let appConfiguration = item.context.currentAppConfiguration.with { $0 }
            let configuration = CopyProtectionConfiguration.with(appConfiguration: appConfiguration)
            
            let currentTimestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
            let expireDate = item.message.timestamp + configuration.requestExpirePeriod
            
            if expireDate <= currentTimestamp {
                
            } else {
                var buttonDeclineValue: UInt8 = 0
                let buttonDecline = MemoryBuffer(data: Data(bytes: &buttonDeclineValue, count: 1))
                var buttonApproveValue: UInt8 = 1
                let buttonApprove = MemoryBuffer(data: Data(bytes: &buttonApproveValue, count: 1))
                
                let customInfos: [MemoryBuffer: ChatMessageActionButtonsNode.CustomInfo] = [
                    buttonApprove: ChatMessageActionButtonsNode.CustomInfo(
                        isEnabled: true,
                        icon: .suggestedPostApprove
                    ),
                    buttonDecline: ChatMessageActionButtonsNode.CustomInfo(
                        isEnabled: true,
                        icon: .suggestedPostReject
                    )
                ]
                let (minWidth, buttonsLayout) = actionButtonsLayout(
                    item.context,
                    item.presentationData.theme,
                    item.presentationData.chatBubbleCorners,
                    item.presentationData.strings,
                    item.controllerInteraction.presentationContext.backgroundNode,
                    ReplyMarkupMessageAttribute(
                        rows: [
                            ReplyMarkupRow(buttons: [
                                ReplyMarkupButton(title: item.presentationData.strings.Chat_EnableSharingOffer_Reject, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: buttonDecline), style: nil),
                                ReplyMarkupButton(title: item.presentationData.strings.Chat_EnableSharingOffer_Accept, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: buttonApprove), style: nil)
                            ])
                        ],
                        flags: [],
                        placeholder: nil
                    ), customInfos, EngineMessage(item.message), baseWidth)
                maxContentWidth = max(maxContentWidth, minWidth)
                actionButtonsFinalize = buttonsLayout
                
                lastNodeTopPosition = .None(.Both)
            }
        } else if incoming, let action = item.message.media.first(where: { $0 is TelegramMediaAction }) as? TelegramMediaAction, case let .starGiftPurchaseOffer(_, _, expireDate, isAccepted, isDeclined) = action.action, !isAccepted && !isDeclined {
            let currentTimestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
            if expireDate <= currentTimestamp {
                
            } else {
                var buttonDeclineValue: UInt8 = 0
                let buttonDecline = MemoryBuffer(data: Data(bytes: &buttonDeclineValue, count: 1))
                var buttonApproveValue: UInt8 = 1
                let buttonApprove = MemoryBuffer(data: Data(bytes: &buttonApproveValue, count: 1))
                
                let customInfos: [MemoryBuffer: ChatMessageActionButtonsNode.CustomInfo] = [
                    buttonApprove: ChatMessageActionButtonsNode.CustomInfo(
                        isEnabled: true,
                        icon: .suggestedPostApprove
                    ),
                    buttonDecline: ChatMessageActionButtonsNode.CustomInfo(
                        isEnabled: true,
                        icon: .suggestedPostReject
                    )
                ]
                let (minWidth, buttonsLayout) = actionButtonsLayout(
                    item.context,
                    item.presentationData.theme,
                    item.presentationData.chatBubbleCorners,
                    item.presentationData.strings,
                    item.controllerInteraction.presentationContext.backgroundNode,
                    ReplyMarkupMessageAttribute(
                        rows: [
                            ReplyMarkupRow(buttons: [
                                ReplyMarkupButton(title: item.presentationData.strings.Chat_GiftPurchaseOffer_Reject, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: buttonDecline), style: nil),
                                ReplyMarkupButton(title: item.presentationData.strings.Chat_GiftPurchaseOffer_Accept, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: buttonApprove), style: nil)
                            ])
                        ],
                        flags: [],
                        placeholder: nil
                    ), customInfos, EngineMessage(item.message), baseWidth)
                maxContentWidth = max(maxContentWidth, minWidth)
                actionButtonsFinalize = buttonsLayout
                
                lastNodeTopPosition = .None(.Both)
            }
        } else if incoming, let attribute = item.message.attributes.first(where: { $0 is SuggestedPostMessageAttribute }) as? SuggestedPostMessageAttribute, attribute.state == nil {
            var canApprove = true
            if let peer = item.message.peers[item.message.id.peerId] as? TelegramChannel, peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = item.message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect), !mainChannel.hasPermission(.sendSomething) {
                canApprove = false
            }
            
            var buttonDeclineValue: UInt8 = 0
            let buttonDecline = MemoryBuffer(data: Data(bytes: &buttonDeclineValue, count: 1))
            var buttonApproveValue: UInt8 = 1
            let buttonApprove = MemoryBuffer(data: Data(bytes: &buttonApproveValue, count: 1))
            var buttonSuggestChangesValue: UInt8 = 2
            let buttonSuggestChanges = MemoryBuffer(data: Data(bytes: &buttonSuggestChangesValue, count: 1))
            
            let customInfos: [MemoryBuffer: ChatMessageActionButtonsNode.CustomInfo] = [
                buttonDecline: ChatMessageActionButtonsNode.CustomInfo(
                    isEnabled: true,
                    icon: .suggestedPostReject
                ),
                buttonApprove: ChatMessageActionButtonsNode.CustomInfo(
                    isEnabled: canApprove,
                    icon: .suggestedPostApprove
                ),
                buttonSuggestChanges: ChatMessageActionButtonsNode.CustomInfo(
                    isEnabled: canApprove,
                    icon: .suggestedPostEdit
                )
            ]
            
            let (minWidth, buttonsLayout) = actionButtonsLayout(
                item.context,
                item.presentationData.theme,
                item.presentationData.chatBubbleCorners,
                item.presentationData.strings,
                item.controllerInteraction.presentationContext.backgroundNode,
                ReplyMarkupMessageAttribute(
                    rows: [
                        ReplyMarkupRow(buttons: [
                            ReplyMarkupButton(title: item.presentationData.strings.Chat_PostApproval_Message_ActionReject, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: buttonDecline), style: nil),
                            ReplyMarkupButton(title: item.presentationData.strings.Chat_PostApproval_Message_ActionApprove, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: buttonApprove), style: nil)
                        ]),
                        ReplyMarkupRow(buttons: [
                            ReplyMarkupButton(title: item.presentationData.strings.Chat_PostApproval_Message_ActionSuggestChanges, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: buttonSuggestChanges), style: nil)
                        ])
                    ],
                    flags: [],
                    placeholder: nil
            ), customInfos, EngineMessage(item.message), baseWidth)
            maxContentWidth = max(maxContentWidth, minWidth)
            actionButtonsFinalize = buttonsLayout
            
            lastNodeTopPosition = .None(.Both)
        } else if let replyMarkup = replyMarkup, !item.presentationData.isPreview {
            // A host that hides the bubble's background (the News feed) has no wallpaper under the buttons to draw
            // their plates from: they stand on glass capsules, as in a chat without bubbles.
            var buttonsBubbleCorners = item.presentationData.chatBubbleCorners
            var buttonsConstrainedWidth = maximumNodeWidth
            if item.associatedData.hidesBubbleBackground {
                buttonsBubbleCorners.bubbleMode = false
                // Measured at the width they are laid out at, the text column (see below): the titles are not
                // measured again.
                buttonsConstrainedWidth = maximumContentWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right
            }
            let (minWidth, buttonsLayout) = actionButtonsLayout(item.context, item.presentationData.theme, buttonsBubbleCorners, item.presentationData.strings, item.controllerInteraction.presentationContext.backgroundNode, replyMarkup, [:], EngineMessage(item.message), buttonsConstrainedWidth)
            maxContentWidth = max(maxContentWidth, minWidth)
            actionButtonsFinalize = buttonsLayout
        } else if item.content.firstMessageAttributes.displayContinueThreadFooter {
            var buttonValue: UInt8 = 3
            let button = MemoryBuffer(data: Data(bytes: &buttonValue, count: 1))
            
            let customInfos: [MemoryBuffer: ChatMessageActionButtonsNode.CustomInfo] = [
                button: ChatMessageActionButtonsNode.CustomInfo(
                    isEnabled: true,
                    icon: .actionArrow
                ),
            ]
            
            let (minWidth, buttonsLayout) = actionButtonsLayout(
                item.context,
                item.presentationData.theme,
                item.presentationData.chatBubbleCorners,
                item.presentationData.strings,
                item.controllerInteraction.presentationContext.backgroundNode,
                ReplyMarkupMessageAttribute(
                    rows: [
                        ReplyMarkupRow(buttons: [
                            ReplyMarkupButton(title: item.presentationData.strings.Chat_MessageContinueLastThread, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: button), style: nil)
                        ])
                    ],
                    flags: [],
                    placeholder: nil
            ), customInfos, EngineMessage(item.message), baseWidth)
            maxContentWidth = max(maxContentWidth, minWidth)
            actionButtonsFinalize = buttonsLayout
            
            lastNodeTopPosition = .None(.Both)
        }
        
        var reactionButtonsFinalize: ((CGFloat) -> (CGSize, (_ animation: ListViewItemUpdateAnimation) -> ChatMessageReactionButtonsNode))?
        if !bubbleReactions.reactions.isEmpty && !item.presentationData.isPreview {
            var centerAligned = false
            for media in item.message.media {
                if let action = media as? TelegramMediaAction {
                    switch action.action {
                    case .phoneCall:
                        break
                    case .conferenceCall:
                        break
                    default:
                        centerAligned = true
                    }
                } else if let _ = media as? TelegramMediaExpiredContent {
                    centerAligned = true
                }
                break
            }
            // Under centred content without an action (a story mention) the reactions are centred too.
            if case .center = alignment {
                centerAligned = true
            }

            var maximumNodeWidth = maximumNodeWidth
            if hasInstantVideo {
                maximumNodeWidth = min(309.0, baseWidth - 84.0)
            }
            let (minWidth, buttonsLayout) = reactionButtonsLayout(ChatMessageReactionButtonsNode.Arguments(
                context: item.context,
                presentationData: item.presentationData,
                presentationContext: item.controllerInteraction.presentationContext,
                availableReactions: item.associatedData.availableReactions,
                savedMessageTags: item.associatedData.savedMessageTags,
                reactions: bubbleReactions,
                message: EngineMessage(item.message),
                associatedData: item.associatedData,
                accountPeer: item.associatedData.accountPeer,
                isIncoming: incoming,
                constrainedWidth: maximumNodeWidth,
                centerAligned: centerAligned,
                colorType: item.presentationData.chatBubbleCorners.bubbleMode ? .freeform : .incoming
            ))
            maxContentWidth = max(maxContentWidth, minWidth)
            reactionButtonsFinalize = buttonsLayout
        }
        
        // Without bubbles media keeps its own width when a caption makes the message wider.
        var bubblelessMediaWidths: [Int: CGFloat] = [:]
        for i in 0 ..< contentPropertiesAndLayouts.count {
            let (_, contentNodeProperties, preparePosition, _, contentNodeLayout, contentGroupId, itemSelection) = contentPropertiesAndLayouts[i]
            
            if let mosaicRange = mosaicRange, mosaicRange.contains(i), let (framesAndPositions, size) = calculatedGroupFramesAndSize {
                let mosaicIndex = i - mosaicRange.lowerBound
                
                let position = framesAndPositions[mosaicIndex].1
                
                let topLeft: ChatMessageBubbleContentMosaicNeighbor
                let topRight: ChatMessageBubbleContentMosaicNeighbor
                let bottomLeft: ChatMessageBubbleContentMosaicNeighbor
                let bottomRight: ChatMessageBubbleContentMosaicNeighbor
                
                switch firstNodeTopPosition {
                    case .Neighbour:
                        topLeft = .merged
                        topRight = .merged
                    case .BubbleNeighbour:
                        topLeft = .mergedBubble
                        topRight = .mergedBubble
                    case let .None(status):
                        if position.contains(.top) && position.contains(.left) {
                            switch status {
                            case .Left, .Both:
                                topLeft = .mergedBubble
                            case .Right:
                                topLeft = .none(tail: false)
                            case .None:
                                topLeft = .none(tail: false)
                            }
                        } else {
                            topLeft = .merged
                        }
                        
                        if position.contains(.top) && position.contains(.right) {
                            switch status {
                            case .Left:
                                topRight = .none(tail: false)
                            case .Right, .Both:
                                topRight = .mergedBubble
                            case .None:
                                topRight = .none(tail: false)
                            }
                        } else {
                            topRight = .merged
                        }
                }
                
                let lastMosaicBottomPosition: ChatMessageBubbleRelativePosition
                if mosaicRange.upperBound - 1 == contentNodeCount - 1 {
                    lastMosaicBottomPosition = lastNodeTopPosition
                } else {
                    lastMosaicBottomPosition = .Neighbour(false, .text, .default)
                }
                
                if position.contains(.bottom), case .Neighbour = lastMosaicBottomPosition {
                    bottomLeft = .merged
                    bottomRight = .merged
                } else {
                    var switchValue = lastNodeTopPosition
                    if !"".isEmpty {
                        switchValue = .BubbleNeighbour
                    }

                    switch switchValue {
                        case .Neighbour:
                            bottomLeft = .merged
                            bottomRight = .merged
                        case .BubbleNeighbour:
                            bottomLeft = .mergedBubble
                            bottomRight = .mergedBubble
                        case let .None(status):
                            if position.contains(.bottom) && position.contains(.left) {
                                switch status {
                                case .Left, .Both:
                                    bottomLeft = .mergedBubble
                                case .Right:
                                    bottomLeft = .none(tail: false)
                                case let .None(tailStatus):
                                    if case .Incoming = tailStatus {
                                        bottomLeft = .none(tail: true)
                                    } else {
                                        bottomLeft = .none(tail: false)
                                    }
                                }
                            } else {
                                bottomLeft = .merged
                            }
                            
                            if position.contains(.bottom) && position.contains(.right) {
                                switch status {
                                case .Left:
                                    bottomRight = .none(tail: false)
                                case .Right, .Both:
                                    bottomRight = .mergedBubble
                                case let .None(tailStatus):
                                    if case .Outgoing = tailStatus {
                                        bottomRight = .none(tail: true)
                                    } else {
                                        bottomRight = .none(tail: false)
                                    }
                                }
                            } else {
                                bottomRight = .merged
                            }
                    }
                }
                
                var mosaicCorners = ChatMessageBubbleContentMosaicPosition(topLeft: topLeft, topRight: topRight, bottomLeft: bottomLeft, bottomRight: bottomRight)
                if bubbleStyle == .bubbleless {
                    // Without bubbles no bubble wraps the album: whatever sits above or below it, its outer corners are
                    // round, and only the corners between its own items stay tight.
                    mosaicCorners = ChatMessageBubbleContentMosaicPosition(
                        topLeft: position.contains(.top) && position.contains(.left) ? .none(tail: false) : .merged,
                        topRight: position.contains(.top) && position.contains(.right) ? .none(tail: false) : .merged,
                        bottomLeft: position.contains(.bottom) && position.contains(.left) ? .none(tail: false) : .merged,
                        bottomRight: position.contains(.bottom) && position.contains(.right) ? .none(tail: false) : .merged
                    )
                }
                let (_, contentNodeFinalize) = contentNodeLayout(framesAndPositions[mosaicIndex].0.size, .mosaic(position: mosaicCorners, wide: position.isWide))
                
                contentNodePropertiesAndFinalize.append((contentNodeProperties, nil, contentNodeFinalize, contentGroupId, itemSelection))
                
                maxContentWidth = max(maxContentWidth, size.width)
            } else {
                let contentPosition: ChatMessageBubbleContentPosition
                switch preparePosition {
                    case .linear:
                        let topPosition: ChatMessageBubbleRelativePosition
                        let bottomPosition: ChatMessageBubbleRelativePosition
                        
                        var topBubbleAttributes = BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)
                        var bottomBubbleAttributes = BubbleItemAttributes(isAttachment: false, neighborType: .text, neighborSpacing: .default)
                        if i != 0 {
                            topBubbleAttributes = contentPropertiesAndLayouts[i - 1].3
                        }
                        if i != contentPropertiesAndLayouts.count - 1 {
                            bottomBubbleAttributes = contentPropertiesAndLayouts[i + 1].3
                        }

                        if i == 0 || (i == 1 && contentPropertiesAndLayouts[0].1.isDetached) {
                            topPosition = firstNodeTopPosition
                        } else {
                            topPosition = .Neighbour(topBubbleAttributes.isAttachment, topBubbleAttributes.neighborType, topBubbleAttributes.neighborSpacing)
                        }
                        
                        if i == contentNodeCount - 1 {
                            bottomPosition = lastNodeTopPosition
                        } else {
                            bottomPosition = .Neighbour(bottomBubbleAttributes.isAttachment, bottomBubbleAttributes.neighborType, bottomBubbleAttributes.neighborSpacing)
                        }
                    
                        contentPosition = .linear(top: topPosition, bottom: bottomPosition)
                    case .mosaic:
                        assertionFailure()
                        contentPosition = .linear(top: .Neighbour(false, .text, .default), bottom: .Neighbour(false, .text, .default))
                }
                let (contentNodeWidth, contentNodeFinalize) = contentNodeLayout(CGSize(width: maximumNodeWidth, height: CGFloat.greatestFiniteMagnitude), contentPosition)
                #if DEBUG
                if contentNodeWidth > maximumNodeWidth {
                    print("contentNodeWidth \(contentNodeWidth) > \(maximumNodeWidth)")
                }
                #endif
                
                if contentNodeProperties.isDetached {
                    
                } else {
                    maxContentWidth = max(maxContentWidth, contentNodeWidth)
                }
                if bubbleStyle == .bubbleless && contentPropertiesAndLayouts[i].3.neighborType == .media {
                    bubblelessMediaWidths[i] = contentNodeWidth
                }
                
                contentNodePropertiesAndFinalize.append((contentNodeProperties, contentPosition, contentNodeFinalize, contentGroupId, itemSelection))
            }
        }
        
        if bubbleStyle == .bubblelessCard && !item.content.firstMessage.media.contains(where: { $0 is TelegramMediaAction }) {
            // Without bubbles a card is the column's width, so a poll or a checklist lines up with text and media on its
            // edge; a call card (the one card with an action) is as wide as its line, and a giveaway keeps its own width.
            maxContentWidth = max(maxContentWidth, maximumContentWidth)
        }
        
        var contentSize = CGSize(width: maxContentWidth, height: 0.0)
        var contentNodeFramesPropertiesAndApply: [(CGRect, ChatMessageBubbleContentProperties, Bool, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void)] = []
        var contentContainerNodeFrames: [(UInt32, CGRect, Bool?, CGFloat)] = []
        var currentContainerGroupId: UInt32?
        var currentItemSelection: Bool?
        
        var contentNodesHeight: CGFloat = 0.0
        var totalContentNodesHeight: CGFloat = 0.0
        var currentContainerGroupOverlap: CGFloat = 0.0
        var detachedContentNodesHeight: CGFloat = 0.0
        var additionalTopHeight: CGFloat = 0.0
        
        var mosaicStatusOrigin: CGPoint?
        var unlockButtonPosition: CGPoint?
        var mediaInfoOrigin: CGPoint?
        for i in 0 ..< contentNodePropertiesAndFinalize.count {
            let (properties, position, finalize, contentGroupId, itemSelection) = contentNodePropertiesAndFinalize[i]
                
            if let position = position, case let .linear(top, bottom) = position {
                if case let .Neighbour(_, _, spacing) = top, case let .overlap(overlap) = spacing {
                    currentContainerGroupOverlap = overlap
                }
                if case let .Neighbour(_, _, spacing) = bottom, case let .overlap(overlap) = spacing {
                    currentContainerGroupOverlap = overlap
                }
            }
            
            if let mosaicRange = mosaicRange, mosaicRange.contains(i), let (framesAndPositions, size) = calculatedGroupFramesAndSize {
                let mosaicIndex = i - mosaicRange.lowerBound
                
                if mosaicIndex == 0 && (i == 0 || (i == 1 && detachedContentNodesHeight > 0)) {
                    if !headerSize.height.isZero {
                        // Without bubbles an album starts where any media under the name does.
                        let headerSpacing: CGFloat = bubbleStyle.isBubbleless ? chatMessageBubblelessHeaderMediaSpacing : 7.0
                        contentNodesHeight += headerSpacing
                        totalContentNodesHeight += headerSpacing
                    }
                }
                
                var contentNodeOriginY = contentNodesHeight
                if detachedContentNodesHeight > 0 {
                    contentNodeOriginY -= detachedContentNodesHeight - 4.0
                }
                
                let (_, apply) = finalize(maxContentWidth)
                let contentNodeFrame = framesAndPositions[mosaicIndex].0.offsetBy(dx: 0.0, dy: contentNodeOriginY)
                contentNodeFramesPropertiesAndApply.append((contentNodeFrame, properties, true, apply))
                
                if i == mosaicRange.upperBound - 1 {
                    unlockButtonPosition = CGPoint(x: size.width / 2.0, y: contentNodesHeight + size.height / 2.0)
                    mediaInfoOrigin = CGPoint(x: size.width, y: contentNodesHeight)
                    
                    contentNodesHeight += size.height
                    totalContentNodesHeight += size.height
                    
                    mosaicStatusOrigin = contentNodeFrame.bottomRight
                }
            } else {
                let contentProperties = contentPropertiesAndLayouts[i].3
                
                if (i == 0 || (i == 1 && detachedContentNodesHeight > 0)) && !headerSize.height.isZero {
                    var headerSpacing = properties.headerSpacing
                    if bubbleStyle.isBubbleless && headerSpacing > 0.0 {
                        if bubbleStyle == .bubblelessCard {
                            // Inside a card, whose outline already starts below the header, this is the card's padding.
                            headerSpacing += 4.0
                        } else {
                            // Content that asks for room under the header (media, a map, a game) starts where any media
                            // under the name does; text and files keep their own insets.
                            headerSpacing = chatMessageBubblelessHeaderMediaSpacing
                        }
                    }
                    if contentGroupId == nil {
                        contentNodesHeight += headerSpacing
                    }
                    totalContentNodesHeight += headerSpacing
                }
                                
                if currentContainerGroupId != contentGroupId {
                    if let containerGroupId = currentContainerGroupId {
                        var overlapOffset: CGFloat = 0.0
                        if !contentContainerNodeFrames.isEmpty {
                            overlapOffset = currentContainerGroupOverlap
                        }
                        var containerContentNodesOrigin = contentNodesHeight
                        var containerContentNodesHeight = contentNodesHeight
                        if detachedContentNodesHeight > 0 {
                            if contentContainerNodeFrames.isEmpty {
                                containerContentNodesHeight -= detachedContentNodesHeight - 4.0
                                containerContentNodesOrigin -= detachedContentNodesHeight - 4.0
                            }
                        }
                        let containerFrame = CGRect(x: 0.0, y: headerSize.height + totalContentNodesHeight - containerContentNodesOrigin - overlapOffset, width: maxContentWidth, height: containerContentNodesHeight)
                        contentContainerNodeFrames.append((containerGroupId, containerFrame, currentItemSelection, currentContainerGroupOverlap))
                                                
                        if !overlapOffset.isZero {
                            totalContentNodesHeight -= currentContainerGroupOverlap
                        }
                        if contentGroupId == nil {
                            totalContentNodesHeight += 3.0
                        }
                    }
                    contentNodesHeight = contentGroupId == nil ? totalContentNodesHeight : 0.0
                    currentContainerGroupId = contentGroupId
                    currentItemSelection = itemSelection
                }
                
                var contentNodeOriginY = contentNodesHeight
                if detachedContentNodesHeight > 0, contentContainerNodeFrames.isEmpty {
                    contentNodeOriginY -= detachedContentNodesHeight - 4.0
                }
                
                var finalizeWidth = maxContentWidth
                if bubbleStyle == .bubbleless, let mediaWidth = bubblelessMediaWidths[i] {
                    finalizeWidth = min(mediaWidth, maxContentWidth)
                }
                let (size, apply) = finalize(finalizeWidth)
                let containerFrame = CGRect(origin: CGPoint(x: 0.0, y: contentNodeOriginY), size: size)
                contentNodeFramesPropertiesAndApply.append((containerFrame, properties, contentGroupId == nil, apply))
                
                if contentProperties.neighborType == .media && unlockButtonPosition == nil {
                    unlockButtonPosition = containerFrame.center
                    mediaInfoOrigin = CGPoint(x: containerFrame.width, y: containerFrame.minY)
                }
                
                contentNodesHeight += size.height
                totalContentNodesHeight += size.height
                
                if properties.isDetached {
                    detachedContentNodesHeight += size.height + 4.0
                    totalContentNodesHeight += 4.0
                }
            }
        }
        
        if let containerGroupId = currentContainerGroupId {
            var overlapOffset: CGFloat = 0.0
            if !contentContainerNodeFrames.isEmpty {
                overlapOffset = currentContainerGroupOverlap
            }
            var containerContentNodesOrigin = contentNodesHeight
            var containerContentNodesHeight = contentNodesHeight
            if detachedContentNodesHeight > 0 {
                if contentContainerNodeFrames.isEmpty {
                    containerContentNodesHeight -= detachedContentNodesHeight - 4.0
                    containerContentNodesOrigin -= detachedContentNodesHeight - 4.0
                }
            }
            contentContainerNodeFrames.append((containerGroupId, CGRect(x: 0.0, y: headerSize.height + totalContentNodesHeight - containerContentNodesOrigin - overlapOffset, width: maxContentWidth, height: containerContentNodesHeight), currentItemSelection, currentContainerGroupOverlap))
            if !overlapOffset.isZero {
                totalContentNodesHeight -= currentContainerGroupOverlap
            }
        }
        
        contentSize.height += totalContentNodesHeight
        
        if let paidContent = item.message.media.first(where: { $0 is TelegramMediaPaidContent }) as? TelegramMediaPaidContent, let media = paidContent.extendedMedia.first {
            var isLocked = false
            if case .preview = media {
                isLocked = true
            } else if item.presentationData.isPreview {
                isLocked = true
            }
            if isLocked {
                let sizeAndApply = unlockButtonLayout(ChatMessageUnlockMediaNode.Arguments(
                    presentationData: item.presentationData,
                    strings: item.presentationData.strings,
                    context: item.context,
                    controllerInteraction: item.controllerInteraction,
                    message: EngineMessage(item.message),
                    media: paidContent,
                    constrainedSize: CGSize(width: maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right, height: CGFloat.greatestFiniteMagnitude),
                    animationCache: item.controllerInteraction.presentationContext.animationCache,
                    animationRenderer: item.controllerInteraction.presentationContext.animationRenderer
                ))
                unlockButtonSizeApply = (sizeAndApply.0, { synchronousLoads in sizeAndApply.1(synchronousLoads) })
            } else {
                let sizeAndApply = mediaInfoLayout(ChatMessageStarsMediaInfoNode.Arguments(
                    presentationData: item.presentationData,
                    context: item.context,
                    message: EngineMessage(item.message),
                    media: paidContent,
                    constrainedSize: CGSize(width: maximumNodeWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right, height: CGFloat.greatestFiniteMagnitude),
                    animationCache: item.controllerInteraction.presentationContext.animationCache,
                    animationRenderer: item.controllerInteraction.presentationContext.animationRenderer
                ))
                mediaInfoSizeApply = (sizeAndApply.0, { synchronousLoads in sizeAndApply.1(synchronousLoads) })
            }
        }
        
        var actionButtonsSizeAndApply: (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageActionButtonsNode)?
        if let actionButtonsFinalize = actionButtonsFinalize {
            var actionButtonsWidth = maxContentWidth
            if let bubblelessColumn {
                // Without bubbles buttons are as wide as media in the same place, rather than as the message's text
                // happens to be.
                actionButtonsWidth = max(actionButtonsWidth, min(bubblelessColumn.width, layoutConstants.image.maxDimensions.width))
            }
            if item.associatedData.hidesBubbleBackground {
                // With no background the text column's edges show: the buttons span the column, as its link previews
                // do, whatever the width of the text above them.
                actionButtonsWidth = maximumContentWidth - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right
            }
            actionButtonsSizeAndApply = actionButtonsFinalize(actionButtonsWidth)
        }
        
        var reactionButtonsSizeAndApply: (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageReactionButtonsNode)?
        if let reactionButtonsFinalize = reactionButtonsFinalize {
            var maxContentWidth = maxContentWidth
            if hasInstantVideo {
                maxContentWidth = min(310.0, baseWidth - 84.0)
            }
            reactionButtonsSizeAndApply = reactionButtonsFinalize(maxContentWidth)
        }
        
        var suggestedPostInfoNodeLayout: (CGSize, () -> ChatMessageSuggestedPostInfoNode)?
        for attribute in item.message.attributes {
            if let _ = attribute as? SuggestedPostMessageAttribute {
                let suggestedPostInfoNodeLayoutValue = makeSuggestedPostInfoNodeLayout(item, baseWidth)
                suggestedPostInfoNodeLayout = suggestedPostInfoNodeLayoutValue
            }
        }
        
        if let suggestedPostInfoNodeLayout {
            additionalTopHeight += 4.0 + suggestedPostInfoNodeLayout.0.height + 8.0
        }
                
        let minimalContentSize: CGSize
        if hideBackground {
            minimalContentSize = CGSize(width: 1.0, height: 1.0)
        } else {
            minimalContentSize = layoutConstants.bubble.minimumSize
        }
        let calculatedBubbleHeight = headerSize.height + contentSize.height + layoutConstants.bubble.contentInsets.top + layoutConstants.bubble.contentInsets.bottom
        let layoutBubbleSize = CGSize(width: max(contentSize.width, headerSize.width) + layoutConstants.bubble.contentInsets.left + layoutConstants.bubble.contentInsets.right, height: max(minimalContentSize.height, calculatedBubbleHeight - detachedContentNodesHeight))
        var contentVerticalOffset: CGFloat = 0.0
        if minimalContentSize.height > calculatedBubbleHeight + 2.0 {
            contentVerticalOffset = floorToScreenPixels((minimalContentSize.height - calculatedBubbleHeight) / 2.0)
        }
        
        let availableWidth = params.width - params.leftInset - params.rightInset
        let backgroundFrame: CGRect
        let contentOrigin: CGPoint
        let contentUpperRightCorner: CGPoint
        switch alignment {
            case .none:
                var incomingOriginX = params.leftInset + layoutConstants.bubble.edgeInset + avatarInset
                if let bubblelessColumn {
                    incomingOriginX = bubblelessColumn.originX
                    if let avatarOffset, !avatarOffset.isZero {
                        // A round video playing at full size slides the run's avatar away and takes its column.
                        incomingOriginX = params.leftInset + chatMessageBubblelessMargin
                    }
                    if bubbleStyle == .bubblelessCard {
                        // The card keeps the bubble's tail column, so its visible edge lands on the text column.
                        incomingOriginX -= layoutConstants.bubble.contentInsets.left
                    }
                }
                backgroundFrame = CGRect(origin: CGPoint(x: incoming ? incomingOriginX : (params.width - params.rightInset - layoutBubbleSize.width - layoutConstants.bubble.edgeInset - deliveryFailedInset), y: detachedContentNodesHeight + additionalTopHeight), size: layoutBubbleSize)
                contentOrigin = CGPoint(x: backgroundFrame.origin.x + (incoming ? layoutConstants.bubble.contentInsets.left : layoutConstants.bubble.contentInsets.right), y: backgroundFrame.origin.y + layoutConstants.bubble.contentInsets.top + headerSize.height + contentVerticalOffset)
                contentUpperRightCorner = CGPoint(x: backgroundFrame.maxX - (incoming ? layoutConstants.bubble.contentInsets.right : layoutConstants.bubble.contentInsets.left), y: backgroundFrame.origin.y + layoutConstants.bubble.contentInsets.top + headerSize.height)
            case .center:
                backgroundFrame = CGRect(origin: CGPoint(x: params.leftInset + floor((availableWidth - layoutBubbleSize.width) / 2.0), y: detachedContentNodesHeight), size: layoutBubbleSize)
                let contentOriginX: CGFloat
                if !hideBackground {
                    contentOriginX = (incoming ? layoutConstants.bubble.contentInsets.left : layoutConstants.bubble.contentInsets.right)
                } else {
                    contentOriginX = floor(layoutConstants.bubble.contentInsets.right + layoutConstants.bubble.contentInsets.left) / 2.0
                }
                contentOrigin = CGPoint(x: backgroundFrame.minX + contentOriginX, y: backgroundFrame.minY + layoutConstants.bubble.contentInsets.top + headerSize.height + contentVerticalOffset)
                contentUpperRightCorner = CGPoint(x: backgroundFrame.maxX - (incoming ? layoutConstants.bubble.contentInsets.right : layoutConstants.bubble.contentInsets.left), y: backgroundFrame.origin.y + layoutConstants.bubble.contentInsets.top + headerSize.height)
        }
        
        let bubbleContentWidth = maxContentWidth - layoutConstants.bubble.edgeInset * 2.0 - (layoutConstants.bubble.contentInsets.right + layoutConstants.bubble.contentInsets.left)

        var layoutSize = CGSize(width: params.width, height: layoutBubbleSize.height + detachedContentNodesHeight + additionalTopHeight)
        
        if let reactionButtonsSizeAndApply = reactionButtonsSizeAndApply {
            layoutSize.height += 4.0 + reactionButtonsSizeAndApply.0.height + 2.0
        }
        // Without bubbles the first row of buttons under text sits about as far below the descenders as the rows sit
        // apart: the text's own bottom inset already keeps most of that room.
        let bubblelessActionButtonsLift: CGFloat = (bubbleStyle == .bubbleless && contentNodeMessagesAndClasses.last?.1 == ChatMessageTextBubbleContentNode.self) ? chatMessageBubblelessActionButtonsLift : 0.0
        if let actionButtonsSizeAndApply = actionButtonsSizeAndApply {
            layoutSize.height += 1.0 + actionButtonsSizeAndApply.0.height - bubblelessActionButtonsLift
        }
        
        var layoutInsets = UIEdgeInsets(top: mergedTop.merged ? layoutConstants.bubble.mergedSpacing : layoutConstants.bubble.defaultSpacing, left: 0.0, bottom: mergedBottom.merged ? layoutConstants.bubble.mergedSpacing : layoutConstants.bubble.defaultSpacing, right: 0.0)
        if dateHeaderAtBottom.hasDate && dateHeaderAtBottom.hasTopic {
            layoutInsets.top += layoutConstants.timestampDateAndTopicHeaderHeight
        } else {
            if dateHeaderAtBottom.hasDate {
                layoutInsets.top += layoutConstants.timestampHeaderHeight
            }
            if dateHeaderAtBottom.hasTopic {
                layoutInsets.top += layoutConstants.timestampHeaderHeight
            }
            if isAd {
                layoutInsets.top += 4.0
            }
        }
        
        if !item.presentationData.chatBubbleCorners.bubbleMode {
            // Without bubbles messages follow each other like paragraphs; bubbles and service messages keep a little
            // more air (`chatMessageBubblelessRhythm`). Text brings the room of its own lines, as do rich data, a file and
            // a contact, which keep their half of a block gap themselves; anything else is a block.
            func blockKind(_ type: AnyClass) -> ChatMessageBubblelessBlockKind {
                if type == ChatMessageTextBubbleContentNode.self || type == ChatMessageRichDataBubbleContentNode.self || type == ChatMessageFileBubbleContentNode.self || type == ChatMessageContactBubbleContentNode.self {
                    return .text
                }
                return .block
            }
            let rhythm = chatMessageBubblelessRhythm(
                style: bubbleStyle,
                incoming: incoming,
                mergedTop: mergedTop.merged,
                mergedBottom: mergedBottom.merged,
                hasDateAbove: dateHeaderAtBottom.hasDate,
                hasBubbleAbove: dateHeaderAtBottom.hasBubbleAbove,
                hasBubbleBelow: dateHeaderAtBottom.hasBubbleBelow,
                hasHeader: !headerSize.height.isZero,
                firstBlock: contentNodeMessagesAndClasses.first.flatMap { blockKind($0.1) },
                lastBlock: contentNodeMessagesAndClasses.last.flatMap { blockKind($0.1) },
                hasButtonsOrReactionsBelow: reactionButtonsSizeAndApply != nil || actionButtonsSizeAndApply != nil
            )
            layoutInsets.top += rhythm.top
            layoutInsets.bottom += rhythm.bottom
        }
        
        layoutSize.height += layoutInsets.top + layoutInsets.bottom
        
        let layout = ListViewItemNodeLayout(contentSize: layoutSize, insets: UIEdgeInsets())
        
        let graphics = PresentationResourcesChat.principalGraphics(theme: item.presentationData.theme.theme, wallpaper: item.presentationData.theme.wallpaper, bubbleCorners: item.presentationData.chatBubbleCorners)
        
        var updatedMergedTop = mergedBottom
        var updatedMergedBottom = mergedTop
        if mosaicRange == nil {
            if contentNodePropertiesAndFinalize.first?.0.forceFullCorners ?? false {
                updatedMergedTop = .semanticallyMerged
            }
            if headerSize.height.isZero && contentNodePropertiesAndFinalize.first?.0.forceFullCorners ?? false {
                updatedMergedBottom = .none
            }
            if actionButtonsSizeAndApply != nil || reactionButtonsSizeAndApply != nil {
                updatedMergedTop = .fullyMerged
            }
        }
        
        let disablesComments = !hasInstantVideo
        
        return (layout, { animation, applyInfo, synchronousLoads in
            return ChatMessageBubbleItemNode.applyLayout(selfReference: selfReference, animation, synchronousLoads,
                inputParams: (item, params, mergedTop, mergedBottom, dateHeaderAtBottom),
                params: params,
                applyInfo: applyInfo,
                layout: layout,
                layoutInsets: layoutInsets,
                item: item,
                forwardSource: forwardSource,
                forwardAuthorSignature: forwardAuthorSignature,
                accessibilityData: accessibilityData,
                actionButtonsSizeAndApply: actionButtonsSizeAndApply,
                reactionButtonsSizeAndApply: reactionButtonsSizeAndApply,
                updatedMergedTop: updatedMergedTop,
                updatedMergedBottom: updatedMergedBottom,
                hideBackground: hideBackground,
                bubbleFill: bubbleFill,
                bubblelessCardTopInset: bubblelessCardTopInset,
                bubblelessActionButtonsLift: bubblelessActionButtonsLift,
                bubblelessSideButtonsX: bubblelessSideButtonsX,
                isUnsupportedMessage: isUnsupportedContent,
                bubblelessSelectedNeighbors: (dateHeaderAtBottom.selectedAbove, dateHeaderAtBottom.selectedBelow),
                incoming: incoming,
                graphics: graphics,
                presentationContext: item.controllerInteraction.presentationContext,
                bubbleContentWidth: bubbleContentWidth,
                backgroundFrame: backgroundFrame.offsetBy(dx: 0.0, dy: layoutInsets.top),
                deliveryFailedInset: deliveryFailedInset,
                nameNodeSizeApply: nameNodeSizeApply,
                bubblelessHeaderTime: bubblelessHeaderTime,
                bubblelessHeaderRankOffset: bubblelessHeaderRankOffset,
                bubblelessLeadCenterY: bubblelessLeadCenterY,
                hasAvatar: hasAvatar,
                viaWidth: viaWidth,
                contentOrigin: contentOrigin.offsetBy(dx: 0.0, dy: layoutInsets.top),
                nameNodeOriginY: layoutInsets.top + nameNodeOriginY + detachedContentNodesHeight + additionalTopHeight,
                hasTitleAvatar: hasTitleAvatar,
                hasTitleTopicNavigation: hasTitleTopicNavigation,
                authorNameColor: authorNameColor,
                layoutConstants: layoutConstants,
                currentCredibilityIcon: currentCredibilityIcon,
                authorVerificationIcon: authorVerificationIcon,
                rankBadgeNodeSizeApply: rankBadgeNodeSizeApply,
                ephemeralBadgeNodeSizeApply: ephemeralBadgeNodeSizeApply,
                ephemeralBadgeOriginY: layoutInsets.top + ephemeralBadgeOriginY + detachedContentNodesHeight + additionalTopHeight,
                ephemeralBadgeIconSize: ephemeralBadgeIconSize,
                ephemeralBadgeIconSpacing: ephemeralBadgeIconSpacing,
                ephemeralBadgeHorizontalInset: ephemeralBadgeHorizontalInset,
                boostNodeSizeApply: boostNodeSizeApply,
                contentUpperRightCorner: contentUpperRightCorner,
                threadInfoSizeApply: threadInfoSizeApply,
                threadInfoOriginY: layoutInsets.top + threadInfoOriginY + detachedContentNodesHeight + additionalTopHeight,
                forwardInfoSizeApply: forwardInfoSizeApply,
                forwardInfoOriginY: layoutInsets.top + forwardInfoOriginY + detachedContentNodesHeight + additionalTopHeight,
                replyInfoSizeApply: replyInfoSizeApply,
                replyInfoOriginY: layoutInsets.top + replyInfoOriginY + detachedContentNodesHeight + additionalTopHeight,
                removedContentNodeIndices: removedContentNodeIndices,
                updatedContentNodeOrder: updatedContentNodeOrder,
                addedContentNodes: addedContentNodes,
                contentNodeMessagesAndClasses: contentNodeMessagesAndClasses,
                contentNodeFramesPropertiesAndApply: contentNodeFramesPropertiesAndApply,
                contentContainerNodeFrames: contentContainerNodeFrames.map { containerGroupId, containerFrame, currentItemSelection, currentContainerGroupOverlap in
                    return (containerGroupId, containerFrame.offsetBy(dx: 0.0, dy: layoutInsets.top), currentItemSelection, currentContainerGroupOverlap)
                },
                mosaicStatusOrigin: mosaicStatusOrigin,
                mosaicStatusSizeAndApply: mosaicStatusSizeAndApply,
                unlockButtonPosition: unlockButtonPosition,
                unlockButtonSizeAndApply: unlockButtonSizeApply,
                mediaInfoOrigin: mediaInfoOrigin,
                mediaInfoSizeAndApply: mediaInfoSizeApply,
                needsSummarizeButton: needsSummarizeButton,
                needsShareButton: needsShareButton,
                shareButtonOffset: shareButtonOffset,
                avatarOffset: avatarOffset,
                hidesHeaders: hidesHeaders,
                disablesComments: disablesComments,
                suggestedPostInfoNodeLayout: suggestedPostInfoNodeLayout,
                alignment: alignment,
                isSidePanelOpen: isSidePanelOpen,
                authorRank: authorRank
            )
        })
    }
    
    private static func applyLayout(selfReference: Weak<ChatMessageBubbleItemNode>,
        _ animation: ListViewItemUpdateAnimation,
        _ synchronousLoads: Bool,
        inputParams: Params,
        params: ListViewItemLayoutParams,
        applyInfo: ListViewItemApply,
        layout: ListViewItemNodeLayout,
        layoutInsets: UIEdgeInsets,
        item: ChatMessageItem,
        forwardSource: EnginePeer?,
        forwardAuthorSignature: String?,
        accessibilityData: ChatMessageAccessibilityData,
        actionButtonsSizeAndApply: (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageActionButtonsNode)?,
        reactionButtonsSizeAndApply: (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageReactionButtonsNode)?,
        updatedMergedTop: ChatMessageMerge,
        updatedMergedBottom: ChatMessageMerge,
        hideBackground: Bool,
        bubbleFill: UIColor?,
        bubblelessCardTopInset: CGFloat?,
        bubblelessActionButtonsLift: CGFloat,
        bubblelessSideButtonsX: CGFloat?,
        isUnsupportedMessage: Bool,
        bubblelessSelectedNeighbors: (above: Bool, below: Bool),
        incoming: Bool,
        graphics: PrincipalThemeEssentialGraphics,
        presentationContext: ChatPresentationContext,
        bubbleContentWidth: CGFloat,
        backgroundFrame: CGRect,
        deliveryFailedInset: CGFloat,
        nameNodeSizeApply: (CGSize, () -> TextNode?),
        bubblelessHeaderTime: BubblelessHeaderTime?,
        bubblelessHeaderRankOffset: CGFloat?,
        bubblelessLeadCenterY: CGFloat?,
        hasAvatar: Bool,
        viaWidth: CGFloat,
        contentOrigin: CGPoint,
        nameNodeOriginY: CGFloat,
        hasTitleAvatar: Bool,
        hasTitleTopicNavigation: Bool,
        authorNameColor: UIColor?,
        layoutConstants: ChatMessageItemLayoutConstants,
        currentCredibilityIcon: (EmojiStatusComponent.Content, UIColor?)?,
        authorVerificationIcon: EmojiStatusComponent.Content?,
        rankBadgeNodeSizeApply: (CGSize, () -> TextNode?, UIColor?),
        ephemeralBadgeNodeSizeApply: (CGSize, CGSize, () -> TextNode?),
        ephemeralBadgeOriginY: CGFloat,
        ephemeralBadgeIconSize: CGSize,
        ephemeralBadgeIconSpacing: CGFloat,
        ephemeralBadgeHorizontalInset: CGFloat,
        boostNodeSizeApply: (CGSize, () -> TextNode?),
        contentUpperRightCorner: CGPoint,
        threadInfoSizeApply: (CGSize, (Bool) -> ChatMessageThreadInfoNode?),
        threadInfoOriginY: CGFloat,
        forwardInfoSizeApply: (CGSize, (CGFloat) -> ChatMessageForwardInfoNode?),
        forwardInfoOriginY: CGFloat,
        replyInfoSizeApply: (CGSize, (CGSize, Bool, ListViewItemUpdateAnimation) -> ChatMessageReplyInfoNode?),
        replyInfoOriginY: CGFloat,
        removedContentNodeIndices: [Int]?,
        updatedContentNodeOrder: Bool,
        addedContentNodes: [(Message, Bool, ChatMessageBubbleContentNode, Int?)]?,
        contentNodeMessagesAndClasses: [(Message, AnyClass, ChatMessageEntryAttributes, BubbleItemAttributes)],
        contentNodeFramesPropertiesAndApply: [(CGRect, ChatMessageBubbleContentProperties, Bool, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void)],
        contentContainerNodeFrames: [(UInt32, CGRect, Bool?, CGFloat)],
        mosaicStatusOrigin: CGPoint?,
        mosaicStatusSizeAndApply: (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageDateAndStatusNode)?,
        unlockButtonPosition: CGPoint?,
        unlockButtonSizeAndApply: (CGSize, (Bool) -> ChatMessageUnlockMediaNode?),
        mediaInfoOrigin: CGPoint?,
        mediaInfoSizeAndApply: (CGSize, (Bool) -> ChatMessageStarsMediaInfoNode?),
        needsSummarizeButton: Bool,
        needsShareButton: Bool,
        shareButtonOffset: CGPoint?,
        avatarOffset: CGFloat?,
        hidesHeaders: Bool,
        disablesComments: Bool,
        suggestedPostInfoNodeLayout: (CGSize, () -> ChatMessageSuggestedPostInfoNode)?,
        alignment: ChatMessageBubbleContentAlignment,
        isSidePanelOpen: Bool,
        authorRank: CachedChannelAdminRank?
    ) -> Void {
        guard let strongSelf = selfReference.value else {
            return
        }
        
        strongSelf.currentInputParams = inputParams
        strongSelf.currentApplyParams = applyInfo
        strongSelf.contentLayoutInsets = layoutInsets
        
        if item.message.id.namespace == Namespaces.Message.Local || item.message.id.namespace == Namespaces.Message.ScheduledLocal || item.message.id.namespace == Namespaces.Message.QuickReplyLocal {
            strongSelf.wasPending = true
        }
        if strongSelf.wasPending && (item.message.id.namespace != Namespaces.Message.Local && item.message.id.namespace != Namespaces.Message.ScheduledLocal && item.message.id.namespace != Namespaces.Message.QuickReplyLocal) {
            strongSelf.didChangeFromPendingToSent = true
        }
        
        if case let .messageOptions(_, _, info) = item.associatedData.subject, case let .link(link) = info, link.isCentered {
            strongSelf.wantsTrailingItemSpaceUpdates = true
        } else {
            strongSelf.wantsTrailingItemSpaceUpdates = false
            // No further updateTrailingItemSpace call will arrive for this node, so the remembered
            // offset must not outlive the mode that produced it.
            strongSelf.trailingItemSpaceOffset = 0.0
        }
        
        let themeUpdated = strongSelf.appliedItem?.presentationData.theme.theme !== item.presentationData.theme.theme
        let previousContextFrame = strongSelf.mainContainerNode.frame
        strongSelf.mainContainerNode.frame = CGRect(origin: CGPoint(x: 0.0, y: strongSelf.trailingItemSpaceOffset), size: layout.contentSize)
        strongSelf.mainContextSourceNode.frame = CGRect(origin: CGPoint(), size: layout.contentSize)
        strongSelf.mainContextSourceNode.contentNode.frame = CGRect(origin: CGPoint(), size: layout.contentSize)
        strongSelf.contentContainersWrapperNode.frame = CGRect(origin: CGPoint(), size: layout.contentSize)
        
        strongSelf.appliedItem = item
        strongSelf.appliedForwardInfo = ChatMessageAppliedForwardInfo(messageId: item.content.firstMessage.id, source: forwardSource, authorSignature: forwardAuthorSignature)
        strongSelf.updateAccessibilityData(accessibilityData)
        strongSelf.disablesComments = disablesComments
        
        strongSelf.authorNameColor = authorNameColor
        strongSelf.authorRank = authorRank
        
        strongSelf.replyRecognizer?.allowBothDirections = false//!item.context.sharedContext.immediateExperimentalUISettings.unidirectionalSwipeToReply
        strongSelf.view.disablesInteractiveTransitionGestureRecognizer = false//!item.context.sharedContext.immediateExperimentalUISettings.unidirectionalSwipeToReply
        
        var animation = animation
        if strongSelf.mainContextSourceNode.isExtractedToContextPreview {
            animation = .System(duration: 0.25, transition: ControlledTransition(duration: 0.25, curve: .easeInOut, interactive: false))
        }
        
        // The pass's own curve, rather than a locally reconstructed `.spring`. `ListViewItemUpdateAnimation`
        // already carries it (`transition.legacyAnimator.transition`), and it is `.immediate` for
        // `.None`/`.Crossfade` — what this defaulted to. Rebuilding `.spring` here was correct only by
        // accident: `ListViewImpl` hard-codes `curve: .spring` for every item update
        // (Display/Source/ListView.swift:1805), so the two always agreed. The CoreList chat backend routes
        // real pass curves through the same channel — `.easeInOut` and `.custom(...)`
        // (CoreListChatHistoryBackend.swift:689, :692) — and this then ran the bubble on a spring while
        // its row ran the pass curve. It also silently overrode the `.easeInOut` that the
        // extracted-to-context-preview branch just above explicitly asks for.
        var legacyTransition: ContainedViewLayoutTransition = animation.transition
        
        var forceBackgroundSide = false
        if actionButtonsSizeAndApply != nil {
            forceBackgroundSide = true
        } else if case .semanticallyMerged = updatedMergedTop {
            forceBackgroundSide = true
        }
        let mergeType = ChatMessageBackgroundMergeType(top: updatedMergedTop == .fullyMerged, bottom: updatedMergedBottom == .fullyMerged, side: forceBackgroundSide)
        let backgroundType: ChatMessageBackgroundType
        if hideBackground {
            backgroundType = .none
        } else if !incoming {
            backgroundType = .outgoing(mergeType)
        } else {
            if case let .messageOptions(_, _, info) = item.associatedData.subject, case let .link(link) = info, link.isCentered {
                backgroundType = .incoming(.Extracted)
            } else if !item.presentationData.chatBubbleCorners.hasTails {
                backgroundType = .incoming(.Extracted)
            } else {
                backgroundType = bubblelessCardTopInset != nil ? .incoming(.Extracted) : .incoming(mergeType)
            }
        }
        let hasWallpaper = item.presentationData.theme.wallpaper.hasWallpaper
        if item.presentationData.theme.theme.forceSync {
            legacyTransition = .immediate
        }
        strongSelf.backgroundNode.setType(type: backgroundType, highlighted: false, graphics: graphics, maskMode: strongSelf.backgroundMaskMode, hasWallpaper: hasWallpaper, transition: legacyTransition, backgroundNode: presentationContext.backgroundNode)
        strongSelf.backgroundWallpaperNode.solidFill = bubbleFill
        strongSelf.backgroundWallpaperNode.setType(type: backgroundType, theme: item.presentationData.theme, essentialGraphics: graphics, maskMode: strongSelf.backgroundMaskMode, backgroundNode: presentationContext.backgroundNode)
        strongSelf.shadowNode.setType(type: backgroundType, hasWallpaper: hasWallpaper, graphics: graphics)
        
        strongSelf.backgroundType = backgroundType
        
        let previousBackgroundFrame = strongSelf.backgroundNode.backgroundFrame
        strongSelf.backgroundNode.backgroundFrame = backgroundFrame
        
        // Without bubbles a card is its bubble's outline alone, starting below its author header; the clipping node and
        // every content frame still use the full `backgroundFrame`. Two pixels further out than a bubble's, the stroke
        // lines up with the edges of media around it.
        var bubblelessCardLiftFrame: CGRect?
        if let bubblelessCardTopInset {
            var cardFrame = backgroundFrame
            cardFrame.origin.y += bubblelessCardTopInset
            cardFrame.size.height -= bubblelessCardTopInset
            let outlineFrame = cardFrame.insetBy(dx: -1.0 - UIScreenPixel * 2.0, dy: -1.0 - UIScreenPixel * 2.0)
            bubblelessCardLiftFrame = cardFrame
            let outlineNode: ASImageNode
            if let current = strongSelf.bubblelessCardOutlineNode {
                outlineNode = current
                animation.animator.updateFrame(layer: outlineNode.layer, frame: outlineFrame, completion: nil)
            } else {
                outlineNode = ASImageNode()
                outlineNode.displaysAsynchronously = false
                outlineNode.displayWithoutProcessing = true
                outlineNode.isUserInteractionEnabled = false
                strongSelf.bubblelessCardOutlineNode = outlineNode
                strongSelf.mainContextSourceNode.contentNode.insertSubnode(outlineNode, aboveSubnode: strongSelf.backgroundNode)
                outlineNode.frame = outlineFrame
            }
            outlineNode.image = graphics.chatMessageBackgroundIncomingExtractedOutlineImage
        } else if let outlineNode = strongSelf.bubblelessCardOutlineNode {
            strongSelf.bubblelessCardOutlineNode = nil
            outlineNode.removeFromSupernode()
        }
        
        if let (suggestedPostInfoSize, suggestedPostInfoApply) = suggestedPostInfoNodeLayout {
            let suggestedPostInfoNode = suggestedPostInfoApply()
            if suggestedPostInfoNode !== strongSelf.suggestedPostInfoNode {
                strongSelf.suggestedPostInfoNode?.removeFromSupernode()
                strongSelf.suggestedPostInfoNode = suggestedPostInfoNode
                strongSelf.addSubnode(suggestedPostInfoNode)
            }
            let suggestedPostInfoFrame = CGRect(origin: CGPoint(x: floor((params.width - suggestedPostInfoSize.width) * 0.5), y: layoutInsets.top + 4.0), size: suggestedPostInfoSize)
            suggestedPostInfoNode.frame = suggestedPostInfoFrame
        } else if let suggestedPostInfoNode = strongSelf.suggestedPostInfoNode {
            strongSelf.suggestedPostInfoNode = nil
            suggestedPostInfoNode.removeFromSupernode()
        }
        
        if let avatarOffset {
            strongSelf.updateAttachedAvatarNodeOffset(offset: avatarOffset, transition: .animated(duration: 0.3, curve: .spring))
        }
        strongSelf.updateAttachedAvatarNodeIsHidden(isHidden: isSidePanelOpen, transition: animation.transition)
        strongSelf.updateAttachedDateHeader(hasDate: inputParams.dateHeaderAtBottom.hasDate, hasPeer: inputParams.dateHeaderAtBottom.hasTopic)
        
        let isFailed = item.content.firstMessage.effectivelyFailed(timestamp: item.context.account.network.getApproximateRemoteTimestamp())
        if isFailed {
            let deliveryFailedNode: ChatMessageDeliveryFailedNode
            var isAppearing = false
            if let current = strongSelf.deliveryFailedNode {
                deliveryFailedNode = current
            } else {
                isAppearing = true
                deliveryFailedNode = ChatMessageDeliveryFailedNode(tapped: { [weak strongSelf] in
                    if let item = strongSelf?.item {
                        item.controllerInteraction.requestRedeliveryOfFailedMessages(item.content.firstMessage.id)
                    }
                })
                strongSelf.deliveryFailedNode = deliveryFailedNode
                strongSelf.insertSubnode(deliveryFailedNode, belowSubnode: strongSelf.messageAccessibilityArea)
            }
            let deliveryFailedSize = deliveryFailedNode.updateLayout(theme: item.presentationData.theme.theme)
            var deliveryFailedFrame = CGRect(origin: CGPoint(x: backgroundFrame.maxX + deliveryFailedInset - deliveryFailedSize.width, y: backgroundFrame.maxY - deliveryFailedSize.height), size: deliveryFailedSize)
            if !item.presentationData.chatBubbleCorners.bubbleMode {
                // The icon takes the bubble's visible edge, 7pt inside its frame (the tail's column and the stroke).
                deliveryFailedFrame = chatMessageBubblelessDeliveryFailedFrame(iconSize: deliveryFailedSize, contentFrame: CGRect(x: backgroundFrame.minX, y: backgroundFrame.minY + 1.0, width: backgroundFrame.width - 7.0, height: backgroundFrame.height - 2.0), inset: deliveryFailedInset)
            }
            if isAppearing {
                deliveryFailedNode.frame = deliveryFailedFrame
                legacyTransition.animatePositionAdditive(node: deliveryFailedNode, offset: CGPoint(x: deliveryFailedInset, y: 0.0))
            } else {
                animation.animator.updateFrame(layer: deliveryFailedNode.layer, frame: deliveryFailedFrame, completion: nil)
            }
        } else if let deliveryFailedNode = strongSelf.deliveryFailedNode {
            strongSelf.deliveryFailedNode = nil
            animation.animator.updateAlpha(layer: deliveryFailedNode.layer, alpha: 0.0, completion: nil)
            animation.animator.updateFrame(layer: deliveryFailedNode.layer, frame: deliveryFailedNode.frame.offsetBy(dx: 24.0, dy: 0.0), completion: { [weak deliveryFailedNode] _ in
                deliveryFailedNode?.removeFromSupernode()
            })
        }
        
        var bubblelessAvatarBandTrim: CGFloat = 0.0
        var headsBubblelessAvatarRun = false
        // Without bubbles the selection checkmark centres on the message's first line (spec 5.8): the lead, a follower's
        // forward header or first line, a torn strip's middle; your own messages keep it on their bubble's first line.
        var bubblelessCheckAnchor: ChatMessageBubblelessCheckAnchor?
        var bubblelessRowBandNameTop: CGFloat?
        // Without bubbles: what the message shows, for the card it lifts on (spec 5.9, 6.9).
        var bubblelessLiftHeaderParts: [ChatMessageBubblelessLiftPart] = []
        var bubblelessLiftParts: [ChatMessageBubblelessLiftPart] = []
        var bubblelessLiftPartsByStableId: [UInt32: [ChatMessageBubblelessLiftPart]] = [:]
        if let nameNode = nameNodeSizeApply.1() {
            strongSelf.nameNode = nameNode
            nameNode.displaysAsynchronously = !item.presentationData.isPreview && !item.presentationData.theme.theme.forceSync
            
            let previousNameNodeFrame = nameNode.frame
            
            // Above a card the name stays on the text column rather than at the card's inner inset.
            var nameNodeFrame = CGRect(origin: CGPoint(x: contentOrigin.x + (bubblelessCardTopInset != nil ? 0.0 : layoutConstants.text.bubbleInsets.left), y: layoutConstants.bubble.contentInsets.top + nameNodeOriginY), size: nameNodeSizeApply.0)
            
            var nameNavigateButtonOffset: CGFloat = currentCredibilityIcon == nil ? 4.0 : 28.0
            nameNavigateButtonOffset += 34.0
            
            if hasTitleAvatar {
                let nameAvatarNode: AvatarNode
                var animateNameAvatar = true
                if let current = strongSelf.nameAvatarNode {
                    nameAvatarNode = current
                } else {
                    animateNameAvatar = false
                    nameAvatarNode = AvatarNode(font: avatarPlaceholderFont(size: 8.0))
                    strongSelf.nameAvatarNode = nameAvatarNode
                    strongSelf.clippingNode.addSubnode(nameAvatarNode)
                }
                
                let nameAvatarFrame = CGRect(origin: CGPoint(x: nameNodeFrame.minX, y: nameNodeFrame.minY - 4.0), size: CGSize(width: 26.0, height: 26.0))
                
                let nameNavigationSize: CGSize
                var threadInfo: Message.AssociatedThreadInfo?
                if let channel = item.message.peers[item.message.id.peerId], channel.isForum, let threadInfoValue = item.message.associatedThreadInfo {
                    threadInfo = threadInfoValue
                    nameNavigationSize = CGSize(width: 44.0, height: 26.0)
                } else {
                    nameNavigationSize = CGSize(width: 26.0, height: 26.0)
                }
                
                let nameNavigateFrame = CGRect(origin: CGPoint(x: backgroundFrame.maxX - 10.0 - nameNavigationSize.width, y: nameNodeFrame.minY - 4.0), size: nameNavigationSize)
                
                if let peer = item.content.firstMessage.author, peer.smallProfileImage != nil {
                    nameAvatarNode.setPeerV2(context: item.context, theme: item.presentationData.theme.theme, peer: EnginePeer(peer), displayDimensions: nameAvatarFrame.size)
                } else {
                    var overrideImage: AvatarNodeImageOverride?
                    if let peer = item.content.firstMessage.author.flatMap(EnginePeer.init) {
                        if peer.isDeleted {
                            overrideImage = .deletedIcon
                        }
                    }
                    nameAvatarNode.setPeer(context: item.context, theme: item.presentationData.theme.theme, peer: item.content.firstMessage.author.flatMap(EnginePeer.init), overrideImage: overrideImage, displayDimensions: nameAvatarFrame.size)
                }
                nameAvatarNode.updateSize(size: nameAvatarFrame.size)
                
                if hasTitleTopicNavigation {
                    let nameNavigateButton: NameNavigateButton
                    if let current = strongSelf.nameNavigateButton {
                        nameNavigateButton = current
                    } else {
                        nameNavigateButton = NameNavigateButton(frame: CGRect())
                        strongSelf.nameNavigateButton = nameNavigateButton
                        strongSelf.clippingNode.view.addSubview(nameNavigateButton)
                        nameNavigateButton.action = { [weak strongSelf] in
                            guard let strongSelf, let item = strongSelf.item else {
                                return
                            }
                            item.controllerInteraction.updateChatLocationThread(item.content.firstMessage.threadId, nil)
                        }
                    }
                    nameNavigateButton.update(
                        context: item.context,
                        theme: item.presentationData.theme.theme,
                        size: nameNavigateFrame.size,
                        incoming: incoming,
                        color: authorNameColor ?? item.presentationData.theme.theme.chat.message.incoming.accentTextColor,
                        threadId: item.message.threadId ?? 0,
                        threadInfo: threadInfo
                    )
                } else {
                    if let nameNavigateButton = strongSelf.nameNavigateButton {
                        strongSelf.nameNavigateButton = nil
                        nameNavigateButton.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak nameNavigateButton] _ in
                            nameNavigateButton?.removeFromSuperview()
                        })
                        animation.animator.updateFrame(layer: nameNavigateButton.layer, frame: CGRect(origin: CGPoint(x: backgroundFrame.maxX - 10.0 - nameNavigateButton.bounds.width, y: nameNodeFrame.minY - 4.0), size: CGSize(width: 26.0, height: 26.0)), completion: nil)
                        animation.transition.updateTransformScale(layer: nameNavigateButton.layer, scale: CGPoint(x: 0.001, y: 0.001))
                    }
                }
                
                if animateNameAvatar {
                    animation.animator.updateFrame(layer: nameAvatarNode.layer, frame: nameAvatarFrame, completion: nil)
                    if let nameNavigateButton = strongSelf.nameNavigateButton {
                        animation.animator.updateFrame(layer: nameNavigateButton.layer, frame: nameNavigateFrame, completion: nil)
                    }
                } else {
                    nameAvatarNode.frame = CGRect(origin: CGPoint(x: previousNameNodeFrame.minX - 26.0 * 0.5, y: previousNameNodeFrame.minY - 4.0), size: CGSize(width: 26.0, height: 26.0))
                    animation.animator.updateFrame(layer: nameAvatarNode.layer, frame: nameAvatarFrame, completion: nil)
                    if animation.isAnimated {
                        animation.transition.animateTransformScale(view: nameAvatarNode.view, from: 0.001)
                        nameAvatarNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
                    }
                    
                    if let nameNavigateButton = strongSelf.nameNavigateButton {
                        nameNavigateButton.frame = CGRect(origin: CGPoint(x: previousBackgroundFrame.maxX - 10.0 - nameNavigateButton.bounds.width, y: previousNameNodeFrame.minY - 4.0), size: nameNavigationSize)
                        animation.animator.updateFrame(layer: nameNavigateButton.layer, frame: nameNavigateFrame, completion: nil)
                        if animation.isAnimated {
                            animation.transition.animateTransformScale(view: nameNavigateButton, from: 0.001)
                            nameNavigateButton.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
                        }
                    }
                }
                
                nameNodeFrame.origin.x += 26.0 + 5.0
            } else {
                if let nameAvatarNode = strongSelf.nameAvatarNode {
                    strongSelf.nameAvatarNode = nil
                    nameAvatarNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak nameAvatarNode] _ in
                        nameAvatarNode?.removeFromSupernode()
                    })
                    animation.animator.updateFrame(layer: nameAvatarNode.layer, frame: CGRect(origin: CGPoint(x: nameNodeFrame.minX - 26.0 * 0.5, y: nameNodeFrame.minY - 4.0), size: CGSize(width: 26.0, height: 26.0)), completion: nil)
                    animation.transition.updateTransformScale(node: nameAvatarNode, scale: CGPoint(x: 0.001, y: 0.001))
                }
                if let nameNavigateButton = strongSelf.nameNavigateButton {
                    strongSelf.nameNavigateButton = nil
                    nameNavigateButton.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak nameNavigateButton] _ in
                        nameNavigateButton?.removeFromSuperview()
                    })
                    animation.animator.updateFrame(layer: nameNavigateButton.layer, frame: CGRect(origin: CGPoint(x: backgroundFrame.maxX - 10.0 - nameNavigateButton.bounds.width, y: nameNodeFrame.minY - 4.0), size: CGSize(width: 26.0, height: 26.0)), completion: nil)
                    animation.transition.updateTransformScale(layer: nameNavigateButton.layer, scale: CGPoint(x: 0.001, y: 0.001))
                }
            }
            
            var verificationIconFrame: CGRect?
            if let authorVerificationIcon {
                let verificationIconView: ComponentHostView<Empty>
                var animateVerificationIconFrame = true
                if let current = strongSelf.verificationIconView {
                    verificationIconView = current
                } else {
                    animateVerificationIconFrame = false
                    verificationIconView = ComponentHostView<Empty>()
                    verificationIconView.isUserInteractionEnabled = false
                    strongSelf.verificationIconView = verificationIconView
                    strongSelf.clippingNode.view.addSubview(verificationIconView)
                    
                    if animation.isAnimated {
                        verificationIconView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
                
                let verificationIconComponent = EmojiStatusComponent(
                    context: item.context,
                    animationCache: item.context.animationCache,
                    animationRenderer: item.context.animationRenderer,
                    content: authorVerificationIcon,
                    isVisibleForAnimations: strongSelf.visibilityStatus,
                    action: nil
                )
                strongSelf.verificationIconComponent = verificationIconComponent
                
                let verificationIconSize = verificationIconView.update(
                    transition: .immediate,
                    component: AnyComponent(verificationIconComponent),
                    environment: {},
                    containerSize: ChatMessageAuthorVerificationIcon.size
                )
                
                // The icon takes the name's place and the name follows it; the layout pass kept its width for it.
                let verificationIconLayout = ChatMessageAuthorVerificationIcon.layout(nameFrame: nameNodeFrame, iconSize: verificationIconSize)
                nameNodeFrame = verificationIconLayout.name
                if let iconFrame = verificationIconLayout.icon {
                    verificationIconFrame = iconFrame
                    if animateVerificationIconFrame {
                        animation.animator.updateFrame(layer: verificationIconView.layer, frame: iconFrame, completion: nil)
                    } else {
                        verificationIconView.frame = iconFrame
                    }
                }
            } else if let verificationIconView = strongSelf.verificationIconView {
                strongSelf.verificationIconView = nil
                strongSelf.verificationIconComponent = nil
                if animation.isAnimated {
                    verificationIconView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak verificationIconView] _ in
                        verificationIconView?.removeFromSuperview()
                    })
                } else {
                    verificationIconView.removeFromSuperview()
                }
            }
            
            if nameNode.supernode == nil {
                if !nameNode.isNodeLoaded {
                    nameNode.isUserInteractionEnabled = false
                }
                strongSelf.clippingNode.addSubnode(nameNode)
                nameNode.frame = nameNodeFrame
                
                if animation.isAnimated {
                    nameNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            } else {
                animation.animator.updateFrame(layer: nameNode.layer, frame: nameNodeFrame, completion: nil)
            }
            
            strongSelf.applyBubblelessHeaderTime(bubblelessHeaderTime, nameNodeFrame: nameNodeFrame, animation: animation)
            if item.bubbleStyle.isBubbleless {
                // The name counts as a line of text; the time and views beside it only widen the card.
                bubblelessLiftHeaderParts.append(.textLines(nameNodeFrame))
                if let verificationIconFrame {
                    bubblelessLiftHeaderParts.append(.widthOnly(verificationIconFrame))
                }
                if let dateNode = strongSelf.bubblelessHeaderDateNode {
                    bubblelessLiftHeaderParts.append(.widthOnly(dateNode.frame))
                }
                if let viewsNode = strongSelf.bubblelessHeaderViewsNode {
                    bubblelessLiftHeaderParts.append(.widthOnly(viewsNode.frame))
                }
            }
            if item.bubbleStyle.isBubbleless, let bubblelessLeadCenterY {
                bubblelessCheckAnchor = .lead(centerY: nameNodeFrame.minY + bubblelessLeadCenterY)
                bubblelessRowBandNameTop = nameNodeFrame.minY
            }
            if hasAvatar, let bubblelessLeadCenterY {
                // The run's avatar header starts where the avatar, centered on the lead, has its top.
                bubblelessAvatarBandTrim = nameNodeFrame.minY + bubblelessLeadCenterY - chatMessageAvatarHeaderSize * 0.5
                headsBubblelessAvatarRun = true
            }
            
            let nameButtonNode: HighlightTrackingButtonNode
            let nameHighlightNode: ASImageNode
            if let currentButton = strongSelf.nameButtonNode, let currentHighlight = strongSelf.nameHighlightNode {
                nameButtonNode = currentButton
                nameHighlightNode = currentHighlight
            } else {
                nameHighlightNode = ASImageNode()
                nameHighlightNode.alpha = 0.0
                nameHighlightNode.displaysAsynchronously = false
                nameHighlightNode.isUserInteractionEnabled = false
                strongSelf.clippingNode.addSubnode(nameHighlightNode)
                strongSelf.nameHighlightNode = nameHighlightNode
                
                nameButtonNode = HighlightTrackingButtonNode()
                nameButtonNode.highligthedChanged = { [weak nameHighlightNode] highlighted in
                    guard let nameHighlightNode else {
                        return
                    }
                    if highlighted {
                        nameHighlightNode.layer.removeAnimation(forKey: "opacity")
                        nameHighlightNode.alpha = 1.0
                    } else {
                        nameHighlightNode.alpha = 0.0
                        nameHighlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                    }
                }
                nameButtonNode.addTarget(strongSelf, action: #selector(strongSelf.nameButtonPressed), forControlEvents: .touchUpInside)
                strongSelf.clippingNode.addSubnode(nameButtonNode)
                strongSelf.nameButtonNode = nameButtonNode
            }
            var nameHiglightFrame = nameNodeFrame
            nameHiglightFrame.size.width -= viaWidth
            if let verificationIconFrame {
                // The icon is part of the name's tap target.
                nameHiglightFrame = CGRect(x: verificationIconFrame.minX, y: nameHiglightFrame.minY, width: nameHiglightFrame.maxX - verificationIconFrame.minX, height: nameHiglightFrame.height)
            }
            nameHighlightNode.frame = nameHiglightFrame.insetBy(dx: -2.0, dy: -1.0)
            nameButtonNode.frame = nameHiglightFrame.insetBy(dx: -2.0, dy: -3.0)
            
            let nameColor = authorNameColor ?? item.presentationData.theme.theme.chat.message.outgoing.accentTextColor
            if themeUpdated {
                nameHighlightNode.image = generateFilledRoundedRectImage(size: CGSize(width: 8.0, height: 8.0), cornerRadius: 4.0, color: nameColor.withAlphaComponent(0.1))?.stretchableImage(withLeftCapWidth: 4, topCapHeight: 4)
            }
            
            if let (currentCredibilityIcon, currentParticleColor) = currentCredibilityIcon {
                let credibilityIconView: ComponentHostView<Empty>
                var animateCredibilityIconFrame = true
                if let current = strongSelf.credibilityIconView {
                    credibilityIconView = current
                } else {
                    animateCredibilityIconFrame = false
                    credibilityIconView = ComponentHostView<Empty>()
                    credibilityIconView.isUserInteractionEnabled = false
                    strongSelf.credibilityIconView = credibilityIconView
                    strongSelf.clippingNode.view.addSubview(credibilityIconView)
                    
                    if animation.isAnimated {
                        credibilityIconView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
                
                let credibilityIconComponent = EmojiStatusComponent(
                    context: item.context,
                    animationCache: item.context.animationCache,
                    animationRenderer: item.context.animationRenderer,
                    content: currentCredibilityIcon,
                    particleColor: currentParticleColor,
                    isVisibleForAnimations: strongSelf.visibilityStatus,
                    action: nil
                )
                strongSelf.credibilityIconComponent = credibilityIconComponent
                strongSelf.credibilityIconContent = currentCredibilityIcon
                
                let credibilityIconSize = credibilityIconView.update(
                    transition: .immediate,
                    component: AnyComponent(credibilityIconComponent),
                    environment: {},
                    containerSize: CGSize(width: 20.0, height: 20.0)
                )
                
                let credibilityIconFrame = CGRect(origin: CGPoint(x: nameNode.frame.maxX + 3.0, y: nameNode.frame.minY + floor((nameNode.bounds.height - credibilityIconSize.height) / 2.0)), size: credibilityIconSize)
                if !animateCredibilityIconFrame {
                    credibilityIconView.frame = CGRect(origin: CGPoint(x: previousNameNodeFrame.maxX + 3.0, y: previousNameNodeFrame.minY + floor((previousNameNodeFrame.height - credibilityIconSize.height) / 2.0)), size: credibilityIconSize)
                }
                animation.animator.updateFrame(layer: credibilityIconView.layer, frame: credibilityIconFrame, completion: nil)
                
                let credibilityButtonNode: HighlightTrackingButtonNode
                let credibilityHighlightNode: ASImageNode
                if let currentButton = strongSelf.credibilityButtonNode, let currentHighlight = strongSelf.credibilityHighlightNode {
                    credibilityButtonNode = currentButton
                    credibilityHighlightNode = currentHighlight
                } else {
                    credibilityHighlightNode = ASImageNode()
                    credibilityHighlightNode.alpha = 0.0
                    credibilityHighlightNode.displaysAsynchronously = false
                    credibilityHighlightNode.isUserInteractionEnabled = false
                    strongSelf.clippingNode.addSubnode(credibilityHighlightNode)
                    strongSelf.credibilityHighlightNode = credibilityHighlightNode
                    
                    credibilityButtonNode = HighlightTrackingButtonNode()
                    credibilityButtonNode.highligthedChanged = { [weak credibilityHighlightNode] highlighted in
                        guard let credibilityHighlightNode else {
                            return
                        }
                        if highlighted {
                            credibilityHighlightNode.layer.removeAnimation(forKey: "opacity")
                            credibilityHighlightNode.alpha = 1.0
                        } else {
                            credibilityHighlightNode.alpha = 0.0
                            credibilityHighlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                        }
                    }
                    credibilityButtonNode.addTarget(strongSelf, action: #selector(strongSelf.credibilityButtonPressed), forControlEvents: .touchUpInside)
                    strongSelf.clippingNode.addSubnode(credibilityButtonNode)
                    strongSelf.credibilityButtonNode = credibilityButtonNode
                }
                credibilityHighlightNode.frame = credibilityIconFrame.insetBy(dx: -1.0, dy: -1.0)
                credibilityButtonNode.frame = credibilityIconFrame.insetBy(dx: -2.0, dy: -3.0)
                
                if themeUpdated || credibilityHighlightNode.image == nil {
                    credibilityHighlightNode.image = generateFilledRoundedRectImage(size: CGSize(width: 8.0, height: 8.0), cornerRadius: 4.0, color: nameColor.withAlphaComponent(0.1))?.stretchableImage(withLeftCapWidth: 4, topCapHeight: 4)
                }
            } else {
                strongSelf.credibilityIconView?.removeFromSuperview()
                strongSelf.credibilityIconView = nil
                strongSelf.credibilityIconContent = nil
                strongSelf.credibilityButtonNode?.removeFromSupernode()
                strongSelf.credibilityButtonNode = nil
                strongSelf.credibilityHighlightNode?.removeFromSupernode()
                strongSelf.credibilityHighlightNode = nil
            }
            
            var boostCount: Int = 0
            if incoming {
                for attribute in item.message.attributes {
                    if let attribute = attribute as? BoostCountMessageAttribute {
                        boostCount = attribute.count
                    }
                }
            }
            
            var rightContentOffset: CGFloat = 0.0
            if let boostBadgeNode = boostNodeSizeApply.1() {
                boostBadgeNode.alpha = 0.75
                strongSelf.boostBadgeNode = boostBadgeNode
                let boostBadgeFrame = CGRect(origin: CGPoint(x: contentUpperRightCorner.x - layoutConstants.text.bubbleInsets.left - boostNodeSizeApply.0.width, y: layoutConstants.bubble.contentInsets.top + nameNodeOriginY + 1.0 - UIScreenPixel), size: boostNodeSizeApply.0)
                if boostBadgeNode.supernode == nil {
                    if !boostBadgeNode.isNodeLoaded {
                        boostBadgeNode.isUserInteractionEnabled = false
                    }
                    strongSelf.clippingNode.addSubnode(boostBadgeNode)
                    boostBadgeNode.frame = boostBadgeFrame
                    
                    if animation.isAnimated {
                        boostBadgeNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                } else {
                    animation.animator.updateFrame(layer: boostBadgeNode.layer, frame: boostBadgeFrame, completion: nil)
                }
            } else {
                strongSelf.boostBadgeNode?.removeFromSupernode()
                strongSelf.boostBadgeNode = nil
            }
            
            if boostCount > 0 {
                var boostTotalWidth: CGFloat = 22.0
                if boostNodeSizeApply.0.width > 0.0 {
                    boostTotalWidth += boostNodeSizeApply.0.width
                    rightContentOffset += boostTotalWidth - 2.0
                } else {
                    boostTotalWidth -= 6.0
                    rightContentOffset += boostTotalWidth - 2.0
                }
                
                
                let boostIconFrame = CGRect(origin: CGPoint(x: contentUpperRightCorner.x - layoutConstants.text.bubbleInsets.left - boostTotalWidth + 4.0, y: layoutConstants.bubble.contentInsets.top + nameNodeOriginY + 1.0 - UIScreenPixel - 3.0), size: CGSize(width: boostTotalWidth, height: 22.0))

                let previousBoostCount = strongSelf.boostCount
                
                let boostIconNode: UIImageView
                let boostButtonNode: HighlightTrackingButtonNode
                let boostHighlightNode: ASImageNode
                if let currentIcon = strongSelf.boostIconNode, let currentButton = strongSelf.boostButtonNode, let currentHighlight = strongSelf.boostHighlightNode {
                    boostIconNode = currentIcon
                    boostButtonNode = currentButton
                    boostHighlightNode = currentHighlight
                } else {
                    boostIconNode = UIImageView()
                    boostIconNode.alpha = 0.75
                    
                    strongSelf.clippingNode.view.addSubview(boostIconNode)
                    strongSelf.boostIconNode = boostIconNode
                    
                    boostHighlightNode = ASImageNode()
                    boostHighlightNode.alpha = 0.0
                    boostHighlightNode.displaysAsynchronously = false
                    boostHighlightNode.isUserInteractionEnabled = false
                    strongSelf.clippingNode.addSubnode(boostHighlightNode)
                    strongSelf.boostHighlightNode = boostHighlightNode
                    
                    boostButtonNode = HighlightTrackingButtonNode()
                    boostButtonNode.highligthedChanged = { [weak boostHighlightNode] highlighted in
                        guard let boostHighlightNode else {
                            return
                        }
                        if highlighted {
                            boostHighlightNode.layer.removeAnimation(forKey: "opacity")
                            boostHighlightNode.alpha = 1.0
                        } else {
                            boostHighlightNode.alpha = 0.0
                            boostHighlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                        }
                    }
                    boostButtonNode.addTarget(strongSelf, action: #selector(strongSelf.boostButtonPressed), forControlEvents: .touchUpInside)
                    strongSelf.clippingNode.addSubnode(boostButtonNode)
                    strongSelf.boostButtonNode = boostButtonNode
                }
                
                if boostCount != previousBoostCount {
                    boostIconNode.image = UIImage(bundleImageName: boostCount == 1 ? "Chat/Message/Boost" : "Chat/Message/Boosts")?.withRenderingMode(.alwaysTemplate)
                }
                
                boostIconNode.tintColor = nameColor
                
                if let iconSize = boostIconNode.image?.size {
                    boostIconNode.frame = CGRect(origin: CGPoint(x: boostTotalWidth > 22.0 ? boostIconFrame.minX + 3.0 : boostIconFrame.midX - iconSize.width / 2.0, y: boostIconFrame.midY - iconSize.height / 2.0), size: iconSize)
                }
                
                boostHighlightNode.frame = boostIconFrame
                boostButtonNode.frame = boostIconFrame.insetBy(dx: -2.0, dy: -3.0)
                
                if themeUpdated || boostHighlightNode.image == nil {
                    boostHighlightNode.image = generateFilledRoundedRectImage(size: CGSize(width: 8.0, height: 8.0), cornerRadius: 4.0, color: nameColor.withAlphaComponent(0.1))?.stretchableImage(withLeftCapWidth: 4, topCapHeight: 4)
                }
            } else {
                strongSelf.boostButtonNode?.removeFromSupernode()
                strongSelf.boostButtonNode = nil
                strongSelf.boostHighlightNode?.removeFromSupernode()
                strongSelf.boostHighlightNode = nil
                strongSelf.boostIconNode?.removeFromSuperview()
                strongSelf.boostIconNode = nil
            }
            strongSelf.boostCount = boostCount
            
            if let rankBadgeNode = rankBadgeNodeSizeApply.1() {
                strongSelf.rankBadgeNode = rankBadgeNode
                var rankBadgeFrame = CGRect(origin: CGPoint(x: contentUpperRightCorner.x - layoutConstants.text.bubbleInsets.left - rightContentOffset - rankBadgeNodeSizeApply.0.width - 1.0 + UIScreenPixel, y: layoutConstants.bubble.contentInsets.top + nameNodeOriginY + 1.0 - UIScreenPixel), size: rankBadgeNodeSizeApply.0)
                if let bubblelessHeaderRankOffset {
                    // Without a bubble the badge follows the name rather than standing in the bubble's corner.
                    rankBadgeFrame.origin.x = nameNodeFrame.maxX + bubblelessHeaderRankOffset
                }
                if rankBadgeNode.supernode == nil {
                    if !rankBadgeNode.isNodeLoaded {
                        rankBadgeNode.isUserInteractionEnabled = false
                    }
                    strongSelf.clippingNode.addSubnode(rankBadgeNode)
                    rankBadgeNode.frame = rankBadgeFrame
                    rankBadgeNode.alpha = hasTitleTopicNavigation ? 0.0 : 1.0
                    
                    if animation.isAnimated, rankBadgeNode.alpha != 0.0 {
                        rankBadgeNode.layer.animateAlpha(from: 0.0, to: rankBadgeNode.alpha, duration: 0.2)
                    }
                } else {
                    animation.animator.updateFrame(layer: rankBadgeNode.layer, frame: rankBadgeFrame, completion: nil)
                    animation.animator.updateAlpha(layer: rankBadgeNode.layer, alpha: hasTitleTopicNavigation ? 0.0 : 1.0, completion: nil)
                }
                
                var rankBackgroundColor: UIColor
                var rankBackgroundBaseAlpha: CGFloat = 0.0
                if let rankBadgeColor = rankBadgeNodeSizeApply.2 {
                    rankBackgroundColor = rankBadgeColor.withMultipliedAlpha(0.2)
                    rankBackgroundBaseAlpha = 0.5
                } else {
                    let messageTheme = incoming ? item.presentationData.theme.theme.chat.message.incoming : item.presentationData.theme.theme.chat.message.outgoing
                    rankBackgroundColor = messageTheme.secondaryTextColor.withMultipliedAlpha(0.1)
                }
                
                let rankBadgeSize = CGSize(width: rankBadgeFrame.width + 10.0, height: 17.0)
                let rankBackgroundNode: ASImageNode
                if let current = strongSelf.rankBackgroundNode {
                    rankBackgroundNode = current
                } else {
                    rankBackgroundNode = ASImageNode()
                    rankBackgroundNode.displaysAsynchronously = false
                    strongSelf.rankBackgroundNode = rankBackgroundNode
                    rankBackgroundNode.image = generateStretchableFilledCircleImage(radius: rankBadgeSize.height * 0.5, color: rankBackgroundColor)
                }
                let rankBackgroundFrame = CGRect(origin: CGPoint(x: floorToScreenPixels(rankBadgeFrame.midX - rankBadgeSize.width * 0.5), y: floorToScreenPixels(rankBadgeFrame.midY - rankBadgeSize.height * 0.5)), size: rankBadgeSize)
                if rankBackgroundNode.supernode == nil {
                    strongSelf.clippingNode.insertSubnode(rankBackgroundNode, belowSubnode: rankBadgeNode)
                    rankBackgroundNode.frame = rankBackgroundFrame
                    rankBackgroundNode.alpha = hasTitleTopicNavigation ? 0.0 : rankBackgroundBaseAlpha
                } else {
                    animation.animator.updateFrame(layer: rankBackgroundNode.layer, frame: rankBackgroundFrame, completion: nil)
                    animation.animator.updateAlpha(layer: rankBackgroundNode.layer, alpha: hasTitleTopicNavigation ? 0.0 : rankBackgroundBaseAlpha, completion: nil)
                }
            
                let rankButtonNode: HighlightTrackingButtonNode
                if let currentButton = strongSelf.rankButtonNode {
                    rankButtonNode = currentButton
                } else {
                    rankButtonNode = HighlightTrackingButtonNode()
                    rankButtonNode.highligthedChanged = { [weak rankBackgroundNode] highlighted in
                        guard let rankBackgroundNode else {
                            return
                        }
                        if highlighted {
                            rankBackgroundNode.layer.removeAnimation(forKey: "opacity")
                            rankBackgroundNode.alpha = 1.0
                        } else {
                            let previousAlpha = rankBackgroundNode.alpha
                            rankBackgroundNode.alpha = rankBackgroundBaseAlpha
                            rankBackgroundNode.layer.animateAlpha(from: previousAlpha, to: rankBackgroundBaseAlpha, duration: 0.2)
                        }
                    }
                    rankButtonNode.addTarget(strongSelf, action: #selector(strongSelf.rankButtonPressed), forControlEvents: .touchUpInside)
                    strongSelf.clippingNode.addSubnode(rankButtonNode)
                    strongSelf.rankButtonNode = rankButtonNode
                }
                rankButtonNode.frame = rankBackgroundFrame.insetBy(dx: -8.0, dy: -8.0)
            } else {
                strongSelf.rankBadgeNode?.removeFromSupernode()
                strongSelf.rankBadgeNode = nil
                strongSelf.rankBackgroundNode?.removeFromSupernode()
                strongSelf.rankBackgroundNode = nil
            }
            
            if let _ = item.message.adAttribute {
                let buttonNode: HighlightTrackingButtonNode
                let iconNode: ASImageNode
                if let currentButton = strongSelf.closeButtonNode, let currentIcon = strongSelf.closeIconNode {
                    buttonNode = currentButton
                    iconNode = currentIcon
                } else {
                    buttonNode = HighlightTrackingButtonNode()
                    iconNode = ASImageNode()
                    iconNode.displaysAsynchronously = false
                    iconNode.isUserInteractionEnabled = false
                    
                    buttonNode.addTarget(strongSelf, action: #selector(strongSelf.closeButtonPressed), forControlEvents: .touchUpInside)
                    buttonNode.highligthedChanged = { [weak iconNode] highlighted in
                        guard let iconNode else {
                            return
                        }
                        if highlighted {
                            iconNode.layer.removeAnimation(forKey: "opacity")
                            iconNode.alpha = 0.4
                        } else {
                            iconNode.alpha = 1.0
                            iconNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                        }
                    }
                    
                    strongSelf.clippingNode.addSubnode(buttonNode)
                    strongSelf.clippingNode.addSubnode(iconNode)
                    
                    strongSelf.closeButtonNode = buttonNode
                    strongSelf.closeIconNode = iconNode
                }
                               
                iconNode.image = PresentationResourcesChat.chatBubbleCloseIcon(item.presentationData.theme.theme)
                
                let closeButtonSize = CGSize(width: 32.0, height: 32.0)
                let closeIconSize = CGSize(width: 12.0, height: 12.0)
                let closeButtonFrame = CGRect(origin: CGPoint(x: contentUpperRightCorner.x - closeButtonSize.width, y: layoutConstants.bubble.contentInsets.top), size: closeButtonSize)
                let closeButtonIconFrame = CGRect(origin: CGPoint(x: contentUpperRightCorner.x - layoutConstants.text.bubbleInsets.left - closeIconSize.width + 1.0, y: layoutConstants.bubble.contentInsets.top + nameNodeOriginY + 2.0), size: closeIconSize)
                
                animation.animator.updateFrame(layer: buttonNode.layer, frame: closeButtonFrame, completion: nil)
                animation.animator.updateFrame(layer: iconNode.layer, frame: closeButtonIconFrame, completion: nil)
            } else {
                strongSelf.closeButtonNode?.removeFromSupernode()
                strongSelf.closeButtonNode = nil
                strongSelf.closeIconNode?.removeFromSupernode()
                strongSelf.closeIconNode = nil
            }
        } else {
            if animation.isAnimated {
                if let nameAvatarNode = strongSelf.nameAvatarNode {
                    strongSelf.nameAvatarNode = nil
                    nameAvatarNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak nameAvatarNode] _ in
                        nameAvatarNode?.removeFromSupernode()
                    })
                }
                if let nameNode = strongSelf.nameNode {
                    strongSelf.nameNode = nil
                    nameNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak nameNode] _ in
                        nameNode?.removeFromSupernode()
                    })
                }
                if let rankBackgroundNode = strongSelf.rankBackgroundNode {
                    strongSelf.rankBackgroundNode = nil
                    rankBackgroundNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak rankBackgroundNode] _ in
                        rankBackgroundNode?.removeFromSupernode()
                    })
                }
                if let rankBadgeNode = strongSelf.rankBadgeNode {
                    strongSelf.rankBadgeNode = nil
                    rankBadgeNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak rankBadgeNode] _ in
                        rankBadgeNode?.removeFromSupernode()
                    })
                }
                if let credibilityIconView = strongSelf.credibilityIconView {
                    strongSelf.credibilityIconView = nil
                    credibilityIconView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak credibilityIconView] _ in
                        credibilityIconView?.removeFromSuperview()
                    })
                }
                if let verificationIconView = strongSelf.verificationIconView {
                    strongSelf.verificationIconView = nil
                    strongSelf.verificationIconComponent = nil
                    verificationIconView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak verificationIconView] _ in
                        verificationIconView?.removeFromSuperview()
                    })
                }
                if let boostBadgeNode = strongSelf.boostBadgeNode {
                    strongSelf.boostBadgeNode = nil
                    boostBadgeNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak boostBadgeNode] _ in
                        boostBadgeNode?.removeFromSupernode()
                    })
                }
                if let boostIconNode = strongSelf.boostIconNode {
                    strongSelf.boostIconNode = nil
                    boostIconNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak boostIconNode] _ in
                        boostIconNode?.removeFromSuperview()
                    })
                }
            } else {
                strongSelf.nameAvatarNode?.removeFromSupernode()
                strongSelf.nameAvatarNode = nil
                strongSelf.nameNavigateButton?.removeFromSuperview()
                strongSelf.nameNavigateButton = nil
                strongSelf.nameNode?.removeFromSupernode()
                strongSelf.nameNode = nil
                strongSelf.rankBackgroundNode?.removeFromSupernode()
                strongSelf.rankBackgroundNode = nil
                strongSelf.rankBadgeNode?.removeFromSupernode()
                strongSelf.rankBadgeNode = nil
                strongSelf.credibilityIconView?.removeFromSuperview()
                strongSelf.credibilityIconView = nil
                strongSelf.verificationIconView?.removeFromSuperview()
                strongSelf.verificationIconView = nil
                strongSelf.verificationIconComponent = nil
                strongSelf.boostBadgeNode?.removeFromSupernode()
                strongSelf.boostBadgeNode = nil
                strongSelf.boostIconNode?.removeFromSuperview()
                strongSelf.boostIconNode = nil
            }
            strongSelf.nameButtonNode?.removeFromSupernode()
            strongSelf.nameButtonNode = nil
            strongSelf.nameHighlightNode?.removeFromSupernode()
            strongSelf.nameHighlightNode = nil
            strongSelf.credibilityButtonNode?.removeFromSupernode()
            strongSelf.credibilityButtonNode = nil
            strongSelf.credibilityHighlightNode?.removeFromSupernode()
            strongSelf.credibilityHighlightNode = nil
            strongSelf.boostButtonNode?.removeFromSupernode()
            strongSelf.boostButtonNode = nil
            strongSelf.boostHighlightNode?.removeFromSupernode()
            strongSelf.boostHighlightNode = nil
            strongSelf.applyBubblelessHeaderTime(nil, nameNodeFrame: CGRect(), animation: animation)
        }
        if let ephemeralBadgeTextNode = ephemeralBadgeNodeSizeApply.2() {
            strongSelf.ephemeralBadgeTextNode = ephemeralBadgeTextNode
            ephemeralBadgeTextNode.displaysAsynchronously = !item.presentationData.isPreview && !item.presentationData.theme.theme.forceSync

            let messageTheme = incoming ? item.presentationData.theme.theme.chat.message.incoming : item.presentationData.theme.theme.chat.message.outgoing
            let textColor = incoming ? UIColor(rgb: 0x49a355) : messageTheme.secondaryTextColor
            let backgroundColor = textColor.withMultipliedAlpha(0.1)
            let backgroundFrame = CGRect(origin: CGPoint(x: contentOrigin.x + layoutConstants.text.bubbleInsets.left, y: layoutConstants.bubble.contentInsets.top + ephemeralBadgeOriginY), size: ephemeralBadgeNodeSizeApply.1)
            let iconFrame = CGRect(origin: CGPoint(x: backgroundFrame.minX + ephemeralBadgeHorizontalInset, y: floorToScreenPixels(backgroundFrame.midY - ephemeralBadgeIconSize.height * 0.5)), size: ephemeralBadgeIconSize)
            let textFrame = CGRect(origin: CGPoint(x: iconFrame.maxX + ephemeralBadgeIconSpacing, y: floorToScreenPixels(backgroundFrame.midY - ephemeralBadgeNodeSizeApply.0.height * 0.5)), size: ephemeralBadgeNodeSizeApply.0)

            if ephemeralBadgeTextNode.supernode == nil {
                if !ephemeralBadgeTextNode.isNodeLoaded {
                    ephemeralBadgeTextNode.isUserInteractionEnabled = false
                }
                strongSelf.clippingNode.addSubnode(ephemeralBadgeTextNode)
                ephemeralBadgeTextNode.frame = textFrame

                if animation.isAnimated {
                    ephemeralBadgeTextNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            } else {
                animation.animator.updateFrame(layer: ephemeralBadgeTextNode.layer, frame: textFrame, completion: nil)
            }

            let backgroundNode: ASImageNode
            if let current = strongSelf.ephemeralBadgeBackgroundNode {
                backgroundNode = current
            } else {
                backgroundNode = ASImageNode()
                backgroundNode.displaysAsynchronously = false
                backgroundNode.isUserInteractionEnabled = false
                strongSelf.ephemeralBadgeBackgroundNode = backgroundNode
            }
            if themeUpdated || backgroundNode.image == nil {
                backgroundNode.image = generateStretchableFilledCircleImage(radius: backgroundFrame.height * 0.5, color: backgroundColor)
            }
            if backgroundNode.supernode == nil {
                strongSelf.clippingNode.insertSubnode(backgroundNode, belowSubnode: ephemeralBadgeTextNode)
                backgroundNode.frame = backgroundFrame

                if animation.isAnimated {
                    backgroundNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            } else {
                animation.animator.updateFrame(layer: backgroundNode.layer, frame: backgroundFrame, completion: nil)
            }

            let iconNode: UIImageView
            if let current = strongSelf.ephemeralBadgeIconNode {
                iconNode = current
            } else {
                iconNode = UIImageView()
                iconNode.isUserInteractionEnabled = false
                iconNode.contentMode = .scaleAspectFit
                strongSelf.ephemeralBadgeIconNode = iconNode
            }
            if themeUpdated || iconNode.image == nil {
                iconNode.image = UIImage(bundleImageName: "Chat/Message/Hidden")?.withRenderingMode(.alwaysTemplate)
            }
            iconNode.tintColor = textColor
            if iconNode.superview == nil {
                strongSelf.clippingNode.view.addSubview(iconNode)
                iconNode.frame = iconFrame

                if animation.isAnimated {
                    iconNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            } else {
                animation.animator.updateFrame(layer: iconNode.layer, frame: iconFrame, completion: nil)
            }
        } else {
            if animation.isAnimated {
                if let backgroundNode = strongSelf.ephemeralBadgeBackgroundNode {
                    strongSelf.ephemeralBadgeBackgroundNode = nil
                    backgroundNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak backgroundNode] _ in
                        backgroundNode?.removeFromSupernode()
                    })
                }
                if let textNode = strongSelf.ephemeralBadgeTextNode {
                    strongSelf.ephemeralBadgeTextNode = nil
                    textNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak textNode] _ in
                        textNode?.removeFromSupernode()
                    })
                }
                if let iconNode = strongSelf.ephemeralBadgeIconNode {
                    strongSelf.ephemeralBadgeIconNode = nil
                    iconNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak iconNode] _ in
                        iconNode?.removeFromSuperview()
                    })
                }
            } else {
                strongSelf.ephemeralBadgeBackgroundNode?.removeFromSupernode()
                strongSelf.ephemeralBadgeBackgroundNode = nil
                strongSelf.ephemeralBadgeTextNode?.removeFromSupernode()
                strongSelf.ephemeralBadgeTextNode = nil
                strongSelf.ephemeralBadgeIconNode?.removeFromSuperview()
                strongSelf.ephemeralBadgeIconNode = nil
            }
        }
            
        // Same reason as `legacyTransition` above — take the pass's curve instead of assuming a spring.
        // Drives the forwardInfo / threadInfo / replyInfo / content-node frame animations below, each of
        // which already takes its duration from the pass. Exactly equivalent under `ListViewImpl`, whose
        // curve is always `.spring` and whose `.spring.timingFunction` IS `kCAMediaTimingFunctionSpring`.
        // `mediaTimingFunction` travels with it: for `.custom` the name is only `easeInEaseOut` and the
        // real bezier lives in the media timing function, so taking the name alone would degrade a
        // custom pass curve rather than fix it. It is nil for `.spring` and `.easeInOut`, so this is
        // still a no-op wherever those apply.
        var timingFunction = kCAMediaTimingFunctionSpring
        var mediaTimingFunction: CAMediaTimingFunction? = nil
        if case let .animated(_, curve) = animation.transition {
            timingFunction = curve.timingFunction
            mediaTimingFunction = curve.mediaTimingFunction
        }
        if let forwardInfoNode = forwardInfoSizeApply.1(bubbleContentWidth) {
            strongSelf.forwardInfoNode = forwardInfoNode
            var animateFrame = true
            if forwardInfoNode.supernode == nil {
                strongSelf.clippingNode.addSubnode(forwardInfoNode)
                animateFrame = false
                forwardInfoNode.openPsa = { [weak strongSelf] type, sourceNode in
                    guard let strongSelf = strongSelf, let item = strongSelf.item else {
                        return
                    }
                    item.controllerInteraction.displayPsa(type, sourceNode)
                }
                
                if animation.isAnimated {
                    forwardInfoNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
            let previousForwardInfoNodeFrame = forwardInfoNode.frame
            let forwardInfoFrame = CGRect(origin: CGPoint(x: contentOrigin.x + layoutConstants.text.bubbleInsets.left, y: layoutConstants.bubble.contentInsets.top + forwardInfoOriginY), size: CGSize(width: bubbleContentWidth, height: forwardInfoSizeApply.0.height))
            if item.bubbleStyle.isBubbleless {
                bubblelessLiftParts.append(.textLines(forwardInfoFrame))
            }
            if item.bubbleStyle.isBubbleless && bubblelessCheckAnchor == nil {
                bubblelessCheckAnchor = .forwardHeader(top: forwardInfoFrame.minY, lineHeight: ceil(Font.regular(floor(item.presentationData.fontSize.baseDisplaySize * 14.0 / 17.0)).lineHeight))
            }
            if case let .System(duration, _) = animation {
                if animateFrame {
                    forwardInfoNode.frame = forwardInfoFrame
                    forwardInfoNode.layer.animateFrame(from: previousForwardInfoNodeFrame, to: forwardInfoFrame, duration: duration, timingFunction: timingFunction, mediaTimingFunction: mediaTimingFunction)
                } else {
                    forwardInfoNode.frame = forwardInfoFrame
                }
            } else {
                forwardInfoNode.frame = forwardInfoFrame
            }
        } else {
            if animation.isAnimated {
                if let forwardInfoNode = strongSelf.forwardInfoNode {
                    strongSelf.forwardInfoNode = nil
                    forwardInfoNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak forwardInfoNode] _ in
                        forwardInfoNode?.removeFromSupernode()
                    })
                }
            } else {
                strongSelf.forwardInfoNode?.removeFromSupernode()
                strongSelf.forwardInfoNode = nil
            }
        }
        
        if let threadInfoNode = threadInfoSizeApply.1(synchronousLoads) {
            strongSelf.threadInfoNode = threadInfoNode
            var animateFrame = true
            if threadInfoNode.supernode == nil {
                strongSelf.clippingNode.addSubnode(threadInfoNode)
                animateFrame = false
                
                threadInfoNode.visibility = strongSelf.visibility != .none
                
                if animation.isAnimated {
                    threadInfoNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
            let previousThreadInfoNodeFrame = threadInfoNode.frame
            threadInfoNode.frame = CGRect(origin: CGPoint(x: contentOrigin.x + layoutConstants.text.bubbleInsets.left, y: layoutConstants.bubble.contentInsets.top + threadInfoOriginY), size: threadInfoSizeApply.0)
            if case let .System(duration, _) = animation {
                if animateFrame {
                    threadInfoNode.layer.animateFrame(from: previousThreadInfoNodeFrame, to: threadInfoNode.frame, duration: duration, timingFunction: timingFunction, mediaTimingFunction: mediaTimingFunction)
                }
            }
        } else {
            if animation.isAnimated {
                if let threadInfoNode = strongSelf.threadInfoNode {
                    strongSelf.threadInfoNode = nil
                    threadInfoNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak threadInfoNode] _ in
                        threadInfoNode?.removeFromSupernode()
                    })
                }
            } else {
                strongSelf.threadInfoNode?.removeFromSupernode()
                strongSelf.threadInfoNode = nil
            }
        }
        
        var replyInfoFrame = CGRect(origin: CGPoint(x: contentOrigin.x + layoutConstants.text.bubbleInsets.left, y: layoutConstants.bubble.contentInsets.top + replyInfoOriginY), size: CGSize(width: backgroundFrame.width - layoutConstants.text.bubbleInsets.left - layoutConstants.text.bubbleInsets.right - 6.0, height: replyInfoSizeApply.0.height))
        if item.bubbleStyle == .bubbleless {
            // Without a bubble to fill, a reply is as wide as what it quotes.
            replyInfoFrame.size.width = min(replyInfoFrame.width, replyInfoSizeApply.0.width)
        }
        if item.bubbleStyle.isBubbleless, replyInfoSizeApply.0.height > 0.0 {
            bubblelessLiftParts.append(.block(replyInfoFrame))
        }
        if let replyInfoNode = replyInfoSizeApply.1(replyInfoFrame.size, synchronousLoads, animation) {
            strongSelf.replyInfoNode = replyInfoNode
            var animateFrame = true
            if replyInfoNode.supernode == nil {
                strongSelf.clippingNode.addSubnode(replyInfoNode)
                animateFrame = false
                
                replyInfoNode.visibility = strongSelf.visibility != .none
                
                if animation.isAnimated {
                    replyInfoNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
            let previousReplyInfoNodeFrame = replyInfoNode.frame
            replyInfoNode.frame = replyInfoFrame
            if case let .System(duration, _) = animation {
                if animateFrame {
                    replyInfoNode.layer.animateFrame(from: previousReplyInfoNodeFrame, to: replyInfoNode.frame, duration: duration, timingFunction: timingFunction, mediaTimingFunction: mediaTimingFunction)
                }
            }
        } else {
            if animation.isAnimated {
                if let replyInfoNode = strongSelf.replyInfoNode {
                    strongSelf.replyInfoNode = nil
                    replyInfoNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak replyInfoNode] _ in
                        replyInfoNode?.removeFromSupernode()
                    })
                }
            } else {
                strongSelf.replyInfoNode?.removeFromSupernode()
                strongSelf.replyInfoNode = nil
            }
        }
        
        var incomingOffset: CGFloat = 0.0
        switch backgroundType {
        case .incoming:
            incomingOffset = 5.0
        default:
            break
        }
        
        var index = 0
        var hasSelection = false
        for (stableId, relativeFrame, itemSelection, groupOverlap) in contentContainerNodeFrames {
            if let itemSelection = itemSelection, itemSelection {
                hasSelection = true
            }
            var contentContainer: ContentContainer? = strongSelf.contentContainers.first(where: { $0.contentMessageStableId == stableId })
            
            let previousContextFrame = contentContainer?.containerNode.frame
            let previousContextContentFrame = contentContainer?.sourceNode.contentRect
            
            if contentContainer == nil {
                let container = ContentContainer(contentMessageStableId: stableId)
                let contextSourceNode = container.sourceNode
                let containerNode = container.containerNode
                
                container.containerNode.shouldBegin = { [weak strongSelf, weak containerNode] location in
                    guard let strongSelf = strongSelf, let strongContainerNode = containerNode else {
                        return false
                    }
                    
                    if strongSelf.contentContainers.count < 2 {
                        return false
                    }
                    
                    let location = location.offsetBy(dx: 0.0, dy: strongContainerNode.frame.minY)
                    if !strongSelf.pressFrame().contains(location) {
                        return false
                    }
                    if strongSelf.selectionNode != nil {
                        return false
                    }

                    let resolveLongTapAction: (InternalBubbleTapAction) -> Bool = { action in
                        switch action {
                        case .action, .optionalAction:
                            return false
                        case let .openContextMenu(openContextMenu):
                            return !openContextMenu.selectAll
                        }
                    }

                    let isQuickReplyMessageInputCustomContents = strongSelf.isQuickReplyMessageInputCustomContents()
                    if isQuickReplyMessageInputCustomContents, let action = strongSelf.gestureRecognized(gesture: .longTap, location: location, recognizer: nil) {
                        return resolveLongTapAction(action)
                    }
                    if let action = strongSelf.gestureRecognized(gesture: .tap, location: location, recognizer: nil) {
                        if case .action = action {
                            return false
                        }
                    }
                    if !isQuickReplyMessageInputCustomContents, let action = strongSelf.gestureRecognized(gesture: .longTap, location: location, recognizer: nil) {
                        return resolveLongTapAction(action)
                    }
                    return true
                }
                containerNode.activated = { [weak strongSelf, weak containerNode] gesture, location in
                    guard let strongSelf = strongSelf, let strongContainerNode = containerNode else {
                        return
                    }
                    
                    let location = location.offsetBy(dx: 0.0, dy: strongContainerNode.frame.minY)
                    strongSelf.mainContainerNode.activated?(gesture, location)
                }
            
                containerNode.addSubnode(contextSourceNode)
                containerNode.targetNodeForActivationProgress = contextSourceNode.contentNode
                strongSelf.contentContainersWrapperNode.addSubnode(containerNode)
                
                contextSourceNode.willUpdateIsExtractedToContextPreview = { [weak strongSelf, weak container, weak contextSourceNode] isExtractedToContextPreview, transition in
                    guard let strongSelf = strongSelf, let strongContextSourceNode = contextSourceNode else {
                        return
                    }
                    container?.willUpdateIsExtractedToContextPreview(isExtractedToContextPreview: isExtractedToContextPreview, transition: transition)
                    for contentNode in strongSelf.contentNodes {
                        if contentNode.supernode === strongContextSourceNode.contentNode {
                            contentNode.willUpdateIsExtractedToContextPreview(isExtractedToContextPreview)
                        }
                    }
                }
                contextSourceNode.isExtractedToContextPreviewUpdated = { [weak strongSelf, weak container, weak contextSourceNode] isExtractedToContextPreview in
                    guard let strongSelf = strongSelf, let strongContextSourceNode = contextSourceNode else {
                        return
                    }
                    
                    container?.isExtractedToContextPreviewUpdated(isExtractedToContextPreview)

                    if !isExtractedToContextPreview, let (rect, size) = container?.absoluteRect {
                        container?.updateAbsoluteRect(rect, within: size)
                    }
                    
                    for contentNode in strongSelf.contentNodes {
                        if contentNode.supernode === strongContextSourceNode.contentNode {
                            contentNode.updateIsExtractedToContextPreview(isExtractedToContextPreview)
                        }
                    }
                }
                
                contextSourceNode.updateAbsoluteRect = { [weak strongSelf, weak container, weak contextSourceNode] rect, size in
                    guard let _ = strongSelf, let strongContextSourceNode = contextSourceNode, strongContextSourceNode.isExtractedToContextPreview else {
                        return
                    }
                    container?.updateAbsoluteRect(relativeFrame.offsetBy(dx: rect.minX, dy: rect.minY), within: size)
                }
                
                strongSelf.contentContainers.append(container)
                contentContainer = container
            }
            
            let containerFrame = CGRect(origin: relativeFrame.origin, size: CGSize(width: params.width, height: relativeFrame.size.height))
            contentContainer?.sourceNode.frame = CGRect(origin: CGPoint(), size: containerFrame.size)
            contentContainer?.sourceNode.contentNode.frame = CGRect(origin: CGPoint(), size: containerFrame.size)
            
            contentContainer?.containerNode.frame = containerFrame
            
            contentContainer?.sourceNode.contentRect = CGRect(origin: CGPoint(x: backgroundFrame.minX + incomingOffset, y: 0.0), size: relativeFrame.size)
            contentContainer?.containerNode.targetNodeForActivationProgressContentRect = CGRect(origin: CGPoint(x: backgroundFrame.minX + incomingOffset, y: 0.0), size: relativeFrame.size)
            
            if previousContextFrame?.size != contentContainer?.containerNode.bounds.size || previousContextContentFrame != contentContainer?.sourceNode.contentRect {
                contentContainer?.sourceNode.layoutUpdated?(relativeFrame.size, animation)
            }
            
            var selectionInsets = UIEdgeInsets()
            if index == 0 {
                selectionInsets.bottom = groupOverlap / 2.0
            } else if index == contentContainerNodeFrames.count - 1 {
                selectionInsets.top = groupOverlap / 2.0
            } else {
                selectionInsets.top = groupOverlap / 2.0
                selectionInsets.bottom = groupOverlap / 2.0
            }
            
            contentContainer?.update(size: relativeFrame.size, contentOrigin: contentOrigin, selectionInsets: selectionInsets, index: index, presentationData: item.presentationData, graphics: graphics, backgroundType: backgroundType, presentationContext: item.controllerInteraction.presentationContext, mediaBox: item.context.account.postbox.mediaBox, messageSelection: itemSelection)
                        
            index += 1
        }
        
        if hasSelection {
            var currentMaskView: UIImageView?
            if let maskView = strongSelf.contentContainersWrapperNode.view.mask as? UIImageView {
                currentMaskView = maskView
            } else {
                currentMaskView = UIImageView()
                strongSelf.contentContainersWrapperNode.view.mask = currentMaskView
            }
            
            // backgroundFrame already includes layoutInsets.top, which holds an attached date header: a mask at
            // y = 0 sits that far above the bubble, showing selection backgrounds over the header and cutting off the
            // group's bottom.
            currentMaskView?.frame = backgroundFrame.insetBy(dx: -1.0, dy: -1.0)
            currentMaskView?.image = bubbleMaskForType(backgroundType, graphics: graphics)
        } else {
            strongSelf.contentContainersWrapperNode.view.mask = nil
        }
        
        var animateTextAndWebpagePositionSwap: Bool?
        var bottomStatusNodeAnimationSourcePosition: CGPoint?
        
        if removedContentNodeIndices?.count ?? 0 != 0 || addedContentNodes?.count ?? 0 != 0 || updatedContentNodeOrder {
            var updatedContentNodes = strongSelf.contentNodes
            
            if let removedContentNodeIndices = removedContentNodeIndices {
                for index in removedContentNodeIndices.reversed() {
                    if index >= 0 && index < updatedContentNodes.count {
                        let node = updatedContentNodes[index]
                        if animation.isAnimated {
                            node.animateRemovalFromBubble(0.2, completion: { [weak node] in
                                node?.removeFromSupernode()
                            })
                        } else {
                            node.removeFromSupernode()
                        }
                        let _ = updatedContentNodes.remove(at: index)
                    }
                }
            }
            
            if let addedContentNodes = addedContentNodes {
                for (_, _, contentNode, _) in addedContentNodes {
                    let index = updatedContentNodes.count
                    updatedContentNodes.append(contentNode)
                    
                    if index < contentNodeFramesPropertiesAndApply.count && contentNodeFramesPropertiesAndApply[index].1.isDetached {
                        strongSelf.addSubnode(contentNode)
                    }
                    // Any other node goes into the bubble or its message's container below, with the nodes the bubble
                    // already had.
                    
                    contentNode.itemNode = strongSelf
                    contentNode.bubbleBackgroundNode = strongSelf.backgroundNode
                    contentNode.bubbleBackdropNode = strongSelf.backgroundWallpaperNode

                    contentNode.requestInlineUpdate = { [weak strongSelf] in
                        guard let strongSelf else {
                            return
                        }
                        
                        strongSelf.internalUpdateLayout()
                    }
                    contentNode.secondaryTap = { [weak strongSelf, weak contentNode] point in
                        guard let strongSelf, let contentNode else {
                            return
                        }
                        strongSelf.secondaryTapped(at: strongSelf.view.convert(point, from: contentNode.view), recognizer: nil)
                    }
                    contentNode.requestFullUpdate = { [weak strongSelf] customTransition in
                        guard let strongSelf, let item = strongSelf.item else {
                            return
                        }
                        
                        item.controllerInteraction.requestMessageUpdate(item.message.id, false, customTransition)
                    }
                    contentNode.performRichTextButtonAction = { [weak strongSelf] button, progress in
                        guard let strongSelf else {
                            return
                        }

                        // `progress` is fulfilled for .url, .openWebApp and .callback — the only
                        // arms of performMessageButtonAction that take it. The others leave it
                        // unfulfilled and the tapped pill simply never shimmers.
                        strongSelf.performMessageButtonAction(button: button, progress: progress)
                    }
                    contentNode.openRichTextDocument = { [weak strongSelf] file in
                        guard let strongSelf, let item = strongSelf.item else {
                            return
                        }
                        // Name the exact medium: a rich message's files live in the RichTextMessageAttribute's
                        // InstantPage, not message.media, so the default first-match resolution over
                        // effectiveMedia could open a DIFFERENT attachment.
                        let _ = item.controllerInteraction.openMessage(
                            item.message,
                            OpenMessageParams(mode: .default, mediaSubject: .richTextMedia(file.fileId))
                        )
                    }
                }
            }
            
            var sortedContentNodes: [ChatMessageBubbleContentNode] = []
            outer: for contentItemValue in contentNodeMessagesAndClasses {
                let contentItem = contentItemValue as (message: Message, type: AnyClass, ChatMessageEntryAttributes, attributes: BubbleItemAttributes)
                if let addedContentNodes = addedContentNodes {
                    for (contentNodeMessage, _, contentNode, index) in addedContentNodes {
                        if type(of: contentNode) == contentItem.type && index == contentItem.attributes.index && contentNodeMessage.stableId == contentItem.message.stableId {
                            sortedContentNodes.append(contentNode)
                            continue outer
                        }
                    }
                }
                for contentNode in updatedContentNodes {
                    if type(of: contentNode) == contentItem.type && contentNode.index == contentItem.attributes.index && contentNode.item?.message.stableId == contentItem.message.stableId {
                        sortedContentNodes.append(contentNode)
                        continue outer
                    }
                }
            }
            
            assert(sortedContentNodes.count == updatedContentNodes.count)
            
            if animation.isAnimated, let fromTextIndex = strongSelf.contentNodes.firstIndex(where: { $0 is ChatMessageTextBubbleContentNode }), let fromWebpageIndex = strongSelf.contentNodes.firstIndex(where: { $0 is ChatMessageWebpageBubbleContentNode }) {
                if let toTextIndex = sortedContentNodes.firstIndex(where: { $0 is ChatMessageTextBubbleContentNode }), let toWebpageIndex = sortedContentNodes.firstIndex(where: { $0 is ChatMessageWebpageBubbleContentNode }) {
                    if fromTextIndex == toWebpageIndex && fromWebpageIndex == toTextIndex {
                        animateTextAndWebpagePositionSwap = fromTextIndex < toTextIndex
                        
                        if let textNode = strongSelf.contentNodes[fromTextIndex] as? ChatMessageTextBubbleContentNode, let webpageNode = strongSelf.contentNodes[fromWebpageIndex] as? ChatMessageWebpageBubbleContentNode {
                            if fromTextIndex > toTextIndex {
                                if let statusNode = textNode.statusNode, let contentSuperview = textNode.view.superview, statusNode.view.isDescendant(of: contentSuperview) {
                                    bottomStatusNodeAnimationSourcePosition = statusNode.view.convert(CGPoint(x: statusNode.bounds.width, y: statusNode.bounds.height), to: contentSuperview)
                                }
                            } else {
                                if let statusNode = webpageNode.contentNode.statusNode, let contentSuperview = webpageNode.view.superview, statusNode.view.isDescendant(of: contentSuperview) {
                                    bottomStatusNodeAnimationSourcePosition = statusNode.view.convert(CGPoint(x: statusNode.bounds.width, y: statusNode.bounds.height), to: contentSuperview)
                                }
                            }
                        }
                    }
                }
            }
            
            strongSelf.contentNodes = sortedContentNodes
        }
        
        // Every layout, not only for added nodes: a lone message of an album of files becomes the album in place, and
        // back, keeping its node, which has to move between the bubble and its message's container (#123).
        let laidOutContainerStableIds = contentContainerNodeFrames.map { $0.0 }
        for (index, contentNode) in strongSelf.contentNodes.enumerated() {
            if index >= contentNodeMessagesAndClasses.count || contentNode.supernode === strongSelf {
                // A detached node is in the item node itself.
                continue
            }
            let (contentNodeMessage, _, _, bubbleAttributes) = contentNodeMessagesAndClasses[index]
            let contextSourceNode: ContextExtractedContentContainingNode
            let containerSupernode: ASDisplayNode
            switch chatMessageBubbleContentHost(messageStableId: contentNodeMessage.stableId, isAttachment: bubbleAttributes.isAttachment, containerStableIds: laidOutContainerStableIds) {
            case .bubble:
                contextSourceNode = strongSelf.mainContextSourceNode
                containerSupernode = strongSelf.clippingNode
            case let .messageContainer(stableId):
                guard let container = strongSelf.contentContainers.first(where: { $0.contentMessageStableId == stableId }) else {
                    continue
                }
                contextSourceNode = container.sourceNode
                containerSupernode = container.sourceNode.contentNode
            }
            if contentNode.supernode === containerSupernode {
                continue
            }
            // A node that moves stays where it was on screen, so its frame animates from there.
            let previousFrame = contentNode.supernode.flatMap { previousSupernode in previousSupernode.view.convert(contentNode.frame, to: containerSupernode.view) }
            containerSupernode.addSubnode(contentNode)
            if let previousFrame {
                contentNode.frame = previousFrame
            }
            contentNode.updateIsTextSelectionActive = { [weak strongSelf, weak contextSourceNode, weak contentNode] value in
                // One selection at a time in a bubble (a widget's and its caption's): the others go first,
                // so their going does not end the distraction-free mode this one starts.
                if value, let strongSelf, let contentNode {
                    for other in strongSelf.contentNodes where other !== contentNode {
                        other.resignTextSelection()
                    }
                }
                contextSourceNode?.updateDistractionFreeMode?(value)
            }
            contentNode.updateIsExtractedToContextPreview(contextSourceNode.isExtractedToContextPreview || strongSelf.isTextSelectionAvailable)
        }
        let staleContainerStableIds = chatMessageBubbleStaleContentContainers(existing: strongSelf.contentContainers.map { $0.contentMessageStableId }, laidOut: laidOutContainerStableIds)
        if !staleContainerStableIds.isEmpty {
            for container in strongSelf.contentContainers where staleContainerStableIds.contains(container.contentMessageStableId) {
                // What is left in it is a removed message's node, fading out.
                animation.animator.updateAlpha(layer: container.containerNode.layer, alpha: 0.0, completion: { [weak containerNode = container.containerNode] _ in
                    containerNode?.removeFromSupernode()
                })
            }
            strongSelf.contentContainers.removeAll(where: { staleContainerStableIds.contains($0.contentMessageStableId) })
        }
        
        var shouldClipOnTransitions = true
        var unsupportedZones: [CGRect] = []
        var contentNodeIndex = 0
        for (relativeFrame, properties, useContentOrigin, apply) in contentNodeFramesPropertiesAndApply {
            apply(animation, synchronousLoads, applyInfo)
            
            if contentNodeIndex >= strongSelf.contentNodes.count {
                break
            }
            
            let contentNode = strongSelf.contentNodes[contentNodeIndex]
            
            if contentNode.disablesClipping {
                shouldClipOnTransitions = false
            }
            
            var effectiveContentOriginX = contentOrigin.x
            var effectiveContentOriginY = useContentOrigin ? contentOrigin.y : 0.0
            if properties.isDetached {
                effectiveContentOriginX = floorToScreenPixels((layout.size.width - relativeFrame.width) / 2.0)
                effectiveContentOriginY = layoutInsets.top
            }
            
            let contentNodeFrame = relativeFrame.offsetBy(dx: effectiveContentOriginX, dy: effectiveContentOriginY)
            if contentNodeIndex == 0 && item.bubbleStyle.isBubbleless && bubblelessCheckAnchor == nil {
                let firstMessage = item.content.firstMessage
                if firstMessage.media.allSatisfy({ $0 is TelegramMediaWebpage }) || firstMessage.media.contains(where: { $0 is TelegramMediaPoll || $0 is TelegramMediaTodo }) {
                    bubblelessCheckAnchor = .firstTextLine(top: contentNodeFrame.minY + layoutConstants.text.bubbleInsets.top, lineHeight: item.presentationData.bubblelessIncomingBodyFont.lineHeight)
                } else {
                    bubblelessCheckAnchor = .block(top: contentNodeFrame.minY)
                }
            }
            
            if case let .System(duration, _) = animation {
                var animateFrame = false
                var animateAlpha = false
                if let addedContentNodes = addedContentNodes {
                    if !addedContentNodes.contains(where: { $0.2 === contentNode }) {
                        animateFrame = true
                    } else {
                        animateAlpha = true
                    }
                } else {
                    animateFrame = true
                }
                
                if animateFrame {
                    var useExpensiveSnapshot = false
                    if case .messageOptions = item.associatedData.subject {
                        useExpensiveSnapshot = true
                    }
                    
                    if let animateTextAndWebpagePositionSwap, let contentNode = contentNode as? ChatMessageTextBubbleContentNode, let snapshotView = useExpensiveSnapshot ? contentNode.view.snapshotView(afterScreenUpdates: false) :  contentNode.layer.snapshotContentTreeAsView() {
                        let clippingView = UIView()
                        clippingView.clipsToBounds = true
                        clippingView.frame = contentNode.frame
                        
                        clippingView.addSubview(snapshotView)
                        snapshotView.frame = CGRect(origin: CGPoint(), size: contentNode.bounds.size)
                        
                        contentNode.view.superview?.insertSubview(clippingView, belowSubview: contentNode.view)
                        
                        animation.animator.updateAlpha(layer: clippingView.layer, alpha: 0.0, completion: { [weak clippingView] _ in
                            clippingView?.removeFromSuperview()
                        })
                        
                        let positionOffset: CGFloat = animateTextAndWebpagePositionSwap ? -1.0 : 1.0
                        
                        animation.animator.updatePosition(layer: snapshotView.layer, position: CGPoint(x: snapshotView.center.x, y: snapshotView.center.y + positionOffset * contentNode.frame.height), completion: nil)
                        
                        contentNode.frame = contentNodeFrame
                        
                        if let statusNode = contentNode.statusNode, let contentSuperview = contentNode.view.superview, statusNode.view.isDescendant(of: contentSuperview), let bottomStatusNodeAnimationSourcePosition {
                            let localSourcePosition = statusNode.view.convert(bottomStatusNodeAnimationSourcePosition, from: contentSuperview)
                            let offset = CGPoint(x: statusNode.bounds.width - localSourcePosition.x, y: statusNode.bounds.height - localSourcePosition.y)
                            animation.animator.animatePosition(layer: statusNode.layer, from: statusNode.layer.position.offsetBy(dx: -offset.x, dy: -offset.y), to: statusNode.layer.position, completion: nil)
                        }
                        
                        contentNode.animateClippingTransition(offset: positionOffset * contentNodeFrame.height, animation: animation)
                        
                        contentNode.alpha = 0.0
                        animation.animator.updateAlpha(layer: contentNode.layer, alpha: 1.0, completion: nil)
                    } else if animateTextAndWebpagePositionSwap != nil, let contentNode = contentNode as? ChatMessageWebpageBubbleContentNode {
                        if let statusNode = contentNode.contentNode.statusNode, let contentSuperview = contentNode.view.superview, statusNode.view.isDescendant(of: contentSuperview), let bottomStatusNodeAnimationSourcePosition {
                            let localSourcePosition = statusNode.view.convert(bottomStatusNodeAnimationSourcePosition, from: contentSuperview)
                            let offset = CGPoint(x: statusNode.bounds.width - localSourcePosition.x, y: statusNode.bounds.height - localSourcePosition.y)
                            animation.animator.animatePosition(layer: statusNode.layer, from: statusNode.layer.position.offsetBy(dx: -offset.x, dy: -offset.y), to: statusNode.layer.position, completion: nil)
                        }
                        
                        animation.animator.updateFrame(layer: contentNode.layer, frame: contentNodeFrame, completion: nil)
                    } else {
                        animation.animator.updateFrame(layer: contentNode.layer, frame: contentNodeFrame, completion: nil)
                    }
                } else if animateAlpha {
                    contentNode.frame = contentNodeFrame
                    contentNode.animateInsertionIntoBubble(duration)
                    var previousAlignedContentNodeFrame = contentNodeFrame
                    previousAlignedContentNodeFrame.origin.x += backgroundFrame.size.width - strongSelf.backgroundNode.frame.size.width
                    contentNode.layer.animateFrame(from: previousAlignedContentNodeFrame, to: contentNodeFrame, duration: duration, timingFunction: timingFunction, mediaTimingFunction: mediaTimingFunction)
                } else {
                    contentNode.frame = contentNodeFrame
                }
            } else {
                contentNode.frame = contentNodeFrame
            }
            
            // Read after this node's `apply` (called at the top of this iteration) and after its
            // frame is settled, so both the node's page layout and its position are current.
            // `contentNodeFrame` is in the item node's own space — `contentOrigin` is derived from
            // `backgroundFrame.origin` — which is the space `backgroundFrame` is in.
            for area in contentNode.unsupportedContentAreas() {
                unsupportedZones.append(area.offsetBy(dx: contentNodeFrame.minX, dy: contentNodeFrame.minY))
            }
            // The same goes for what it lifts on without bubbles: the default part is the node's own bounds.
            if item.bubbleStyle != .bubble {
                // An album item's nodes are laid out in its container's space; the card is in this node's.
                var liftOrigin = contentNodeFrame.origin
                if let stableId = contentNode.item?.message.stableId, let container = strongSelf.contentContainers.first(where: { $0.contentMessageStableId == stableId }), contentNode.supernode === container.sourceNode.contentNode {
                    liftOrigin.x += container.containerNode.frame.minX
                    liftOrigin.y += container.containerNode.frame.minY
                }
                let parts = contentNode.bubblelessLiftParts().map { $0.offsetBy(liftOrigin) }
                bubblelessLiftParts.append(contentsOf: parts)
                if let stableId = contentNode.item?.message.stableId {
                    bubblelessLiftPartsByStableId[stableId, default: []].append(contentsOf: parts)
                }
            }

            contentNode.visibility = mapVisibility(strongSelf.visibility, boundsSize: layout.contentSize, insets: strongSelf.insets, to: contentNode)

            contentNodeIndex += 1
        }
        
        // The strip the chat tears around a message this build cannot show leaves its author's name above the tear, and
        // the run's avatar centres on the banner in the middle of the strip, clear of the torn edges.
        let bubblelessStripZones = chatMessageBubblelessTornStripZones(style: item.bubbleStyle, isUnsupportedMessage: isUnsupportedMessage, zones: unsupportedZones)
        if headsBubblelessAvatarRun, let stripFrame = bubblelessStripZones.first {
            bubblelessAvatarBandTrim = stripFrame.midY - chatMessageAvatarHeaderSize * 0.5
        }
        if let stripFrame = bubblelessStripZones.first {
            bubblelessCheckAnchor = .strip(stripFrame)
        }
        // Without bubbles: what the row's selection and highlight bands are laid out from (spec 5.8).
        var bubblelessRowBandInputs: ChatMessageBubblelessRowBandInputs?
        if !item.presentationData.chatBubbleCorners.bubbleMode {
            let isRoundVideo = item.message.media.contains(where: { ($0 as? TelegramMediaFile)?.isInstantVideo == true })
            let isTornStrip = !bubblelessStripZones.isEmpty
            let selectedNeighbors = chatMessageBubblelessBandSelectedNeighbors(inSelection: item.content.isInSelection, above: bubblelessSelectedNeighbors.above, below: bubblelessSelectedNeighbors.below, previous: strongSelf.bubblelessRowBandInputs)
            bubblelessRowBandInputs = ChatMessageBubblelessRowBandInputs(nameTop: bubblelessRowBandNameTop, selectedAbove: selectedNeighbors.above, selectedBelow: selectedNeighbors.below, hasSelectionBand: chatMessageBubblelessHasSelectionBand(bubbleMode: false, isRoundVideo: isRoundVideo, isTornStrip: isTornStrip), hasHighlightBand: chatMessageBubblelessHasHighlightBand(style: item.bubbleStyle, isRoundVideo: isRoundVideo, isTornStrip: isTornStrip, isQuoteOrTaskHighlight: false))
        }
        if strongSelf.bubblelessRowBandInputs != bubblelessRowBandInputs {
            strongSelf.bubblelessRowBandInputs = bubblelessRowBandInputs
            if bubblelessRowBandInputs == nil {
                // Bubbles came back: the bands go at once (3.3 #11).
                strongSelf.removeBubblelessRowBands()
            }
        }
        // With bubbles the trim is only ever reset, after the mode was switched off and on again.
        if strongSelf.stickyHeaderBandTrim != bubblelessAvatarBandTrim {
            strongSelf.stickyHeaderBandTrim = bubblelessAvatarBandTrim
        }
        
        if let mosaicStatusOrigin = mosaicStatusOrigin, let (size, apply) = mosaicStatusSizeAndApply {
            var statusNodeAnimation = animation
            if strongSelf.mosaicStatusNode == nil {
                statusNodeAnimation = .None
            }
            let mosaicStatusNode = apply(statusNodeAnimation)
            if mosaicStatusNode !== strongSelf.mosaicStatusNode {
                strongSelf.mosaicStatusNode?.removeFromSupernode()
                strongSelf.mosaicStatusNode = mosaicStatusNode
                strongSelf.clippingNode.addSubnode(mosaicStatusNode)
            }
            let absoluteOrigin = mosaicStatusOrigin.offsetBy(dx: contentOrigin.x, dy: contentOrigin.y)
            statusNodeAnimation.animator.updateFrame(layer: mosaicStatusNode.layer, frame: CGRect(origin: CGPoint(x: absoluteOrigin.x - layoutConstants.image.statusInsets.right - size.width, y: absoluteOrigin.y - layoutConstants.image.statusInsets.bottom - size.height), size: size), completion: nil)
            
            if item.message.messageEffect(availableMessageEffects: item.associatedData.availableMessageEffects) != nil {
                mosaicStatusNode.pressed = { [weak strongSelf] in
                    guard let strongSelf, let item = strongSelf.item else {
                        return
                    }
                    item.controllerInteraction.playMessageEffect(item.message)
                }
            } else {
                mosaicStatusNode.pressed = nil
            }
        } else if let mosaicStatusNode = strongSelf.mosaicStatusNode {
            strongSelf.mosaicStatusNode = nil
            mosaicStatusNode.removeFromSupernode()
        }
        
        if let unlockButtonPosition {
            let (size, apply) = unlockButtonSizeAndApply
            var unlockButtonNodeAnimation = animation
            if strongSelf.unlockButtonNode == nil {
                unlockButtonNodeAnimation = .None
            }
            let unlockButtonNode = apply(strongSelf.unlockButtonNode != nil)
            if unlockButtonNode !== strongSelf.unlockButtonNode {
                strongSelf.unlockButtonNode?.removeFromSupernode()
                strongSelf.unlockButtonNode = unlockButtonNode
                if let unlockButtonNode {
                    strongSelf.clippingNode.addSubnode(unlockButtonNode)
                }
            }
            let absoluteOrigin = unlockButtonPosition.offsetBy(dx: contentOrigin.x, dy: contentOrigin.y)
            if let unlockButtonNode {
                unlockButtonNodeAnimation.animator.updateFrame(layer: unlockButtonNode.layer, frame: CGRect(origin: CGPoint(x: floor(absoluteOrigin.x - size.width / 2.0), y: floor(absoluteOrigin.y - size.height / 2.0)), size: size), completion: nil)
            }
        } else if let unlockButtonNode = strongSelf.unlockButtonNode {
            strongSelf.unlockButtonNode = nil
            unlockButtonNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                unlockButtonNode.removeFromSupernode()
            })
        }
        
        if let mediaInfoOrigin {
            let (size, apply) = mediaInfoSizeAndApply
            var unlockButtonNodeAnimation = animation
            if strongSelf.unlockButtonNode == nil {
                unlockButtonNodeAnimation = .None
            }
            let mediaInfoNode = apply(strongSelf.mediaInfoNode != nil)
            if mediaInfoNode !== strongSelf.mediaInfoNode {
                strongSelf.mediaInfoNode?.removeFromSupernode()
                strongSelf.mediaInfoNode = mediaInfoNode
                if let mediaInfoNode {
                    strongSelf.clippingNode.addSubnode(mediaInfoNode)
                }
            }
            let absoluteOrigin = mediaInfoOrigin.offsetBy(dx: contentOrigin.x, dy: contentOrigin.y)
            if let mediaInfoNode {
                unlockButtonNodeAnimation.animator.updateFrame(layer: mediaInfoNode.layer, frame: CGRect(origin: CGPoint(x: absoluteOrigin.x - size.width - 8.0, y: absoluteOrigin.y + 8.0), size: size), completion: nil)
            }
        } else if let mediaInfoNode = strongSelf.mediaInfoNode {
            strongSelf.mediaInfoNode = nil
            mediaInfoNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                mediaInfoNode.removeFromSupernode()
            })
        }

        if needsSummarizeButton {
            if strongSelf.summarizeButtonNode == nil {
                let summarizeButtonNode = ChatMessageShareButton()
                strongSelf.summarizeButtonNode = summarizeButtonNode
                strongSelf.insertSubnode(summarizeButtonNode, belowSubnode: strongSelf.messageAccessibilityArea)
                summarizeButtonNode.pressed = { [weak strongSelf] in
                    strongSelf?.toggleSummarization()
                }
            }
        } else if let summarizeButtonNode = strongSelf.summarizeButtonNode {
            strongSelf.summarizeButtonNode = nil
            summarizeButtonNode.removeFromSupernode()
        }
        
        if needsShareButton {
            if strongSelf.shareButtonNode == nil {
                let shareButtonNode = ChatMessageShareButton()
                strongSelf.shareButtonNode = shareButtonNode
                strongSelf.insertSubnode(shareButtonNode, belowSubnode: strongSelf.messageAccessibilityArea)
                shareButtonNode.pressed = { [weak strongSelf] in
                    strongSelf?.shareButtonPressed()
                }
                shareButtonNode.morePressed = { [weak strongSelf] in
                    strongSelf?.openMessageContextMenu()
                }
                shareButtonNode.longPressAction = { [weak strongSelf] node, gesture in
                    strongSelf?.openQuickShare(node: node, gesture: gesture)
                }
            }
        } else if let shareButtonNode = strongSelf.shareButtonNode {
            strongSelf.shareButtonNode = nil
            shareButtonNode.removeFromSupernode()
        }
        
        if !incoming && !item.presentationData.chatBubbleCorners.bubbleMode {
            bubblelessCheckAnchor = .bubble(backgroundFrame)
        }
        let bubblelessSelectionCheckCenterY = bubblelessCheckAnchor.map(chatMessageBubblelessCheckCenterY)
        if strongSelf.bubblelessSelectionCheckCenterY != bubblelessSelectionCheckCenterY {
            strongSelf.bubblelessSelectionCheckCenterY = bubblelessSelectionCheckCenterY
        }
        
        let offset: CGFloat = params.leftInset + chatMessageSelectionContentOffset(incoming: incoming, bubbleMode: item.presentationData.chatBubbleCorners.bubbleMode)
        let selectionFrame = CGRect(origin: CGPoint(x: -offset, y: 0.0), size: CGSize(width: params.width, height: layout.contentSize.height))
        if let selectionNode = strongSelf.selectionNode {
            selectionNode.frame = selectionFrame
            strongSelf.updateSelectionNodeLayout(selectionNode, size: selectionFrame.size, leftInset: params.leftInset)
        }
        if strongSelf.bubblelessRowBandInputs != nil {
            // A row laid out in selection (one scrolled into view) gets its band here: its selection was updated before
            // this layout's inputs existed.
            strongSelf.updateBubblelessSelectionBand(isSelected: strongSelf.selectionNode?.selected ?? false, contentShift: strongSelf.subnodeTransform.m41, previousContentShift: strongSelf.subnodeTransform.m41, animated: false)
        }
        
        var reactionButtonsOffset: CGFloat = 0.0
        
        if let actionButtonsSizeAndApply = actionButtonsSizeAndApply {
            let actionButtonsNode = actionButtonsSizeAndApply.1(animation)
            var actionButtonsOriginX = backgroundFrame.minX
            if case .center = alignment {
                actionButtonsOriginX += 3.0
            } else {
                actionButtonsOriginX += incoming ? layoutConstants.bubble.contentInsets.left : layoutConstants.bubble.contentInsets.right
            }
            if item.associatedData.hidesBubbleBackground {
                // On the text column (the width is the column's, see the layout).
                actionButtonsOriginX += layoutConstants.text.bubbleInsets.left
            }
            let actionButtonsFrame = CGRect(origin: CGPoint(x: actionButtonsOriginX, y: backgroundFrame.maxY - bubblelessActionButtonsLift), size: actionButtonsSizeAndApply.0)
            if actionButtonsNode !== strongSelf.actionButtonsNode {
                strongSelf.actionButtonsNode = actionButtonsNode
                actionButtonsNode.buttonPressed = { [weak strongSelf] button, progress in
                    if let strongSelf, let item = strongSelf.item {
                        if item.content.firstMessageAttributes.displayContinueThreadFooter {
                            var hasMarkup = false
                            for attribute in item.message.attributes {
                                if let attribute = attribute as? ReplyMarkupMessageAttribute, attribute.flags.contains(.inline), !attribute.rows.isEmpty {
                                    hasMarkup = true
                                }
                            }
                            
                            if !hasMarkup {
                                item.controllerInteraction.updateChatLocationThread(item.message.threadId, nil)
                                return
                            }
                            strongSelf.performMessageButtonAction(button: button, progress: progress)
                        } else {
                            strongSelf.performMessageButtonAction(button: button, progress: progress)
                        }
                    }
                }
                actionButtonsNode.buttonLongTapped = { [weak strongSelf] button in
                    if let strongSelf = strongSelf {
                        strongSelf.presentMessageButtonContextMenu(button: button)
                    }
                }
                strongSelf.insertSubnode(actionButtonsNode, belowSubnode: strongSelf.messageAccessibilityArea)
                actionButtonsNode.frame = actionButtonsFrame
                
                if animation.isAnimated {
                    actionButtonsNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                }
            } else {
                animation.animator.updateFrame(layer: actionButtonsNode.layer, frame: actionButtonsFrame, completion: nil)
            }
            
            reactionButtonsOffset += actionButtonsSizeAndApply.0.height - bubblelessActionButtonsLift
        } else if let actionButtonsNode = strongSelf.actionButtonsNode {
            strongSelf.actionButtonsNode = nil
            if animation.isAnimated {
                actionButtonsNode.layer.animateAlpha(from: actionButtonsNode.alpha, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                    actionButtonsNode.removeFromSupernode()
                })
            } else {
                actionButtonsNode.removeFromSupernode()
            }
        }
        
        if let reactionButtonsSizeAndApply = reactionButtonsSizeAndApply {
            let reactionButtonsNode = reactionButtonsSizeAndApply.1(animation)
            
            var reactionButtonsOriginX: CGFloat
            if case .center = alignment {
                // Where centred content without a background starts, so the row centres on it: 3 with a bubble's
                // insets (which service messages keep without bubbles too), 0 for a message laid out without a bubble.
                reactionButtonsOriginX = backgroundFrame.minX + floor(layoutConstants.bubble.contentInsets.right + layoutConstants.bubble.contentInsets.left) / 2.0
            } else {
                reactionButtonsOriginX = backgroundFrame.minX + (incoming ? (layoutConstants.bubble.contentInsets.left + 2.0) : (layoutConstants.bubble.contentInsets.right - 2.0))
            }
            var reactionButtonsFrame = CGRect(origin: CGPoint(x: reactionButtonsOriginX, y: backgroundFrame.maxY + reactionButtonsOffset + 4.0), size: reactionButtonsSizeAndApply.0)
            if !disablesComments && !incoming {
                reactionButtonsFrame.origin.x = backgroundFrame.maxX - reactionButtonsSizeAndApply.0.width - layoutConstants.bubble.contentInsets.left
            }
            
            if reactionButtonsNode !== strongSelf.reactionButtonsNode {
                strongSelf.reactionButtonsNode = reactionButtonsNode
                reactionButtonsNode.reactionSelected = { [weak strongSelf] value, sourceView in
                    guard let strongSelf = strongSelf, let item = strongSelf.item else {
                        return
                    }
                    item.controllerInteraction.updateMessageReaction(item.message, .reaction(value), false, sourceView)
                }
                reactionButtonsNode.openReactionPreview = { [weak strongSelf] gesture, sourceNode, value in
                    guard let strongSelf = strongSelf, let item = strongSelf.item else {
                        gesture?.cancel()
                        return
                    }
                    
                    item.controllerInteraction.openMessageReactionContextMenu(item.message, sourceNode, gesture, value)
                }
                reactionButtonsNode.frame = reactionButtonsFrame
                strongSelf.addSubnode(reactionButtonsNode)
                if animation.isAnimated {
                    reactionButtonsNode.animateIn(animation: animation)
                }
                
                if let (rect, containerSize) = strongSelf.absoluteRect {
                    var rect = rect
                    rect.origin.y = containerSize.height - rect.maxY + strongSelf.insets.top
                    
                    var reactionButtonsNodeFrame = reactionButtonsFrame
                    reactionButtonsNodeFrame.origin.x += rect.minX
                    reactionButtonsNodeFrame.origin.y += rect.minY
                    
                    reactionButtonsNode.update(rect: rect, within: containerSize, transition: .immediate)
                }
            } else {
                animation.animator.updateFrame(layer: reactionButtonsNode.layer, frame: reactionButtonsFrame, completion: nil)
                
                if let (rect, containerSize) = strongSelf.absoluteRect {
                    var rect = rect
                    rect.origin.y = containerSize.height - rect.maxY + strongSelf.insets.top
                    
                    var reactionButtonsNodeFrame = reactionButtonsFrame
                    reactionButtonsNodeFrame.origin.x += rect.minX
                    reactionButtonsNodeFrame.origin.y += rect.minY
                    
                    reactionButtonsNode.update(rect: rect, within: containerSize, transition: animation.transition)
                }
            }
        } else if let reactionButtonsNode = strongSelf.reactionButtonsNode {
            strongSelf.reactionButtonsNode = nil
            if animation.isAnimated {
                reactionButtonsNode.animateOut(animation: animation, completion: { [weak reactionButtonsNode] in
                    reactionButtonsNode?.removeFromSupernode()
                })
            } else {
                reactionButtonsNode.removeFromSupernode()
            }
        }
        
        var isCurrentlyPlayingMedia = false
        if item.associatedData.currentlyPlayingMessageId == item.message.index, let file = item.message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile, file.isInstantVideo {
            isCurrentlyPlayingMedia = true
        }
        
        if case .System = animation/*, !strongSelf.mainContextSourceNode.isExtractedToContextPreview*/ {
            // `previousBackgroundFrame` — the rect this node was laid out with last pass — rather
            // than `backgroundNode.frame`, which cannot answer this question.
            //
            // `CALayer.frame` is DERIVED: `origin.y == position.y - bounds.height * anchor.y`. The
            // chat's bubble inset is 7/3, which is not representable, so writing the frame and
            // reading it back loses ~1.5e-15 — measured on device as
            // `2.3333333333333335` in, `2.333333333333332` out. `equalTo` is exact, so this guard
            // was TRUE on every pass, including the many that re-apply an unchanged layout, and the
            // whole animated block below re-ran each time.
            //
            // That is not merely wasted work. `ContainedViewLayoutTransition.updateFrame(layer:)`
            // has the same derived-frame guard, so the background and backdrop layers re-targeted
            // too — each repeat pass restarting a fresh full-duration animation from the layer's
            // PRESENTATION value. The mask, its silhouette and the wallpaper portal are framed at
            // `(-1,-1,w+2,h+2)` / `(0,0,w,h)`, whose integral origins round-trip exactly, so their
            // guard did fire and they stayed on the original timeline — leaving two halves of one
            // bubble running on two clocks, which reads as the backdrop lagging its own outline.
            //
            // `backgroundFrame` is stored above from the value this pass computed, never through a
            // layer, so it compares exactly. Keep it that way.
            if !previousBackgroundFrame.equalTo(backgroundFrame) {
                animation.animator.updateFrame(layer: strongSelf.backgroundNode.layer, frame: backgroundFrame, completion: nil)
                if let backgroundHighlightNode = strongSelf.backgroundHighlightNode {
                    animation.animator.updateFrame(layer: backgroundHighlightNode.layer, frame: backgroundFrame, completion: nil)
                    backgroundHighlightNode.updateLayout(size: backgroundFrame.size, transition: animation)
                }
                animation.animator.updatePosition(layer: strongSelf.clippingNode.layer, position: backgroundFrame.center, completion: nil)
                strongSelf.clippingNode.clipsToBounds = shouldClipOnTransitions
                animation.animator.updateBounds(layer: strongSelf.clippingNode.layer, bounds: CGRect(origin: CGPoint(x: backgroundFrame.minX, y: backgroundFrame.minY), size: backgroundFrame.size), completion: { [weak strongSelf] _ in
                    strongSelf?.clippingNode.clipsToBounds = false
                })

                strongSelf.backgroundNode.updateLayout(size: backgroundFrame.size, transition: animation)
                animation.animator.updateFrame(layer: strongSelf.backgroundWallpaperNode.layer, frame: backgroundFrame, completion: nil)
                strongSelf.shadowNode.updateLayout(backgroundFrame: backgroundFrame, animator: animation.animator)
                strongSelf.backgroundWallpaperNode.updateFrame(backgroundFrame, animator: animation.animator)
                
                if let _ = strongSelf.backgroundNode.type {
                    if !strongSelf.mainContextSourceNode.isExtractedToContextPreview {
                        if let (rect, size) = strongSelf.absoluteRect {
                            strongSelf.updateAbsoluteRect(rect, within: size)
                        }
                    }
                }
                strongSelf.messageAccessibilityArea.frame = backgroundFrame
            }
            if let summarizeButtonNode = strongSelf.summarizeButtonNode {
                let buttonSize = summarizeButtonNode.update(presentationData: item.presentationData, controllerInteraction: item.controllerInteraction, chatLocation: item.chatLocation, subject: item.associatedData.subject, message: EngineMessage(item.message), accountPeerId: item.context.account.peerId, disableComments: disablesComments, isSummarize: true)
                
                var buttonFrame = CGRect(origin: CGPoint(x: !incoming ? backgroundFrame.minX - buttonSize.width - 8.0 : (bubblelessSideButtonsX ?? backgroundFrame.maxX + 8.0), y: backgroundFrame.minY + 1.0), size: buttonSize)
                
                if let shareButtonOffset = shareButtonOffset {
                    if incoming {
                        buttonFrame.origin.x = shareButtonOffset.x
                    }
                    buttonFrame.origin.y = buttonFrame.origin.y + shareButtonOffset.y - (buttonSize.height - 30.0)
                } else if !disablesComments {
                    buttonFrame.origin.y = buttonFrame.origin.y - (buttonSize.height - 30.0)
                }
                
                if isSidePanelOpen {
                    buttonFrame.origin.x -= buttonFrame.width * 0.5
                    buttonFrame.origin.y += buttonFrame.height * 0.5
                }
                
                animation.animator.updatePosition(layer: summarizeButtonNode.layer, position: buttonFrame.center, completion: nil)
                animation.animator.updateBounds(layer: summarizeButtonNode.layer, bounds: CGRect(origin: CGPoint(), size: buttonFrame.size), completion: nil)
                animation.animator.updateAlpha(layer: summarizeButtonNode.layer, alpha: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.0 : 1.0, completion: nil)
                animation.animator.updateScale(layer: summarizeButtonNode.layer, scale: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.001 : 1.0, completion: nil)
            }
            if let shareButtonNode = strongSelf.shareButtonNode {
                let buttonSize = shareButtonNode.update(presentationData: item.presentationData, controllerInteraction: item.controllerInteraction, chatLocation: item.chatLocation, subject: item.associatedData.subject, message: EngineMessage(item.message), accountPeerId: item.context.account.peerId, disableComments: disablesComments)
                
                var buttonFrame = CGRect(origin: CGPoint(x: !incoming ? backgroundFrame.minX - buttonSize.width - 8.0 : (bubblelessSideButtonsX ?? backgroundFrame.maxX + 8.0), y: backgroundFrame.maxY - buttonSize.width - 1.0), size: buttonSize)
                
                if item.message.adAttribute != nil {
                    buttonFrame.origin.y = backgroundFrame.minY + 1.0
                }
                
                if let shareButtonOffset = shareButtonOffset {
                    if incoming {
                        buttonFrame.origin.x = shareButtonOffset.x
                    }
                    buttonFrame.origin.y = buttonFrame.origin.y + shareButtonOffset.y - (buttonSize.height - 30.0)
                } else if !disablesComments {
                    buttonFrame.origin.y = buttonFrame.origin.y - (buttonSize.height - 30.0)
                }
                
                if isSidePanelOpen {
                    buttonFrame.origin.x -= buttonFrame.width * 0.5
                    buttonFrame.origin.y += buttonFrame.height * 0.5
                }
                
                animation.animator.updatePosition(layer: shareButtonNode.layer, position: buttonFrame.center, completion: nil)
                animation.animator.updateBounds(layer: shareButtonNode.layer, bounds: CGRect(origin: CGPoint(), size: buttonFrame.size), completion: nil)
                animation.animator.updateAlpha(layer: shareButtonNode.layer, alpha: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.0 : 1.0, completion: nil)
                animation.animator.updateScale(layer: shareButtonNode.layer, scale: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.001 : 1.0, completion: nil)
            }
        } else {
            /*if let _ = strongSelf.backgroundFrameTransition {
                strongSelf.animateFrameTransition(1.0, backgroundFrame.size.height)
                strongSelf.backgroundFrameTransition = nil
            }*/
            strongSelf.messageAccessibilityArea.frame = backgroundFrame
            if let summarizeButtonNode = strongSelf.summarizeButtonNode {
                let buttonSize = summarizeButtonNode.update(presentationData: item.presentationData, controllerInteraction: item.controllerInteraction, chatLocation: item.chatLocation, subject: item.associatedData.subject, message: EngineMessage(item.message), accountPeerId: item.context.account.peerId, disableComments: disablesComments, isSummarize: true)
                
                var buttonFrame = CGRect(origin: CGPoint(x: !incoming ? backgroundFrame.minX - buttonSize.width - 8.0 : (bubblelessSideButtonsX ?? backgroundFrame.maxX + 8.0), y: backgroundFrame.minY + 1.0), size: buttonSize)
                
                if let shareButtonOffset = shareButtonOffset {
                    if incoming {
                        buttonFrame.origin.x = shareButtonOffset.x
                    }
                    buttonFrame.origin.y = buttonFrame.origin.y + shareButtonOffset.y - (buttonSize.height - 30.0)
                } else if !disablesComments {
                    buttonFrame.origin.y = buttonFrame.origin.y - (buttonSize.height - 30.0)
                }
                
                if isSidePanelOpen {
                    buttonFrame.origin.x -= buttonFrame.width * 0.5
                    buttonFrame.origin.y += buttonFrame.height * 0.5
                }
                
                animation.animator.updatePosition(layer: summarizeButtonNode.layer, position: buttonFrame.center, completion: nil)
                animation.animator.updateBounds(layer: summarizeButtonNode.layer, bounds: CGRect(origin: CGPoint(), size: buttonFrame.size), completion: nil)
                animation.animator.updateAlpha(layer: summarizeButtonNode.layer, alpha: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.0 : 1.0, completion: nil)
                animation.animator.updateScale(layer: summarizeButtonNode.layer, scale: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.001 : 1.0, completion: nil)
            }
            if let shareButtonNode = strongSelf.shareButtonNode {
                let buttonSize = shareButtonNode.update(presentationData: item.presentationData, controllerInteraction: item.controllerInteraction, chatLocation: item.chatLocation, subject: item.associatedData.subject, message: EngineMessage(item.message), accountPeerId: item.context.account.peerId, disableComments: disablesComments)
                
                var buttonFrame = CGRect(origin: CGPoint(x: !incoming ? backgroundFrame.minX - buttonSize.width - 8.0 : (bubblelessSideButtonsX ?? backgroundFrame.maxX + 8.0), y: backgroundFrame.maxY - buttonSize.width - 1.0), size: buttonSize)
                
                if item.message.adAttribute != nil {
                    buttonFrame.origin.y = backgroundFrame.minY + 1.0
                }
                
                if let shareButtonOffset = shareButtonOffset {
                    if incoming {
                        buttonFrame.origin.x = shareButtonOffset.x
                    }
                    buttonFrame.origin.y = buttonFrame.origin.y + shareButtonOffset.y - (buttonSize.height - 30.0)
                } else if !disablesComments {
                    buttonFrame.origin.y = buttonFrame.origin.y - (buttonSize.height - 30.0)
                }
                
                if isSidePanelOpen {
                    buttonFrame.origin.x -= buttonFrame.width * 0.5
                    buttonFrame.origin.y += buttonFrame.height * 0.5
                }
                
                animation.animator.updatePosition(layer: shareButtonNode.layer, position: buttonFrame.center, completion: nil)
                animation.animator.updateBounds(layer: shareButtonNode.layer, bounds: CGRect(origin: CGPoint(), size: buttonFrame.size), completion: nil)
                animation.animator.updateAlpha(layer: shareButtonNode.layer, alpha: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.0 : 1.0, completion: nil)
                animation.animator.updateScale(layer: shareButtonNode.layer, scale: (isCurrentlyPlayingMedia || isSidePanelOpen) ? 0.001 : 1.0, completion: nil)
            }
            
            // The non-animated path. The enclosing `else` already establishes that `animation` is not
            // `.System`, so every write here is immediate. This used to branch first on `.System` +
            // `isExtractedToContextPreview` and animate through `legacyTransition`; that branch became
            // unreachable when the `!isExtractedToContextPreview` clause was commented out of the outer
            // test above, which routes the extracted case into the animated branch instead. Deleted
            // rather than left in place, because it read as a live second spelling of this same layout.
            strongSelf.backgroundNode.frame = backgroundFrame
            if let backgroundHighlightNode = strongSelf.backgroundHighlightNode {
                backgroundHighlightNode.frame = backgroundFrame
                backgroundHighlightNode.updateLayout(size: backgroundFrame.size, transition: .immediate)
            }
            
            strongSelf.clippingNode.frame = backgroundFrame
            strongSelf.clippingNode.bounds = CGRect(origin: CGPoint(x: backgroundFrame.minX, y: backgroundFrame.minY), size: backgroundFrame.size)
            strongSelf.backgroundNode.updateLayout(size: backgroundFrame.size, transition: .immediate)
            strongSelf.backgroundWallpaperNode.frame = backgroundFrame
            strongSelf.shadowNode.updateLayout(backgroundFrame: backgroundFrame, transition: .immediate)
            if let (rect, size) = strongSelf.absoluteRect {
                strongSelf.updateAbsoluteRect(rect, within: size)
            }
        }

        // Outside both branches on purpose: the animated one only touches the background when the
        // frame CHANGED, and a tear can move while the bubble does not.
        strongSelf.updateBackgroundTear(unsupportedZones, backgroundFrame: backgroundFrame, animation: animation)
        strongSelf.updateBubblelessTear(zones: bubblelessStripZones, width: params.width, theme: item.presentationData.theme.theme)
        if strongSelf.bubblelessContextLiftView != nil {
            strongSelf.updateBubblelessContextLiftLayout(backgroundFrame: backgroundFrame, item: item, animation: animation)
        }

        // Without bubbles the pressed message lifts on a card sized to its content, from the frames laid out above (spec
        // 5.9, 6.9). Round videos, torn strips and cards lift without their header.
        var bubblelessLift: ChatMessageBubblelessLift?
        var bubblelessLiftHidesHeader = false
        if item.bubbleStyle != .bubble {
            bubblelessLiftHidesHeader = chatMessageBubblelessLiftHidesHeader(isTornStrip: !bubblelessStripZones.isEmpty, isRoundVideo: item.message.media.contains(where: { ($0 as? TelegramMediaFile)?.isInstantVideo == true }), hasCardOutline: bubblelessCardLiftFrame != nil)
            var parts = bubblelessLiftParts
            if let bubblelessCardLiftFrame {
                parts.append(.outline(bubblelessCardLiftFrame))
            }
            if !bubblelessLiftHidesHeader {
                parts.insert(contentsOf: bubblelessLiftHeaderParts, at: 0)
            }
            bubblelessLift = chatMessageBubblelessLift(parts: parts)
            
            for container in strongSelf.contentContainers {
                guard let containerParts = bubblelessLiftPartsByStableId[container.contentMessageStableId], let containerLift = chatMessageBubblelessLift(parts: containerParts) else {
                    continue
                }
                let containerRect = containerLift.rect.offsetBy(dx: -container.containerNode.frame.minX, dy: -container.containerNode.frame.minY)
                container.liftsOnBubblelessCard = containerLift.hasCard
                if container.sourceNode.contentRect != containerRect {
                    container.sourceNode.contentRect = containerRect
                    container.containerNode.targetNodeForActivationProgressContentRect = containerRect
                    container.sourceNode.layoutUpdated?(container.containerNode.bounds.size, animation)
                }
            }
        }
        if strongSelf.bubblelessLift != bubblelessLift {
            strongSelf.bubblelessLift = bubblelessLift
        }
        strongSelf.bubblelessLiftHidesHeader = bubblelessLiftHidesHeader
        if let cardNode = strongSelf.bubblelessLiftCardNode, let bubblelessLift {
            // A message that relayouts while lifted (a reaction added as the menu closes) keeps its card fitted.
            cardNode.frame = bubblelessLift.rect
            cardNode.cornerRadius = chatMessageBubblelessLiftCornerRadius(mainRadius: item.presentationData.chatBubbleCorners.mainRadius, height: bubblelessLift.rect.height)
        }
        
        let previousContextContentFrame = strongSelf.mainContextSourceNode.contentRect
        strongSelf.mainContextSourceNode.contentRect = bubblelessLift?.rect ?? backgroundFrame.offsetBy(dx: incomingOffset, dy: 0.0)
        strongSelf.updateMainContainerActivationTarget(mosaicNode: strongSelf.activationProgressMosaicNode)
        
        if previousContextFrame.size != strongSelf.mainContextSourceNode.bounds.size || previousContextContentFrame != strongSelf.mainContextSourceNode.contentRect {
            strongSelf.mainContextSourceNode.layoutUpdated?(strongSelf.mainContextSourceNode.bounds.size, animation)
        }
        
        var hasMenuGesture = true
        if let subject = item.associatedData.subject, case let .messageOptions(_, _, info) = subject {
            if case .link = info {
            } else {
                strongSelf.tapRecognizer?.isEnabled = false
            }
            strongSelf.replyRecognizer?.isEnabled = false
            hasMenuGesture = false
        }
        for media in item.message.media {
            if let action = media as? TelegramMediaAction {
                if case .joinedChannel = action.action {
                    hasMenuGesture = false
                    break
                }
            }
        }
        if item.message.timestamp < 10 && !strongSelf.isQuickReplyMessageInputCustomContents() {
            hasMenuGesture = false
        }
        if item.associatedData.hostHandlesGestures {
            hasMenuGesture = false
        }
        strongSelf.mainContainerNode.isGestureEnabled = hasMenuGesture
        for contentContainer in strongSelf.contentContainers {
            contentContainer.containerNode.isGestureEnabled = hasMenuGesture
        }
        
        strongSelf.updateSearchTextHighlightState()
        
        strongSelf.updateVisibility(isScroll: false)
        
        if let (_, f) = strongSelf.awaitingAppliedReaction {
            strongSelf.awaitingAppliedReaction = nil
            
            f()
        }
    }
    
    override public func updateAccessibilityData(_ accessibilityData: ChatMessageAccessibilityData) {
        super.updateAccessibilityData(accessibilityData)
        
        self.messageAccessibilityArea.accessibilityLabel = accessibilityData.label
        self.messageAccessibilityArea.accessibilityValue = accessibilityData.value
        self.messageAccessibilityArea.accessibilityHint = accessibilityData.hint
        self.messageAccessibilityArea.accessibilityTraits = accessibilityData.traits
        // A text's links come first, one action each (named by the link's text, as `applyAccessibilityText` names them),
        // so that every link can be opened, not only a message's single one.
        var customActions: [UIAccessibilityCustomAction] = accessibilityData.links.map { link -> UIAccessibilityCustomAction in
            return UIAccessibilityCustomAction(name: link.text, actionHandler: { [weak self] _ in
                guard let self, let item = self.item else {
                    return false
                }
                item.controllerInteraction.openUrl(ChatControllerInteraction.OpenUrl(url: link.url, concealed: link.concealed, external: false, message: item.content.firstMessage))
                return true
            })
        }
        if let messageActions = accessibilityData.customActions {
            customActions.append(contentsOf: messageActions.map({ action -> UIAccessibilityCustomAction in
                return ChatMessageAccessibilityCustomAction(name: action.name, target: self, selector: #selector(self.performLocalAccessibilityCustomAction(_:)), action: action.action)
            }))
        }
        self.messageAccessibilityArea.accessibilityCustomActions = customActions.isEmpty ? nil : customActions
    }
    
    @objc private func performLocalAccessibilityCustomAction(_ action: UIAccessibilityCustomAction) {
        if let action = action as? ChatMessageAccessibilityCustomAction {
            switch action.action {
                case .reply:
                    if let item = self.item {
                        item.controllerInteraction.setupReply(item.message.id)
                    }
                case .options:
                    if let item = self.item {
                        var subFrame = self.backgroundNode.frame
                        if case .group = item.content {
                            for contentNode in self.contentNodes {
                                if contentNode.item?.message.stableId == item.message.stableId {
                                    subFrame = contentNode.frame.insetBy(dx: 0.0, dy: -4.0)
                                    break
                                }
                            }
                        }
                        item.controllerInteraction.openMessageContextMenu(item.message, false, self, subFrame, nil, nil)
                    }
            }
        }
    }
    
    override public func ownsGesture(_ gesture: TapLongTapOrDoubleTapGesture, at point: CGPoint) -> Bool {
        // A tap on a button under the bubble is the button's (the bubble's own recogniser fails there). Its long
        // press is the host's: the feed's button menu does nothing.
        if case .tap = gesture, let actionButtonsNode = self.actionButtonsNode, actionButtonsNode.hitTest(self.view.convert(point, to: actionButtonsNode.view), with: nil) != nil {
            return true
        }
        // A tap on a spoiler the text still conceals reveals it (the text's own recognizer): the host's tap stays out.
        if case .tap = gesture, self.contentNodes.contains(where: { $0.hasConcealedSpoiler(at: self.view.convert(point, to: $0.view)) }) {
            return true
        }
        guard let action = self.gestureRecognized(gesture: gesture, location: point, recognizer: nil) else {
            return false
        }
        if case .openContextMenu = action {
            return false
        }
        return true
    }

    override public func shouldAnimateHorizontalFrameTransition() -> Bool {
        return false
    }
    
    override public func animateFrameTransition(_ progress: CGFloat, _ currentValue: CGFloat) {
        super.animateFrameTransition(progress, currentValue)
    }
    
    @objc private func tapLongTapOrDoubleTapGesture(_ recognizer: TapLongTapOrDoubleTapGestureRecognizer) {
        switch recognizer.state {
        case .ended:
            if let (gesture, location) = recognizer.lastRecognizedGestureAndLocation, let item = self.item {
                if let action = self.gestureRecognized(gesture: gesture, location: location, recognizer: nil) {
                    if case .doubleTap = gesture {
                        self.mainContainerNode.cancelGesture()
                    }
                    switch action {
                    case let .action(f):
                        f.action()
                    case let .optionalAction(f):
                        f()
                    case let .openContextMenu(openContextMenu):
                        if canAddMessageReactions(message: EngineMessage(openContextMenu.tapMessage)) {
                            item.controllerInteraction.updateMessageReaction(openContextMenu.tapMessage, .default, false, nil)
                        } else {
                            item.controllerInteraction.openMessageContextMenu(openContextMenu.tapMessage, openContextMenu.selectAll, self, openContextMenu.subFrame, nil, nil)
                        }
                    }
                } else if case .tap = gesture {
                    item.controllerInteraction.clickThroughMessage(self.view, location)
                } else if case .doubleTap = gesture {
                    if canAddMessageReactions(message: EngineMessage(item.message)) {
                        item.controllerInteraction.updateMessageReaction(item.message, .default, false, nil)
                    }
                }
            }
        default:
            break
        }
    }
    
    private func gestureRecognized(gesture: TapLongTapOrDoubleTapGesture, location: CGPoint, recognizer: TapLongTapOrDoubleTapGestureRecognizer?) -> InternalBubbleTapAction? {
        var mediaMessage: Message?
        var forceOpen = false
        if let item = self.item {
            if case .group = item.content {
                var message: Message? = item.content.firstMessage
                loop: for contentNode in self.contentNodes {
                    if !(contentNode is ChatMessageTextBubbleContentNode) {
                        continue loop
                    }
                    let convertedNodeFrame = contentNode.view.convert(contentNode.bounds, to: self.view).insetBy(dx: 0.0, dy: -10.0)
                    if !convertedNodeFrame.contains(location) {
                        continue loop
                    }
                    if contentNode is ChatMessageEventLogPreviousMessageContentNode {
                    } else {
                        message = contentNode.item?.message
                    }
                }
                if let message {
                    for media in message.media {
                        if let file = media as? TelegramMediaFile, file.duration != nil {
                            mediaMessage = message
                        }
                    }
                }
            } else {
                for media in item.message.media {
                    if let file = media as? TelegramMediaFile, file.duration != nil {
                        mediaMessage = item.message
                    }
                }
            }
            if mediaMessage == nil {
                for attribute in item.message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute {
                        if let replyMessage = item.message.associatedMessages[attribute.messageId] {
                            for media in replyMessage.media {
                                if let file = media as? TelegramMediaFile, file.duration != nil {
                                    mediaMessage = replyMessage
                                    forceOpen = true
                                    break
                                }
                                if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, webEmbedType(content: content).supportsSeeking {
                                    mediaMessage = replyMessage
                                    forceOpen = true
                                    break
                                }
                            }
                        }
                    }
                }
            }
            if mediaMessage == nil {
                mediaMessage = item.message
            }
        }
        
        switch gesture {
            case .tap:
                if let nameNode = self.nameNode, nameNode.frame.contains(location) {
                    if let item = self.item {
                        for attribute in item.message.attributes {
                            if let attribute = attribute as? InlineBotMessageAttribute {
                                var botAddressName: String?
                                if let peerId = attribute.peerId, let botPeer = item.message.peers[peerId], let addressName = botPeer.addressName {
                                    botAddressName = addressName
                                } else {
                                    botAddressName = attribute.title
                                }
                                
                                if let peerId = attribute.peerId {
                                    if let botPeer = item.message.peers[peerId] as? TelegramUser, let inlinePlaceholder = botPeer.botInfo?.inlinePlaceholder, !inlinePlaceholder.isEmpty {
                                        return .optionalAction({
                                            if let botAddressName = botAddressName {
                                                item.controllerInteraction.updateInputState { textInputState in
                                                    return ChatTextInputState(inputText: NSAttributedString(string: "@" + botAddressName + " "))
                                                }
                                                item.controllerInteraction.updateInputMode { _ in
                                                    return .text
                                                }
                                            }
                                        })
                                    } else {
                                        return .optionalAction({
                                            if let peer = item.message.peers[peerId] {
                                                item.controllerInteraction.openPeer(EnginePeer(peer), .chat(textInputState: nil, subject: nil, peekData: nil), nil, .default)
                                            }
                                        })
                                    }
                                }
                            }
                        }
                    }
                } else if let replyInfoNode = self.replyInfoNode, self.item?.controllerInteraction.tapMessage == nil, replyInfoNode.frame.contains(location) {
                    if let item = self.item {
                        if item.controllerInteraction.summarizedMessageIds.contains(item.message.id) {
                            return .action(InternalBubbleTapAction.Action({ [weak self] in
                                guard let self else {
                                    return
                                }
                                self.toggleSummarization()
                            }))
                        }
                        
                        for attribute in item.message.attributes {
                            if let attribute = attribute as? ReplyMessageAttribute {
                                if let threadId = item.message.threadId, Int32(clamping: threadId) == attribute.messageId.id, let quotedReply = item.message.attributes.first(where: { $0 is QuotedReplyMessageAttribute }) as? QuotedReplyMessageAttribute {
                                    let _ = quotedReply
                                    
                                    return .action(InternalBubbleTapAction.Action({ [weak self, weak replyInfoNode] in
                                        guard let self, let item = self.item, let replyInfoNode else {
                                            return
                                        }
                                        if attribute.isQuote, !replyInfoNode.isQuoteExpanded {
                                            replyInfoNode.isQuoteExpanded = true
                                            item.controllerInteraction.requestMessageUpdate(item.message.id, false, nil)
                                            return
                                        }
                                        var progress: Promise<Bool>?
                                        if let replyInfoNode = self.replyInfoNode {
                                            progress = replyInfoNode.makeProgress()
                                        }
                                        item.controllerInteraction.navigateToMessage(item.message.id, attribute.messageId, NavigateToMessageParams(timestamp: nil, quote: attribute.isQuote ? attribute.quote.flatMap { quote in NavigateToMessageParams.Quote(string: quote.text, offset: quote.offset) } : nil, progress: progress))
                                    }, contextMenuOnLongPress: true))
                                }
                                
                                return .action(InternalBubbleTapAction.Action({ [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    var progress: Promise<Bool>?
                                    if let replyInfoNode = self.replyInfoNode {
                                        progress = replyInfoNode.makeProgress()
                                    }
                                    item.controllerInteraction.navigateToMessage(item.message.id, attribute.messageId, NavigateToMessageParams(timestamp: nil, quote: attribute.isQuote ? attribute.quote.flatMap { quote in NavigateToMessageParams.Quote(string: quote.text, offset: quote.offset) } : nil, subject: attribute.innerSubject, progress: progress))
                                }, contextMenuOnLongPress: true))
                            } else if let attribute = attribute as? ReplyStoryAttribute {
                                return .action(InternalBubbleTapAction.Action({
                                    item.controllerInteraction.navigateToStory(item.message, attribute.storyId)
                                }, contextMenuOnLongPress: true))
                            } else if let attribute = attribute as? QuotedReplyMessageAttribute {
                                return .action(InternalBubbleTapAction.Action({ [weak self, weak replyInfoNode] in
                                    guard let self, let item = self.item, let replyInfoNode else {
                                        return
                                    }
                                    if attribute.isQuote, !replyInfoNode.isQuoteExpanded {
                                        replyInfoNode.isQuoteExpanded = true
                                        item.controllerInteraction.requestMessageUpdate(item.message.id, false, nil)
                                        return
                                    }
                                    
                                    item.controllerInteraction.attemptedNavigationToPrivateQuote(attribute.peerId.flatMap { item.message.peers[$0] })
                                }, contextMenuOnLongPress: true))
                            }
                        }
                    }
                } else if let threadInfoNode = self.threadInfoNode, self.item?.controllerInteraction.tapMessage == nil, threadInfoNode.frame.contains(location) {
                    if let item = self.item {
                        for attribute in item.message.attributes {
                            if let attribute = attribute as? ReplyMessageAttribute, let threadId = attribute.threadMessageId {
                                return .optionalAction({
                                    item.controllerInteraction.navigateToThreadMessage(item.message.id.peerId, Int64(clamping: threadId.id), item.message.id)
                                })
                            }
                        }
                    }
                }
                if let forwardInfoNode = self.forwardInfoNode, forwardInfoNode.frame.contains(location) {
                    if let item = self.item, let forwardInfo = item.message.forwardInfo {
                        let performAction: () -> Void = { [weak forwardInfoNode] in
                            if let sourceMessageId = forwardInfo.sourceMessageId {
                                if let channel = forwardInfo.author as? TelegramChannel, channel.addressName == nil {
                                    if case let .broadcast(info) = channel.info, info.flags.contains(.hasDiscussionGroup) {
                                    } else if case .member = channel.participationStatus {
                                    } else if !item.message.id.peerId.isReplies {
                                        if let forwardInfoNode {
                                            item.controllerInteraction.displayMessageTooltip(item.message.id, item.presentationData.strings.Conversation_PrivateChannelTooltip, false, forwardInfoNode, nil)
                                        }
                                        return
                                    }
                                }
                                if let forwardInfoNode {
                                    item.controllerInteraction.feedForwardHeaderTapped?(item.message.id)
                                    item.controllerInteraction.navigateToMessage(item.message.id, sourceMessageId, NavigateToMessageParams(timestamp: nil, quote: nil, progress: forwardInfoNode.makeActivate()?()))
                                }
                            } else if let peer = forwardInfo.source ?? forwardInfo.author {
                                item.controllerInteraction.feedForwardHeaderTapped?(item.message.id)
                                item.controllerInteraction.openPeer(EnginePeer(peer), peer is TelegramUser ? .info(nil) : .chat(textInputState: nil, subject: nil, peekData: nil), nil, .default)
                            } else if let _ = forwardInfo.authorSignature {
                                if let forwardInfoNode {
                                    var subRect: CGRect?
                                    if let textNode = forwardInfoNode.nameNode {
                                        subRect = textNode.frame
                                    }
                                    item.controllerInteraction.displayMessageTooltip(item.message.id, item.presentationData.strings.Conversation_ForwardAuthorHiddenTooltip, false, forwardInfoNode, subRect)
                                }
                            }
                        }
                        
                        if forwardInfoNode.hasAction(at: self.view.convert(location, to: forwardInfoNode.view)) {
                            return .action(InternalBubbleTapAction.Action {})
                        } else {
                            return .optionalAction(performAction)
                        }
                    } else if let item = self.item, let story = item.message.media.first(where: { $0 is TelegramMediaStory }) as? TelegramMediaStory {
                        if let storyItem = item.message.associatedStories[story.storyId] {
                            if storyItem.data.isEmpty {
                                return .action(InternalBubbleTapAction.Action {
                                    item.controllerInteraction.navigateToStory(item.message, story.storyId)
                                })
                            } else {
                                if let peer = item.message.peers[story.storyId.peerId] {
                                    return .action(InternalBubbleTapAction.Action {
                                        item.controllerInteraction.openPeer(EnginePeer(peer), peer is TelegramUser ? .info(nil) : .chat(textInputState: nil, subject: nil, peekData: nil), nil, .default)
                                    })
                                }
                            }
                        }
                    }
                }
                loop: for contentNode in self.contentNodes {
                    let convertedLocation = self.view.convert(location, to: contentNode.view)

                    let tapAction = contentNode.tapActionAtPoint(convertedLocation, gesture: gesture, isEstimating: false)
                    var rects: [CGRect] = []
                    if let actionRects = tapAction.rects {
                        for rect in actionRects {
                            rects.append(rect.offsetBy(dx: contentNode.frame.minX, dy: contentNode.frame.minY))
                        }
                    }
                    
                    switch tapAction.content {
                    case .none:
                        if let item = self.item, self.backgroundNode.frame.contains(CGPoint(x: self.frame.width - location.x, y: location.y)), let tapMessage = self.item?.controllerInteraction.tapMessage {
                            return .action(InternalBubbleTapAction.Action {
                                tapMessage(item.message)
                            })
                        }
                    case .ignore:
                        // `contextMenuOnLongPress` is false for every `.ignore` that keeps the default
                        // `hasLongTapAction: true`, which stops the context gesture (:909); one that passes
                        // `hasLongTapAction: false` lets holding it open the message's menu.
                        if let item = self.item, self.backgroundNode.frame.contains(CGPoint(x: self.frame.width - location.x, y: location.y)), let tapMessage = self.item?.controllerInteraction.tapMessage {
                            return .action(InternalBubbleTapAction.Action({
                                tapMessage(item.message)
                            }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                        } else {
                            return .action(InternalBubbleTapAction.Action({
                            }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                        }
                    case let .custom(action):
                        return .action(InternalBubbleTapAction.Action({
                            action()
                        }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                    case let .tonAddress(address):
                        let message = contentNode.item?.message
                        return .action(InternalBubbleTapAction.Action({ [weak self] in
                            self?.openTonAddressContextMenu(address: address, message: message, rects: rects, progress: tapAction.activate?(), gesture: nil)
                        }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                    case let .url(url):
                        if case .longTap = gesture, !tapAction.hasLongTapAction, let item = self.item {
                            let tapMessage = item.content.firstMessage
                            var subFrame = self.backgroundNode.frame
                            if case .group = item.content {
                                for contentNode in self.contentNodes {
                                    if contentNode.item?.message.stableId == tapMessage.stableId {
                                        subFrame = contentNode.frame.insetBy(dx: 0.0, dy: -4.0)
                                        break
                                    }
                                }
                            }
                            return .openContextMenu(InternalBubbleTapAction.OpenContextMenu(tapMessage: tapMessage, selectAll: false, subFrame: subFrame, disableDefaultPressAnimation: true))
                        } else {
                            return .action(InternalBubbleTapAction.Action({ [weak self] in
                                guard let self, let item = self.item else {
                                    return
                                }
                                item.controllerInteraction.openUrl(ChatControllerInteraction.OpenUrl(url: url.url, concealed: url.concealed, message: item.content.firstMessage, allowInlineWebpageResolution: url.allowInlineWebpageResolution, progress: tapAction.activate?()))
                            }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                        }
                    case let .externalInstantPage(url, webpageId, anchor):
                        if case .longTap = gesture, !tapAction.hasLongTapAction, let item = self.item {
                            let tapMessage = item.content.firstMessage
                            var subFrame = self.backgroundNode.frame
                            if case .group = item.content {
                                for contentNode in self.contentNodes {
                                    if contentNode.item?.message.stableId == tapMessage.stableId {
                                        subFrame = contentNode.frame.insetBy(dx: 0.0, dy: -4.0)
                                        break
                                    }
                                }
                            }
                            return .openContextMenu(InternalBubbleTapAction.OpenContextMenu(tapMessage: tapMessage, selectAll: false, subFrame: subFrame, disableDefaultPressAnimation: true))
                        } else {
                            return .action(InternalBubbleTapAction.Action({ [weak self] in
                                guard let self, let item = self.item else {
                                    return
                                }
                                item.controllerInteraction.openExternalInstantPage(ChatControllerInteraction.OpenInstantPage(webpageId: webpageId, url: url.url, anchor: anchor, concealed: true, progress: tapAction.activate?()))
                            }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                        }
                    case let .phone(number):
                        return .action(InternalBubbleTapAction.Action({ [weak self] in
                            guard let self, let item = self.item, let contentNode = self.contextContentNodeForLink(number, rects: rects) else {
                                return
                            }
                                                        
                            item.controllerInteraction.longTap(.phone(number), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?()))
                        }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                    case let .peerMention(peerId, _, openProfile):
                        return .action(InternalBubbleTapAction.Action { [weak self] in
                            if let item = self?.item {
                                item.controllerInteraction.feedMentionTapped?(item.message.id)
                                let _ = (item.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                                |> deliverOnMainQueue).startStandalone(next: { peer in
                                    if let self = self, let item = self.item, let peer = peer {
                                        item.controllerInteraction.openPeer(peer, openProfile ? .info(nil) : .chat(textInputState: nil, subject: nil, peekData: nil), nil, .default)
                                    }
                                })
                            }
                        })
                    case let .textMention(name):
                        return .action(InternalBubbleTapAction.Action {
                            if let item = self.item {
                                item.controllerInteraction.feedMentionTapped?(item.message.id)
                            }
                            self.item?.controllerInteraction.openPeerMention(name, tapAction.activate?())
                        })
                    case let .botCommand(command):
                        if let item = self.item {
                            return .action(InternalBubbleTapAction.Action {
                                item.controllerInteraction.sendBotCommand(item.message.id, command)
                            })
                        }
                    case let .hashtag(peerName, hashtag):
                        return .action(InternalBubbleTapAction.Action {
                            self.item?.controllerInteraction.openHashtag(peerName, hashtag)
                        })
                    case .instantPage:
                        if let item = self.item {
                            return .optionalAction({
                                item.controllerInteraction.openInstantPage(item.message, item.associatedData)
                            })
                        }
                    case .wallpaper:
                        if let item = self.item {
                            return .action(InternalBubbleTapAction.Action {
                                item.controllerInteraction.openWallpaper(item.message)
                            })
                        }
                    case .theme:
                        if let item = self.item {
                            return .action(InternalBubbleTapAction.Action {
                                item.controllerInteraction.openTheme(item.message)
                            })
                        }
                    case let .call(peerId, isVideo):
                        return .optionalAction({
                            self.item?.controllerInteraction.callPeer(peerId, isVideo)
                        })
                    case let .conferenceCall(message):
                        return .optionalAction({
                            self.item?.controllerInteraction.openConferenceCall(message)
                        })
                    case .openMessage:
                        if let item = self.item {
                            if let type = self.backgroundNode.type, case .none = type {
                                return .optionalAction({
                                    let _ = item.controllerInteraction.openMessage(item.message, OpenMessageParams(mode: .default))
                                })
                            } else {
                                return .action(InternalBubbleTapAction.Action {
                                    let _ = item.controllerInteraction.openMessage(item.message, OpenMessageParams(mode: .default))
                                })
                            }
                        }
                    case let .timecode(timecode, _):
                        if let item = self.item, let mediaMessage = mediaMessage {
                            return .action(InternalBubbleTapAction.Action {
                                item.controllerInteraction.seekToTimecode(mediaMessage, timecode, forceOpen)
                            })
                        }
                    case let .bankCard(number):
                        if let item = self.item {
                            return .action(InternalBubbleTapAction.Action { [weak self] in
                                guard let self, let contentNode = self.contextContentNodeForLink(number, rects: rects) else {
                                    return
                                }
                                item.controllerInteraction.longTap(.bankCard(number), ChatControllerInteraction.LongTapParams(message: item.message, contentNode: contentNode, messageNode: self, progress: tapAction.activate?()))
                            })
                        }
                    case let .tooltip(text, node, rect):
                        if let item = self.item {
                            return .optionalAction({
                                let _ = item.controllerInteraction.displayMessageTooltip(item.message.id, text, false, node, rect)
                            })
                        }
                    case let .openPollResults(option):
                        if let item = self.item {
                            return .optionalAction({
                                item.controllerInteraction.openMessagePollResults(item.message.id, option)
                            })
                        }
                    case let .copy(text):
                        if let item = self.item {
                            return .optionalAction({
                                item.controllerInteraction.copyText(text)
                            })
                        }
                    case let .largeEmoji(emoji, fitz, file):
                        if let item = self.item {
                            return .optionalAction({
                                item.controllerInteraction.openLargeEmojiInfo(emoji, fitz, file)
                            })
                        }
                    case let .date(date, _):
                        if let item = self.item {
                            return .action(InternalBubbleTapAction.Action { [weak self] in
                                guard let self, let contentNode = self.contextContentNodeForLink(stringForFullDate(timestamp: date, strings: item.presentationData.strings, dateTimeFormat: item.presentationData.dateTimeFormat), rects: rects) else {
                                    return
                                }
                                item.controllerInteraction.longTap(.date(date), ChatControllerInteraction.LongTapParams(message: item.message, contentNode: contentNode, messageNode: self, progress: tapAction.activate?()))
                            })
                        }
                    case let .customEmoji(file):
                        if let item = self.item {
                            return .optionalAction({
                                item.controllerInteraction.displayEmojiPackTooltip(file, item.message)
                            })
                        }
                    }
                }
                if self.currentMessageEffect() != nil {
                    if self.backgroundNode.frame.contains(location) {
                        return .action(InternalBubbleTapAction.Action({ [weak self] in
                            guard let self else {
                                return
                            }
                            self.playMessageEffect(force: true)
                        }, contextMenuOnLongPress: true))
                    }
                }
                return nil
            case .longTap, .doubleTap, .secondaryTap:
                if let item = self.item, self.pressFrame().contains(location) {
                    if let threadInfoNode = self.threadInfoNode, self.item?.controllerInteraction.tapMessage == nil, threadInfoNode.frame.contains(location) {
                        return .action(InternalBubbleTapAction.Action {})
                    }
                    if let replyInfoNode = self.replyInfoNode, self.item?.controllerInteraction.tapMessage == nil, replyInfoNode.frame.contains(location) {
                        if self.selectionNode != nil, let attribute = item.message.attributes.first(where: { $0 is ReplyMessageAttribute }) as? ReplyMessageAttribute {
                            return .action(InternalBubbleTapAction.Action({ [weak self] in
                                guard let self else {
                                    return
                                }
                                var progress: Promise<Bool>?
                                if let replyInfoNode = self.replyInfoNode {
                                    progress = replyInfoNode.makeProgress()
                                }
                                item.controllerInteraction.navigateToMessage(item.message.id, attribute.messageId, NavigateToMessageParams(timestamp: nil, quote: attribute.isQuote ? attribute.quote.flatMap { quote in NavigateToMessageParams.Quote(string: quote.text, offset: quote.offset) } : nil, progress: progress))
                            }, contextMenuOnLongPress: true))
                        } else {
                            return .openContextMenu(InternalBubbleTapAction.OpenContextMenu(tapMessage: item.content.firstMessage, selectAll: false, subFrame: self.backgroundNode.frame, disableDefaultPressAnimation: true))
                        }
                    }
                    
                    var tapMessage: Message? = item.content.firstMessage
                    var selectAll = true
                    var hasFiles = false
                    var disableDefaultPressAnimation = false
                    loop: for contentNode in self.contentNodes {
                        let convertedLocation = self.view.convert(location, to: contentNode.view)
                        
                        if contentNode is ChatMessageFileBubbleContentNode {
                            hasFiles = true
                        }
                        
                        let convertedNodeFrame = contentNode.view.convert(contentNode.bounds, to: self.view)
                        if !convertedNodeFrame.contains(location) {
                            continue loop
                        } else if contentNode is ChatMessageMediaBubbleContentNode {
                            selectAll = false
                        } else if contentNode is ChatMessageFileBubbleContentNode {
                            selectAll = false
                        } else if contentNode is ChatMessageTextBubbleContentNode, hasFiles {
                            selectAll = false
                        }
                        if contentNode is ChatMessageEventLogPreviousMessageContentNode {
                        } else {
                            tapMessage = contentNode.item?.message
                        }
                        let tapAction = contentNode.tapActionAtPoint(convertedLocation, gesture: gesture, isEstimating: false)
                        var rects: [CGRect] = []
                        if let actionRects = tapAction.rects {
                            for rect in actionRects {
                                rects.append(rect.offsetBy(dx: contentNode.frame.minX, dy: contentNode.frame.minY))
                            }
                        }
                        
                        switch tapAction.content {
                        case .none, .ignore:
                            break
                        case let .tonAddress(address):
                            if tapAction.hasLongTapAction {
                                let message = contentNode.item?.message
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    self?.openTonAddressContextMenu(address: address, message: message, rects: rects, progress: tapAction.activate?(), gesture: gesture)
                                }, contextMenuOnLongPress: false))
                            }
                        case let .url(url):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    let cleanUrl = url.url.replacingOccurrences(of: "mailto:", with: "")
                                    guard let self, let contentNode = self.contextContentNodeForLink(cleanUrl, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.url(url.url), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case let .externalInstantPage(url, webpageId, anchor):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    guard let self, let item = self.item else {
                                        return
                                    }
                                    let cleanUrl = url.url.replacingOccurrences(of: "mailto:", with: "")
                                    guard let contentNode = self.contextContentNodeForLink(cleanUrl, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.url(url.url), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                            
                            if case .longTap = gesture, !tapAction.hasLongTapAction, let item = self.item {
                                let tapMessage = item.content.firstMessage
                                var subFrame = self.backgroundNode.frame
                                if case .group = item.content {
                                    for contentNode in self.contentNodes {
                                        if contentNode.item?.message.stableId == tapMessage.stableId {
                                            subFrame = contentNode.frame.insetBy(dx: 0.0, dy: -4.0)
                                            break
                                        }
                                    }
                                }
                                return .openContextMenu(InternalBubbleTapAction.OpenContextMenu(tapMessage: tapMessage, selectAll: false, subFrame: subFrame, disableDefaultPressAnimation: true))
                            } else {
                                return .action(InternalBubbleTapAction.Action({ [weak self] in
                                    guard let self, let item = self.item else {
                                        return
                                    }
                                    item.controllerInteraction.openExternalInstantPage(ChatControllerInteraction.OpenInstantPage(webpageId: webpageId, url: url.url, anchor: anchor, concealed: true, progress: tapAction.activate?()))
                                }, contextMenuOnLongPress: !tapAction.hasLongTapAction))
                            }
                        case let .phone(number):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    guard let self, let contentNode = self.contextContentNodeForLink(number, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.phone(number), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case let .peerMention(peerId, mention, _):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    guard let self, let contentNode = self.contextContentNodeForLink(mention, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.peerMention(peerId, mention), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case let .textMention(name):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    guard let self, let contentNode = self.contextContentNodeForLink(name, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.mention(name), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case let .botCommand(command):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    guard let self, let contentNode = self.contextContentNodeForLink(command, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.command(command), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case let .hashtag(peerName, hashtag):
                            var fullHashtag = hashtag
                            if let peerName {
                                fullHashtag += "@\(peerName)"
                            }
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    guard let self, let contentNode = self.contextContentNodeForLink(fullHashtag, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.hashtag(fullHashtag), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case .instantPage:
                            break
                        case .wallpaper:
                            break
                        case .theme:
                            break
                        case .call:
                            break
                        case .conferenceCall:
                            break
                        case .openMessage:
                            break
                        case let .timecode(timecode, text):
                            if let mediaMessage {
                                if tapAction.hasLongTapAction {
                                    return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                        guard let self, let contentNode = self.contextContentNodeForLink(text, rects: rects) else {
                                            return
                                        }
                                        item.controllerInteraction.longTap(.timecode(timecode, text), ChatControllerInteraction.LongTapParams(message: mediaMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                    }, contextMenuOnLongPress: false))
                                } else {
                                    disableDefaultPressAnimation = true
                                }
                            }
                        case let .bankCard(number):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    guard let self, let contentNode = self.contextContentNodeForLink(number, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.bankCard(number), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case .tooltip:
                            break
                        case .openPollResults:
                            break
                        case let .copy(text):
                            if contentNode is ChatMessageTrailingTagsBubbleContentNode {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { _ in
                                    item.controllerInteraction.copyText(text)
                                }, contextMenuOnLongPress: false))
                            }
                        case .largeEmoji:
                            break
                        case .customEmoji:
                            break
                        case let .date(date, _):
                            if tapAction.hasLongTapAction {
                                return .action(InternalBubbleTapAction.Action({}, actionWithLongTapRecognizer: { [weak self] gesture in
                                    let fullDate = stringForEntityFormattedDate(timestamp: date, format: .full(timeFormat: .short, dateFormat: .long, dayOfWeek: false), strings: item.presentationData.strings, dateTimeFormat: item.presentationData.dateTimeFormat)
                                    guard let self, let contentNode = self.contextContentNodeForLink(fullDate, rects: rects) else {
                                        return
                                    }
                                    item.controllerInteraction.longTap(.date(date), ChatControllerInteraction.LongTapParams(message: item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: tapAction.activate?(), gesture: gesture))
                                }, contextMenuOnLongPress: false))
                            } else {
                                disableDefaultPressAnimation = true
                            }
                        case .custom:
                            break
                        }
                    }
                    if let tapMessage = tapMessage {
                        var subFrame = self.backgroundNode.frame
                        if case .group = item.content {
                            for contentNode in self.contentNodes {
                                if contentNode.item?.message.stableId == tapMessage.stableId {
                                    subFrame = contentNode.frame.insetBy(dx: 0.0, dy: -4.0)
                                    break
                                }
                            }
                        }
                        return .openContextMenu(InternalBubbleTapAction.OpenContextMenu(tapMessage: tapMessage, selectAll: selectAll, subFrame: subFrame, disableDefaultPressAnimation: disableDefaultPressAnimation))
                    }
                }
            default:
                break
        }
        return nil
    }
    
    private func openTonAddressContextMenu(address: String, message: Message?, rects: [CGRect], progress: Promise<Bool>?, gesture: TapLongTapOrDoubleTapGestureRecognizer?) {
        guard let item = self.item, let contentNode = self.contextContentNodeForTonAddress(address, rects: rects) else {
            progress?.set(.single(false))
            return
        }
        let params = ChatControllerInteraction.LongTapParams(message: message ?? item.content.firstMessage, contentNode: contentNode, messageNode: self, progress: progress, gesture: gesture)
        item.controllerInteraction.longTap(.tonAddress(address), params)
    }

    private func contextContentNodeForTonAddress(_ address: String, rects: [CGRect]) -> ContextExtractedContentContainingNode? {
        guard let item = self.item, address.count == 48, self.bounds.width > 32.0 else {
            return nil
        }
        let groups = stride(from: 0, to: 48, by: 4).map { offset in
            String(address.dropFirst(offset).prefix(4))
        }
        let text = groups.prefix(6).joined(separator: " ") + "\n" + groups.suffix(6).joined(separator: " ")
        let incoming = item.content.effectivelyIncoming(item.context.account.peerId, associatedData: item.associatedData)
        let linkTextColor = incoming ? item.presentationData.theme.theme.chat.message.incoming.linkTextColor : item.presentationData.theme.theme.chat.message.outgoing.linkTextColor
        let secondaryTextColor = linkTextColor.withMultipliedAlpha(0.7)
        let textNode = ImmediateTextNode()
        textNode.maximumNumberOfLines = 2
        textNode.textAlignment = .left
        textNode.isAccessibilityElement = true
        textNode.accessibilityLabel = address

        let availableWidth = self.bounds.width - 32.0
        var fontSize = item.presentationData.fontSize.baseDisplaySize
        let measuredWidth = ceil((text as NSString).size(withAttributes: [.font: Font.monospace(fontSize)]).width)
        if measuredWidth > availableWidth - 2.0 {
            fontSize *= max(1.0, availableWidth - 2.0) / measuredWidth
        }
        while true {
            let attributedText = NSMutableAttributedString()
            let font = Font.monospace(fontSize)
            for (index, group) in groups.enumerated() {
                let row = index / 6
                let column = index % 6
                let separator = index == 0 ? "" : (column == 0 ? "\n" : " ")
                let color = (row + column).isMultiple(of: 2) ? linkTextColor : secondaryTextColor
                attributedText.append(NSAttributedString(string: separator + group, font: font, textColor: color))
            }
            textNode.attributedText = attributedText
            let layout = textNode.updateLayoutInfo(CGSize(width: availableWidth, height: 100.0))
            if !layout.truncated && layout.numberOfLines == 2 {
                break
            }
            guard fontSize > 1.0 else {
                return nil
            }
            fontSize = max(1.0, fontSize - 0.5)
        }
        return self.contextContentNodeForLink(textNode: textNode, rects: rects)
    }

    private func contextContentNodeForLink(_ link: String, rects: [CGRect]?) -> ContextExtractedContentContainingNode? {
        guard let item = self.item else {
            return nil
        }
        let incoming = item.content.effectivelyIncoming(item.context.account.peerId, associatedData: item.associatedData)
        let textNode = ImmediateTextNode()
        textNode.maximumNumberOfLines = 2
        textNode.attributedText = NSAttributedString(string: link, font: Font.regular(item.presentationData.fontSize.baseDisplaySize), textColor: incoming ? item.presentationData.theme.theme.chat.message.incoming.linkTextColor : item.presentationData.theme.theme.chat.message.outgoing.linkTextColor)
        return self.contextContentNodeForLink(textNode: textNode, rects: rects)
    }

    private func contextContentNodeForLink(textNode: ImmediateTextNode, rects: [CGRect]?) -> ContextExtractedContentContainingNode? {
        guard let item = self.item else {
            return nil
        }
        let containingNode = ContextExtractedContentContainingNode()
        let incoming = item.content.effectivelyIncoming(item.context.account.peerId, associatedData: item.associatedData)
        let textSize = textNode.updateLayout(CGSize(width: self.bounds.width - 32.0, height: 100.0))
        
        let backgroundNode = ASDisplayNode()
        backgroundNode.backgroundColor = (incoming ? item.presentationData.theme.theme.chat.message.incoming.bubble.withoutWallpaper.fill : item.presentationData.theme.theme.chat.message.outgoing.bubble.withoutWallpaper.fill).first ?? .black
        backgroundNode.clipsToBounds = true
        backgroundNode.cornerRadius = 10.0
        
        let insets = UIEdgeInsets(top: 5.0, left: 8.0, bottom: 5.0, right: 8.0)
        let backgroundSize = CGSize(width: textSize.width + insets.left + insets.right, height: textSize.height + insets.top + insets.bottom)
        backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: backgroundSize)
        textNode.frame = CGRect(origin: CGPoint(x: insets.left, y: insets.top), size: textSize)
        backgroundNode.addSubnode(textNode)
        
        var origin = CGPoint(x: self.backgroundNode.frame.minX + 3.0, y: 1.0)
        if let rect = rects?.first {
            origin = rect.origin
        }
        
        containingNode.frame = CGRect(origin: origin, size: CGSize(width: backgroundSize.width, height: backgroundSize.height + 20.0))
        containingNode.contentNode.frame = CGRect(origin: .zero, size: backgroundSize)
        containingNode.contentRect = CGRect(origin: .zero, size: backgroundSize)
        containingNode.contentNode.addSubnode(backgroundNode)
        
        containingNode.contentNode.alpha = 0.0
        
        self.addSubnode(containingNode)
        
        return containingNode
    }
    
    private func traceSelectionNodes(parent: ASDisplayNode, point: CGPoint) -> ASDisplayNode? {
        if let parent = parent as? FileMessageSelectionNode, parent.bounds.contains(point) {
            return parent
        } else if let parent = parent as? GridMessageSelectionNode, parent.bounds.contains(point) {
            return parent
        } else if let parentSubnodes = parent.subnodes {
            for subnode in parentSubnodes {
                if let result = traceSelectionNodes(parent: subnode, point: point.offsetBy(dx: -subnode.frame.minX + subnode.bounds.minX, dy: -subnode.frame.minY + subnode.bounds.minY)) {
                    return result
                }
            }
        }
        return nil
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !self.bounds.contains(point) {
            return nil
        }
        
        if self.mainContextSourceNode.isExtractedToContextPreview {
            if let result = super.hitTest(point, with: event) as? TextSelectionNodeView {
                return result
            }
            return nil
        }

        if let threadInfoNode = self.threadInfoNode, let result = threadInfoNode.hitTest(self.view.convert(point, to: threadInfoNode.view), with: event) {
            return result
        }
        
        if let nameButtonNode = self.nameButtonNode, nameButtonNode.frame.contains(point) {
            return nameButtonNode.view
        }
        
        if let credibilityButtonNode = self.credibilityButtonNode, credibilityButtonNode.frame.contains(point) {
            return credibilityButtonNode.view
        }
        
        if let boostButtonNode = self.boostButtonNode, boostButtonNode.frame.contains(point) {
            return boostButtonNode.view
        }
        
        if let summarizeButtonNode = self.summarizeButtonNode, summarizeButtonNode.frame.contains(point) {
            return summarizeButtonNode.view.hitTest(self.view.convert(point, to: summarizeButtonNode.view), with: event)
        }
        
        if let shareButtonNode = self.shareButtonNode, shareButtonNode.frame.contains(point) {
            return shareButtonNode.view.hitTest(self.view.convert(point, to: shareButtonNode.view), with: event)
        }
        
        if let selectionNode = self.selectionNode {
            if let result = self.traceSelectionNodes(parent: self, point: point.offsetBy(dx: -42.0, dy: 0.0)) {
                return result.view
            }
            
            var selectionNodeFrame = selectionNode.frame
            selectionNodeFrame.origin.x -= 42.0
            selectionNodeFrame.size.width += 42.0 * 2.0
            if selectionNodeFrame.contains(point) {
                return selectionNode.view
            } else {
                return nil
            }
        }
        
        if !self.backgroundNode.frame.contains(point) {
            if let actionButtonsNode = self.actionButtonsNode, let result = actionButtonsNode.hitTest(self.view.convert(point, to: actionButtonsNode.view), with: event) {
                return result
            }
        }
        
        if let mosaicStatusNode = self.mosaicStatusNode {
            if let result = mosaicStatusNode.hitTest(self.view.convert(point, to: mosaicStatusNode.view), with: event) {
                return result
            }
        }
        
        for contentNode in self.contentNodes {
            if let result = contentNode.hitTest(self.view.convert(point, to: contentNode.view), with: event) {
                return result
            }
        }
                
        return super.hitTest(point, with: event)
    }
    
    override public func transitionNode(id: MessageId, media: Media, adjustRect: Bool) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        for contentNode in self.contentNodes {
            if let result = contentNode.transitionNode(messageId: id, media: media, adjustRect: adjustRect) {
                if self.contentNodes.count == 1 && self.contentNodes.first is ChatMessageMediaBubbleContentNode && self.nameNode == nil && self.rankBadgeNode == nil && self.ephemeralBadgeTextNode == nil && self.forwardInfoNode == nil && self.replyInfoNode == nil {
                    return (result.0, result.1, { [weak self] in
                        guard let strongSelf = self, let resultView = result.2().0 else {
                            return (nil, nil)
                        }
                        if strongSelf.backgroundNode.supernode != nil, let backgroundView = strongSelf.backgroundNode.view.snapshotContentTree(unhide: true) {
                            let backgroundContainer = UIView()
                            
                            // Drawn, not copied: a copy of the backdrop's layers shows nothing of a bubble the wallpaper
                            // paints (`drawBackdrop`), so the media would land without its rim and the rim pop on when
                            // the bubble is shown again.
                            let backdropView = strongSelf.makeBackdropSnapshotView() ?? strongSelf.backgroundWallpaperNode.view.snapshotContentTree(unhide: true, keepPortals: true)
                            if let backdropView = backdropView {
                                let backdropFrame = strongSelf.backgroundWallpaperNode.layer.convert(strongSelf.backgroundWallpaperNode.bounds, to: strongSelf.backgroundNode.layer)
                                backdropView.frame = backdropFrame
                            }
                            
                            if let backdropView = backdropView {
                                backgroundContainer.addSubview(backdropView)
                            }
                            
                            backgroundContainer.addSubview(backgroundView)
                            
                            let backgroundFrame = strongSelf.backgroundNode.layer.convert(strongSelf.backgroundNode.bounds, to: result.0.layer)
                            backgroundView.frame = CGRect(origin: CGPoint(), size: backgroundFrame.size)
                            backgroundContainer.frame = backgroundFrame
                            let viewWithBackground = UIView()
                            viewWithBackground.addSubview(backgroundContainer)
                            viewWithBackground.frame = resultView.frame
                            resultView.frame = CGRect(origin: CGPoint(), size: resultView.frame.size)
                            viewWithBackground.addSubview(resultView)
                            return (viewWithBackground, backgroundContainer)
                        }
                        return (resultView, nil)
                    })
                }
                return result
            }
        }
        return nil
    }
    
    override public func updateHiddenMedia() {
        var hasHiddenMediaInfo = false
        var hasHiddenMosaicStatus = false
        var hasHiddenBackground = false
        if let item = self.item {
            for contentNode in self.contentNodes {
                if let contentItem = contentNode.item {
                    if contentNode.updateHiddenMedia(item.controllerInteraction.hiddenMedia[contentItem.message.id]) {
                        if self.contentNodes.count == 1 && self.contentNodes.first is ChatMessageMediaBubbleContentNode && self.nameNode == nil && self.rankBadgeNode == nil && self.ephemeralBadgeTextNode == nil && self.forwardInfoNode == nil && self.replyInfoNode == nil {
                            hasHiddenBackground = true
                        }
                        if let mosaicStatusNode = self.mosaicStatusNode, mosaicStatusNode.frame.intersects(contentNode.frame) {
                            hasHiddenMosaicStatus = true
                        }
                        if let mediaInfoNode = self.mediaInfoNode, mediaInfoNode.frame.intersects(contentNode.frame) {
                            hasHiddenMediaInfo = true
                        }
                    }
                }
            }
        }
        
        if let mosaicStatusNode = self.mosaicStatusNode {
            if mosaicStatusNode.alpha.isZero != hasHiddenMosaicStatus {
                if hasHiddenMosaicStatus {
                    mosaicStatusNode.alpha = 0.0
                } else {
                    mosaicStatusNode.alpha = 1.0
                    mosaicStatusNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
        }
        
        if let mediaInfoNode = self.mediaInfoNode {
            if mediaInfoNode.alpha.isZero != hasHiddenMediaInfo {
                if hasHiddenMediaInfo {
                    mediaInfoNode.alpha = 0.0
                } else {
                    mediaInfoNode.alpha = 1.0
                    mediaInfoNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
        }
        
        self.backgroundNode.isHidden = hasHiddenBackground
        self.backgroundWallpaperNode.isHidden = hasHiddenBackground
    }
    
    override public func updateAutomaticMediaDownloadSettings() {
        if let item = self.item {
            for contentNode in self.contentNodes {
                contentNode.updateAutomaticMediaDownloadSettings(item.controllerInteraction.automaticMediaDownloadSettings)
            }
        }
    }
    
    override public func playMediaWithSound() -> ((Double?) -> Void, Bool, Bool, Bool, ASDisplayNode?)? {
        for contentNode in self.contentNodes {
            if let playMediaWithSound = contentNode.playMediaWithSound() {
                return playMediaWithSound
            }
        }
        return nil
    }
    
    private func updateSelectionNodeLayout(_ selectionNode: ChatMessageSelectionNode, size: CGSize, leftInset: CGFloat) {
        if let item = self.item, !item.presentationData.chatBubbleCorners.bubbleMode {
            selectionNode.updateLayout(size: size, leftInset: leftInset, checkX: chatMessageBubblelessSelectionCheckX, checkCenterY: self.bubblelessSelectionCheckCenterY)
        } else {
            selectionNode.updateLayout(size: size, leftInset: leftInset)
        }
    }
    
    /// `setTextSelectionAvailable`: the content nodes keep their selection as in a context menu's extraction. The
    /// context source nodes are left alone (their mask modes stay the row's).
    private var isTextSelectionAvailable: Bool = false

    override public func setTextSelectionAvailable(_ value: Bool) {
        if self.isTextSelectionAvailable == value {
            return
        }
        self.isTextSelectionAvailable = value
        for contentNode in self.contentNodes {
            contentNode.updateIsExtractedToContextPreview(value || self.mainContextSourceNode.isExtractedToContextPreview)
        }
    }

    override public func updateSelectionState(animated: Bool) {
        guard let item = self.item else {
            return
        }
        
        let wasSelected = self.selectionNode?.selected
        let previousContentShift = self.subnodeTransform.m41
        
        var canHaveSelection = true
        switch item.content {
            case let .message(message, _, _, _, _):
                for media in message.media {
                    if let action = media as? TelegramMediaAction {
                        if case .phoneCall = action.action {
                        } else if case .conferenceCall = action.action {
                        } else {
                            canHaveSelection = false
                            break
                        }
                    } else if media is TelegramMediaExpiredContent {
                        canHaveSelection = false
                    }
                }
                if message.adAttribute != nil {
                    canHaveSelection = false
                }
            default:
                break
        }
        if case let .replyThread(replyThreadMessage) = item.chatLocation, replyThreadMessage.effectiveTopId == item.message.id {
            canHaveSelection = false
        }
        
        if let selectionState = item.controllerInteraction.selectionState, canHaveSelection {
            var selected = false
            let incoming = item.content.effectivelyIncoming(item.context.account.peerId, associatedData: item.associatedData)
            
            switch item.content {
                case let .message(message, _, _, _, _):
                    selected = selectionState.selectedIds.contains(message.id)
                case let .group(messages: messages):
                    var allSelected = !messages.isEmpty
                    for (message, _, _, _, _) in messages {
                        if !selectionState.selectedIds.contains(message.id) {
                            allSelected = false
                            break
                        }
                    }
                    selected = allSelected
            }
            
            let offset: CGFloat = chatMessageSelectionContentOffset(incoming: incoming, bubbleMode: item.presentationData.chatBubbleCorners.bubbleMode)
            
            if let selectionNode = self.selectionNode {
                selectionNode.updateSelected(selected, animated: animated)
                selectionNode.updateTheme(wallpaper: item.presentationData.theme.wallpaper, theme: item.presentationData.theme.theme, bubbleMode: item.presentationData.chatBubbleCorners.bubbleMode)
                let selectionFrame = CGRect(origin: CGPoint(x: -offset, y: 0.0), size: CGSize(width: self.contentSize.width, height: self.contentSize.height))
                
                selectionNode.frame = selectionFrame
                self.updateSelectionNodeLayout(selectionNode, size: selectionFrame.size, leftInset: self.safeInsets.left)
                self.subnodeTransform = CATransform3DMakeTranslation(offset, 0.0, 0.0);
            } else {
                let selectionNode = ChatMessageSelectionNode(wallpaper: item.presentationData.theme.wallpaper, theme: item.presentationData.theme.theme, bubbleMode: item.presentationData.chatBubbleCorners.bubbleMode, toggle: { [weak self] value in
                    if let strongSelf = self, let item = strongSelf.item {
                        switch item.content {
                        case let .message(message, _, _, _, _):
                            item.controllerInteraction.toggleMessagesSelection([message.id], value)
                        case let .group(messages):
                            item.controllerInteraction.toggleMessagesSelection(messages.map { $0.0.id }, value)
                        }
                    }
                })
                
                let selectionFrame = CGRect(origin: CGPoint(x: -offset, y: 0.0), size: CGSize(width: self.contentSize.width, height: self.contentSize.height))
                selectionNode.frame = selectionFrame
                self.updateSelectionNodeLayout(selectionNode, size: selectionFrame.size, leftInset: self.safeInsets.left)
                self.insertSubnode(selectionNode, belowSubnode: self.messageAccessibilityArea)
                self.selectionNode = selectionNode
                selectionNode.updateSelected(selected, animated: false)
                let previousSubnodeTransform = self.subnodeTransform
                self.subnodeTransform = CATransform3DMakeTranslation(offset, 0.0, 0.0);
                if animated {
                    selectionNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    self.layer.animate(from: NSValue(caTransform3D: previousSubnodeTransform), to: NSValue(caTransform3D: self.subnodeTransform), keyPath: "sublayerTransform", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: 0.2)
                    
                    if !incoming {
                        let position = selectionNode.layer.position
                        selectionNode.layer.animatePosition(from: CGPoint(x: position.x - 42.0, y: position.y), to: position, duration: 0.2, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
                    }
                }
            }
        } else {
            if let selectionNode = self.selectionNode {
                self.selectionNode = nil
                let previousSubnodeTransform = self.subnodeTransform
                self.subnodeTransform = CATransform3DIdentity
                if animated {
                    self.layer.animate(from: NSValue(caTransform3D: previousSubnodeTransform), to: NSValue(caTransform3D: self.subnodeTransform), keyPath: "sublayerTransform", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: 0.2, completion: { [weak selectionNode]_ in
                        selectionNode?.removeFromSupernode()
                    })
                    selectionNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
                    if CGFloat(0.0).isLessThanOrEqualTo(selectionNode.frame.origin.x) {
                        let position = selectionNode.layer.position
                        selectionNode.layer.animatePosition(from: position, to: CGPoint(x: position.x - 42.0, y: position.y), duration: 0.2, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, removeOnCompletion: false)
                    }
                } else {
                    selectionNode.removeFromSupernode()
                }
            }
        }
        
        // Without bubbles a selected row stands on a rounded band that joins its selected neighbours' (spec 5.8).
        if self.bubblelessRowBandInputs != nil || !item.presentationData.chatBubbleCorners.bubbleMode {
            self.updateBubblelessSelectionBand(isSelected: self.selectionNode?.selected ?? false, contentShift: self.subnodeTransform.m41, previousContentShift: previousContentShift, animated: animated)
        }
        
        let isSelected = self.selectionNode?.selected
        if wasSelected != isSelected {
            self.updateAccessibilityData(ChatMessageAccessibilityData(item: item, isSelected: isSelected))
        }
    }
    
    override public func updateSearchTextHighlightState() {
        for contentNode in self.contentNodes {
            contentNode.updateSearchTextHighlightState(text: self.item?.controllerInteraction.searchTextHighightState?.0, messages: self.item?.controllerInteraction.searchTextHighightState?.1)
        }
    }
    
    override public func updateHighlightedState(animated: Bool) {
        super.updateHighlightedState(animated: animated)
        
        guard let item = self.item, let _ = self.backgroundType else {
            return
        }
        
        var highlightedState: HighlightedState?
        var hasCustomHighlight = false
        
        for contentNode in self.contentNodes {
            if contentNode.updateHighlightedState(animated: animated) {
                hasCustomHighlight = true
            }
        }
        
        if let highlightedStateValue = item.controllerInteraction.highlightedState {
            for (message, _) in item.content {
                if highlightedStateValue.messageStableId == message.stableId {
                    highlightedState = HighlightedState(quote: highlightedStateValue.quote, subject: highlightedStateValue.subject)
                    break
                }
            }
        }
        
        // Without bubbles a message a reply or link leads to flashes a band in its author's colour instead of its bubble
        // (spec 5.8); not for a quote's, a task's or a poll option's own highlight.
        if self.bubblelessRowBandInputs != nil {
            let isOwnHighlight = hasCustomHighlight || highlightedState?.quote != nil || highlightedState?.subject != nil
            let bandColor: UIColor? = (highlightedState != nil && !isOwnHighlight) ? (self.authorNameColor ?? item.presentationData.theme.theme.list.itemAccentColor) : nil
            self.updateBubblelessHighlightBand(color: bandColor, contentShift: self.subnodeTransform.m41, animated: animated)
        }
        
        if self.highlightedState != highlightedState {
            self.highlightedState = highlightedState
            
            for contentNode in self.contentNodes {
                if let contentNode = contentNode as? ChatMessageQuoteSourceContentNode {
                    contentNode.updateQuoteTextHighlightState(text: nil, offset: nil, color: .clear, animated: true)
                } else if let contentNode = contentNode as? ChatMessageTodoBubbleContentNode {
                    contentNode.updateTaskHighlightState(id: nil, color: .clear, animated: true)
                } else if let contentNode = contentNode as? ChatMessagePollBubbleContentNode {
                    contentNode.updateOptionHighlightState(id: nil, color: .clear, animated: true)
                }
            }
            
            if let backgroundType = self.backgroundType {
                let graphics = PresentationResourcesChat.principalGraphics(theme: item.presentationData.theme.theme, wallpaper: item.presentationData.theme.wallpaper, bubbleCorners: item.presentationData.chatBubbleCorners)
                
                if self.highlightedState != nil, !hasCustomHighlight, !(self.backgroundNode.layer.mask is SimpleLayer) {
                    let backgroundHighlightNode: ChatMessageBackground
                    if let current = self.backgroundHighlightNode {
                        backgroundHighlightNode = current
                    } else {
                        backgroundHighlightNode = ChatMessageBackground()
                        self.mainContextSourceNode.contentNode.insertSubnode(backgroundHighlightNode, aboveSubnode: self.backgroundNode)
                        self.backgroundHighlightNode = backgroundHighlightNode
                        
                        let hasWallpaper = item.presentationData.theme.wallpaper.hasWallpaper
                        let incoming: PresentationThemeBubbleColorComponents = !hasWallpaper ? item.presentationData.theme.theme.chat.message.incoming.bubble.withoutWallpaper : item.presentationData.theme.theme.chat.message.incoming.bubble.withWallpaper
                        let outgoing: PresentationThemeBubbleColorComponents = !hasWallpaper ? item.presentationData.theme.theme.chat.message.outgoing.bubble.withoutWallpaper : item.presentationData.theme.theme.chat.message.outgoing.bubble.withWallpaper
                        
                        let highlightColor: UIColor
                        if item.message.effectivelyIncoming(item.context.account.peerId) {
                            if let authorNameColor = self.authorNameColor {
                                highlightColor = authorNameColor.withMultipliedAlpha(0.2)
                            } else {
                                highlightColor = incoming.highlightedFill
                            }
                        } else {
                            if let authorNameColor = self.authorNameColor {
                                highlightColor = authorNameColor.withMultipliedAlpha(0.2)
                            } else {
                                highlightColor = outgoing.highlightedFill
                            }
                        }
                        
                        backgroundHighlightNode.customHighlightColor = highlightColor
                        backgroundHighlightNode.setType(type: backgroundType, highlighted: true, graphics: graphics, maskMode: true, hasWallpaper: true, transition: .immediate, backgroundNode: nil)
                        
                        backgroundHighlightNode.frame = self.backgroundNode.frame
                        backgroundHighlightNode.updateLayout(size: backgroundHighlightNode.frame.size, transition: .immediate)
                        
                        if highlightedState?.quote != nil {
                            Queue.mainQueue().after(0.3, { [weak self] in
                                guard let self, let item = self.item, let backgroundHighlightNode = self.backgroundHighlightNode else {
                                    return
                                }
                                
                                if let highlightedState = self.highlightedState, let quote = highlightedState.quote {
                                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.4, curve: .spring)
                                    
                                    var quoteFrame: CGRect?
                                    for contentNode in self.contentNodes {
                                        if let quoteContentNode = contentNode as? ChatMessageQuoteSourceContentNode {
                                            quoteContentNode.updateQuoteTextHighlightState(text: quote.string, offset: quote.offset, color: highlightColor, animated: false)
                                            var sourceFrame = backgroundHighlightNode.view.convert(backgroundHighlightNode.bounds, to: contentNode.view)
                                            if item.message.effectivelyIncoming(item.context.account.peerId) {
                                                sourceFrame.origin.x += 6.0
                                                sourceFrame.size.width -= 6.0
                                            } else {
                                                sourceFrame.size.width -= 6.0
                                            }
                                            
                                            if let localFrame = quoteContentNode.animateQuoteTextHighlightIn(sourceFrame: sourceFrame, transition: transition) {
                                                if self.contentNodes[0] !== contentNode && self.contentNodes[0].supernode === contentNode.supernode {
                                                    contentNode.supernode?.insertSubnode(contentNode, belowSubnode: self.contentNodes[0])
                                                }
                                                
                                                quoteFrame = contentNode.view.convert(localFrame, to: backgroundHighlightNode.view.superview)
                                            }
                                            break
                                        }
                                    }
                                    
                                    if let quoteFrame {
                                        self.backgroundHighlightNode = nil
                                        
                                        backgroundHighlightNode.updateLayout(size: quoteFrame.size, transition: transition)
                                        transition.updateFrame(node: backgroundHighlightNode, frame: quoteFrame)
                                        backgroundHighlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, delay: 0.05, removeOnCompletion: false, completion: { [weak backgroundHighlightNode] _ in
                                            backgroundHighlightNode?.removeFromSupernode()
                                        })
                                    }
                                }
                            })
                        } else if let replySubject = highlightedState?.subject {
                            Queue.mainQueue().after(0.3, { [weak self] in
                                guard let self, let _ = self.item, let backgroundHighlightNode = self.backgroundHighlightNode else {
                                    return
                                }
                                let transition: ContainedViewLayoutTransition = .animated(duration: 0.4, curve: .spring)
                                
                                var itemFrame: CGRect?
                                
                                switch replySubject {
                                case let .todoItem(todoItemId):
                                    if let contentNode = self.contentNodes.first(where: { $0 is ChatMessageTodoBubbleContentNode }) as? ChatMessageTodoBubbleContentNode {
                                        contentNode.updateTaskHighlightState(id: todoItemId, color: highlightColor, animated: false)
                                        var sourceFrame = backgroundHighlightNode.view.convert(backgroundHighlightNode.bounds, to: contentNode.view)
                                        if item.message.effectivelyIncoming(item.context.account.peerId) {
                                            sourceFrame.origin.x += 6.0
                                            sourceFrame.size.width -= 6.0
                                        } else {
                                            sourceFrame.size.width -= 6.0
                                        }
                                        
                                        if let localFrame = contentNode.animateTaskItemHighlightIn(id: todoItemId, sourceFrame: sourceFrame, transition: transition) {
                                            itemFrame = contentNode.view.convert(localFrame, to: backgroundHighlightNode.view.superview).insetBy(dx: -3.0, dy: 0.0)
                                        }
                                    }
                                case let .pollOption(pollOption):
                                    if let contentNode = self.contentNodes.first(where: { $0 is ChatMessagePollBubbleContentNode }) as? ChatMessagePollBubbleContentNode {
                                        contentNode.updateOptionHighlightState(id: pollOption, color: highlightColor, animated: false)
                                        var sourceFrame = backgroundHighlightNode.view.convert(backgroundHighlightNode.bounds, to: contentNode.view)
                                        if item.message.effectivelyIncoming(item.context.account.peerId) {
                                            sourceFrame.origin.x += 6.0
                                            sourceFrame.size.width -= 6.0
                                        } else {
                                            sourceFrame.size.width -= 6.0
                                        }
                                        
                                        if let localFrame = contentNode.animateOptionItemHighlightIn(id: pollOption, sourceFrame: sourceFrame, transition: transition) {
                                            itemFrame = contentNode.view.convert(localFrame, to: backgroundHighlightNode.view.superview).insetBy(dx: -3.0, dy: 0.0)
                                        }
                                    }
                                }

                                if let itemFrame {
                                    self.backgroundHighlightNode = nil
                                    
                                    backgroundHighlightNode.updateLayout(size: itemFrame.size, transition: transition)
                                    transition.updateFrame(node: backgroundHighlightNode, frame: itemFrame)
                                    backgroundHighlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, delay: 0.05, removeOnCompletion: false, completion: { [weak backgroundHighlightNode] _ in
                                        backgroundHighlightNode?.removeFromSupernode()
                                    })
                                }
                            })
                        }
                    }
                } else {
                    if let backgroundHighlightNode = self.backgroundHighlightNode {
                        self.backgroundHighlightNode = nil
                        if animated {
                            backgroundHighlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak backgroundHighlightNode] _ in
                                backgroundHighlightNode?.removeFromSupernode()
                            })
                        } else {
                            backgroundHighlightNode.removeFromSupernode()
                        }
                    }
                }
            }
        }
    }
    
    @objc private func shareButtonPressed() {
        if let item = self.item {
            if item.message.adAttribute != nil {
                item.controllerInteraction.openNoAdsDemo()
            } else if case let .customChatContents(contents) = item.associatedData.subject, case .hashTagSearch = contents.kind {
                item.controllerInteraction.navigateToMessage(item.content.firstMessage.id, item.content.firstMessage.id, NavigateToMessageParams(timestamp: nil, quote: nil, forceNew: true))
            } else if case .pinnedMessages = item.associatedData.subject {
                item.controllerInteraction.navigateToMessageStandalone(item.content.firstMessage.id)
            } else if item.content.firstMessage.id.peerId.isRepliesOrSavedMessages(accountPeerId: item.context.account.peerId) {
                for attribute in item.content.firstMessage.attributes {
                    if let attribute = attribute as? SourceReferenceMessageAttribute {
                        item.controllerInteraction.navigateToMessage(item.content.firstMessage.id, attribute.messageId, NavigateToMessageParams(timestamp: nil, quote: nil))
                        break
                    }
                }
            } else if let channel = item.message.peers[item.message.id.peerId], channel.isMonoForum, case .peer = item.chatLocation {
                item.controllerInteraction.updateChatLocationThread(item.message.threadId, nil)
            } else {
                if !self.disablesComments {
                    if let channel = item.message.peers[item.message.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
                        for attribute in item.message.attributes {
                            if let _ = attribute as? ReplyThreadMessageAttribute {
                                item.controllerInteraction.openMessageReplies(item.message.id, true, false)
                                return
                            }
                        }
                    }
                }
                item.controllerInteraction.openMessageShareMenu(item.message.id)
            }
        }
    }
                                               
    private func openQuickShare(node: ASDisplayNode, gesture: ContextGesture) {
        if let item = self.item {
            item.controllerInteraction.displayQuickShare(item.message.id, node, gesture)
        }
    }
    
    @objc private func closeButtonPressed() {
        if let item = self.item {
            item.controllerInteraction.openNoAdsDemo()
        }
    }
    
    @objc private func nameButtonPressed() {
        if let item = self.item, let peer = item.message.author {
            let messageReference = MessageReference(item.message)
            if peer.id.isVerificationCodes, let forwardAuthor = item.content.firstMessage.forwardInfo?.author {
                if let channel = forwardAuthor as? TelegramChannel, case .broadcast = channel.info {
                    item.controllerInteraction.openPeer(EnginePeer(channel), .chat(textInputState: nil, subject: nil, peekData: nil), messageReference, .default)
                } else {
                    item.controllerInteraction.openPeer(EnginePeer(forwardAuthor), .info(nil), messageReference, .default)
                }
            } else if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
                item.controllerInteraction.openPeer(EnginePeer(peer), .chat(textInputState: nil, subject: nil, peekData: nil), messageReference, .default)
            } else {
                item.controllerInteraction.openPeer(EnginePeer(peer), .info(nil), messageReference, .groupParticipant(storyStats: nil, avatarHeaderNode: nil))
            }
        }
    }
    
    @objc private func credibilityButtonPressed() {
        if let item = self.item, let credibilityIconView = self.credibilityIconView, let iconContent = self.credibilityIconContent, let peer = item.message.author {
            if case let .starGift(_, _, _, slug, _, _, _, _, _) = peer.emojiStatus?.content {
                item.controllerInteraction.openUniqueGift(slug)
            } else {
                var emojiFileId: Int64?
                switch iconContent {
                case let .animation(content, _, _, _, _):
                    emojiFileId = content.fileId.id
                case .premium:
                    break
                default:
                    return
                }
                item.controllerInteraction.openPremiumStatusInfo(peer.id, credibilityIconView, emojiFileId, peer.nameColor ?? .preset(.blue))
            }
        }
    }
    
    @objc private func boostButtonPressed() {
        guard let item = self.item, let peer = item.message.author else {
            return
        }
        
        var boostCount: Int = 0
        for attribute in item.message.attributes {
            if let attribute = attribute as? BoostCountMessageAttribute {
                boostCount = attribute.count
            }
        }
        
        item.controllerInteraction.openGroupBoostInfo(peer.id, boostCount)
    }
    @objc private func rankButtonPressed() {
        guard let item = self.item, let peer = item.message.author, let authorRank = self.authorRank else {
            return
        }
        var rank: String = ""
        var role: ChatRankInfoScreenRole = .member
        switch authorRank {
        case let .creator(rankValue):
            role = .creator
            rank = rankValue ?? ""
        case let .admin(rankValue):
            role = .admin
            rank = rankValue ?? ""
        case let .member(rankValue):
            role = .member
            rank = rankValue ?? ""
        }
        item.controllerInteraction.openRankInfo(EnginePeer(peer), role, rank)
    }
    
    private var playedSwipeToReplyHaptic = false
    /// A secondary click at `point`: the bubble's own recognizer's, or one a content node took itself
    /// (`ChatMessageBubbleContentNode.secondaryTap`).
    private func secondaryTapped(at point: CGPoint, recognizer: TapLongTapOrDoubleTapGestureRecognizer?) {
        guard let item = self.item else {
            return
        }
        if let action = self.gestureRecognized(gesture: .secondaryTap, location: point, recognizer: recognizer) {
            switch action {
            case .action, .optionalAction:
                break
            case let .openContextMenu(openContextMenu):
                item.controllerInteraction.openMessageContextMenu(openContextMenu.tapMessage, openContextMenu.selectAll, self, openContextMenu.subFrame, nil, point)
            }
        }
    }

    @objc private func swipeToReplyGesture(_ recognizer: ChatSwipeToReplyRecognizer) {
        var offset: CGFloat = 0.0
        var leftOffset: CGFloat = 0.0
        var swipeOffset: CGFloat = 45.0
        if let item = self.item, item.content.effectivelyIncoming(item.context.account.peerId, associatedData: item.associatedData) {
            // Without bubbles incoming content runs to the right margin, so the reply icon trails the margin instead of
            // overlapping the content.
            offset = item.bubbleStyle == .bubble ? -24.0 : chatMessageBubblelessReplySwipeOffset
            leftOffset = -10.0
        } else {
            offset = 10.0
            leftOffset = -10.0
            swipeOffset = 60.0
        }
        
        switch recognizer.state {
            case .began:
                self.playedSwipeToReplyHaptic = false
                self.currentSwipeToReplyTranslation = 0.0
                if self.swipeToReplyFeedback == nil {
                    self.swipeToReplyFeedback = HapticFeedback()
                    self.swipeToReplyFeedback?.prepareImpact()
                }
                self.item?.controllerInteraction.cancelInteractiveKeyboardGestures()
                // The swipe takes the touch from the long press, as a scroll does (`willBeginDragging` cancels the
                // rows' context gestures): the reply beginning does not fail the context gesture, which otherwise opens
                // the menu mid-swipe wherever it is armed (measured on the CoreList chat, 2026-10-22: the menu
                // opened 0.23 s into a swipe on a widget).
                self.mainContainerNode.cancelGesture()
            case .changed:
                var translation = recognizer.translation(in: self.view)
                func rubberBandingOffset(offset: CGFloat, bandingStart: CGFloat) -> CGFloat {
                    let bandedOffset = offset - bandingStart
                    if offset < bandingStart {
                        return offset
                    }
                    let range: CGFloat = 100.0
                    let coefficient: CGFloat = 0.4
                    return bandingStart + (1.0 - (1.0 / ((bandedOffset * coefficient / range) + 1.0))) * range
                }
            
                if translation.x < 0.0 {
                    translation.x = max(-180.0, min(0.0, -rubberBandingOffset(offset: abs(translation.x), bandingStart: swipeOffset)))
                } else {
                    if recognizer.allowBothDirections {
                        translation.x = -max(-180.0, min(0.0, -rubberBandingOffset(offset: abs(translation.x), bandingStart: swipeOffset)))
                    } else {
                        translation.x = 0.0
                    }
                }
            
                if let item = self.item, self.swipeToReplyNode == nil {
                    let swipeToReplyNode = ChatMessageSwipeToReplyNode(fillColor: selectDateFillStaticColor(theme: item.presentationData.theme.theme, wallpaper: item.presentationData.theme.wallpaper), enableBlur: item.controllerInteraction.enableFullTranslucency && dateFillNeedsBlur(theme: item.presentationData.theme.theme, wallpaper: item.presentationData.theme.wallpaper), foregroundColor: bubbleVariableColor(variableColor: item.presentationData.theme.theme.chat.message.shareButtonForegroundColor, wallpaper: item.presentationData.theme.wallpaper), backgroundNode: item.controllerInteraction.presentationContext.backgroundNode, action: ChatMessageSwipeToReplyNode.Action(self.currentSwipeAction))
                    self.swipeToReplyNode = swipeToReplyNode
                    self.insertSubnode(swipeToReplyNode, at: 0)
                }
            
                self.currentSwipeToReplyTranslation = translation.x
                var bounds = self.bounds
                bounds.origin.x = -translation.x
                self.bounds = bounds
                var shadowBounds = self.shadowNode.bounds
                shadowBounds.origin.x = -translation.x
                self.shadowNode.bounds = shadowBounds

                self.updateAttachedAvatarNodeOffset(offset: translation.x, transition: .immediate)
            
                if let swipeToReplyNode = self.swipeToReplyNode {
                    if translation.x < 0.0 {
                        swipeToReplyNode.bounds = CGRect(origin: .zero, size: CGSize(width: 33.0, height: 33.0))
                        swipeToReplyNode.position = CGPoint(x: bounds.size.width + offset + 33.0 * 0.5, y: self.contentLayoutInsets.top + (self.contentSize.height - self.contentLayoutInsets.top - self.contentLayoutInsets.bottom) / 2.0)
                    } else {
                        swipeToReplyNode.bounds = CGRect(origin: .zero, size: CGSize(width: 33.0, height: 33.0))
                        swipeToReplyNode.position = CGPoint(x: leftOffset - 33.0 * 0.5, y: self.contentLayoutInsets.top + (self.contentSize.height - self.contentLayoutInsets.top - self.contentLayoutInsets.bottom) / 2.0)
                    }

                    if let (rect, containerSize) = self.absoluteRect {
                        let mappedRect = CGRect(origin: CGPoint(x: rect.minX + swipeToReplyNode.frame.minX, y: rect.minY + swipeToReplyNode.frame.minY), size: swipeToReplyNode.frame.size)
                        swipeToReplyNode.updateAbsoluteRect(mappedRect, within: containerSize)
                    }
                    
                    let progress = abs(translation.x) / swipeOffset
                    swipeToReplyNode.updateProgress(progress)
                    
                    if progress > 1.0 - .ulpOfOne && !self.playedSwipeToReplyHaptic {
                        self.playedSwipeToReplyHaptic = true
                        self.swipeToReplyFeedback?.impact(.heavy)
                    }
                }
            case .cancelled, .ended:
                self.swipeToReplyFeedback = nil
                
                let translation = recognizer.translation(in: self.view)
                let gestureRecognized: Bool
                if recognizer.allowBothDirections {
                    gestureRecognized = abs(translation.x) > swipeOffset
                } else {
                    gestureRecognized = translation.x < -swipeOffset
                }
                if case .ended = recognizer.state, gestureRecognized {
                    if let item = self.item {
                        if let currentSwipeAction = currentSwipeAction {
                            switch currentSwipeAction {
                            case .none:
                                break
                            case .reply:
                                item.controllerInteraction.setupReply(item.message.id)
                            }
                        }
                    }
                }
                var bounds = self.bounds
                let previousBounds = bounds
                bounds.origin.x = 0.0
                self.bounds = bounds
                var shadowBounds = self.shadowNode.bounds
                let previousShadowBounds = shadowBounds
                shadowBounds.origin.x = 0.0
                self.shadowNode.bounds = shadowBounds
                self.layer.animateBounds(from: previousBounds, to: bounds, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)

                self.updateAttachedAvatarNodeOffset(offset: 0.0, transition: .animated(duration: 0.3, curve: .spring))

                self.shadowNode.layer.animateBounds(from: previousShadowBounds, to: shadowBounds, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                if let swipeToReplyNode = self.swipeToReplyNode {
                    self.swipeToReplyNode = nil
                    swipeToReplyNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak swipeToReplyNode] _ in
                        swipeToReplyNode?.removeFromSupernode()
                    })
                    swipeToReplyNode.layer.animateScale(from: 1.0, to: 0.2, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
                }
            default:
                break
        }
    }
    
    private var absoluteRect: (CGRect, CGSize)?
    
    override public func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize) {
        self.absoluteRect = (rect, containerSize)
        guard !self.mainContextSourceNode.isExtractedToContextPreview else {
            return
        }
        var rect = rect
        rect.origin.y = containerSize.height - rect.maxY + self.insets.top
        self.updateAbsoluteRectInternal(rect, within: containerSize)
    }

    /// Cuts a full-width band out of the bubble background wherever a content node reports content
    /// it cannot render, so the "please update" pill sits in a gap rather than on top of the
    /// bubble.
    ///
    /// Resolved ONCE here and handed to both surfaces. Exactly one of them draws at a time — the
    /// image-backed background for plain themes, the wallpaper backdrop for patterned and gradient
    /// ones — but a `setTearZones` that re-resolved per surface would be a second spelling of the
    /// policy, free to drift.
    /// Without bubbles there is no bubble to tear around content this build cannot show (`updateBackgroundTear`), so the
    /// chat itself tears: a strip across the whole width, outlined along torn edges above and below it. `zones` are the
    /// content's areas, which keep room for the edges, in the main container's coordinates.
    private func updateBubblelessTear(zones: [CGRect], width: CGFloat, theme: PresentationTheme) {
        if zones.isEmpty {
            if let tearLayer = self.bubblelessTearLayer {
                self.bubblelessTearLayer = nil
                self.bubblelessTearPathKey = nil
                tearLayer.removeFromSuperlayer()
            }
            return
        }
        let tearLayer: SimpleShapeLayer
        if let current = self.bubblelessTearLayer {
            tearLayer = current
        } else {
            tearLayer = SimpleShapeLayer()
            tearLayer.fillColor = nil
            tearLayer.lineWidth = 1.0
            tearLayer.lineJoin = .round
            tearLayer.lineCap = .round
            self.bubblelessTearLayer = tearLayer
            self.mainContainerNode.layer.insertSublayer(tearLayer, at: 0)
        }
        let stroke = theme.chat.message.incoming.bubble.withoutWallpaper.stroke
        tearLayer.strokeColor = (stroke.alpha > 0.01 ? stroke : theme.list.itemPlainSeparatorColor).cgColor
        tearLayer.frame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: self.mainContainerNode.bounds.height))
        
        // The torn edges are long paths, traced again only when they move.
        if let pathKey = self.bubblelessTearPathKey, pathKey.zones == zones, pathKey.width == width {
            return
        }
        self.bubblelessTearPathKey = (zones, width)
        
        // Past the screen's edges on both sides, so that the strip still spans them while the message is moved aside
        // (selection, swipe to reply).
        let overhang: CGFloat = 80.0
        let path = CGMutablePath()
        let contours = ChatMessageBubblelessTearContours.shared
        for zone in zones {
            appendChatMessageBubblelessTearEdge(contours.paperAbove, to: path, y: zone.minY, fallbackY: chatMessageBubblelessUnsupportedTearDepth * 0.5, from: -overhang, to: width + overhang)
            appendChatMessageBubblelessTearEdge(contours.paperBelow, to: path, y: zone.maxY - chatMessageBubblelessUnsupportedTearDepth, fallbackY: chatMessageBubblelessUnsupportedTearDepth * 0.5, from: -overhang, to: width + overhang)
        }
        tearLayer.path = path
    }

    private func updateBackgroundTear(_ zones: [CGRect], backgroundFrame: CGRect, animation: ListViewItemUpdateAnimation) {
        let resolved = resolveBubbleTearBands(
            zones.map { $0.offsetBy(dx: -backgroundFrame.minX, dy: -backgroundFrame.minY) },
            backgroundSize: backgroundFrame.size
        )
        self.backgroundNode.setTearBands(resolved, animation: animation)
        self.backgroundWallpaperNode.setTearBands(resolved, animation: animation)
    }

    private func updateAbsoluteRectInternal(_ rect: CGRect, within containerSize: CGSize) {
        for contentNode in self.contentNodes {
            contentNode.updateAbsoluteRect(CGRect(origin: CGPoint(x: rect.minX + contentNode.frame.minX, y: rect.minY + contentNode.frame.minY), size: rect.size), within: containerSize)
        }
        
        for container in self.contentContainers {
            var containerFrame = self.mainContainerNode.frame
            containerFrame.origin.x += rect.minX
            containerFrame.origin.y += rect.minY
            container.updateAbsoluteRect(containerFrame, within: containerSize)
        }
        
        if let summarizeButtonNode = self.summarizeButtonNode {
            var summarizeButtonNodeFrame = summarizeButtonNode.frame
            summarizeButtonNodeFrame.origin.x += rect.minX
            summarizeButtonNodeFrame.origin.y += rect.minY
            
            summarizeButtonNode.updateAbsoluteRect(summarizeButtonNodeFrame, within: containerSize)
        }
        
        if let shareButtonNode = self.shareButtonNode {
            var shareButtonNodeFrame = shareButtonNode.frame
            shareButtonNodeFrame.origin.x += rect.minX
            shareButtonNodeFrame.origin.y += rect.minY
            
            shareButtonNode.updateAbsoluteRect(shareButtonNodeFrame, within: containerSize)
        }
        
        if let actionButtonsNode = self.actionButtonsNode {
            var actionButtonsNodeFrame = actionButtonsNode.frame
            actionButtonsNodeFrame.origin.x += rect.minX
            actionButtonsNodeFrame.origin.y += rect.minY
            
            actionButtonsNode.updateAbsoluteRect(actionButtonsNodeFrame, within: containerSize)
        }
        
        if let reactionButtonsNode = self.reactionButtonsNode {
            var reactionButtonsNodeFrame = reactionButtonsNode.frame
            reactionButtonsNodeFrame.origin.x += rect.minX
            reactionButtonsNodeFrame.origin.y += rect.minY
            
            reactionButtonsNode.update(rect: rect, within: containerSize, transition: .immediate)
        }
    }
    
    private func mosaicContentNode(at location: CGPoint, message: Message) -> ChatMessageMediaBubbleContentNode? {
        guard let item = self.item, case .group = item.content else {
            return nil
        }
        var mediaNodeCount = 0
        var result: ChatMessageMediaBubbleContentNode?
        for contentNode in self.contentNodes {
            guard let mediaNode = contentNode as? ChatMessageMediaBubbleContentNode, mediaNode.supernode === self.clippingNode else {
                continue
            }
            mediaNodeCount += 1
            if mediaNode.item?.message.stableId == message.stableId, self.view.convert(mediaNode.bounds, from: mediaNode.view).contains(location) {
                result = mediaNode
            }
        }
        return mediaNodeCount > 1 ? result : nil
    }
    
    /// The fill your own message comes out on for its menu and its shape, nil where its bubble stands out from the dimmed
    /// chat by itself (bubble mode off).
    private func bubblelessContextLiftShape(item: ChatMessageItem, backgroundFrame: CGRect) -> (color: UIColor, frame: CGRect, radii: ChatMessageBubblelessCornerRadii)? {
        guard !item.presentationData.chatBubbleCorners.bubbleMode, let backgroundType = self.backgroundType, case let .outgoing(mergeType) = backgroundType else {
            return nil
        }
        let theme = item.presentationData.theme.theme
        let fill = theme.chat.message.outgoing.bubble.withoutWallpaper.fill
        guard let color = chatMessageBubblelessContextLiftColor(bubbleIsGray: fill[fill.count / 2].hsb.s <= 0.06, dark: theme.overallDarkAppearance, pageColor: bubblelessPageColor(theme)) else {
            return nil
        }
        let merge: ChatMessageBubblelessBubbleMerge
        switch mergeType {
        case .None, .Extracted:
            merge = .none
        case .Both:
            merge = .both
        case .Bottom:
            merge = .bottom
        case .Side:
            merge = .side
        case let .Top(side):
            merge = .top(side: side)
        }
        let corners = item.presentationData.chatBubbleCorners
        let shape = chatMessageBubblelessOutgoingBubbleShape(backgroundFrame: backgroundFrame, merge: merge, mainRadius: corners.mainRadius, smallRadius: corners.mergeBubbleCorners ? corners.auxiliaryRadius : corners.mainRadius)
        return (color, shape.frame, shape.radii)
    }
    
    private func updateBubblelessContextLift(isExtracted: Bool, item: ChatMessageItem, transition: ContainedViewLayoutTransition) {
        if isExtracted, let shape = self.bubblelessContextLiftShape(item: item, backgroundFrame: self.backgroundNode.frame) {
            let liftView: ChatMessageBubblelessPaneView
            if let current = self.bubblelessContextLiftView {
                liftView = current
            } else {
                liftView = ChatMessageBubblelessPaneView()
                liftView.isUserInteractionEnabled = false
                liftView.alpha = 0.0
                self.bubblelessContextLiftView = liftView
                // Over the bubble, under the message's content.
                self.mainContextSourceNode.contentNode.view.insertSubview(liftView, aboveSubview: self.backgroundNode.view)
            }
            liftView.frame = shape.frame
            liftView.update(size: shape.frame.size, radii: shape.radii, color: shape.color, transition: .immediate)
            transition.updateAlpha(layer: liftView.layer, alpha: 1.0)
        } else if let liftView = self.bubblelessContextLiftView {
            self.bubblelessContextLiftView = nil
            transition.updateAlpha(layer: liftView.layer, alpha: 0.0, completion: { [weak liftView] _ in
                liftView?.removeFromSuperview()
            })
        }
    }
    
    /// Keeps the fill a message came out on with it while its layout changes in the menu.
    private func updateBubblelessContextLiftLayout(backgroundFrame: CGRect, item: ChatMessageItem, animation: ListViewItemUpdateAnimation) {
        guard let liftView = self.bubblelessContextLiftView, let shape = self.bubblelessContextLiftShape(item: item, backgroundFrame: backgroundFrame) else {
            return
        }
        animation.animator.updateFrame(layer: liftView.layer, frame: shape.frame, completion: nil)
        liftView.update(size: shape.frame.size, radii: shape.radii, color: shape.color, transition: ComponentTransition(animation.transition))
    }
    
    private func updateBubblelessLiftCard(isExtracted: Bool, item: ChatMessageItem, transition: ContainedViewLayoutTransition) {
        if isExtracted, let bubblelessLift = self.bubblelessLift {
            if bubblelessLift.hasCard {
                let cardNode: ASDisplayNode
                if let current = self.bubblelessLiftCardNode {
                    cardNode = current
                } else {
                    cardNode = ASDisplayNode()
                    cardNode.isLayerBacked = true
                    cardNode.alpha = 0.0
                    self.mainContextSourceNode.contentNode.insertSubnode(cardNode, at: 0)
                    self.bubblelessLiftCardNode = cardNode
                }
                let theme = item.presentationData.theme.theme
                cardNode.backgroundColor = chatMessageBubblelessLiftColor(dark: theme.overallDarkAppearance, pageColor: bubblelessPageColor(theme))
                cardNode.frame = bubblelessLift.rect
                cardNode.cornerRadius = chatMessageBubblelessLiftCornerRadius(mainRadius: item.presentationData.chatBubbleCorners.mainRadius, height: bubblelessLift.rect.height)
                transition.updateAlpha(node: cardNode, alpha: 1.0)
            }
            if self.bubblelessLiftHidesHeader && self.bubblelessLiftHiddenHeader == nil {
                let headerNodes = [self.nameNode, self.bubblelessHeaderDateNode, self.bubblelessHeaderViewsIconNode, self.bubblelessHeaderViewsNode].compactMap { $0 }
                // The header's badges and icons keep alphas of their own, so they are hidden rather than faded.
                let badgeNodes: [ASDisplayNode?] = [self.nameAvatarNode, self.rankBackgroundNode, self.rankBadgeNode, self.ephemeralBadgeBackgroundNode, self.ephemeralBadgeTextNode, self.boostBadgeNode]
                let badgeViews: [UIView?] = [self.nameNavigateButton, self.credibilityIconView, self.verificationIconView, self.ephemeralBadgeIconNode, self.boostIconNode]
                let headerBadgeLayers = badgeNodes.compactMap { $0?.layer } + badgeViews.compactMap { $0?.layer }
                for headerNode in headerNodes {
                    transition.updateAlpha(node: headerNode, alpha: 0.0)
                }
                for layer in headerBadgeLayers {
                    layer.isHidden = true
                }
                self.bubblelessLiftHiddenHeader = (headerNodes, headerBadgeLayers)
            }
        } else {
            if let cardNode = self.bubblelessLiftCardNode {
                self.bubblelessLiftCardNode = nil
                transition.updateAlpha(node: cardNode, alpha: 0.0, completion: { [weak cardNode] _ in
                    cardNode?.removeFromSupernode()
                })
            }
            if let (headerNodes, headerBadgeLayers) = self.bubblelessLiftHiddenHeader {
                self.bubblelessLiftHiddenHeader = nil
                for headerNode in headerNodes {
                    transition.updateAlpha(node: headerNode, alpha: 1.0)
                }
                for layer in headerBadgeLayers {
                    layer.isHidden = false
                }
            }
        }
    }
    
    /// Where a long press, double tap or secondary click acts on the message: its bubble, or without bubbles anywhere across
    /// an incoming row, the avatar column included and the date header above it left out (spec 5.8).
    private func pressFrame() -> CGRect {
        if let item = self.item, item.bubbleStyle.isBubbleless {
            return CGRect(origin: CGPoint(), size: self.mainContainerNode.bounds.size)
        }
        return self.backgroundNode.frame
    }
    
    private func updateMainContainerActivationTarget(mosaicNode: ChatMessageMediaBubbleContentNode?) {
        self.activationProgressMosaicNode = mosaicNode
        if let mosaicNode {
            self.mainContainerNode.targetNodeForActivationProgress = mosaicNode
            self.mainContainerNode.targetNodeForActivationProgressContentRect = nil
            self.mainContainerNode.activationProgressScaleInset = 7.5
        } else {
            self.mainContainerNode.targetNodeForActivationProgress = self.mainContextSourceNode.contentNode
            self.mainContainerNode.targetNodeForActivationProgressContentRect = self.mainContextSourceNode.contentRect
            self.mainContainerNode.activationProgressScaleInset = 15.0
        }
    }
    
    override public func getMessageContextSourceNode(stableId: UInt32?) -> ContextExtractedContentContainingNode? {
        if self.contentContainers.count > 1 {
            return self.contentContainers.first(where: { $0.contentMessageStableId == stableId })?.sourceNode ?? self.mainContextSourceNode
        } else {
            return self.mainContextSourceNode
        }
    }
    
    override public func addAccessoryItemNode(_ accessoryItemNode: ListViewAccessoryItemNode) {
        self.mainContextSourceNode.contentNode.addSubnode(accessoryItemNode)
    }
    
    private var backgroundMaskMode: Bool {
        let hasWallpaper = self.item?.presentationData.theme.wallpaper.hasWallpaper ?? false
        let isPreview = self.item?.presentationData.isPreview ?? false
        return self.mainContextSourceNode.isExtractedToContextPreview || hasWallpaper || isPreview || !self.disablesComments
    }
    
    override public var resizeAnchor: ListViewItemResizeAnchor? {
        return self.contentNodes.lazy.compactMap(\.resizeAnchor).first
    }

    override public var isStreamingContent: Bool {
        if let item = self.item, item.message.attributes.contains(where: { ($0 as? TypingDraftMessageAttribute)?.isStopped == false }) {
            return true
        }
        return self.contentNodes.contains(where: \.isStreamingContent)
    }

    override public func openMessageContextMenu() {
        guard let item = self.item else {
            return
        }
        let subFrame = self.backgroundNode.frame
        item.controllerInteraction.openMessageContextMenu(item.message, true, self, subFrame, nil, nil)
    }
    
    override public func makeProgress() -> Promise<Bool>? {
        if let unlockButtonNode = self.unlockButtonNode {
            return unlockButtonNode.makeProgress()
        } else {
            for contentNode in self.contentNodes {
                if let webpageContentNode = contentNode as? ChatMessageWebpageBubbleContentNode {
                    return webpageContentNode.contentNode.makeProgress()
                }
            }
        }
        return nil
    }
    
    override public func targetReactionView(value: MessageReaction.Reaction) -> UIView? {
        if let result = self.reactionButtonsNode?.reactionTargetView(value: value) {
            return result
        }
        for contentNode in self.contentNodes {
            if let result = contentNode.reactionTargetView(value: value) {
                return result
            }
        }
        if let mosaicStatusNode = self.mosaicStatusNode, let result = mosaicStatusNode.reactionView(value: value) {
            return result
        }
        return nil
    }
    
    override public func targetForStoryTransition(id: StoryId) -> UIView? {
        guard let item = self.item else {
            return nil
        }
        for contentNode in self.contentNodes {
            if let value = contentNode.targetForStoryTransition(id: id) {
                return value
            }
        }
        for attribute in item.message.attributes {
            if let attribute = attribute as? ReplyStoryAttribute {
                if attribute.storyId == id {
                    if let replyInfoNode = self.replyInfoNode {
                        return replyInfoNode.mediaTransitionView()
                    }
                }
            }
        }
        return nil
    }
    
    override public func unreadMessageRangeUpdated() {
        for contentNode in self.contentNodes {
            contentNode.unreadMessageRangeUpdated()
        }
        
        self.updateVisibility(isScroll: false)
    }
    
    public func animateQuizInvalidOptionSelected() {
        if let supernode = self.supernode, let subnodes = supernode.subnodes {
            for i in 0 ..< subnodes.count {
                if subnodes[i] === self {
                    break
                }
            }
        }
        
        let duration: Double = 0.5
        let minScale: CGFloat = -0.03
        let scaleAnimation0 = self.layer.makeAnimation(from: 0.0 as NSNumber, to: minScale as NSNumber, keyPath: "transform.scale", timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: duration / 2.0, removeOnCompletion: false, additive: true, completion: { [weak self] _ in
            guard let strongSelf = self else {
                return
            }
            let scaleAnimation1 = strongSelf.layer.makeAnimation(from: minScale as NSNumber, to: 0.0 as NSNumber, keyPath: "transform.scale", timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: duration / 2.0, additive: true)
            strongSelf.layer.add(scaleAnimation1, forKey: "quizInvalidScale")
        })
        self.layer.add(scaleAnimation0, forKey: "quizInvalidScale")
        
        let k = Float(UIView.animationDurationFactor())
        var speed: Float = 1.0
        if k != 0 && k != 1 {
            speed = Float(1.0) / k
        }
        
        let count = 4
                
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        var values: [CGFloat] = []
        values.append(0.0)
        let rotationAmplitude: CGFloat = CGFloat.pi / 180.0 * 3.0
        for i in 0 ..< count {
            let sign: CGFloat = (i % 2 == 0) ? 1.0 : -1.0
            let amplitude: CGFloat = rotationAmplitude
            values.append(amplitude * sign)
        }
        values.append(0.0)
        animation.values = values.map { ($0 as NSNumber) as AnyObject }
        var keyTimes: [NSNumber] = []
        for i in 0 ..< values.count {
            if i == 0 {
                keyTimes.append(0.0)
            } else if i == values.count - 1 {
                keyTimes.append(1.0)
            } else {
                keyTimes.append((Double(i) / Double(values.count - 1)) as NSNumber)
            }
        }
        animation.keyTimes = keyTimes
        animation.speed = speed
        animation.duration = duration
        animation.isAdditive = true
        
        self.layer.add(animation, forKey: "quizInvalidRotation")
    }
    
    public func updatePsaTooltipMessageState(animated: Bool) {
        guard let item = self.item else {
            return
        }
        if let forwardInfoNode = self.forwardInfoNode {
            forwardInfoNode.updatePsaButtonDisplay(isVisible: item.controllerInteraction.currentPsaMessageWithTooltip != item.message.id, animated: animated)
        }
    }
    
    override public func getStatusNode() -> ASDisplayNode? {
        if let statusNode = self.mosaicStatusNode {
            return statusNode
        }
        for contentNode in self.contentNodes {
            if let statusNode = contentNode.getStatusNode() {
                return statusNode
            }
        }
        return nil
    }
    
    override public func getAuthorNameNode() -> ASDisplayNode? {
        guard let item = self.item, item.content.firstMessage.guestChatAttribute != nil else {
            return nil
        }
        return self.nameNode
    }
    
    // The chat's scroll hold re-reads this on every held pass, including passes made while the message
    // is in a context menu: the conversion must not cross the extraction boundary directly, which
    // yields `CGRect.null` and placed the message at infinity.
    public func getQuoteRect(quote: String, offset: Int?) -> CGRect? {
        for contentNode in self.contentNodes {
            if let quoteContentNode = contentNode as? ChatMessageQuoteSourceContentNode {
                if let result = quoteContentNode.getQuoteRect(quote: quote, offset: offset) {
                    return self.mainContextSourceNode.convertFromContent(result, in: contentNode.view, to: self.view)
                }
            }
        }
        return nil
    }

    public func getAnchorRect(anchor: String) -> CGRect? {
        for contentNode in self.contentNodes {
            if let result = contentNode.getAnchorRect(anchor: anchor) {
                return contentNode.view.convert(result, to: self.view)
            }
        }
        return nil
    }

    // Read by the scroll hold on every held pass, like `getQuoteRect`.
    public func getInnerReplySubjectRect(innerSubject: EngineMessageReplyInnerSubject) -> CGRect? {
        switch innerSubject {
        case let .todoItem(todoItemId):
            if let contentNode = self.contentNodes.first(where: { $0 is ChatMessageTodoBubbleContentNode }) as? ChatMessageTodoBubbleContentNode, let result = contentNode.getTaskRect(id: todoItemId) {
                return self.mainContextSourceNode.convertFromContent(result, in: contentNode.view, to: self.view)
            }
        case let .pollOption(pollOption):
            if let contentNode = self.contentNodes.first(where: { $0 is ChatMessagePollBubbleContentNode }) as? ChatMessagePollBubbleContentNode, let result = contentNode.getOptionRect(id: pollOption) {
                return self.mainContextSourceNode.convertFromContent(result, in: contentNode.view, to: self.view)
            }
        }
        return nil
    }
    
    public func hasExpandedAudioTranscription() -> Bool {
        for contentNode in self.contentNodes {
            if let contentNode = contentNode as? ChatMessageFileBubbleContentNode {
                return contentNode.interactiveFileNode.hasExpandedAudioTranscription
            } else if let contentNode = contentNode as? ChatMessageInstantVideoBubbleContentNode {
                return contentNode.hasExpandedAudioTranscription
            }
        }
        return false
    }
    
    override public func contentFrame() -> CGRect {
        return self.backgroundNode.frame
    }

    override public func contentBottom() -> CGFloat {
        var bottom = self.backgroundNode.frame.maxY
        if let actionButtonsNode = self.actionButtonsNode {
            bottom = max(bottom, actionButtonsNode.frame.maxY)
        }
        if let reactionButtonsNode = self.reactionButtonsNode {
            bottom = max(bottom, reactionButtonsNode.frame.maxY)
        }
        return bottom
    }
    
    override public func makeContentSnapshot() -> (UIImage, CGRect)? {
        UIGraphicsBeginImageContextWithOptions(self.backgroundNode.view.bounds.size, false, 0.0)
        let context = UIGraphicsGetCurrentContext()!
        
        context.translateBy(x: -self.backgroundNode.frame.minX, y: -self.backgroundNode.frame.minY)
        
        context.translateBy(x: -self.mainContextSourceNode.contentNode.view.frame.minX, y: -self.mainContextSourceNode.contentNode.view.frame.minY)
        for subview in self.mainContextSourceNode.contentNode.view.subviews {
            if subview.isHidden || subview.alpha == 0.0 {
                continue
            }
            if subview === self.backgroundWallpaperNode.view {
                context.saveGState()
                context.translateBy(x: subview.frame.minX, y: subview.frame.minY)
                let drawn = self.drawBackdrop(in: context, maskFromLayerTree: false)
                context.restoreGState()
                if !drawn {
                    subview.drawHierarchy(in: subview.frame, afterScreenUpdates: false)
                }
            } else {
                subview.drawHierarchy(in: subview.frame, afterScreenUpdates: false)
            }
        }
        
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        
        guard let image else {
            return nil
        }
        
        return (image, self.backgroundNode.frame)
    }
    
    /// Draws the wallpaper backdrop (`backgroundWallpaperNode`) with its origin at the context's: the wallpaper's bubble
    /// background that its portal mirrors, clipped to the bubble's mask. False when it mirrors nothing.
    ///
    /// A copy of the backdrop's layers (`snapshotContentTree`) shows none of it: the portal shows another view's content,
    /// and the bubble's shape is a subview of the mask (`BubbleBackdropMaskView`), which a copied mask leaves out.
    /// `maskFromLayerTree` renders the mask from its layers rather than from the screen, for a hidden backdrop (the media's
    /// gallery transition), which the screen does not show; it leaves out a torn bubble's bands (a filter makes them holes),
    /// which a bubble holding media alone never has.
    private func drawBackdrop(in context: CGContext, maskFromLayerTree: Bool) -> Bool {
        let backdropView = self.backgroundWallpaperNode.view
        var targetPortalView: UIView?
        for backgroundSubview0 in backdropView.subviews {
            for backgroundSubview1 in backgroundSubview0.subviews {
                if isViewPortalView(backgroundSubview1) {
                    targetPortalView = backgroundSubview1
                    break
                }
            }
        }
        guard let targetPortalView, let sourceView = getPortalViewSourceView(targetPortalView) else {
            return false
        }
        
        context.saveGState()
        
        if let mask = backdropView.mask {
            let maskImage = generateImage(backdropView.bounds.size, rotatedContext: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                if maskFromLayerTree {
                    context.translateBy(x: mask.frame.minX, y: mask.frame.minY)
                    mask.layer.render(in: context)
                } else {
                    UIGraphicsPushContext(context)
                    mask.drawHierarchy(in: mask.frame, afterScreenUpdates: false)
                    UIGraphicsPopContext()
                }
            })
            if let cgImage = maskImage?.cgImage {
                // The context is already at the backdrop's origin, so flip around its own centre: pivoting on `frame`
                // moved the clip down by twice the backdrop's offset in its container, leaving a gradient bubble's
                // snapshot all but empty.
                context.translateBy(x: backdropView.bounds.midX, y: backdropView.bounds.midY)
                context.scaleBy(x: 1.0, y: -1.0)
                context.translateBy(x: -backdropView.bounds.midX, y: -backdropView.bounds.midY)
                
                context.clip(to: backdropView.bounds, mask: cgImage)
                
                context.translateBy(x: backdropView.bounds.midX, y: backdropView.bounds.midY)
                context.scaleBy(x: 1.0, y: -1.0)
                context.translateBy(x: -backdropView.bounds.midX, y: -backdropView.bounds.midY)
            }
        }
        
        let sourceLocalFrame = sourceView.convert(sourceView.bounds, to: backdropView)
        for sourceSubview in sourceView.subviews {
            sourceSubview.drawHierarchy(in: CGRect(origin: sourceLocalFrame.origin, size: sourceSubview.bounds.size), afterScreenUpdates: false)
        }
        
        context.resetClip()
        context.restoreGState()
        return true
    }
    
    /// The backdrop as `drawBackdrop` draws it, in a view of its size; nil when it mirrors nothing.
    private func makeBackdropSnapshotView() -> UIView? {
        let size = self.backgroundWallpaperNode.view.bounds.size
        if size.width <= 0.0 || size.height <= 0.0 {
            return nil
        }
        UIGraphicsBeginImageContextWithOptions(size, false, 0.0)
        defer {
            UIGraphicsEndImageContext()
        }
        guard let context = UIGraphicsGetCurrentContext(), self.drawBackdrop(in: context, maskFromLayerTree: true), let image = UIGraphicsGetImageFromCurrentImageContext() else {
            return nil
        }
        let view = UIImageView(image: image)
        view.frame = CGRect(origin: CGPoint(), size: size)
        return view
    }
    
    public func isServiceLikeMessage() -> Bool {
        for contentNode in self.contentNodes {
            if contentNode is ChatMessageActionBubbleContentNode {
                return true
            }
        }
        return false
    }
    
    override public func updateStickerSettings(forceStopAnimations: Bool) {
        self.forceStopAnimations = forceStopAnimations
        self.updateVisibility(isScroll: false)
    }
    
    private func toggleSummarization() {
        guard let item = self.item else {
            return
        }
        
        if item.controllerInteraction.summarizedMessageIds.contains(item.message.id) {
            item.controllerInteraction.summarizedMessageIds.remove(item.message.id)
            let _ = item.controllerInteraction.requestMessageUpdate(item.message.id, false, nil)
        } else {
            item.controllerInteraction.summarizedMessageIds.insert(item.message.id)
            let _ = item.controllerInteraction.requestMessageUpdate(item.message.id, false, nil)
            
            let translateToLanguage = item.associatedData.translateToLanguage
            var requestSummary = true
            for attribute in item.message.attributes {
                if let attribute = attribute as? SummarizationMessageAttribute, attribute.summaryForLang(translateToLanguage) != nil {
                    requestSummary = false
                    break
                }
            }
            if requestSummary {
                let _ = (item.context.engine.messages.summarizeMessage(messageId: item.message.id, translateToLang: translateToLanguage)
                |> deliverOnMainQueue).start(error: { error in
                    if case .limitExceededPremium = error, let parentController = item.controllerInteraction.navigationController()?.topViewController as? ViewController {
                        item.controllerInteraction.summarizedMessageIds.remove(item.message.id)
                        let _ = item.controllerInteraction.requestMessageUpdate(item.message.id, false, nil)
                        let controller = premiumAlertController(
                            context: item.context,
                            parentController: parentController,
                            title: item.presentationData.strings.Conversation_Summary_Limit_Title,
                            text: item.presentationData.strings.Conversation_Summary_Limit_Text
                        )
                        parentController.present(controller, in: .window(.root))
                    }
                })
            }
        }
    }
    
    private func updateVisibility(isScroll: Bool) {
        guard let item = self.item else {
            return
        }
        
        let effectiveMediaVisibility = self.visibility
        
        var isPlaying = true
        if !item.controllerInteraction.canReadHistory {
            isPlaying = false
        }
        
        if self.forceStopAnimations {
            isPlaying = false
        }
        
        if !isPlaying {
            self.removeEffectAnimations()
        }
        
        var effectiveVisibility = self.visibility
        if !isPlaying {
            effectiveVisibility = .none
        }
        
        for contentNode in self.contentNodes {
            if contentNode is ChatMessageTransferBubbleContentNode {
                contentNode.visibility = mapVisibility(self.forceStopAnimations ? .none : effectiveMediaVisibility, boundsSize: self.bounds.size, insets: self.insets, to: contentNode)
            } else if contentNode is ChatMessageMediaBubbleContentNode || contentNode is ChatMessageGiftBubbleContentNode || contentNode is ChatMessageWebpageBubbleContentNode || contentNode is ChatMessageInvoiceBubbleContentNode || contentNode is ChatMessageGameBubbleContentNode || contentNode is ChatMessageInstantVideoBubbleContentNode || contentNode is ChatMessageRichDataBubbleContentNode || contentNode is ChatMessageWidgetBubbleContentNode {
                contentNode.visibility = mapVisibility(effectiveMediaVisibility, boundsSize: self.bounds.size, insets: self.insets, to: contentNode)
            } else {
                contentNode.visibility = mapVisibility(effectiveVisibility, boundsSize: self.bounds.size, insets: self.insets, to: contentNode)
            }
        }
        
        if case let .visible(_, subRect) = self.visibility {
            if subRect.minY > 32.0 {
                isPlaying = false
            }
        } else {
            isPlaying = false
        }
        
        if let threadInfoNode = self.threadInfoNode {
            threadInfoNode.visibility = effectiveVisibility != .none
        }
        
        if let replyInfoNode = self.replyInfoNode {
            replyInfoNode.visibility = effectiveVisibility != .none
        }
        
        if let unlockButtonNode = self.unlockButtonNode {
            unlockButtonNode.visibility = effectiveVisibility != .none
        }
        
        if isPlaying {
            var alreadySeen = true
            if item.message.flags.contains(.Incoming) {
                if let unreadRange = item.controllerInteraction.unreadMessageRange[UnreadMessageRangeKey(peerId: item.message.id.peerId, namespace: item.message.id.namespace)] {
                    if unreadRange.contains(item.message.id.id) {
                        if !item.controllerInteraction.seenOneTimeAnimatedMedia.contains(item.message.id) {
                            alreadySeen = false
                        }
                    }
                }
            } else {
                if self.didChangeFromPendingToSent {
                    if !item.controllerInteraction.seenOneTimeAnimatedMedia.contains(item.message.id) {
                        alreadySeen = false
                    }
                }
            }
            
            if !alreadySeen {
                item.controllerInteraction.seenOneTimeAnimatedMedia.insert(item.message.id)
                
                self.playMessageEffect(force: false)
            }
        }
        
        if item.message.adAttribute != nil {
            let transition: ContainedViewLayoutTransition = isScroll ? .animated(duration: 0.25, curve: .easeInOut) : .immediate
            if case let .visible(_, rect) = self.visibility, rect.height >= 1.0 {
                transition.updateAlpha(layer: self.layer, alpha: 1.0)
            } else {
                transition.updateAlpha(layer: self.layer, alpha: 0.0)
            }
        }
    }
    
    override public func messageEffectTargetView() -> UIView? {
        for contentNode in self.contentNodes {
            if let result = contentNode.messageEffectTargetView() {
                return result
            }
        }
        if let mosaicStatusNode = self.mosaicStatusNode, let result = mosaicStatusNode.messageEffectTargetView() {
            return result
        }
        
        return nil
    }
}

private func generateNameNavigateButtonBackgroundImage() -> UIImage {
    return generateImage(CGSize(width: 26.0, height: 26.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setFillColor(UIColor(white: 1.0, alpha: 0.1).cgColor)
        context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))
    })!.withRenderingMode(.alwaysTemplate).stretchableImage(withLeftCapWidth: 13, topCapHeight: 13)
}

private func generateNameNavigateButtonIconImage() -> UIImage {
    return generateImage(CGSize(width: 26.0, height: 26.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        
        let arrowRect = CGSize(width: 4.0, height: 8.0).centered(in: CGRect(origin: CGPoint(), size: size)).offsetBy(dx: 1.0, dy: 0.0)
        
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(1.33)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.beginPath()
        context.move(to: arrowRect.origin)
        context.addLine(to: CGPoint(x: arrowRect.maxX, y: arrowRect.midY))
        context.addLine(to: CGPoint(x: arrowRect.minX, y: arrowRect.maxY))
        context.strokePath()
        
    })!.withRenderingMode(.alwaysTemplate)
}

extension ChatMessageBubbleItemNode {
    /// Without bubbles, the time and a post's views after the author's name; nil removes them, with the name.
    fileprivate func applyBubblelessHeaderTime(_ headerTime: BubblelessHeaderTime?, nameNodeFrame: CGRect, animation: ListViewItemUpdateAnimation) {
        guard let headerTime else {
            if let dateNode = self.bubblelessHeaderDateNode {
                self.bubblelessHeaderDateNode = nil
                if animation.isAnimated {
                    dateNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, removeOnCompletion: false, completion: { [weak dateNode] _ in
                        dateNode?.removeFromSupernode()
                    })
                } else {
                    dateNode.removeFromSupernode()
                }
            }
            self.bubblelessHeaderViewsIconNode?.removeFromSupernode()
            self.bubblelessHeaderViewsIconNode = nil
            self.bubblelessHeaderViewsNode?.removeFromSupernode()
            self.bubblelessHeaderViewsNode = nil
            return
        }
        
        let dateFrame = CGRect(origin: CGPoint(x: nameNodeFrame.maxX + headerTime.dateOffset.x, y: nameNodeFrame.minY + headerTime.dateOffset.y), size: headerTime.dateSize)
        let dateNode = headerTime.dateApply()
        if self.bubblelessHeaderDateNode !== dateNode {
            self.bubblelessHeaderDateNode?.removeFromSupernode()
            self.bubblelessHeaderDateNode = dateNode
            dateNode.isUserInteractionEnabled = false
            self.clippingNode.addSubnode(dateNode)
            dateNode.frame = dateFrame
        } else {
            animation.animator.updateFrame(layer: dateNode.layer, frame: dateFrame, completion: nil)
        }
        
        guard let views = headerTime.views else {
            self.bubblelessHeaderViewsIconNode?.removeFromSupernode()
            self.bubblelessHeaderViewsIconNode = nil
            self.bubblelessHeaderViewsNode?.removeFromSupernode()
            self.bubblelessHeaderViewsNode = nil
            return
        }
        let iconFrame = CGRect(origin: CGPoint(x: nameNodeFrame.maxX + views.iconOrigin.x, y: nameNodeFrame.minY + views.iconOrigin.y), size: views.icon.size)
        let iconNode: ASImageNode
        if let current = self.bubblelessHeaderViewsIconNode {
            iconNode = current
            animation.animator.updateFrame(layer: iconNode.layer, frame: iconFrame, completion: nil)
        } else {
            iconNode = ASImageNode()
            iconNode.isLayerBacked = true
            iconNode.displaysAsynchronously = false
            self.bubblelessHeaderViewsIconNode = iconNode
            self.clippingNode.addSubnode(iconNode)
            iconNode.frame = iconFrame
        }
        iconNode.image = views.icon
        
        let viewsFrame = CGRect(origin: CGPoint(x: nameNodeFrame.maxX + views.origin.x, y: nameNodeFrame.minY + views.origin.y), size: views.size)
        let viewsNode = views.apply()
        if self.bubblelessHeaderViewsNode !== viewsNode {
            self.bubblelessHeaderViewsNode?.removeFromSupernode()
            self.bubblelessHeaderViewsNode = viewsNode
            viewsNode.isUserInteractionEnabled = false
            self.clippingNode.addSubnode(viewsNode)
            viewsNode.frame = viewsFrame
        } else {
            animation.animator.updateFrame(layer: viewsNode.layer, frame: viewsFrame, completion: nil)
        }
    }
}

public final class NameNavigateButton: HighlightableButton {
    private static let sharedBackgroundImage: UIImage = generateNameNavigateButtonBackgroundImage()
    private static let sharedIconImage: UIImage = generateNameNavigateButtonIconImage()
    
    private let backgroundView: UIImageView
    private let iconView: UIImageView
    
    private var titleTopicIconView: ComponentView<Empty>?
    private var titleTopicIconComponent: EmojiStatusComponent?
    
    public var action: (() -> Void)?
    
    override public init(frame: CGRect) {
        self.backgroundView = UIImageView(image: NameNavigateButton.sharedBackgroundImage)
        self.iconView = UIImageView(image: NameNavigateButton.sharedIconImage)
        
        super.init(frame: frame)
        
        self.addSubview(self.backgroundView)
        self.addSubview(self.iconView)
        
        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
    }
    
    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    @objc private func pressed() {
        self.action?()
    }
    
    public func update(context: AccountContext, theme: PresentationTheme, size: CGSize, incoming: Bool, color: UIColor, threadId: Int64, threadInfo: Message.AssociatedThreadInfo?) {
        self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)
        self.backgroundView.tintColor = color
        
        self.iconView.frame = CGRect(origin: CGPoint(x: size.width - 26.0, y: 0.0), size: CGSize(width: 26.0, height: 26.0))
        self.iconView.tintColor = color
        
        if let threadInfo {
            let titleTopicIconView: ComponentView<Empty>
            if let current = self.titleTopicIconView {
                titleTopicIconView = current
            } else {
                titleTopicIconView = ComponentView<Empty>()
                self.titleTopicIconView = titleTopicIconView
            }
            
            let titleTopicIconContent: EmojiStatusComponent.Content
            var containerSize: CGSize = CGSize(width: 22.0, height: 22.0)
            if threadId == 1 {
                let generalThreadIcon = incoming ? PresentationResourcesChat.chatGeneralThreadIncomingIcon(theme) : PresentationResourcesChat.chatGeneralThreadOutgoingIcon(theme)
                titleTopicIconContent = .image(image: generalThreadIcon, tintColor: nil)
                containerSize = CGSize(width: 18.0, height: 18.0)
            } else if let fileId = threadInfo.icon, fileId != 0 {
                titleTopicIconContent = .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: 36.0, height: 36.0), placeholderColor: theme.list.mediaPlaceholderColor, themeColor: tintColor, loopMode: .count(0))
            } else {
                titleTopicIconContent = .topic(title: String(threadInfo.title.prefix(1)), color: threadInfo.iconColor, size: CGSize(width: 22.0, height: 22.0))
            }
            
            let iconX: CGFloat = floor((26.0 - containerSize.width) * 0.5)
            let iconY: CGFloat = floor((26.0 - containerSize.height) * 0.5)
            
            let titleTopicIconComponent = EmojiStatusComponent(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                content: titleTopicIconContent,
                roundMask: true,
                isVisibleForAnimations: false,
                action: nil
            )
            self.titleTopicIconComponent = titleTopicIconComponent
            
            let iconSize = titleTopicIconView.update(
                transition: .immediate,
                component: AnyComponent(titleTopicIconComponent),
                environment: {},
                containerSize: containerSize
            )
            if let titleTopicIconComponentView = titleTopicIconView.view {
                if titleTopicIconComponentView.superview == nil {
                    self.addSubview(titleTopicIconComponentView)
                }
                titleTopicIconComponentView.frame = CGRect(origin: CGPoint(x: 0.0 + iconX, y: 0.0 + iconY), size: iconSize)
            }
        } else if let titleTopicIconView = self.titleTopicIconView {
            self.titleTopicIconView = nil
            titleTopicIconView.view?.removeFromSuperview()
            self.titleTopicIconComponent = nil
        }
    }
}

extension ChatMessageBubbleItemNode: ChatMessageBubblelessStickySelectionCheck {
    public func updateBubblelessSelectionVisibleTop(_ visibleTop: CGFloat) {
        if let selectionNode = self.selectionNode {
            selectionNode.updateVisibleTop(visibleTop - selectionNode.frame.minY)
        }
    }
}

/// Bubble mode off: a bot's name heads its messages in the colour of their text rather than in a colour of its own.
private func isBubblelessBotAuthor(_ author: Peer, bubbleMode: Bool) -> Bool {
    guard !bubbleMode, let user = author as? TelegramUser else {
        return false
    }
    return user.botInfo != nil
}

/// Bubble mode off: a flat fill shaped like your own message's bubble (the fill it comes out on for its menu).
private final class ChatMessageBubblelessPaneView: UIView {
    override static var layerClass: AnyClass {
        return CAShapeLayer.self
    }
    
    private var shapeLayer: CAShapeLayer {
        return self.layer as! CAShapeLayer
    }
    
    func update(size: CGSize, radii: ChatMessageBubblelessCornerRadii, color: UIColor, transition: ComponentTransition) {
        self.shapeLayer.fillColor = color.cgColor
        transition.setShapeLayerPath(layer: self.shapeLayer, path: bubblelessPanePath(size: size, radii: radii))
    }
}

private func bubblelessPanePath(size: CGSize, radii: ChatMessageBubblelessCornerRadii) -> CGPath {
    let width = size.width
    let height = size.height
    let limit = min(width, height) * 0.5
    let topLeft = min(radii.topLeft, limit)
    let topRight = min(radii.topRight, limit)
    let bottomLeft = min(radii.bottomLeft, limit)
    let bottomRight = min(radii.bottomRight, limit)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: topLeft, y: 0.0))
    path.addLine(to: CGPoint(x: width - topRight, y: 0.0))
    path.addArc(tangent1End: CGPoint(x: width, y: 0.0), tangent2End: CGPoint(x: width, y: topRight), radius: topRight)
    path.addLine(to: CGPoint(x: width, y: height - bottomRight))
    path.addArc(tangent1End: CGPoint(x: width, y: height), tangent2End: CGPoint(x: width - bottomRight, y: height), radius: bottomRight)
    path.addLine(to: CGPoint(x: bottomLeft, y: height))
    path.addArc(tangent1End: CGPoint(x: 0.0, y: height), tangent2End: CGPoint(x: 0.0, y: height - bottomLeft), radius: bottomLeft)
    path.addLine(to: CGPoint(x: 0.0, y: topLeft))
    path.addArc(tangent1End: CGPoint(x: 0.0, y: 0.0), tangent2End: CGPoint(x: topLeft, y: 0.0), radius: topLeft)
    path.closeSubpath()
    return path
}

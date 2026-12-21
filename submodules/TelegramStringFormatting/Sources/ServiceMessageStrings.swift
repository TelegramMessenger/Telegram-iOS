import Foundation
import UIKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TextFormat
import LocalizedPeerData
import Display
import Markdown

private let titleFont = Font.regular(13.0)
private let titleBoldFont = Font.bold(13.0)

private func spoilerAttributes(primaryTextColor: UIColor) -> MarkdownAttributeSet {
    return MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [TelegramTextAttributes.Spoiler: true])
}

private func customEmojiAttributes(primaryTextColor: UIColor, emoji: ChatTextInputTextCustomEmojiAttribute) -> MarkdownAttributeSet {
    return MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: emoji])
}

private func serviceMessageArgumentRange(index: Int, value: String, in stringWithRanges: (String, [(Int, NSRange)])) -> NSRange? {
    if let range = stringWithRanges.1.first(where: { $0.0 == index })?.1 {
        return range
    }

    let string = stringWithRanges.0 as NSString
    return stringWithRanges.1.map { $0.1 }.first(where: { range in
        NSMaxRange(range) <= string.length && string.substring(with: range) == value
    })
}

private func addServiceMessageTextEntities(_ entities: [MessageTextEntity], to attributedString: NSMutableAttributedString, text: String, range: NSRange, message: EngineMessage) {
    let textLength = min((text as NSString).length, range.length)

    for entity in entities {
        if entity.range.lowerBound >= textLength {
            continue
        }

        let length = min(entity.range.count, textLength - entity.range.lowerBound)
        if length <= 0 {
            continue
        }

        let entityRange = NSRange(location: range.location + entity.range.lowerBound, length: length)
        switch entity.type {
        case .Spoiler:
            attributedString.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler), value: true, range: entityRange)
        case let .CustomEmoji(_, fileId):
            attributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile), range: entityRange)
        default:
            break
        }
    }
}

private func peerMentionAttributes(primaryTextColor: UIColor, peerId: EnginePeer.Id) -> MarkdownAttributeSet {
    return MarkdownAttributeSet(font: titleBoldFont, textColor: primaryTextColor, additionalAttributes: [TelegramTextAttributes.PeerMention: TelegramPeerMention(peerId: peerId, mention: "")])
}

private func peerMentionsAttributes(primaryTextColor: UIColor, peerIds: [(Int, EnginePeer.Id?)]) -> [Int: MarkdownAttributeSet] {
    var result: [Int: MarkdownAttributeSet] = [:]
    for (index, peerId) in peerIds {
        if let peerId = peerId {
            result[index] = peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: peerId)
        }
    }
    return result
}

public func plainServiceMessageString(strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder, dateTimeFormat: PresentationDateTimeFormat, message: EngineMessage, accountPeerId: EnginePeer.Id, forChatList: Bool, forForumOverview: Bool, forAdditionalServiceMessage: Bool = false) -> (text: String, spoilerRanges: [NSRange], customEmojiRanges: [(NSRange, ChatTextInputTextCustomEmojiAttribute)])? {
    if let attributedString = universalServiceMessageString(presentationData: nil, strings: strings, nameDisplayOrder: nameDisplayOrder, dateTimeFormat: dateTimeFormat, message: message, accountPeerId: accountPeerId, forChatList: forChatList, forForumOverview: forForumOverview, forAdditionalServiceMessage: forAdditionalServiceMessage) {
        var ranges: [NSRange] = []
        var customEmojiRanges: [(NSRange, ChatTextInputTextCustomEmojiAttribute)] = []
        attributedString.enumerateAttributes(in: NSRange(location: 0, length: attributedString.length), options: [], using: { attributes, range, _ in
            if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler)] {
                ranges.append(range)
            } else if let value = attributes[ChatTextInputAttributes.customEmoji] as? ChatTextInputTextCustomEmojiAttribute {
                customEmojiRanges.append((range, value))
            }
        })
        return (attributedString.string, ranges, customEmojiRanges)
    } else {
        return nil
    }
}

private func peerDisplayTitles(_ peerIds: [EnginePeer.Id], _ message: EngineMessage, strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder) -> String {
    var peers: [EnginePeer] = []
    for id in peerIds {
        if let peer = message.peers[id] {
            peers.append(EnginePeer(peer))
        }
    }
    return peerDisplayTitles(peers, strings: strings, nameDisplayOrder: nameDisplayOrder)
}

private func peerDisplayTitles(_ peers: [EnginePeer], strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder) -> String {
    if peers.count == 0 {
        return ""
    } else {
        var string = ""
        var first = true
        for peer in peers {
            if first {
                first = false
            } else {
                string.append(", ")
            }
            string.append(peer.displayTitle(strings: strings, displayOrder: nameDisplayOrder))
        }
        return string
    }
}

public func universalServiceMessageString(presentationData: (PresentationTheme, TelegramWallpaper)?, strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder, dateTimeFormat: PresentationDateTimeFormat, message: EngineMessage, messageCount: Int? = nil, accountPeerId: EnginePeer.Id, forChatList: Bool, forForumOverview: Bool, forAdditionalServiceMessage: Bool = false) -> NSAttributedString? {
    var attributedString: NSAttributedString?
    
    let primaryTextColor: UIColor
    if let (theme, wallpaper) = presentationData {
        primaryTextColor = serviceMessageColorComponents(theme: theme, wallpaper: wallpaper).primaryText
    } else {
        primaryTextColor = .black
    }
    
    let bodyAttributes = MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [:])
    let boldAttributes = MarkdownAttributeSet(font: titleBoldFont, textColor: primaryTextColor, additionalAttributes: [:])
    
    if !forAdditionalServiceMessage {
        for attribute in message.attributes {
            if let attribute = attribute as? PaidStarsMessageAttribute {
                let messageCount = Int32(messageCount ?? 1)
                let price = strings.Notification_PaidMessage_Stars(Int32(clamping: attribute.stars.value) * messageCount)
                if message.author?.id == accountPeerId {
                    if messageCount > 1 {
                        let messagesString = strings.Notification_PaidMessage_Messages(messageCount)
                        return addAttributesToStringWithRanges(strings.Notification_PaidMessageYouMany(price, messagesString)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes, 1: boldAttributes])
                    } else {
                        return addAttributesToStringWithRanges(strings.Notification_PaidMessageYou(price)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    }
                } else {
                    let compactAuthorName = message.author?.compactDisplayTitle ?? ""
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    attributes[1] = boldAttributes
                    if messageCount > 1 {
                        let messagesString = strings.Notification_PaidMessage_Messages(messageCount)
                        return addAttributesToStringWithRanges(strings.Notification_PaidMessageMany(compactAuthorName, price, messagesString)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    } else {
                        return addAttributesToStringWithRanges(strings.Notification_PaidMessage(compactAuthorName, price)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                }
            }
        }
    }
    
    for media in message.media {
        if let action = media as? TelegramMediaAction {
            let authorName = message.author?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? ""
            let compactAuthorName = message.author?.compactDisplayTitle ?? ""
            
            var isChannel = false
            var isMonoforum = false
            if message.id.peerId.namespace == Namespaces.Peer.CloudChannel, let peer = message.peers[message.id.peerId] as? TelegramChannel {
                if case .broadcast = peer.info {
                    isChannel = true
                }
                isMonoforum = peer.isMonoForum
            }
            
            switch action.action {
            case let .groupCreated(title):
                if isChannel {
                    attributedString = NSAttributedString(string: strings.Notification_CreatedChannel, font: titleFont, textColor: primaryTextColor)
                } else {
                    if forChatList {
                        if isMonoforum {
                            attributedString = NSAttributedString(string: strings.ChatList_MonoforumEmptyText, font: titleFont, textColor: primaryTextColor)
                        } else {
                            attributedString = NSAttributedString(string: strings.Notification_CreatedGroup, font: titleFont, textColor: primaryTextColor)
                        }
                    } else {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_CreatedChatWithTitle(authorName, title)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                    }
                }
            case let .addedMembers(peerIds):
                if let peerId = peerIds.first, peerId == message.author?.id {
                    if let peer = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = peer.info {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_JoinedChannel(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, peerId)]))
                    } else {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_JoinedChat(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, peerId)]))
                    }
                } else {
                    var attributePeerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                    let resultTitleString: PresentationStrings.FormattedString
                    if peerIds.count == 1 {
                        attributePeerIds.append((1, peerIds.first))
                        resultTitleString = strings.Notification_Invited(authorName, peerDisplayTitles(peerIds, message, strings: strings, nameDisplayOrder: nameDisplayOrder))
                    } else {
                        resultTitleString = strings.Notification_InvitedMultiple(authorName, peerDisplayTitles(peerIds, message, strings: strings, nameDisplayOrder: nameDisplayOrder))
                    }
                    
                    attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
                }
            case let .removedMembers(peerIds):
                if peerIds.first == message.author?.id {
                    if let peer = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = peer.info {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_LeftChannel(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                    } else {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_LeftChat(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                    }
                } else {
                    var attributePeerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                    if peerIds.count == 1 {
                        attributePeerIds.append((1, peerIds.first))
                    }
                    attributedString = addAttributesToStringWithRanges(strings.Notification_Kicked(authorName, peerDisplayTitles(peerIds, message, strings: strings, nameDisplayOrder: nameDisplayOrder))._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
                }
            case let .photoUpdated(image):
                if authorName.isEmpty || isChannel {
                    if isChannel {
                        if let image = image {
                            if !image.videoRepresentations.isEmpty {
                                attributedString = NSAttributedString(string: strings.Channel_MessageVideoUpdated, font: titleFont, textColor: primaryTextColor)
                            } else {
                                attributedString = NSAttributedString(string: strings.Channel_MessagePhotoUpdated, font: titleFont, textColor: primaryTextColor)
                            }
                        } else {
                            attributedString = NSAttributedString(string: strings.Channel_MessagePhotoRemoved, font: titleFont, textColor: primaryTextColor)
                        }
                    } else {
                        if let image = image {
                            if !image.videoRepresentations.isEmpty {
                                attributedString = NSAttributedString(string: strings.Group_MessageVideoUpdated, font: titleFont, textColor: primaryTextColor)
                            } else {
                                attributedString = NSAttributedString(string: strings.Group_MessagePhotoUpdated, font: titleFont, textColor: primaryTextColor)
                            }
                        } else {
                            attributedString = NSAttributedString(string: strings.Group_MessagePhotoRemoved, font: titleFont, textColor: primaryTextColor)
                        }
                    }
                } else {
                    if let image = image {
                        if !image.videoRepresentations.isEmpty {
                            attributedString = addAttributesToStringWithRanges(strings.Notification_ChangedGroupVideo(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                        } else {
                            attributedString = addAttributesToStringWithRanges(strings.Notification_ChangedGroupPhoto(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                        }
                    } else {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_RemovedGroupPhoto(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                    }
                }
            case let .titleUpdated(title):
                if authorName.isEmpty || isChannel {
                    attributedString = NSAttributedString(string: strings.Channel_MessageTitleUpdated(title).string, font: titleFont, textColor: primaryTextColor)
                } else {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_ChangedGroupName(authorName, title)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                }
            case .pinnedMessageUpdated:
                enum PinnnedMediaType {
                    case text(String, [MessageTextEntity])
                    case game
                    case photo
                    case video
                    case round
                    case audio
                    case file
                    case gif
                    case sticker
                    case location
                    case contact
                    case poll(TelegramMediaPollKind)
                    case deleted
                }
                
                var pinnedMessage: EngineMessage?
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        pinnedMessage = EngineMessage(message)
                    }
                }
                
                var type: PinnnedMediaType
                if let pinnedMessage = pinnedMessage?._asMessage() {
                    let entities = (pinnedMessage.textEntitiesAttribute?.entities ?? []).filter { entity in
                        switch entity.type {
                        case .Spoiler, .CustomEmoji:
                            return true
                        default:
                            return false
                        }
                    }
                    type = .text(pinnedMessage.text, entities)
                    inner: for media in pinnedMessage.media {
                        if media is TelegramMediaGame {
                            type = .game
                            break inner
                        }
                        if let _ = media as? TelegramMediaImage {
                            type = .photo
                        } else if let file = media as? TelegramMediaFile {
                            type = .file
                            if file.isAnimated {
                                type = .gif
                            } else {
                                for attribute in file.attributes {
                                    switch attribute {
                                    case let .Video(_, _, flags, _, _, _, _):
                                        if flags.contains(.instantRoundVideo) {
                                            type = .round
                                        } else {
                                            type = .video
                                        }
                                    case let .Audio(isVoice, _, _, _, _):
                                        if isVoice {
                                            type = .audio
                                        } else {
                                            type = .file
                                        }
                                        break inner
                                    case .Sticker:
                                        type = .sticker
                                        break inner
                                    case .Animated:
                                        break
                                    default:
                                        break
                                    }
                                }
                            }
                        } else if let _ = media as? TelegramMediaMap {
                            type = .location
                        } else if let _ = media as? TelegramMediaContact {
                            type = .contact
                        } else if let poll = media as? TelegramMediaPoll {
                            type = .poll(poll.kind)
                        }
                    }
                } else {
                    type = .deleted
                }
                
                switch type {
                case let .text(text, entities):
                    var clippedText = text
                    if !entities.isEmpty {
                        clippedText = trimToLineCount(clippedText, lineCount: 1)
                    } else {
                        clippedText = clippedText.replacingOccurrences(of: "\n", with: " ")
                    }
                    if clippedText.count > 14 {
                        clippedText = "\(clippedText[...clippedText.index(clippedText.startIndex, offsetBy: 14)])..."
                    }
                    let textWithRanges: PresentationStrings.FormattedString
                    if clippedText.isEmpty {
                        textWithRanges = strings.Message_PinnedGenericMessage(authorName)
                    } else {
                        textWithRanges = strings.Notification_PinnedTextMessage(authorName, clippedText)
                    }
                    
                    let string = textWithRanges._tuple.0
                    let stringLength = (string as NSString).length
                    let messageLength = (clippedText as NSString).length
                    var ranges = textWithRanges._tuple.1
                    let entityOffset = ranges.first(where: { $0.0 == 1 })?.1.location ?? 0
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    for entity in entities {
                        if entity.range.startIndex >= messageLength {
                            continue
                        }
                        let location = entityOffset + entity.range.startIndex
                        let length = max(0, min(entity.range.count, stringLength - location - 1))
                        if length > 0 {
                            switch entity.type {
                            case .Spoiler:
                                let index = ranges.count
                                ranges.append((ranges.count, NSRange(location: location, length: length)))
                                attributes[index] = spoilerAttributes(primaryTextColor: primaryTextColor)
                            case let .CustomEmoji(_, fileId):
                                let index = ranges.count
                                ranges.append((ranges.count, NSRange(location: location, length: length)))
                                attributes[index] = customEmojiAttributes(primaryTextColor: primaryTextColor, emoji: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile))
                            default:
                                break
                            }
                        }
                    }
                    attributedString = addAttributesToStringWithRanges((string, ranges), body: bodyAttributes, argumentAttributes: attributes)
                case .game:
                    attributedString = addAttributesToStringWithRanges(strings.Message_AuthorPinnedGame(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .photo:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedPhotoMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .video:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedVideoMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .round:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedRoundMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .audio:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedAudioMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .file:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedDocumentMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .gif:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedAnimationMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .sticker:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedStickerMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .location:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedLocationMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case .contact:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedContactMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                case let .poll(kind):
                    switch kind {
                    case .poll:
                        attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedPollMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                    case .quiz:
                        attributedString = addAttributesToStringWithRanges(strings.Notification_PinnedQuizMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                    }
                case .deleted:
                    attributedString = addAttributesToStringWithRanges(strings.Message_PinnedGenericMessage(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                }
            case .joinedByLink:
                if message.author?.id == accountPeerId {
                    attributedString = NSAttributedString(string: strings.Notification_JoinedGroupByLinkYou, font: titleFont, textColor: primaryTextColor)
                } else {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_JoinedGroupByLink(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                }
            case .joinedByRequest:
                if message.author?.id.namespace == Namespaces.Peer.CloudChannel {
                    attributedString = NSAttributedString(string: strings.Notification_JoinedChannelByRequestYou, font: titleFont, textColor: primaryTextColor)
                } else if message.author?.id == accountPeerId {
                    attributedString = NSAttributedString(string: strings.Notification_JoinedGroupByRequestYou, font: titleFont, textColor: primaryTextColor)
                } else if let peerId = message.author?.id {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_JoinedGroupByRequest(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, peerId)]))
                } else {
                    attributedString = NSAttributedString(string: "", font: titleFont, textColor: primaryTextColor)
                }
            case .channelMigratedFromGroup, .groupMigratedToChannel:
                attributedString = NSAttributedString(string: "", font: titleFont, textColor: primaryTextColor)
            case let .messageAutoremoveTimeoutUpdated(timeout, autoSourcePeerId):
                let authorString: String
                if let author = messageMainPeer(message) {
                    authorString = author.compactDisplayTitle
                } else {
                    authorString = ""
                }
                
                let messagePeer = message.peers[message.id.peerId]
                
                if timeout > 0 {
                    let timeValue = timeIntervalString(strings: strings, value: timeout, preferLowerValue: false)
                    
                    if let user = messagePeer as? TelegramUser {
                        if let autoSourcePeerId = autoSourcePeerId {
                            if autoSourcePeerId == accountPeerId {
                                attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetUserGlobalYou(timeValue).string, font: titleFont, textColor: primaryTextColor)
                            } else {
                                attributedString = addAttributesToStringWithRanges(strings.Conversation_AutoremoveTimerSetUserGlobal(authorString, timeValue)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, user.id)]))
                            }
                        } else if message.author?.id == accountPeerId {
                            attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetUserYou(timeValue).string, font: titleFont, textColor: primaryTextColor)
                        } else {
                            attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetUser(authorString, timeValue).string, font: titleFont, textColor: primaryTextColor)
                        }
                    } else if let _ = messagePeer as? TelegramGroup {
                        if message.author?.id == accountPeerId {
                            attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetUserYou(timeValue).string, font: titleFont, textColor: primaryTextColor)
                        } else {
                            attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetGroup(timeValue).string, font: titleFont, textColor: primaryTextColor)
                        }
                    } else if let channel = messagePeer as? TelegramChannel {
                        if message.author?.id == accountPeerId {
                            attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetUserYou(timeValue).string, font: titleFont, textColor: primaryTextColor)
                        } else {
                            if case .group = channel.info {
                                attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetGroup(timeValue).string, font: titleFont, textColor: primaryTextColor)
                            } else {
                                attributedString = NSAttributedString(string: strings.Conversation_AutoremoveTimerSetChannel(timeValue).string, font: titleFont, textColor: primaryTextColor)
                            }
                        }
                    } else {
                        if message.author?.id == accountPeerId {
                            attributedString = NSAttributedString(string: strings.Notification_MessageLifetimeChangedOutgoing(timeValue).string, font: titleFont, textColor: primaryTextColor)
                        } else {
                            attributedString = NSAttributedString(string: strings.Notification_MessageLifetimeChanged(authorString, timeValue).string, font: titleFont, textColor: primaryTextColor)
                        }
                    }
                } else {
                    let string: String
                    if let _ = messagePeer as? TelegramUser {
                        if message.author?.id == accountPeerId {
                            string = strings.Conversation_AutoremoveTimerRemovedUserYou
                        } else {
                            string = strings.Conversation_AutoremoveTimerRemovedUser(authorString).string
                        }
                    } else if let _ = messagePeer as? TelegramGroup {
                        if message.author?.id == accountPeerId {
                            string = strings.Conversation_AutoremoveTimerRemovedUserYou
                        } else {
                            string = strings.Conversation_AutoremoveTimerRemovedGroup
                        }
                    } else if let channel = messagePeer as? TelegramChannel {
                        if case .group = channel.info {
                            if message.author?.id == accountPeerId {
                                string = strings.Conversation_AutoremoveTimerRemovedUserYou
                            } else {
                                string = strings.Conversation_AutoremoveTimerRemovedGroup
                            }
                        } else {
                            string = strings.Conversation_AutoremoveTimerRemovedChannel
                        }
                    } else {
                        if message.author?.id == accountPeerId {
                            string = strings.Notification_MessageLifetimeRemovedOutgoing
                        } else {
                            string = strings.Notification_MessageLifetimeRemoved(authorString).string
                        }
                    }
                    attributedString = NSAttributedString(string: string, font: titleFont, textColor: primaryTextColor)
                }
            case .historyCleared:
                break
            case .historyScreenshot:
                let text: String
                if message._asMessage().effectivelyIncoming(accountPeerId) {
                    text = strings.Notification_SecretChatMessageScreenshot(message.author?.compactDisplayTitle ?? "").string
                } else {
                    text = strings.Notification_SecretChatMessageScreenshotSelf
                }
                attributedString = NSAttributedString(string: text, font: titleFont, textColor: primaryTextColor)
            case let .gameScore(gameId: _, score):
                var gameTitle: String?
                inner: for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        for media in message.media {
                            if let game = media as? TelegramMediaGame {
                                gameTitle = game.title
                                break inner
                            }
                        }
                    }
                }
                
                var baseString: String
                if message.author?.id == accountPeerId {
                    if let _ = gameTitle {
                        baseString = strings.ServiceMessage_GameScoreSelfExtended(score)
                    } else {
                        baseString = strings.ServiceMessage_GameScoreSelfSimple(score)
                    }
                } else {
                    if let _ = gameTitle {
                        baseString = strings.ServiceMessage_GameScoreExtended(score)
                    } else {
                        baseString = strings.ServiceMessage_GameScoreSimple(score)
                    }
                }
                let baseStringValue = baseString as NSString
                var ranges: [(Int, NSRange)] = []
                if baseStringValue.range(of: "{name}").location != NSNotFound {
                    ranges.append((0, baseStringValue.range(of: "{name}")))
                }
                if baseStringValue.range(of: "{game}").location != NSNotFound {
                    ranges.append((1, baseStringValue.range(of: "{game}")))
                }
                ranges.sort(by: { $0.1.location < $1.1.location })
                
                var argumentAttributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                argumentAttributes[1] = MarkdownAttributeSet(font: titleBoldFont, textColor: primaryTextColor, additionalAttributes: [:])
                attributedString = addAttributesToStringWithRanges(formatWithArgumentRanges(baseString, ranges, [authorName, gameTitle ?? ""]), body: bodyAttributes, argumentAttributes: argumentAttributes)
            case let .paymentSent(currency, totalAmount, _, isRecurringInit, isRecurringUsed):
                var invoiceMessage: EngineMessage?
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        invoiceMessage = EngineMessage(message)
                    }
                }
                
                var invoiceTitle: String?
                if let invoiceMessage = invoiceMessage {
                    for media in invoiceMessage.media {
                        if let invoice = media as? TelegramMediaInvoice {
                            invoiceTitle = invoice.title
                        }
                    }
                }
                
                let patternString: String
                if isRecurringInit {
                    if let _ = invoiceTitle {
                        patternString = strings.Notification_PaymentSentRecurringInit
                    } else {
                        patternString = strings.Notification_PaymentSentRecurringInitNoTitle
                    }
                } else if isRecurringUsed {
                    if let _ = invoiceTitle {
                        patternString = strings.Notification_PaymentSentRecurringUsed
                    } else {
                        patternString = strings.Notification_PaymentSentRecurringUsedNoTitle
                    }
                } else {
                    if let _ = invoiceTitle {
                        patternString = strings.Notification_PaymentSent
                    } else {
                        patternString = strings.Notification_PaymentSentNoTitle
                    }
                }
                
                let botString: String
                if let peer = messageMainPeer(message) {
                    botString = peer.compactDisplayTitle
                } else {
                    botString = ""
                }
                let mutableString = NSMutableAttributedString()
                mutableString.append(NSAttributedString(string: patternString, font: titleFont, textColor: primaryTextColor))
                
                var range = NSRange(location: NSNotFound, length: 0)
                
                range = (mutableString.string as NSString).range(of: "{amount}")
                if range.location != NSNotFound {
                    if currency == "XTR" {
                        let amountAttributedString = NSMutableAttributedString(string: "#\(totalAmount)", font: titleBoldFont, textColor: primaryTextColor)
                        if let range = amountAttributedString.string.range(of: "#") {
                            amountAttributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: true)), range: NSRange(range, in: amountAttributedString.string))
                            amountAttributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: amountAttributedString.string))
                        }
                        mutableString.replaceCharacters(in: range, with: amountAttributedString)
                    } else {
                        mutableString.replaceCharacters(in: range, with: NSAttributedString(string: formatCurrencyAmount(totalAmount, currency: currency), font: titleBoldFont, textColor: primaryTextColor))
                    }
                }
                range = (mutableString.string as NSString).range(of: "{name}")
                if range.location != NSNotFound {
                    mutableString.replaceCharacters(in: range, with: NSAttributedString(string: botString, font: titleBoldFont, textColor: primaryTextColor))
                }
                if let invoiceTitle = invoiceTitle {
                    range = (mutableString.string as NSString).range(of: "{title}")
                    if range.location != NSNotFound {
                        mutableString.replaceCharacters(in: range, with: NSAttributedString(string: invoiceTitle, font: titleFont, textColor: primaryTextColor))
                    }
                }
                attributedString = mutableString
            case let .phoneCall(_, discardReason, duration, _):
                var titleString: String
                let incoming: Bool
                if message.flags.contains(.Incoming) {
                    titleString = strings.Notification_CallIncoming
                    incoming = true
                } else {
                    titleString = strings.Notification_CallOutgoing
                    incoming = false
                }
                let callConnected = (duration ?? 0) > 0
                if let discardReason = discardReason {
                    switch discardReason {
                    case .disconnect:
                        // A connected call whose transport died at the end is not a cancelled call
                        // (see ChatMessageCallBubbleContentNode).
                        if !callConnected {
                            titleString = strings.Notification_CallCanceled
                        }
                    case .missed, .busy:
                        titleString = incoming ? strings.Notification_CallMissed : strings.Notification_CallCanceled
                    case .hangup:
                        break
                    }
                }
                attributedString = NSAttributedString(string: titleString, font: titleFont, textColor: primaryTextColor)
            case let .conferenceCall(conferenceCall):
                var titleString: String
                let incoming = message.flags.contains(.Incoming)
                
                let missedTimeout: Int32 = 30
                let currentTime = Int32(Date().timeIntervalSince1970)
                
                if conferenceCall.flags.contains(.isMissed) {
                    titleString = strings.Chat_CallMessage_DeclinedGroupCall
                } else if conferenceCall.duration == nil && message.timestamp < currentTime - missedTimeout {
                    titleString = strings.Chat_CallMessage_MissedGroupCall
                } else {
                    if incoming {
                        titleString = strings.Chat_CallMessage_IncomingGroupCall
                    } else {
                        titleString = strings.Chat_CallMessage_OutgoingGroupCall
                    }
                }

                attributedString = NSAttributedString(string: titleString, font: titleFont, textColor: primaryTextColor)
            case let .groupPhoneCall(_, _, scheduleDate, duration):
                if let scheduleDate = scheduleDate {
                    if message.author?.id.namespace == Namespaces.Peer.CloudChannel {
                        let titleString: PresentationStrings.FormattedString
                        if case let .channel(channel) = message.author, case .broadcast = channel.info {
                            titleString = humanReadableStringForTimestamp(strings: strings, dateTimeFormat: dateTimeFormat, timestamp: scheduleDate, alwaysShowTime: true, allowYesterday: false, format: HumanReadableStringFormat(dateFormatString: { strings.Notification_LiveStreamScheduled($0) }, tomorrowFormatString: { strings.Notification_LiveStreamScheduledTomorrow($0) }, todayFormatString: { strings.Notification_LiveStreamScheduledToday($0) }))
                        } else {
                            titleString = humanReadableStringForTimestamp(strings: strings, dateTimeFormat: dateTimeFormat, timestamp: scheduleDate, alwaysShowTime: true, allowYesterday: false, format: HumanReadableStringFormat(dateFormatString: { strings.Notification_VoiceChatScheduledChannel($0) }, tomorrowFormatString: { strings.Notification_VoiceChatScheduledTomorrowChannel($0) }, todayFormatString: { strings.Notification_VoiceChatScheduledTodayChannel($0) }))
                        }
                        attributedString = NSAttributedString(string: titleString.string, font: titleFont, textColor: primaryTextColor)
                    } else {
                        let titleString = humanReadableStringForTimestamp(strings: strings, dateTimeFormat: dateTimeFormat, timestamp: scheduleDate, alwaysShowTime: true, allowYesterday: false, format: HumanReadableStringFormat(dateFormatString: { strings.Notification_VoiceChatScheduled(authorName, $0) }, tomorrowFormatString: { strings.Notification_VoiceChatScheduledTomorrow(authorName, $0) }, todayFormatString: { strings.Notification_VoiceChatScheduledToday(authorName, $0) }))
                        let attributePeerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                        attributedString = addAttributesToStringWithRanges(titleString._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
                    }
                } else if let duration = duration {
                    if message.author?.id.namespace == Namespaces.Peer.CloudChannel {
                        let titleString: String
                        if case let .channel(channel) = message.author, case .broadcast = channel.info {
                            titleString = strings.Notification_LiveStreamEnded(callDurationString(strings: strings, value: duration)).string
                        } else {
                            titleString = strings.Notification_VoiceChatEnded(callDurationString(strings: strings, value: duration)).string
                        }
                        attributedString = NSAttributedString(string: titleString, font: titleFont, textColor: primaryTextColor)
                    } else {
                        let attributePeerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                        let titleString = strings.Notification_VoiceChatEndedGroup(authorName, callDurationString(strings: strings, value: duration))
                        attributedString = addAttributesToStringWithRanges(titleString._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
                    }
                } else {
                    if message.author?.id.namespace == Namespaces.Peer.CloudChannel {
                        let titleString: String
                        if case let .channel(channel) = message.author, case .broadcast = channel.info {
                            titleString = strings.Notification_LiveStreamStarted
                        } else {
                            titleString = strings.Notification_VoiceChatStartedChannel
                        }
                        attributedString = NSAttributedString(string: titleString, font: titleFont, textColor: primaryTextColor)
                    } else {
                        let attributePeerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                        let titleString = strings.Notification_VoiceChatStarted(authorName)
                        attributedString = addAttributesToStringWithRanges(titleString._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
                    }
                }
            case let .customText(text, entities, additionalAttributes):
                let mutableAttributedString = NSMutableAttributedString(attributedString: stringWithAppliedEntities(text, entities: entities, baseColor: primaryTextColor, linkColor: primaryTextColor, baseFont: titleFont, linkFont: titleBoldFont, boldFont: titleBoldFont, italicFont: titleFont, boldItalicFont: titleBoldFont, fixedFont: titleFont, blockQuoteFont: titleFont, underlineLinks: false, message: message._asMessage()))
                if let additionalAttributes {
                    for (range, key, value) in additionalAttributes.attributes {
                        mutableAttributedString.addAttribute(key, value: value, range: range)
                    }
                }
                attributedString = mutableAttributedString
            case let .botDomainAccessGranted(domain):
                attributedString = NSAttributedString(string: strings.AuthSessions_Message(domain).string, font: titleFont, textColor: primaryTextColor)
            case let .botAppAccessGranted(appName, type):
                let text: String
                if type == .attachMenu {
                    text = strings.Notification_BotWriteAllowedMenu
                } else if type == .request {
                    text = strings.Notification_BotWriteAllowedRequest
                } else {
                    text = strings.AuthSessions_MessageApp(appName ?? "").string
                }
                attributedString = NSAttributedString(string: text, font: titleFont, textColor: primaryTextColor)
            case let .botSentSecureValues(types):
                var typesString = ""
                var hasIdentity = false
                var hasAddress = false
                for type in types {
                    if !typesString.isEmpty {
                        typesString.append(", ")
                    }
                    switch type {
                    case .personalDetails:
                        typesString.append(strings.Notification_PassportValuePersonalDetails)
                    case .passport, .internalPassport, .driversLicense, .idCard:
                        if !hasIdentity {
                            typesString.append(strings.Notification_PassportValueProofOfIdentity)
                            hasIdentity = true
                        }
                    case .address:
                        typesString.append(strings.Notification_PassportValueAddress)
                    case .bankStatement, .utilityBill, .rentalAgreement, .passportRegistration, .temporaryRegistration:
                        if !hasAddress {
                            typesString.append(strings.Notification_PassportValueProofOfAddress)
                            hasAddress = true
                        }
                    case .phone:
                        typesString.append(strings.Notification_PassportValuePhone)
                    case .email:
                        typesString.append(strings.Notification_PassportValueEmail)
                    }
                }
                attributedString = NSAttributedString(string: strings.Notification_PassportValuesSentMessage(message.peers[message.id.peerId].flatMap(EnginePeer.init)?.compactDisplayTitle ?? "", typesString).string, font: titleFont, textColor: primaryTextColor)
            case .peerJoined:
                attributedString = addAttributesToStringWithRanges(strings.Notification_Joined(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
            case .phoneNumberRequest:
                attributedString = nil
            case let .geoProximityReached(fromId, toId, distance):
                let distanceString = stringForDistance(strings: strings, distance: Double(distance))
                if fromId == accountPeerId {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_ProximityYouReached(distanceString, message.peers[toId].flatMap(EnginePeer.init)?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? "")._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(1, toId)]))
                } else if toId == accountPeerId {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_ProximityReachedYou(message.peers[fromId].flatMap(EnginePeer.init)?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? "", distanceString)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, fromId)]))
                } else {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_ProximityReached(message.peers[fromId].flatMap(EnginePeer.init)?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? "", distanceString, message.peers[toId].flatMap(EnginePeer.init)?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? "")._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, fromId), (2, toId)]))
                }
            case let .inviteToGroupPhoneCall(_, _, peerIds):
                var attributePeerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                let resultTitleString: PresentationStrings.FormattedString
                if peerIds.count == 1 {
                    if peerIds[0] == accountPeerId {
                        attributePeerIds.append((1, peerIds.first))
                        resultTitleString = strings.Notification_VoiceChatInvitationForYou(authorName)
                    } else {
                        attributePeerIds.append((1, peerIds.first))
                        resultTitleString = strings.Notification_VoiceChatInvitation(authorName, peerDisplayTitles(peerIds, message, strings: strings, nameDisplayOrder: nameDisplayOrder))
                    }
                } else {
                    resultTitleString = strings.Notification_VoiceChatInvitation(authorName, peerDisplayTitles(peerIds, message, strings: strings, nameDisplayOrder: nameDisplayOrder))
                }
                
                attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
            case let .setChatTheme(chatTheme):
                if chatTheme.isEmpty {
                    if message.author?.id.namespace == Namespaces.Peer.CloudChannel {
                        attributedString = NSAttributedString(string: strings.Notification_ChannelDisabledTheme, font: titleFont, textColor: primaryTextColor)
                    } else if message.author?.id == accountPeerId {
                        attributedString = NSAttributedString(string: strings.Notification_YouDisabledTheme, font: titleFont, textColor: primaryTextColor)
                    } else {
                        let attributePeerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                        let resultTitleString = strings.Notification_DisabledTheme(compactAuthorName)
                        attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
                    }
                } else {
                    var emoji = ""
                    var additionalAttributes: [String: Any] = [:]
                    var giftTitle: String?
                    switch chatTheme {
                    case let .emoticon(emoticon):
                        emoji = emoticon
                    case let .gift(starGift, _):
                        var file: TelegramMediaFile?
                        
                        if case let .unique(uniqueGift) = starGift {
                            giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: dateTimeFormat))"
                            for attribute in uniqueGift.attributes {
                                if case let .model(_, fileValue, _, _) = attribute {
                                    file = fileValue
                                    break
                                }
                            }
                        }
                        if let file {
                            additionalAttributes[ChatTextInputAttributes.customEmoji.rawValue] = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: file.fileId.id, file: file, custom: nil)
                        }
                    }
                    let emojiAttributes = MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: additionalAttributes)
                    if message.author?.id.namespace == Namespaces.Peer.CloudChannel {
                        attributedString = NSAttributedString(string: strings.Notification_ChannelChangedTheme(emoji).string, font: titleFont, textColor: primaryTextColor)
                    } else if message.author?.id == accountPeerId {
                        if let giftTitle {
                            let resultTitleString = strings.Notification_YouChangedThemeGift(giftTitle)
                            attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [:])
                        } else {
                            let resultTitleString = strings.Notification_YouChangedTheme(emoji)
                            attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: emojiAttributes])
                        }
                    } else {
                        if let giftTitle {
                            let resultTitleString = strings.Notification_ChangedThemeGift(compactAuthorName, giftTitle)
                            attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes, 1: boldAttributes])
                        } else {
                            let resultTitleString = strings.Notification_ChangedTheme(compactAuthorName, emoji)
                            attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes, 1: emojiAttributes])
                        }
                    }
                }
            case let .webViewData(text):
                attributedString = NSAttributedString(string: strings.Notification_WebAppSentData(text).string, font: titleFont, textColor: primaryTextColor)
            case let .giftPremium(currency, amount, _, _, _, _, _):
                if !forAdditionalServiceMessage {
                    attributedString = NSAttributedString(string: strings.Notification_Gift, font: titleFont, textColor: primaryTextColor)
                } else {
                    let price: String
                    if currency == "XTR" {
                        price = strings.Notification_PremiumGift_Stars(Int32(clamping: amount))
                    } else {
                        price = formatCurrencyAmount(amount, currency: currency)
                    }
                    if message.author?.id == accountPeerId {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_PremiumGift_SentYou(price)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    } else {
                        var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                        attributes[1] = boldAttributes
                        attributedString = addAttributesToStringWithRanges(strings.Notification_PremiumGift_Sent(compactAuthorName, price)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                }
            case let .giftStars(currency, amount, count, _, _, _):
                let _ = count
                if !forAdditionalServiceMessage {
                    let starsPrice = strings.Notification_GiftStars_Stars(Int32(clamping: count))
                    attributedString = NSAttributedString(string: strings.Notification_GiftStars(starsPrice).string, font: titleFont, textColor: primaryTextColor)
                } else {
                    let price = formatCurrencyAmount(amount, currency: currency)
                    if message.author?.id == accountPeerId {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_SentYou(price)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    } else {
                        var authorName = compactAuthorName
                        var peerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                        if message.id.peerId.namespace == Namespaces.Peer.CloudUser && message.id.peerId.id._internalGetInt64Value() == 777000 {
                            authorName = strings.Notification_StarsGift_UnknownUser
                            peerIds = []
                        }
                        var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                        attributes[1] = boldAttributes
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Sent(authorName, price)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                }
            case let .topicCreated(title, iconColor, iconFileId):
                if forForumOverview {
                    let maybeFileId = iconFileId ?? 0
                    attributedString = addAttributesToStringWithRanges(strings.Notification_OverviewTopicCreated(".", title)._tuple, body: bodyAttributes, argumentAttributes: [0: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])])
                } else {
                    attributedString = NSAttributedString(string: strings.Notification_ForumTopicCreated, font: titleFont, textColor: primaryTextColor)
                }
            case let .topicEdited(components):
                if let isHidden = components.compactMap({ item -> Bool? in
                    switch item {
                    case let .isHidden(isHidden):
                        return isHidden
                    default:
                        return nil
                    }
                }).first {
                    if case let .user(user) = message.author {
                        if forForumOverview {
                            var title: String = ""
                            var iconColor: Int32 = 0
                            var maybeFileId: Int64 = 0
                            if let info = message.associatedThreadInfo {
                                iconColor = info.iconColor
                                title = info.title
                                maybeFileId = info.icon ?? 0
                            }
                            if isHidden {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_OverviewTopicHidden(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder), ".", title)._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id), 1: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])])
                            } else {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_OverviewTopicUnhidden(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder), ".", title)._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id), 1: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])])
                            }
                        } else {
                            if isHidden {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicHiddenAuthor(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder))._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id)])
                            } else {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicUnhiddenAuthor(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder))._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id)])
                            }
                        }
                    } else {
                        if isHidden {
                            attributedString = NSAttributedString(string: strings.Notification_ForumTopicHidden, font: titleFont, textColor: primaryTextColor)
                        } else {
                            attributedString = NSAttributedString(string: strings.Notification_ForumTopicUnhidden, font: titleFont, textColor: primaryTextColor)
                        }
                    }
                } else if let isClosed = components.compactMap({ item -> Bool? in
                    switch item {
                    case let .isClosed(isClosed):
                        return isClosed
                    default:
                        return nil
                    }
                }).first {
                    if case let .user(user) = message.author {
                        if forForumOverview {
                            var title: String = ""
                            var iconColor: Int32 = 0
                            var maybeFileId: Int64 = 0
                            if let info = message.associatedThreadInfo {
                                iconColor = info.iconColor
                                title = info.title
                                maybeFileId = info.icon ?? 0
                            }
                            if isClosed {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_OverviewTopicClosed(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder), ".", title)._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id), 1: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])])
                            } else {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_OverviewTopicReopened(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder), ".", title)._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id), 1: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])])
                            }
                        } else {
                            if isClosed {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicClosedAuthor(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder))._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id)])
                            } else {
                                attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicReopenedAuthor(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder))._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id)])
                            }
                        }
                    } else {
                        if isClosed {
                            attributedString = NSAttributedString(string: strings.Notification_ForumTopicClosed, font: titleFont, textColor: primaryTextColor)
                        } else {
                            attributedString = NSAttributedString(string: strings.Notification_ForumTopicReopened, font: titleFont, textColor: primaryTextColor)
                        }
                    }
                } else if let maybeFileId = components.compactMap({ item -> Int64? in
                    switch item {
                    case let .iconFileId(id):
                        return id ?? 0
                    default:
                        return nil
                    }
                }).first, let title = components.compactMap({ item -> String? in
                    switch item {
                    case let .title(title):
                        return title
                    default:
                        return nil
                    }
                }).first {
                    if case let .user(user) = message.author {
                        var iconColor: Int32 = 0
                        if let info = message.associatedThreadInfo {
                            iconColor = info.iconColor
                        }
                        attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicRenamedIconChangedAuthor(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder), ".", title)._tuple, body: bodyAttributes, argumentAttributes: [
                            0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id),
                            1: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])
                        ])
                    } else {
                        attributedString = NSAttributedString(string: strings.Notification_ForumTopicRenamed(title).string, font: titleFont, textColor: primaryTextColor)
                    }
                } else if let title = components.compactMap({ item -> String? in
                    switch item {
                    case let .title(title):
                        return title
                    default:
                        return nil
                    }
                }).first {
                    if case let .user(user) = message.author {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicRenamedAuthor(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder), title)._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id)])
                    } else {
                        attributedString = NSAttributedString(string: strings.Notification_ForumTopicRenamed(title).string, font: titleFont, textColor: primaryTextColor)
                    }
                } else if let maybeFileId = components.compactMap({ item -> Int64? in
                    switch item {
                    case let .iconFileId(id):
                        return id ?? 0
                    default:
                        return nil
                    }
                }).first {
                    var title: String = ""
                    var iconColor: Int32 = 0
                    if let info = message.associatedThreadInfo {
                        iconColor = info.iconColor
                        title = info.title
                    }
                    if case let .user(user) = message.author {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicIconChangedAuthor(EnginePeer.user(user).displayTitle(strings: strings, displayOrder: nameDisplayOrder), ".")._tuple, body: bodyAttributes, argumentAttributes: [0: peerMentionAttributes(primaryTextColor: primaryTextColor, peerId: user.id), 1: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])])
                    } else {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_ForumTopicIconChanged(".")._tuple, body: bodyAttributes, argumentAttributes: [0: MarkdownAttributeSet(font: titleFont, textColor: primaryTextColor, additionalAttributes: [ChatTextInputAttributes.customEmoji.rawValue: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: maybeFileId, file: nil, custom: maybeFileId == 0 ? .topic(id: message.threadId ?? 0, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: iconColor)) : nil)])])
                    }
                }
            case let .suggestedProfilePhoto(image):
                if (image?.videoRepresentations.isEmpty ?? true) {
                    attributedString = NSAttributedString(string: strings.Notification_SuggestedProfilePhoto, font: titleFont, textColor: primaryTextColor)
                } else {
                    attributedString = NSAttributedString(string: strings.Notification_SuggestedProfileVideo, font: titleFont, textColor: primaryTextColor)
                }
            case let .suggestedBirthday(birthday):
                let _ = birthday
                attributedString = NSAttributedString(string: strings.Notification_SuggestBirthdate, font: titleFont, textColor: primaryTextColor)
            case .attachMenuBotAllowed:
                attributedString = NSAttributedString(string: strings.Notification_BotWriteAllowed, font: titleFont, textColor: primaryTextColor)
            case let .requestedPeer(_, peerIds):
                let botName = message.peers[message.id.peerId].flatMap(EnginePeer.init)?.displayTitle(strings: strings, displayOrder: nameDisplayOrder) ?? ""
                var attributePeerIds: [(Int, EnginePeer.Id?)] = []
                let resultTitleString: PresentationStrings.FormattedString
                if peerIds.count == 1 {
                    attributePeerIds.append((0, peerIds.first))
                    attributePeerIds.append((1, message.id.peerId))
                    resultTitleString = strings.Notification_RequestedPeer(peerDisplayTitles(peerIds, message, strings: strings, nameDisplayOrder: nameDisplayOrder), botName)
                } else {
                    attributePeerIds.append((1, message.id.peerId))
                    resultTitleString = strings.Notification_RequestedPeerMultiple(peerDisplayTitles(peerIds, message, strings: strings, nameDisplayOrder: nameDisplayOrder), botName)
                }
                attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: attributePeerIds))
            case let .setChatWallpaper(_, forBoth):
                var isGroup = false
                let messagePeer = message.peers[message.id.peerId]
                if let channel = messagePeer as? TelegramChannel, case .group = channel.info {
                    isGroup = true
                }
                if message.author?.id == accountPeerId {
                    if forBoth {
                        let peerName = message.peers[message.id.peerId].flatMap(EnginePeer.init)?.compactDisplayTitle ?? ""
                        let resultTitleString = strings.Notification_YouChangedWallpaperBoth(peerName)
                        attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    } else {
                        attributedString = NSAttributedString(string: isGroup ? strings.Notification_YouChangedGroupWallpaper : strings.Notification_YouChangedWallpaper, font: titleFont, textColor: primaryTextColor)
                    }
                } else {
                    if message.id.peerId.isGroupOrChannel {
                        attributedString = NSAttributedString(string: isGroup ? strings.Notification_GroupChangedWallpaper : strings.Notification_ChannelChangedWallpaper, font: titleFont, textColor: primaryTextColor)
                    } else {
                        let resultTitleString = strings.Notification_ChangedWallpaper(compactAuthorName)
                        attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    }
                }
            case .setSameChatWallpaper:
                if message.author?.id == accountPeerId {
                    attributedString = NSAttributedString(string: strings.Notification_YouChangedToSameWallpaper, font: titleFont, textColor: primaryTextColor)
                } else {
                    let resultTitleString = strings.Notification_ChangedToSameWallpaper(compactAuthorName)
                    attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                }
            case let .giftCode(_, _, _, boostPeerId, _, currency, amount, _, _, text, entities):
                if !forAdditionalServiceMessage, let text {
                    let mutableAttributedString = NSMutableAttributedString(attributedString: stringWithAppliedEntities(text, entities: entities ?? [], baseColor: primaryTextColor, linkColor: primaryTextColor, baseFont: titleFont, linkFont: titleBoldFont, boldFont: titleBoldFont, italicFont: titleFont, boldItalicFont: titleBoldFont, fixedFont: titleFont, blockQuoteFont: titleFont, underlineLinks: false, message: message._asMessage()))
                    attributedString = mutableAttributedString
                } else if boostPeerId == nil, let currency, let amount {
                    if !forAdditionalServiceMessage {
                        attributedString = NSAttributedString(string: strings.Notification_Gift, font: titleFont, textColor: primaryTextColor)
                    } else {
                        let price = formatCurrencyAmount(amount, currency: currency)
                        if message.author?.id == accountPeerId {
                            attributedString = addAttributesToStringWithRanges(strings.Notification_PremiumGift_SentYou(price)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                        } else {
                            var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                            attributes[1] = boldAttributes
                            attributedString = addAttributesToStringWithRanges(strings.Notification_PremiumGift_Sent(compactAuthorName, price)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                        }
                    }
                } else {
                    attributedString = NSAttributedString(string: strings.Notification_GiftLink, font: titleFont, textColor: primaryTextColor)
                }
            case let .giveawayLaunched(stars):
                var isGroup = false
                let messagePeer = message.peers[message.id.peerId]
                if let channel = messagePeer as? TelegramChannel, case .group = channel.info {
                    isGroup = true
                }
                let resultTitleString: PresentationStrings.FormattedString
                if let stars {
                    let starsString = strings.Notification_StarsGiveawayStarted_Stars(Int32(clamping: stars))
                    resultTitleString = isGroup ? strings.Notification_StarsGiveawayStartedGroup(compactAuthorName, starsString) : strings.Notification_StarsGiveawayStarted(compactAuthorName, starsString)
                } else {
                    resultTitleString = isGroup ? strings.Notification_GiveawayStartedGroup(compactAuthorName) : strings.Notification_GiveawayStarted(compactAuthorName)
                }
                attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
            case .joinedChannel:
                attributedString = NSAttributedString(string: strings.Notification_ChannelJoinedByYou, font: titleBoldFont, textColor: primaryTextColor)
            case let .giveawayResults(winners, unclaimed, stars):
                var isGroup = false
                let messagePeer = message.peers[message.id.peerId]
                if let channel = messagePeer as? TelegramChannel, case .group = channel.info {
                    isGroup = true
                }
                if winners == 0 {
                    if stars {
                        attributedString = parseMarkdownIntoAttributedString(isGroup ? strings.Notification_StarsGiveawayResultsNoWinners_Group : strings.Notification_StarsGiveawayResultsNoWinners, attributes: MarkdownAttributes(body: bodyAttributes, bold: boldAttributes, link: bodyAttributes, linkAttribute: { _ in return nil }))
                    } else {
                        attributedString = parseMarkdownIntoAttributedString(isGroup ? strings.Notification_GiveawayResultsNoWinners_Group(unclaimed) : strings.Notification_GiveawayResultsNoWinners(unclaimed), attributes: MarkdownAttributes(body: bodyAttributes, bold: boldAttributes, link: bodyAttributes, linkAttribute: { _ in return nil }))
                    }
                } else if unclaimed > 0 {
                    let winnersString = parseMarkdownIntoAttributedString(strings.Notification_GiveawayResultsMixedWinners(winners), attributes: MarkdownAttributes(body: bodyAttributes, bold: boldAttributes, link: bodyAttributes, linkAttribute: { _ in return nil }))
                    let unclaimedString = parseMarkdownIntoAttributedString(isGroup ? strings.Notification_GiveawayResultsMixedUnclaimed_Group(unclaimed) : strings.Notification_GiveawayResultsMixedUnclaimed(unclaimed), attributes: MarkdownAttributes(body: bodyAttributes, bold: boldAttributes, link: bodyAttributes, linkAttribute: { _ in return nil }))
                    let combinedString = NSMutableAttributedString(attributedString: winnersString)
                    combinedString.append(NSAttributedString(string: "\n"))
                    combinedString.append(unclaimedString)
                    attributedString = combinedString
                } else {
                    attributedString = parseMarkdownIntoAttributedString(strings.Notification_GiveawayResults(winners), attributes: MarkdownAttributes(body: bodyAttributes, bold: boldAttributes, link: bodyAttributes, linkAttribute: { _ in return nil }))
                }
            case let .boostsApplied(boosts):
                if message.author?.id == accountPeerId {
                    if boosts == 1 {
                        attributedString = NSAttributedString(string: strings.Notification_Boost_SingleYou, font: titleFont, textColor: primaryTextColor)
                    } else {
                        let boostsString = strings.Notification_Boost_Times(boosts)
                        attributedString = NSAttributedString(string: strings.Notification_Boost_MultipleYou(boostsString).string, font: titleFont, textColor: primaryTextColor)
                    }
                } else {
                    let peerName = message.author?.compactDisplayTitle ?? ""
                    if boosts == 1 {
                        let resultTitleString = strings.Notification_Boost_Single(peerName)
                        attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    } else {
                        let boostsString = strings.Notification_Boost_Times(boosts)
                        let resultTitleString = strings.Notification_Boost_Multiple(peerName, boostsString)
                        attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    }
                }
            case let .paymentRefunded(peerId, currency, totalAmount, _, _):
                let patternString = strings.Notification_Refund
                
                let mutableString = NSMutableAttributedString()
                mutableString.append(NSAttributedString(string: patternString, font: titleFont, textColor: primaryTextColor))
                
                var range = NSRange(location: NSNotFound, length: 0)
                range = (mutableString.string as NSString).range(of: "{amount}")
                if range.location != NSNotFound {
                    if currency == "TON" {
                        let amountAttributedString = NSMutableAttributedString(string: "#\(formatTonAmountText(totalAmount, dateTimeFormat: dateTimeFormat))", font: titleBoldFont, textColor: primaryTextColor)
                        if let range = amountAttributedString.string.range(of: "#") {
                            amountAttributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: true)), range: NSRange(range, in: amountAttributedString.string))
                            amountAttributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: amountAttributedString.string))
                        }
                        mutableString.replaceCharacters(in: range, with: amountAttributedString)
                    } else if currency == "XTR" {
                        let amountAttributedString = NSMutableAttributedString(string: "#\(totalAmount)", font: titleBoldFont, textColor: primaryTextColor)
                        if let range = amountAttributedString.string.range(of: "#") {
                            amountAttributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: amountAttributedString.string))
                            amountAttributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: amountAttributedString.string))
                        }
                        mutableString.replaceCharacters(in: range, with: amountAttributedString)
                    } else {
                        mutableString.replaceCharacters(in: range, with: NSAttributedString(string: formatCurrencyAmount(totalAmount, currency: currency), font: titleBoldFont, textColor: primaryTextColor))
                    }
                }
                range = (mutableString.string as NSString).range(of: "{name}")
                if range.location != NSNotFound {
                    let peerName = message.peers[peerId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                    mutableString.replaceCharacters(in: range, with: NSAttributedString(string: peerName, font: titleBoldFont, textColor: primaryTextColor))
                    mutableString.addAttribute(NSAttributedString.Key(TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: peerId, mention: ""), range: NSMakeRange(range.location, (peerName as NSString).length))
                }
                attributedString = mutableString
            case .prizeStars:
                attributedString = NSAttributedString(string: strings.Notification_StarsPrize, font: titleFont, textColor: primaryTextColor)
            case let .starGift(gift, _, text, entities, _, _, _, _, _, upgradeStars, _, isPrepaidUpgrade, _, peerId, senderId, _, _, _, upgradeSeparate, isAuctionAcquired, _, _):
                if !forAdditionalServiceMessage {
                    if let text {
                        let mutableAttributedString = NSMutableAttributedString(attributedString: stringWithAppliedEntities(text, entities: entities ?? [], baseColor: primaryTextColor, linkColor: primaryTextColor, baseFont: titleFont, linkFont: titleBoldFont, boldFont: titleBoldFont, italicFont: titleFont, boldItalicFont: titleBoldFont, fixedFont: titleFont, blockQuoteFont: titleFont, underlineLinks: false, message: message._asMessage()))
                        attributedString = mutableAttributedString
                    } else {
                        if isPrepaidUpgrade {
                            let starsPrice = strings.Notification_PrepaidGiftUpgrade_Stars(Int32(clamping: upgradeStars ?? 0))
                            attributedString = NSAttributedString(string: strings.Notification_PrepaidGiftUpgrade(starsPrice).string, font: titleFont, textColor: primaryTextColor)
                        } else {
                            attributedString = NSAttributedString(string: strings.Notification_Gift, font: titleFont, textColor: primaryTextColor)
                        }
                    }
                } else if case let .generic(gift) = gift {
                    var finalPrice = gift.price
                    if let upgradeStars, !upgradeSeparate {
                        finalPrice += upgradeStars
                    }
                    let starsPrice = strings.Notification_StarsGift_Stars(Int32(clamping: finalPrice))
                    var authorName = compactAuthorName
                    var peerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                    if message.id.peerId.namespace == Namespaces.Peer.CloudUser && message.id.peerId.id._internalGetInt64Value() == 777000 {
                        authorName = strings.Notification_StarsGift_UnknownUser
                        peerIds = []
                    }
                    if isAuctionAcquired {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_GiftAuction_Acquired(starsPrice)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    } else if message.id.peerId.isTelegramNotifications && senderId == nil {
                        attributedString = NSAttributedString(string: strings.Notification_StarsGift_SentSomeone, font: titleFont, textColor: primaryTextColor)
                    } else if message.id.peerId == accountPeerId {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Self_Bought(starsPrice)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    } else if message.author?.id == accountPeerId {
                        if isPrepaidUpgrade, let peerId {
                            peerIds = [(1, peerId)]
                            var peerName = ""
                            if let name = message.peers[peerId].flatMap(EnginePeer.init)?.compactDisplayTitle {
                                peerName = name
                            }
                            let starsPrice = strings.Notification_StarsGift_Stars(Int32(clamping: upgradeStars ?? 0))
                            if let senderId, senderId != accountPeerId {
                                if senderId == peerId {
                                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                    attributes[0] = boldAttributes
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_SentUpgradeYouUnknown(starsPrice, peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                } else {
                                    var otherPeerName = ""
                                    if let name = message.peers[senderId].flatMap(EnginePeer.init)?.compactDisplayTitle {
                                        otherPeerName = name
                                    }
                                    peerIds = [(1, peerId), (2, senderId)]
                                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                    attributes[0] = boldAttributes
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_SentUpgradeYouOther(starsPrice, peerName, otherPeerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                }
                            } else {
                                var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                attributes[0] = boldAttributes
                                attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_SentUpgradeYou(starsPrice, peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                            }
                        } else {
                            attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_SentYou(starsPrice)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                        }
                    } else if let peerId {
                        if isPrepaidUpgrade {
                            peerIds = [(1, peerId)]
                            let starsPrice = strings.Notification_StarsGift_Stars(Int32(clamping: upgradeStars ?? 0))
                            var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                            attributes[0] = boldAttributes
                            attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_SentUpgrade(authorName, starsPrice)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                        } else {
                            peerIds = [(1, peerId)]
                            var peerName = ""
                            if let name = message.peers[peerId].flatMap(EnginePeer.init)?.compactDisplayTitle {
                                peerName = name
                            }
                            if let senderId {
                                peerIds.insert((0, senderId), at: 0)
                                if let name = message.peers[senderId].flatMap(EnginePeer.init)?.compactDisplayTitle {
                                    authorName = name
                                }
                            }
                            var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                            attributes[2] = boldAttributes
                            attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Channel_Sent(authorName, peerName, starsPrice)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                        }
                    } else {
                        var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                        attributes[1] = boldAttributes
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Sent(authorName, starsPrice)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                }
            case let .starGiftUnique(gift, isUpgrade, _, _, _, _, _, isPrepaidUpgrade, peerId, senderId, _, resaleStars, _, _, _, assigned, fromOffer, _, isCrafted, text, entities, nameHidden):
                if case let .unique(gift) = gift {
                    if !forAdditionalServiceMessage, let text, !text.isEmpty {
                        attributedString = stringWithAppliedEntities(text, entities: entities ?? [], baseColor: primaryTextColor, linkColor: primaryTextColor, baseFont: titleFont, linkFont: titleBoldFont, boldFont: titleBoldFont, italicFont: titleFont, boldItalicFont: titleBoldFont, fixedFont: titleFont, blockQuoteFont: titleFont, underlineLinks: false, message: message._asMessage())
                    } else if let messagePeer = message.peers[message.id.peerId] {
                        var peerName = EnginePeer(messagePeer).compactDisplayTitle
                        var peerIds: [(Int, EnginePeer.Id?)] = [(0, messagePeer.id)]
                        if isUpgrade {
                            if message.id.peerId.isTelegramNotifications {
                                attributedString = NSAttributedString(string: strings.Notification_StarsGift_UpgradeChannel, font: titleFont, textColor: primaryTextColor)
                            } else if message.id.peerId == accountPeerId {
                                attributedString = NSAttributedString(string: strings.Notification_StarsGift_UpgradeSelf, font: titleFont, textColor: primaryTextColor)
                            } else if message.author?.id == accountPeerId {
                                let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                if isPrepaidUpgrade {
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_UpgradePrepaidYou(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                } else {
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_UpgradeYou(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                }
                            } else {
                                let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                if isPrepaidUpgrade {
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_UpgradePrepaid(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                } else {
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Upgrade(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                }
                            }
                        } else {
                            if message.id.peerId == accountPeerId, assigned, let resaleStars {
                                // An on-chain purchase (a fixed sale, or an accepted on-chain offer, `from_offer`): the
                                // gift is assigned to the profile and carries what it was bought for. Without the
                                // amount, `assigned` is only the gift being attached to the profile.
                                let starsString: String
                                switch resaleStars.currency {
                                case .stars:
                                    starsString = strings.Notification_StarsGift_Bought_Stars(Int32(clamping: resaleStars.amount.value))
                                case .ton:
                                    starsString = formatTonAmountText(resaleStars.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                                }
                                attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_BoughtForYouself(starsString)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                            } else if fromOffer, let resaleStars {
                                let starsString: String
                                switch resaleStars.currency {
                                case .stars:
                                    starsString = strings.Notification_StarsGiftOffer_Accepted_Stars(Int32(clamping: resaleStars.amount.value))
                                case .ton:
                                    starsString = formatTonAmountText(resaleStars.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                                }
                                let giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                                var peerName = ""
                                if let name = message.peers[message.id.peerId].flatMap(EnginePeer.init)?.compactDisplayTitle {
                                    peerName = name
                                }
                                if message.author?.id == accountPeerId {
                                    let peerIds: [(Int, EnginePeer.Id?)] = [(1, message.id.peerId)]
                                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                    attributes[0] = boldAttributes
                                    attributes[2] = boldAttributes
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_AcceptedYou(giftTitle, peerName, starsString)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                } else {
                                    let peerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                    attributes[1] = boldAttributes
                                    attributes[2] = boldAttributes
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_Accepted(peerName, giftTitle, starsString)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                }
                            } else if message.id.peerId == accountPeerId && assigned {
                                let attributes: [Int: MarkdownAttributeSet] = [0: boldAttributes]
                                let giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                                attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Assigned(giftTitle)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                            } else if !"".isEmpty, nameHidden && senderId != accountPeerId && message.author?.id != accountPeerId {
                                attributedString = NSAttributedString(string: strings.Notification_StarsGift_SentSomeone, font: titleFont, textColor: primaryTextColor)
                            } else if message.id.peerId.isTelegramNotifications && senderId == nil {
                                attributedString = NSAttributedString(string: strings.Notification_StarsGift_SentSomeone, font: titleFont, textColor: primaryTextColor)
                            } else if message.author?.id == accountPeerId {
                                if let resaleStars {
                                    let starsString: String
                                    switch resaleStars.currency {
                                    case .stars:
                                        starsString = strings.Notification_StarsGift_Bought_Stars(Int32(clamping: resaleStars.amount.value))
                                    case .ton:
                                        starsString = formatTonAmountText(resaleStars.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                                    }
                                    if message.id.peerId == accountPeerId {
                                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_BoughtForYouself(starsString)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                                    } else {
                                        let giftTitle = "\(gift.title) #\(presentationStringsFormattedNumber(gift.number, dateTimeFormat.groupingSeparator))"
                                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_BoughtYou(giftTitle, starsString)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes, 1: boldAttributes])
                                    }
                                } else {
                                    if isCrafted {
                                        attributedString = NSAttributedString(string: strings.Notification_StarsGift_Crafted, font: titleFont, textColor: primaryTextColor)
                                    } else {
                                        attributedString = NSAttributedString(string: strings.Notification_StarsGift_TransferYou, font: titleFont, textColor: primaryTextColor)
                                    }
                                }
                            } else if let senderId, let peer = message.peers[senderId] {
                                if let peerId, let targetPeer = message.peers[peerId] {
                                    if senderId == accountPeerId {
                                        peerName = EnginePeer(targetPeer).compactDisplayTitle
                                        peerIds = [(0, peerId)]
                                        let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_TransferToChannelYou(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                    } else {
                                        let targetPeerName = EnginePeer(targetPeer).compactDisplayTitle
                                        peerName = EnginePeer(peer).compactDisplayTitle
                                        peerIds = [(0, peer.id), (1, targetPeer.id)]
                                        let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_TransferToChannel(peerName, targetPeerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                    }
                                } else {
                                    peerName = EnginePeer(peer).compactDisplayTitle
                                    peerIds = [(0, senderId)]
                                    let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Transfer(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                }
                            } else {
                                var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                                if let resaleStars {
                                    let starsString: String
                                    switch resaleStars.currency {
                                    case .stars:
                                        starsString = strings.Notification_StarsGift_Bought_Stars(Int32(clamping: resaleStars.amount.value))
                                    case .ton:
                                        starsString = formatTonAmountText(resaleStars.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                                    }
                                    let giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                                    attributes[1] = boldAttributes
                                    attributes[2] = boldAttributes
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Bought(peerName, giftTitle, starsString)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                } else {
                                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Transfer(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                                }
                            }
                        }
                    }
                }
            case let .paidMessagesRefunded(_, stars):
                let starsString = strings.Notification_PaidMessageRefund_Stars(Int32(clamping: stars))
                
                var isOutgoing = false
                var messagePeer: EnginePeer?
                if message.author?.id == accountPeerId, let messagePeerValue = message.peers[message.id.peerId] {
                    isOutgoing = true
                    messagePeer = EnginePeer(messagePeerValue)
                } else if message.id.peerId.namespace == Namespaces.Peer.CloudChannel, let peer = message.peers[message.id.peerId] as? TelegramChannel, peer.isMonoForum {
                    if let author = message.author, let threadId = message.threadId, let threadPeer = message.peers[EnginePeer.Id(threadId)], author.id != threadPeer.id {
                        if case .channel = author {
                            var isUser = true
                            if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                                if peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                                    isUser = false
                                }
                            }
                            
                            if isUser {
                                messagePeer = author
                            } else {
                                messagePeer = EnginePeer(threadPeer)
                                isOutgoing = true
                            }
                        } else {
                            isOutgoing = true
                            messagePeer = EnginePeer(threadPeer)
                        }
                    }
                }
                
                if isOutgoing, let messagePeer {
                    let peerName = messagePeer.compactDisplayTitle
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(1, messagePeer.id)])
                    attributes[0] = boldAttributes
                    let resultString = strings.Notification_PaidMessageRefundYou(starsString, peerName)
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: attributes)
                } else {
                    let peerName = message.author?.compactDisplayTitle ?? ""
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    attributes[1] = boldAttributes
                    let resultString = strings.Notification_PaidMessageRefund(peerName, starsString)
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: attributes)
                }
            case let .paidMessagesPriceEdited(stars, broadcastMessagesAllowed):
                let starsString = strings.Notification_PaidMessagePriceChanged_Stars(Int32(clamping: stars))
                if message.author?.id == accountPeerId {
                    let resultString: PresentationStrings.FormattedString
                    resultString = strings.Notification_PaidMessagePriceChangedYou(starsString)
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                } else {
                    let peerName = message.author?.compactDisplayTitle ?? ""
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    attributes[1] = boldAttributes
                    let resultString: PresentationStrings.FormattedString
                    
                    if broadcastMessagesAllowed {
                        if stars == 0 {
                            resultString = strings.Notification_ChannelMessagePriceZeroChanged(peerName)
                        } else {
                            var rawString = strings.Notification_ChannelMessagePriceChanged(Int32(stars))
                            rawString = rawString.replacingOccurrences(of: "{name}", with: peerName)
                            resultString = PresentationStrings.FormattedString(string: rawString, ranges: [])
                        }
                    } else {
                        if let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
                            resultString = strings.Notification_ChannelMessageDisabled(peerName)
                        } else {
                            resultString = strings.Notification_PaidMessagePriceChanged(peerName, starsString)
                        }
                    }
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: attributes)
                }
            case let .todoCompletions(completed, incompleted):
                var todo: TelegramMediaTodo?
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        for media in message.media {
                            if let media = media as? TelegramMediaTodo {
                                todo = media
                            }
                        }
                    }
                }
                
                var taskTitle: String?
                if let todo {
                    if let completedTaskId = completed.first, let completedTask = todo.items.first(where: { $0.id == completedTaskId }) {
                        taskTitle = completedTask.text
                    } else if let incompletedTaskId = incompleted.first, let incompletedTask = todo.items.first(where: { $0.id == incompletedTaskId }) {
                        taskTitle = incompletedTask.text
                    }
                }
                if let taskTitleValue = taskTitle, taskTitleValue.count > 20 {
                    taskTitle = taskTitleValue.prefix(20) + "…"
                }
                
                if message.author?.id == accountPeerId {
                    let resultString: PresentationStrings.FormattedString
                    if completed.count > 1 || (completed.count == 1 && taskTitle == nil) {
                        resultString = strings.Notification_TodoMultipleYou(strings.Notification_TodoTasksDone(Int32(completed.count)))
                    } else if let _ = completed.first {
                        resultString = strings.Notification_TodoCompletedYou(taskTitle ?? "")
                    } else if incompleted.count > 1 || (incompleted.count == 1 && taskTitle == nil) {
                        resultString = strings.Notification_TodoMultipleYou(strings.Notification_TodoTasksUndone(Int32(incompleted.count)))
                    } else if let _ = incompleted.first {
                        resultString = strings.Notification_TodoIncompletedYou(taskTitle ?? "")
                    } else {
                        resultString = strings.Notification_TodoCompletedYou("")
                    }
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                } else {
                    let peerName = message.author?.compactDisplayTitle ?? ""
                    
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    attributes[1] = boldAttributes
                    
                    let resultString: PresentationStrings.FormattedString
                    if completed.count > 1 || (completed.count == 1 && taskTitle == nil) {
                        resultString = strings.Notification_TodoMultiple(peerName, strings.Notification_TodoTasksDone(Int32(completed.count)))
                    } else if let _ = completed.first {
                        resultString = strings.Notification_TodoCompleted(peerName, taskTitle ?? "")
                    } else if incompleted.count > 1 || (incompleted.count == 1 && taskTitle == nil) {
                        resultString = strings.Notification_TodoMultiple(peerName, strings.Notification_TodoTasksUndone(Int32(incompleted.count)))
                    } else if let _ = incompleted.first {
                        resultString = strings.Notification_TodoIncompleted(peerName, taskTitle ?? "")
                    } else {
                        resultString = strings.Notification_TodoCompleted(peerName, "")
                    }
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: attributes)
                }
            case let .todoAppendTasks(tasks):
                var todoTitle = "DELETED"
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        for media in message.media {
                            if let todo = media as? TelegramMediaTodo {
                                todoTitle = todo.text
                            }
                        }
                    }
                }
                if todoTitle.count > 20 {
                    todoTitle = todoTitle.prefix(20) + "…"
                }
                if message.author?.id == accountPeerId {
                    let resultString: PresentationStrings.FormattedString
                    if tasks.count == 1, let task = tasks.first {
                        var taskTitle = task.text
                        if taskTitle.count > 20 {
                            taskTitle = taskTitle.prefix(20) + "…"
                        }
                        resultString = strings.Notification_TodoAddedTaskYou(taskTitle, todoTitle)
                    } else {
                        resultString = strings.Notification_TodoAddedMultipleTasksYou(strings.Notification_TodoAddedTasks(Int32(tasks.count)), todoTitle)
                    }
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes, 1: boldAttributes])
                } else {
                    let peerName = message.author?.compactDisplayTitle ?? ""
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    attributes[1] = boldAttributes
                    attributes[2] = boldAttributes
                    
                    let resultString: PresentationStrings.FormattedString
                    if tasks.count == 1, let task = tasks.first {
                        var taskTitle = task.text
                        if taskTitle.count > 20 {
                            taskTitle = taskTitle.prefix(20) + "…"
                        }
                        resultString = strings.Notification_TodoAddedTask(peerName, taskTitle, todoTitle)
                    } else {
                        resultString = strings.Notification_TodoAddedMultipleTasks(peerName, strings.Notification_TodoAddedTasks(Int32(tasks.count)), todoTitle)
                    }
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: attributes)
                }
            case let .suggestedPostApprovalStatus(status):
                var messageText = ""
                for attribute in message.attributes {
                    if let attribute = attribute as? ReplyMessageAttribute, let message = message.associatedMessages[attribute.messageId] {
                        messageText = message.text
                    }
                }
                
                let _ = messageText
                
                let string: String
                if !message.flags.contains(.Incoming) {
                    switch status {
                    case .approved:
                        string = strings.Chat_PostApproval_Status_AdminApproved
                    case .rejected:
                        string = strings.Chat_PostApproval_Status_AdminRejected
                    }
                } else {
                    switch status {
                    case .approved:
                        string = strings.Chat_PostApproval_Status_UserApproved
                    case .rejected:
                        string = strings.Chat_PostApproval_Status_UserRejected
                    }
                }
                attributedString = NSAttributedString(string: string, font: titleFont, textColor: primaryTextColor)
            case let .suggestedPostSuccess(amount):
                var isUser = true
                var channelName: String = ""
                if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                    channelName = peer.title
                    if peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                        isUser = false
                    }
                }
                let _ = isUser
                
                let amountString: String
                switch amount.currency {
                case .stars:
                    amountString = strings.Chat_PostApproval_DetailStatus_StarsAmount(Int32((amount.amount.value == 1 && amount.amount.nanos == 0) ? 1 : 100)).replacingOccurrences(of: "#", with: "\(amount.amount)")
                case .ton:
                    amountString = strings.Chat_PostApproval_DetailStatus_TonAmount(Int32((amount.amount.value == 1 * 1_000_000_000) ? 1 : 100)).replacingOccurrences(of: "#", with: "\(formatTonAmountText(amount.amount.value, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 3))")
                }
                attributedString = parseMarkdownIntoAttributedString(strings.Chat_PostApproval_DetailStatus_PostedPaid("\(channelName)", amountString).string, attributes: MarkdownAttributes(body: bodyAttributes, bold: boldAttributes, link: bodyAttributes, linkAttribute: { _ in return nil }))
            case let .suggestedPostRefund(info):
                var isUser = true
                var channelName: String = ""
                if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                    channelName = peer.title
                    if peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                        isUser = false
                    }
                }
                let _ = channelName
                
                if info.isUserInitiated {
                    if isUser {
                        attributedString = NSAttributedString(string: strings.Chat_PostApproval_DetailStatus_UserFailedRefunded, font: titleFont, textColor: primaryTextColor)
                    } else {
                        attributedString = NSAttributedString(string: strings.Chat_PostApproval_DetailStatus_AdminFailedRefunded, font: titleFont, textColor: primaryTextColor)
                    }
                } else {
                    attributedString = NSAttributedString(string: strings.Chat_PostApproval_DetailStatus_FailedDeleted, font: titleFont, textColor: primaryTextColor)
                }
            case let .giftTon(currency, amount, _, _, _):
                attributedString = nil
                if !forAdditionalServiceMessage {
                    attributedString = NSAttributedString(string: strings.Notification_Gift, font: titleFont, textColor: primaryTextColor)
                } else {
                    let price = formatCurrencyAmount(amount, currency: currency)
                    if message.author?.id == accountPeerId {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_SentYou(price)._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
                    } else {
                        var authorName = compactAuthorName
                        var peerIds: [(Int, EnginePeer.Id?)] = [(0, message.author?.id)]
                        if message.id.peerId.namespace == Namespaces.Peer.CloudUser && message.id.peerId.id._internalGetInt64Value() == 777000 {
                            authorName = strings.Notification_StarsGift_UnknownUser
                            peerIds = []
                        }
                        var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                        attributes[1] = boldAttributes
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGift_Sent(authorName, price)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                }
            case let .walletTonConnectRequest(flags, _, _, _, _, dappName):
                let text: String
                //TODO:
                if flags & (1 << 3) != 0 {
                    text = dappName.map { "Wallet request from \($0) declined" } ?? "Wallet request declined"
                } else if flags & (1 << 2) != 0 {
                    text = dappName.map { "Wallet request from \($0) accepted" } ?? "Wallet request accepted"
                } else {
                    text = dappName.map { "Wallet request from \($0)" } ?? "Wallet request"
                }
                attributedString = NSAttributedString(string: text, font: titleFont, textColor: primaryTextColor)
            case let .gramTransfer(amount, _, _, _, _, onrampProviderName):
                let amountText = formatTonAmountText(
                    amount,
                    dateTimeFormat: dateTimeFormat,
                    maxDecimalPositions: 3,
                    formatString: strings.Currency_Grams
                )
                let text: String
                if message.effectivelyIncoming(accountPeerId) {
                    if message.id.peerId.isTelegramNotifications {
                        if let onrampProviderName, !onrampProviderName.isEmpty {
                            text = strings.Notification_GramTransferReceived(amountText).string
                        } else {
                            text = strings.Notification_GramTransferUnknown(amountText).string
                        }
                    } else {
                        text = strings.Notification_GramTransfer(compactAuthorName, amountText).string
                    }
                } else {
                    let conversationPeerName = message.peers[message.id.peerId].flatMap(EnginePeer.init)?.compactDisplayTitle ?? compactAuthorName
                    text = strings.Notification_GramTransferYou(conversationPeerName, amountText).string
                }
                attributedString = NSAttributedString(string: text, font: titleFont, textColor: primaryTextColor)
            case let .starGiftPurchaseOffer(gift, amount, _, _, _):
                let peerName = message.peers[message.id.peerId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                                
                let giftTitle: String
                if case let .unique(gift) = gift {
                    giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                } else {
                    giftTitle = ""
                }
                
                let peerIds: [(Int, EnginePeer.Id?)] = [(0, message.id.peerId)]
                var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                attributes[1] = boldAttributes
                attributes[2] = boldAttributes
                
                if message.author?.id == accountPeerId {
                    let priceString: String
                    switch amount.currency {
                    case .stars:
                        priceString = strings.Notification_StarsGiftOffer_OfferYou_Stars(Int32(clamping: amount.amount.value))
                    case .ton:
                        priceString = formatTonAmountText(amount.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                    }
                    
                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_OfferYou(peerName, priceString, giftTitle)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                } else {
                    let priceString: String
                    switch amount.currency {
                    case .stars:
                        priceString = strings.Notification_StarsGiftOffer_Offer_Stars(Int32(clamping: amount.amount.value))
                    case .ton:
                        priceString = formatTonAmountText(amount.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                    }
                    
                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_Offer(peerName, priceString, giftTitle)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                }
            case let .starGiftPurchaseOfferDeclined(gift, amount, hasExpired):
                let peerName = message.peers[message.id.peerId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                let peerIds: [(Int, EnginePeer.Id?)] = [(0, message.id.peerId)]
                
                let giftTitle: String
                if case let .unique(gift) = gift {
                    giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                } else {
                    giftTitle = ""
                }
                
                if hasExpired {
                    if message.author?.id == accountPeerId {
                        let priceString: String
                        switch amount.currency {
                        case .stars:
                            priceString = strings.Notification_StarsGiftOffer_ExpiredYou_Stars(Int32(clamping: amount.amount.value))
                        case .ton:
                            priceString = formatTonAmountText(amount.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                        }
                        
                        var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                        attributes[1] = boldAttributes
                        attributes[2] = boldAttributes
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_ExpiredYou(peerName, giftTitle, priceString)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    } else {
                        let priceString: String
                        switch amount.currency {
                        case .stars:
                            priceString = strings.Notification_StarsGiftOffer_Expired_Stars(Int32(clamping: amount.amount.value))
                        case .ton:
                            priceString = formatTonAmountText(amount.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                        }
                        
                        let timeString = ""
                        
                        var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                        attributes[1] = boldAttributes
                        attributes[2] = boldAttributes
                        attributes[3] = boldAttributes
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_Expired(peerName, giftTitle, timeString, priceString)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                } else {
                    if message.author?.id == accountPeerId {
                        let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_RejectedYou(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    } else {
                        let priceString: String
                        switch amount.currency {
                        case .stars:
                            priceString = strings.Notification_StarsGiftOffer_Rejected_Stars(Int32(clamping: amount.amount.value))
                        case .ton:
                            priceString = formatTonAmountText(amount.amount.value, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                        }
                        
                        var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                        attributes[1] = boldAttributes
                        attributes[2] = boldAttributes
                        attributedString = addAttributesToStringWithRanges(strings.Notification_StarsGiftOffer_Rejected(peerName, giftTitle, priceString)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                }
            case let .groupCreatorChange(groupCreatorChange):
                var targetName = ""
                if let peer = message.peers[groupCreatorChange.targetPeerId] {
                    targetName = EnginePeer(peer).displayTitle(strings: strings, displayOrder: nameDisplayOrder)
                }
                switch groupCreatorChange.kind {
                case .pending:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_GroupCreatorChangePending(authorName, targetName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id), (1, groupCreatorChange.targetPeerId)]))
                case .applied:
                    attributedString = addAttributesToStringWithRanges(strings.Notification_GroupCreatorChangeApplied(authorName, targetName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id), (1, groupCreatorChange.targetPeerId)]))
                }
            case let .copyProtectionToggle(previousValue, newValue):
                if previousValue == newValue && newValue {
                    attributedString = NSAttributedString(string: strings.Notification_CopyProtection_StillEnabled, font: titleFont, textColor: primaryTextColor)
                } else if message.author?.id == accountPeerId {
                    if newValue {
                        attributedString = NSAttributedString(string: strings.Notification_CopyProtection_EnabledYou, font: titleFont, textColor: primaryTextColor)
                    } else {
                        attributedString = NSAttributedString(string: strings.Notification_CopyProtection_DisabledYou, font: titleFont, textColor: primaryTextColor)
                    }
                } else {
                    let peerName = message.peers[message.id.peerId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                    let peerIds: [(Int, EnginePeer.Id?)] = [(0, message.id.peerId)]
                    let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                    if newValue {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_CopyProtection_Enabled(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    } else {
                        attributedString = addAttributesToStringWithRanges(strings.Notification_CopyProtection_Disabled(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                    }
                }
            case .copyProtectionRequest:
                let peerName = message.peers[message.id.peerId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                if message.author?.id == accountPeerId {
                    attributedString = NSAttributedString(string: strings.Notification_CopyProtection_RequestYou, font: titleFont, textColor: primaryTextColor)
                } else {
                    attributedString = NSAttributedString(string: strings.Notification_CopyProtection_Request(peerName).string, font: titleFont, textColor: primaryTextColor)
                }
            case let .botInvite(inviterId):
                let inviter = message.peers[inviterId].map { EnginePeer($0).compactDisplayTitle }
                let isBotChat = (message.peers[message.id.peerId] as? TelegramUser)?.botInfo != nil
                if let inviter {
                    let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, inviterId)])
                    let resultString = isBotChat ? strings.Notification_BotInvite_Invited(inviter) : strings.Notification_BotInvite_UserInvited(inviter)
                    attributedString = addAttributesToStringWithRanges(resultString._tuple, body: bodyAttributes, argumentAttributes: attributes)
                } else {
                    attributedString = NSAttributedString(string: isBotChat ? strings.Notification_BotInvite_InvitedUnknown : strings.Notification_BotInvite_UserInvitedUnknown, font: titleFont, textColor: primaryTextColor)
                }
            case let .managedBotCreated(botId):
                let peerName = message.peers[botId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                let peerIds: [(Int, EnginePeer.Id?)] = [(0, botId)]
                let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: peerIds)
                attributedString = addAttributesToStringWithRanges(strings.Notification_ManagedBotCreated(peerName)._tuple, body: bodyAttributes, argumentAttributes: attributes)
            case let .pollOptionAppended(option):
                let optionEntities = option.entities.filter { entity in
                    switch entity.type {
                    case .Spoiler, .CustomEmoji:
                        return true
                    default:
                        return false
                    }
                }
                if message.author?.id == accountPeerId {
                    var optionText = option.text
                    if optionText.count > 20 {
                        optionText = optionText.prefix(20) + "…"
                    }
                    let resultString = strings.Notification_PollAddedOptionYou(optionText)
                    let stringWithRanges = resultString._tuple
                    let resultAttributedString = NSMutableAttributedString(attributedString: addAttributesToStringWithRanges(stringWithRanges, body: bodyAttributes, argumentAttributes: [0: boldAttributes, 1: boldAttributes]))
                    if let optionRange = serviceMessageArgumentRange(index: 0, value: optionText, in: stringWithRanges) {
                        addServiceMessageTextEntities(optionEntities, to: resultAttributedString, text: optionText, range: optionRange, message: message)
                    }
                    attributedString = resultAttributedString
                } else {
                    let peerName = message.author?.compactDisplayTitle ?? ""
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    attributes[1] = boldAttributes
                    
                    var optionText = option.text
                    if optionText.count > 20 {
                        optionText = optionText.prefix(20) + "…"
                    }
                    let resultString = strings.Notification_PollAddedOption(peerName, optionText)
                    let stringWithRanges = resultString._tuple
                    let resultAttributedString = NSMutableAttributedString(attributedString: addAttributesToStringWithRanges(stringWithRanges, body: bodyAttributes, argumentAttributes: attributes))
                    if let optionRange = serviceMessageArgumentRange(index: 1, value: optionText, in: stringWithRanges) {
                        addServiceMessageTextEntities(optionEntities, to: resultAttributedString, text: optionText, range: optionRange, message: message)
                    }
                    attributedString = resultAttributedString
                }
            case let .pollOptionDeleted(option):
                let optionEntities = option.entities.filter { entity in
                    switch entity.type {
                    case .Spoiler, .CustomEmoji:
                        return true
                    default:
                        return false
                    }
                }
                if message.author?.id == accountPeerId {
                    var optionText = option.text
                    if optionText.count > 20 {
                        optionText = optionText.prefix(20) + "…"
                    }
                    let resultString = strings.Notification_PollDeletedOptionYou(optionText)
                    let stringWithRanges = resultString._tuple
                    let resultAttributedString = NSMutableAttributedString(attributedString: addAttributesToStringWithRanges(stringWithRanges, body: bodyAttributes, argumentAttributes: [0: boldAttributes, 1: boldAttributes]))
                    if let optionRange = serviceMessageArgumentRange(index: 0, value: optionText, in: stringWithRanges) {
                        addServiceMessageTextEntities(optionEntities, to: resultAttributedString, text: optionText, range: optionRange, message: message)
                    }
                    attributedString = resultAttributedString
                } else {
                    let peerName = message.author?.compactDisplayTitle ?? ""
                    var attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                    attributes[1] = boldAttributes
                    
                    var optionText = option.text
                    if optionText.count > 20 {
                        optionText = optionText.prefix(20) + "…"
                    }
                    let resultString = strings.Notification_PollDeletedOption(peerName, optionText)
                    let stringWithRanges = resultString._tuple
                    let resultAttributedString = NSMutableAttributedString(attributedString: addAttributesToStringWithRanges(stringWithRanges, body: bodyAttributes, argumentAttributes: attributes))
                    if let optionRange = serviceMessageArgumentRange(index: 1, value: optionText, in: stringWithRanges) {
                        addServiceMessageTextEntities(optionEntities, to: resultAttributedString, text: optionText, range: optionRange, message: message)
                    }
                    attributedString = resultAttributedString
                }
            case let .communityChanged(communityId):
                var communityName = ""
                let peerName = message.author?.compactDisplayTitle ?? ""
                if let communityId, let community = message.peers[communityId] as? TelegramCommunity {
                    communityName = community.title
                }
                var isGroup = false
                let messagePeer = message.peers[message.id.peerId]
                let isBot = messagePeer is TelegramUser
                if let channel = messagePeer as? TelegramChannel, case .group = channel.info {
                    isGroup = true
                }
                if message.author?.id == accountPeerId || !isGroup || isBot {
                    let rawText: String
                    if communityName.isEmpty {
                        if isBot {
                            rawText = strings.Notification_CommunityRemovedBot
                        } else if isGroup {
                            rawText = strings.Notification_CommunityRemovedGroupYou
                        } else {
                            rawText = strings.Notification_CommunityRemovedChannel
                        }
                    } else {
                        if isBot {
                            rawText = strings.Notification_CommunityAddedBot(communityName).string
                        } else if isGroup {
                            rawText = strings.Notification_CommunityAddedGroupYou(communityName).string
                        } else {
                            rawText = strings.Notification_CommunityAddedChannel(communityName).string
                        }
                    }
                    attributedString = NSAttributedString(string: rawText, font: titleFont, textColor: primaryTextColor)
                } else {
                    if communityName.isEmpty {
                        let attributes = peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)])
                        let stringWithRanges = strings.Notification_CommunityRemovedGroup(peerName)._tuple
                        attributedString = NSAttributedString(attributedString: addAttributesToStringWithRanges(stringWithRanges, body: bodyAttributes, argumentAttributes: attributes))
                    } else {
                        let rawText: String
                        if message.author?.id.namespace != Namespaces.Peer.CloudUser {
                            rawText = strings.Notification_CommunityAddedGroupUnknown(communityName).string
                        } else {
                            rawText = strings.Notification_CommunityAddedGroup(peerName, communityName).string
                        }
                        attributedString = NSAttributedString(string: rawText, font: titleFont, textColor: primaryTextColor)
                    }
                }
            case .joinedViaCommunity:
                if message.author?.id == accountPeerId {
                    attributedString = NSAttributedString(string: strings.Notification_JoinedGroupViaCommunityYou, font: titleFont, textColor: primaryTextColor)
                } else {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_JoinedGroupViaCommunity(authorName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.author?.id)]))
                }
            case .noPaidMessagesTokenUsed:
                let peerName = message.peers[message.id.peerId].flatMap { EnginePeer($0) }?.compactDisplayTitle ?? ""
                if message.author?.id == accountPeerId {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_NoPaidMessagesTokenUsedYou(peerName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.id.peerId)]))
                } else {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_NoPaidMessagesTokenUsed(peerName)._tuple, body: bodyAttributes, argumentAttributes: peerMentionsAttributes(primaryTextColor: primaryTextColor, peerIds: [(0, message.id.peerId)]))
                }
            case let .starGiftOnchainOffer(offer):
                // The buyer reads what they offered, the owner what they get: the offer less the fee, as on the card.
                let isBuyer = offer.flags.contains(.buyer)
                let priceString = formatTonAmountText(isBuyer ? offer.amount : offer.ownerAmount, dateTimeFormat: dateTimeFormat, formatString: strings.Currency_Grams)
                let giftTitle: String
                if case let .unique(gift) = offer.gift {
                    giftTitle = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                } else {
                    giftTitle = ""
                }
                var attributes: [Int: MarkdownAttributeSet] = [:]
                attributes[0] = boldAttributes
                attributes[1] = boldAttributes
                // A finished offer reads as its outcome: the chat shows this line for the status message the server
                // sends in reply to the offer's own one, and the chat list for either. An open one reads as the offer.
                let outcomeString: String?
                if offer.flags.contains(.accepted) {
                    outcomeString = isBuyer ? strings.Notification_StarGiftOnchainOffer_Outcome_AcceptedYou(priceString, giftTitle).string : strings.Notification_StarGiftOnchainOffer_Outcome_Sold(giftTitle, priceString).string
                } else if offer.flags.contains(.settled) {
                    outcomeString = nil
                } else if offer.flags.contains(.declined) {
                    outcomeString = isBuyer ? strings.Notification_StarGiftOnchainOffer_Outcome_DeclinedYou(priceString, giftTitle).string : strings.Notification_StarGiftOnchainOffer_Outcome_Declined
                } else if offer.flags.contains(.cancelled) {
                    outcomeString = isBuyer ? strings.Notification_StarGiftOnchainOffer_Outcome_WithdrawnYou(priceString, giftTitle).string : strings.Notification_StarGiftOnchainOffer_Outcome_Withdrawn(priceString, giftTitle).string
                } else if offer.flags.contains(.expired) {
                    outcomeString = isBuyer ? strings.Notification_StarGiftOnchainOffer_Outcome_ExpiredYou(priceString, giftTitle).string : strings.Notification_StarGiftOnchainOffer_Outcome_Expired(priceString, giftTitle).string
                } else {
                    outcomeString = nil
                }
                if let outcomeString {
                    attributedString = parseMarkdownIntoAttributedString(outcomeString, attributes: MarkdownAttributes(body: bodyAttributes, bold: boldAttributes, link: bodyAttributes, linkAttribute: { _ in return nil }))
                } else if isBuyer {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarGiftOnchainOffer_ListOfferYou(priceString, giftTitle)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                } else {
                    attributedString = addAttributesToStringWithRanges(strings.Notification_StarGiftOnchainOffer_ListOffer(priceString, giftTitle)._tuple, body: bodyAttributes, argumentAttributes: attributes)
                }
            case .unknown:
                attributedString = nil
            }
            break
        } else if let expiredMedia = media as? TelegramMediaExpiredContent {
            switch expiredMedia.data {
            case .image:
                attributedString = NSAttributedString(string: strings.Message_ImageExpired, font: titleFont, textColor: primaryTextColor)
            case .file:
                attributedString = NSAttributedString(string: strings.Message_VideoExpired, font: titleFont, textColor: primaryTextColor)
            case .videoMessage:
                attributedString = NSAttributedString(string: strings.Message_VideoMessageExpired, font: titleFont, textColor: primaryTextColor)
            case .voiceMessage:
                attributedString = NSAttributedString(string: strings.Message_VoiceMessageExpired, font: titleFont, textColor: primaryTextColor)
            }
        } else if let _ = media as? TelegramMediaStory {
            let compactPeerName = message.peers[message.id.peerId].flatMap(EnginePeer.init)?.compactDisplayTitle ?? ""
            
            let resultTitleString: PresentationStrings.FormattedString
            if message.flags.contains(.Incoming) {
                resultTitleString = PresentationStrings.FormattedString(string: strings.Conversation_StoryExpiredMentionTextIncoming, ranges: [])
            } else {
                resultTitleString = strings.Conversation_StoryExpiredMentionTextOutgoing(compactPeerName)
            }
            attributedString = addAttributesToStringWithRanges(resultTitleString._tuple, body: bodyAttributes, argumentAttributes: [0: boldAttributes])
        } else if let dice = media as? TelegramMediaDice, let gameOutcome = dice.gameOutcome {
            if let value = dice.value {
                let isAccountPeerOutcome: Bool
                if let forwardInfo = message.forwardInfo {
                    isAccountPeerOutcome = forwardInfo.author?.id == accountPeerId
                } else {
                    isAccountPeerOutcome = message.author?.id == accountPeerId
                }

                let rawString: String
                if isAccountPeerOutcome {
                    if value == 1, let tonAmount = dice.tonAmount {
                        let value = formatTonAmountText(tonAmount, dateTimeFormat: dateTimeFormat)
                        rawString = strings.Conversation_EmojiStake_LostYou(value).string
                    } else {
                        let value = formatTonAmountText(gameOutcome.tonAmount, dateTimeFormat: dateTimeFormat)
                        rawString = strings.Conversation_EmojiStake_WonYou(value).string
                    }
                } else {
                    var compactPeerName = ""
                    if let authorSignature = message.forwardInfo?.authorSignature {
                        compactPeerName = authorSignature
                    } else if let author = message.forwardInfo?.author {
                        compactPeerName = EnginePeer(author).compactDisplayTitle
                    } else if let source = message.forwardInfo?.source {
                        compactPeerName = EnginePeer(source).compactDisplayTitle
                    } else {
                        if let author = message.author, case .user = author {
                            compactPeerName = author.compactDisplayTitle
                        } else {
                            for attribute in message.attributes {
                                if let attribute = attribute as? AuthorSignatureMessageAttribute {
                                    compactPeerName = attribute.signature
                                }
                            }
                            if compactPeerName.isEmpty {
                                compactPeerName = message.peers[message.id.peerId].flatMap(EnginePeer.init)?.compactDisplayTitle ?? ""
                            }
                        }
                    }
                    if value == 1, let tonAmount = dice.tonAmount {
                        let value = formatTonAmountText(tonAmount, dateTimeFormat: dateTimeFormat)
                        rawString = strings.Conversation_EmojiStake_Lost(compactPeerName, value).string
                    } else {
                        let value = formatTonAmountText(gameOutcome.tonAmount, dateTimeFormat: dateTimeFormat)
                        rawString = strings.Conversation_EmojiStake_Won(compactPeerName, value).string
                    }
                }
                
                let attributedText = NSMutableAttributedString(string: rawString, font: titleFont, textColor: primaryTextColor)
                if let range = attributedText.string.range(of: "$") {
                    attributedText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: true)), range: NSRange(range, in: attributedText.string))
                    attributedText.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedText.string))
                }
                attributedString = attributedText
            }
        }
    }
    
    return attributedString
}

public func incomingGramTransferPreview(message: EngineMessage, accountPeerId: EnginePeer.Id, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat, includeDiamond: Bool = false) -> (text: String, amountRanges: [NSRange])? {
    guard message.effectivelyIncoming(accountPeerId) else {
        return nil
    }
    for media in message.media {
        guard let media = media as? TelegramMediaAction, case let .gramTransfer(amount, _, _, _, _, onrampProviderName) = media.action else {
            continue
        }
        let amountText = formatTonAmountText(amount, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 3, formatString: strings.Currency_Grams)
        let prefix = includeDiamond ? "💎" : ""
        let formatted: PresentationStrings.FormattedString
        if message.id.peerId.isTelegramNotifications {
            if let onrampProviderName, !onrampProviderName.isEmpty {
                formatted = strings.Notification_GramTransferReceived(prefix + amountText)
            } else {
                formatted = strings.Notification_GramTransferUnknown(prefix + amountText)
            }
        } else {
            formatted = strings.Notification_GramTransfer_Compact(prefix + amountText)
        }
        let prefixLength = (prefix as NSString).length
        let amountRanges = formatted.ranges.filter { $0.index == 0 }.map { item in
            return NSRange(location: item.range.location + prefixLength, length: item.range.length - prefixLength)
        }
        return (formatted.string, amountRanges)
    }
    return nil
}

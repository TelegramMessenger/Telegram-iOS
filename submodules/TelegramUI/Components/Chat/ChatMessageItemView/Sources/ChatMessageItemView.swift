import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import AccountContext
import LocalizedPeerData
import ContextUI
import ChatListUI
import TelegramPresentationData
import SwiftSignalKit
import ChatControllerInteraction
import ChatMessageItemCommon
import TextFormat
import ChatMessageItem
import ChatMessageTransitionNode
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import UrlEscaping

public func chatMessageItemLayoutConstants(_ constants: (ChatMessageItemLayoutConstants, ChatMessageItemLayoutConstants), params: ListViewItemLayoutParams, presentationData: ChatPresentationData) -> ChatMessageItemLayoutConstants {
    var result: ChatMessageItemLayoutConstants
    if params.width > 680.0 {
        result = constants.1
    } else {
        result = constants.0
    }
    result.image.defaultCornerRadius = max(0.0, presentationData.chatBubbleCorners.mainRadius - 1.0)
    result.image.mergedCornerRadius = max(0.0, ((presentationData.chatBubbleCorners.mergeBubbleCorners && result.image.defaultCornerRadius >= 10.0) ? presentationData.chatBubbleCorners.auxiliaryRadius : presentationData.chatBubbleCorners.mainRadius) - 1.0)
    let minRadius: CGFloat = 4.0
    let maxRadius: CGFloat = 16.0
    let radiusTransition = (presentationData.chatBubbleCorners.mainRadius - minRadius) / (maxRadius - minRadius)
    let minInset: CGFloat = result.text.bubbleInsets.left
    let maxInset: CGFloat = 11.0
    let textInset: CGFloat = min(maxInset, ceil(maxInset * radiusTransition + minInset * (1.0 - radiusTransition)))
    result.text.bubbleInsets.left = textInset
    result.text.bubbleInsets.right = textInset
    result.instantVideo.dimensions = params.width > 320.0 ? constants.1.instantVideo.dimensions : constants.0.instantVideo.dimensions
    return result
}

public enum ChatMessageItemBottomNeighbor {
    case none
    case merged(semi: Bool)
}

private let voiceMessageDurationFormatter: DateComponentsFormatter = {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .spellOut
    formatter.allowedUnits = [.minute, .second]
    return formatter
}()

private let musicDurationFormatter: DateComponentsFormatter = {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .spellOut
    formatter.allowedUnits = [.hour, .minute, .second]
    return formatter
}()

private let fileSizeFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.allowsNonnumericFormatting = true
    return formatter
}()

public enum ChatMessageAccessibilityCustomActionType {
    case reply
    case navigateToReply(EngineMessage.Id)
    case react
    case options
    case copy
    case forward
    case delete
}

public final class ChatMessageAccessibilityCustomAction: UIAccessibilityCustomAction {
    public let action: ChatMessageAccessibilityCustomActionType
    
    public init(name: String, target: Any?, selector: Selector, action: ChatMessageAccessibilityCustomActionType) {
        self.action = action
        
        super.init(name: name, target: target, selector: selector)
    }
}

/// A link of a message's text, as VoiceOver offers it: `concealed` as a tap on it would be (a text link whose text is not
/// its URL asks before opening).
public struct ChatMessageAccessibilityLink {
    public let text: String
    public let url: String
    public let concealed: Bool
}

public final class ChatMessageAccessibilityData {
    public let label: String?
    public let value: String?
    public let hint: String?
    public let traits: UIAccessibilityTraits
    public let customActions: [ChatMessageAccessibilityCustomAction]?
    public let singleUrl: String?
    /// Whether opening `singleUrl` asks first, as a tap on it does.
    public let singleUrlConcealed: Bool
    /// The text's links (URLs and text links) when there are several: one VoiceOver custom action each, named by the
    /// link's text. A single link is `singleUrl`, opened by activating the message.
    public let links: [ChatMessageAccessibilityLink]
    public let respondsToUserInteraction: Bool
    
    public init(item: ChatMessageItem, isSelected: Bool?) {
        var hint: String?
        var traits: UIAccessibilityTraits = []
        var singleUrl: String?
        var singleUrlConcealed = false
        var links: [ChatMessageAccessibilityLink] = []
        
        var customActions: [ChatMessageAccessibilityCustomAction] = []
        
        let isIncoming = item.message.effectivelyIncoming(item.context.account.peerId)
        var announceIncomingAuthors = false
        if let peer = item.message.peers[item.message.id.peerId] {
            if peer is TelegramGroup {
                announceIncomingAuthors = true
            } else if let channel = peer as? TelegramChannel, case .group = channel.info {
                announceIncomingAuthors = true
            }
        }
        
        let dataForMessage: (EngineRawMessage, Bool) -> (String, String) = { message, isReply -> (String, String) in
            var label: String = ""
            var value: String = ""
            
            if let chatPeer = message.peers[item.message.id.peerId] {
                let authorName = message.author.flatMap(EnginePeer.init)?.displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                
                let (_, _, messageText, _, _, _, _) = chatListItemStrings(strings: item.presentationData.strings, nameDisplayOrder: item.presentationData.nameDisplayOrder, dateTimeFormat: item.presentationData.dateTimeFormat, contentSettings: item.context.currentContentSettings.with { $0 }, messages: [EngineMessage(message)], chatPeer: EngineRenderedPeer(peer: EnginePeer(chatPeer)), accountPeerId: item.context.account.peerId)
                
                var text = messageText
                
                loop: for media in message.media {
                    if let _ = media as? TelegramMediaImage {
                        if !isReply {
                            traits.insert(.image)
                        }
                        if isIncoming {
                            if announceIncomingAuthors, let authorName = authorName {
                                label = item.presentationData.strings.VoiceOver_Chat_PhotoFrom(authorName).string
                            } else {
                                label = item.presentationData.strings.VoiceOver_Chat_Photo
                            }
                        } else {
                            label = item.presentationData.strings.VoiceOver_Chat_YourPhoto
                        }
                        text = ""
                        if !message.text.isEmpty {
                            text.append("\n")
                            
                            text.append(item.presentationData.strings.VoiceOver_Chat_Caption(message.text).string)
                        }
                    } else if let file = media as? TelegramMediaFile {
                        var isSpecialFile = false
                        
                        let isVideo = file.isInstantVideo
                        
                        for attribute in file.attributes {
                            switch attribute {
                                case let .Sticker(displayText, _, _):
                                    isSpecialFile = true
                                    text = displayText
                                    if file.mimeType == "application/x-tgsticker" {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_AnimatedStickerFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_AnimatedSticker
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourAnimatedSticker
                                        }
                                    } else {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_StickerFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_Sticker
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourSticker
                                        }
                                    }
                                case let .Audio(isVoice, duration, title, performer, _):
                                    if isVideo {
                                        continue
                                    }
                                    isSpecialFile = true
                                    if !isReply && isSelected == nil {
                                        hint = item.presentationData.strings.VoiceOver_Chat_PlayHint
                                    }
                                    if !isReply {
                                        traits.insert(.startsMediaSession)
                                    }
                                    if isVoice {
                                        let durationString = voiceMessageDurationFormatter.string(from: Double(duration)) ?? ""
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_VoiceMessageFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_VoiceMessage
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourVoiceMessage
                                        }
                                        text = item.presentationData.strings.VoiceOver_Chat_Duration(durationString).string
                                    } else {
                                        let durationString = musicDurationFormatter.string(from: Double(duration)) ?? ""
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_MusicFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_Music
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourMusic
                                        }
                                        let performer = performer ?? "Unknown"
                                        let title = title ?? "Unknown"
                                        
                                        text = item.presentationData.strings.VoiceOver_Chat_MusicTitle(title, performer).string
                                        text.append(item.presentationData.strings.VoiceOver_Chat_Duration(durationString).string)
                                    }
                                case let .Video(duration, _, flags, _, _, _):
                                    isSpecialFile = true
                                    if !isReply && isSelected == nil {
                                        hint = item.presentationData.strings.VoiceOver_Chat_PlayHint
                                    }
                                    if !isReply {
                                        traits.insert(.startsMediaSession)
                                    }
                                    let durationString = voiceMessageDurationFormatter.string(from: Double(duration)) ?? ""
                                    if flags.contains(.instantRoundVideo) {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_VideoMessageFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_VideoMessage
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourVideoMessage
                                        }
                                    } else {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_VideoFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_Video
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourVideo
                                        }
                                    }
                                    text = item.presentationData.strings.VoiceOver_Chat_Duration(durationString).string
                                default:
                                    break
                            }
                        }
                        if !isSpecialFile {
                            if !isReply && isSelected == nil {
                                hint = item.presentationData.strings.VoiceOver_Chat_OpenHint
                            }
                            let sizeString = fileSizeFormatter.string(fromByteCount: Int64(file.size ?? 0))
                            if isIncoming {
                                if announceIncomingAuthors, let authorName = authorName {
                                    label = item.presentationData.strings.VoiceOver_Chat_FileFrom(authorName).string
                                } else {
                                    label = item.presentationData.strings.VoiceOver_Chat_File
                                }
                            } else {
                                label = item.presentationData.strings.VoiceOver_Chat_YourFile
                            }
                            text = "\(file.fileName ?? ""). "
                            text.append(item.presentationData.strings.VoiceOver_Chat_Size(sizeString).string)
                        }
                        if !message.text.isEmpty {
                            text.append("\n")
                            text.append(item.presentationData.strings.VoiceOver_Chat_Caption(message.text).string)
                        }
                        break loop
                    } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                        var contentText = item.presentationData.strings.VoiceOver_Chat_PagePreview + ". "
                        if let title = content.title, !title.isEmpty {
                            contentText.append(item.presentationData.strings.VoiceOver_Chat_Title(title).string)
                            contentText.append(". ")
                        }
                        if let text = content.text, !text.isEmpty {
                            contentText.append(text)
                        }
                        text = "\(message.text)\n\(contentText)"
                    } else if let contact = media as? TelegramMediaContact {
                        if isIncoming {
                            if announceIncomingAuthors, let authorName = authorName {
                                label = item.presentationData.strings.VoiceOver_Chat_ContactFrom(authorName).string
                            } else {
                                label = item.presentationData.strings.VoiceOver_Chat_Contact
                            }
                        } else {
                            label = item.presentationData.strings.VoiceOver_Chat_YourContact
                        }
                        var displayName = ""
                        if !contact.firstName.isEmpty {
                            displayName.append(contact.firstName)
                        }
                        if !contact.lastName.isEmpty {
                            if !displayName.isEmpty {
                                displayName.append(" ")
                            }
                            displayName.append(contact.lastName)
                        }
                        var phoneNumbersString = ""
                        var phoneNumberCount = 0
                        var emailAddressesString = ""
                        var emailAddressCount = 0
                        var organizationString = ""
                        if let vCard = contact.vCardData, let vCardData = vCard.data(using: .utf8), let contactData = DeviceContactExtendedData(vcard: vCardData) {
                            if displayName.isEmpty && !contactData.organization.isEmpty {
                                displayName = contactData.organization
                            }
                            if !contactData.basicData.phoneNumbers.isEmpty {
                                for phone in contactData.basicData.phoneNumbers {
                                    if !phoneNumbersString.isEmpty {
                                        phoneNumbersString.append(", ")
                                    }
                                    for c in phone.value {
                                        phoneNumbersString.append(c)
                                        phoneNumbersString.append(" ")
                                    }
                                    phoneNumberCount += 1
                                }
                            } else {
                                for c in contact.phoneNumber {
                                    phoneNumbersString.append(c)
                                    phoneNumbersString.append(" ")
                                }
                                phoneNumberCount += 1
                            }
                            
                            for email in contactData.emailAddresses {
                                if !emailAddressesString.isEmpty {
                                    emailAddressesString.append(", ")
                                }
                                emailAddressesString.append("\(email.value)")
                                emailAddressCount += 1
                            }
                            if !contactData.organization.isEmpty && displayName != contactData.organization {
                                organizationString = contactData.organization
                            }
                        } else {
                            phoneNumbersString.append("\(contact.phoneNumber)")
                        }
                        text = "\(displayName)."
                        if !phoneNumbersString.isEmpty {
                            if phoneNumberCount > 1 {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactPhoneNumberCount(Int32(phoneNumberCount)))
                                text.append(": ")
                            } else {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactPhoneNumber)
                            }
                            text.append("\(phoneNumbersString). ")
                        }
                        if !emailAddressesString.isEmpty {
                            if emailAddressCount > 1 {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactEmailCount(Int32(emailAddressCount)))
                                text.append(": ")
                            } else {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactEmail)
                                text.append(": ")
                            }
                            text.append("\(emailAddressesString). ")
                        }
                        if !organizationString.isEmpty {
                            text.append(item.presentationData.strings.VoiceOver_Chat_ContactOrganization(organizationString).string)
                            text.append(".")
                        }
                    } else if let poll = media as? TelegramMediaPoll {
                        if isIncoming {
                            if announceIncomingAuthors, let authorName = authorName {
                                label = item.presentationData.strings.VoiceOver_Chat_AnonymousPollFrom(authorName).string
                            } else {
                                label = item.presentationData.strings.VoiceOver_Chat_AnonymousPoll
                            }
                        } else {
                            label = item.presentationData.strings.VoiceOver_Chat_YourAnonymousPoll
                        }
                        
                        var optionVoterCount: [Int: Int32] = [:]
                        var maxOptionVoterCount: Int32 = 0
                        var totalVoterCount: Int32 = 0
                        let voters: [TelegramMediaPollOptionVoters]?
                        if poll.isClosed {
                            voters = poll.results.voters ?? []
                        } else {
                            voters = poll.results.voters
                        }
                        var selectedOptionId: Data?
                        if let voters = voters, let totalVoters = poll.results.totalVoters {
                            var didVote = false
                            for voter in voters {
                                if voter.selected {
                                    didVote = true
                                    selectedOptionId = voter.opaqueIdentifier
                                }
                            }
                            totalVoterCount = totalVoters
                            if didVote || poll.isClosed {
                                for i in 0 ..< poll.options.count {
                                    inner: for optionVoters in voters {
                                        if optionVoters.opaqueIdentifier == poll.options[i].opaqueIdentifier {
                                            optionVoterCount[i] = optionVoters.count
                                            //TODO:correct
                                            maxOptionVoterCount = max(maxOptionVoterCount, optionVoters.count ?? 0)
                                            break inner
                                        }
                                    }
                                }
                            }
                        }
                        
                        var optionVoterCounts: [Int]
                        if totalVoterCount != 0 {
                            optionVoterCounts = countNicePercent(votes: (0 ..< poll.options.count).map({ Int(optionVoterCount[$0] ?? 0) }), total: Int(totalVoterCount))
                        } else {
                            optionVoterCounts = Array(repeating: 0, count: poll.options.count)
                        }
                        
                        text = item.presentationData.strings.VoiceOver_Chat_Title(poll.text).string
                        text.append(". ")
                        
                        text.append(item.presentationData.strings.VoiceOver_Chat_PollOptionCount(Int32(poll.options.count)))
                        text.append(": ")
                        var optionsText = ""
                        for i in 0 ..< poll.options.count {
                            let option = poll.options[i]
                            
                            if !optionsText.isEmpty {
                                optionsText.append(", ")
                            }
                            optionsText.append(option.text)
                            if let selectedOptionId = selectedOptionId, selectedOptionId == option.opaqueIdentifier {
                                optionsText.append(", ")
                                optionsText.append(item.presentationData.strings.VoiceOver_Chat_OptionSelected)
                            }
                            
                            if let _ = optionVoterCount[i] {
                                if maxOptionVoterCount != 0 && totalVoterCount != 0 {
                                    optionsText.append(", \(optionVoterCounts[i])%")
                                }
                            }
                        }
                        text.append("\(optionsText). ")
                        if totalVoterCount != 0 {
                            text.append(item.presentationData.strings.VoiceOver_Chat_PollVotes(Int32(totalVoterCount)))
                        } else {
                            text.append(item.presentationData.strings.VoiceOver_Chat_PollNoVotes)
                        }
                        if poll.isClosed {
                            text.append(item.presentationData.strings.VoiceOver_Chat_PollFinalResults)
                        }
                    } else if let action = media as? TelegramMediaAction {
                        // The call bubble draws the duration beside the time (ChatMessageCallBubbleContentNode);
                        // chatListItemStrings, shared with the chat list preview, does not include it.
                        var callDuration: Int32?
                        if case let .phoneCall(_, _, duration, _) = action.action {
                            callDuration = duration
                        } else if case let .conferenceCall(conferenceCall) = action.action {
                            callDuration = conferenceCall.duration
                        }
                        if let callDuration, callDuration > 1, !text.isEmpty {
                            text = item.presentationData.strings.Notification_CallTimeFormat(text, callDurationString(strings: item.presentationData.strings, value: callDuration)).string
                        }
                    }
                }
                
                var result = ""
                
                if !isReply, let isSelected = isSelected {
                    if isSelected {
                        result += item.presentationData.strings.VoiceOver_Chat_Selected
                        result += "\n"
                        traits.insert(.selected)
                    }
                }
                
                result += "\(text)"
                
                if !isReply {
                    let dateString = DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(message.timestamp)), dateStyle: .medium, timeStyle: .short)
                    result += "\n\(dateString)"
                }
                if !isIncoming && !isReply {
                    result += "\n"
                    if item.sending {
                        result += item.presentationData.strings.VoiceOver_Chat_Sending
                    } else if item.failed {
                        result += item.presentationData.strings.VoiceOver_Chat_Failed
                    } else {
                        if item.read {
                            result += item.presentationData.strings.Conversation_ChecksTooltip_Read
                        } else {
                            result += item.presentationData.strings.Conversation_ChecksTooltip_Delivered
                        }
                        for attribute in message.attributes {
                            if let attribute = attribute as? ConsumableContentMessageAttribute {
                                result += "\n"
                                if !attribute.consumed {
                                    if announceIncomingAuthors {
                                        result += item.presentationData.strings.VoiceOver_Chat_NotPlayedByRecipients
                                    } else {
                                        result += item.presentationData.strings.VoiceOver_Chat_NotPlayedByRecipient
                                    }
                                } else {
                                    if announceIncomingAuthors {
                                        result += item.presentationData.strings.VoiceOver_Chat_PlayedByRecipients
                                    } else {
                                        result += item.presentationData.strings.VoiceOver_Chat_PlayedByRecipient
                                    }
                                }
                            }
                        }
                    }
                }
                value = result
            } else {
                value = ""
            }
            
            if label.isEmpty {
                if let author = message.author {
                    if isIncoming {
                        label = EnginePeer(author).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                    } else {
                        label = item.presentationData.strings.VoiceOver_Chat_YourMessage
                    }
                } else {
                    label = item.presentationData.strings.VoiceOver_Chat_Message
                }
            }
            
            return (label, value)
        }
        
        var (label, value) = dataForMessage(item.message, false)
        var replyValue: String?
        var replyMessageId: EngineMessage.Id?
        
        for attribute in item.message.attributes {
            if let attribute = attribute as? TextEntitiesMessageAttribute {
                // A link a spoiler covers is neither read nor opened by a tap while the spoiler hides it (one only partly
                // covered still opens from its visible part).
                let spoilerRanges = attribute.entities.compactMap { entity -> Range<Int>? in
                    if case .Spoiler = entity.type {
                        return entity.range
                    }
                    return nil
                }
                for entity in attribute.entities {
                    if spoilerRanges.contains(where: { $0.lowerBound <= entity.range.lowerBound && $0.upperBound >= entity.range.upperBound }) {
                        continue
                    }
                    let rawText = Range<String.Index>(NSRange(location: entity.range.lowerBound, length: entity.range.count), in: item.message.text).map { String(item.message.text[$0]) }
                    let text = rawText.flatMap { rawText in
                        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                        return text.isEmpty ? nil : text
                    }
                    // `concealed` as the tap path computes it (`ChatMessageTextBubbleContentNode`): a link whose text is
                    // not its URL, or a text with a right-to-left override, asks before opening.
                    switch entity.type {
                        case .Url:
                            if let rawText, let text {
                                links.append(ChatMessageAccessibilityLink(text: text, url: rawText, concealed: !doesUrlMatchText(url: rawText, text: rawText, fullText: item.message.text)))
                            }
                        case let .TextUrl(url):
                            links.append(ChatMessageAccessibilityLink(text: text ?? url, url: url, concealed: !doesUrlMatchText(url: url, text: rawText ?? "", fullText: item.message.text)))
                        default:
                            break
                    }
                }
                if links.count == 1 {
                    singleUrl = links[0].url
                    singleUrlConcealed = links[0].concealed
                    links = []
                }
            } else if let attribute = attribute as? ReplyMessageAttribute, let replyMessage = item.message.associatedMessages[attribute.messageId] {
                replyMessageId = attribute.messageId
                var replyLabel: String
                if replyMessage.flags.contains(.Incoming) {
                    if let author = replyMessage.author {
                        replyLabel = item.presentationData.strings.VoiceOver_Chat_ReplyFrom(EnginePeer(author).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)).string
                    } else {
                        replyLabel = item.presentationData.strings.VoiceOver_Chat_Reply
                    }
                } else {
                    replyLabel = item.presentationData.strings.VoiceOver_Chat_ReplyToYourMessage
                }
                
                let (replyMessageLabel, replyMessageValue) = dataForMessage(replyMessage, true)
                if replyMessageValue.isEmpty {
                    replyValue = replyMessageLabel
                } else {
                    replyValue = "\(replyMessageLabel). \(replyMessageValue)"
                }
                
                label = "\(replyLabel) . \(label)"
            } else if let attribute = attribute as? ReplyMessageAttribute, item.message.associatedMessages[attribute.messageId] == nil, item.context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: item.message.id) {
                // The reply's target is being fetched; the header draws as a skeleton.
                label = "\(item.presentationData.strings.VoiceOver_Chat_Reply), \(item.presentationData.strings.Channel_NotificationLoading) . \(label)"
            }
        }
        
        if hint == nil && singleUrl != nil {
            hint = item.presentationData.strings.VoiceOver_Chat_OpenLinkHint
        }
        
        if let forwardInfo = item.message.forwardInfo {
            let forwardLabel: String
            if let author = forwardInfo.author, author.id == item.context.account.peerId {
                forwardLabel = item.presentationData.strings.VoiceOver_Chat_ForwardedFromYou
            } else {
                let peerString: String
                if let peer = forwardInfo.author {
                    if let authorName = forwardInfo.authorSignature {
                        peerString = "\(EnginePeer(peer).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)) (\(authorName))"
                    } else {
                        peerString = EnginePeer(peer).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                    }
                } else if let authorName = forwardInfo.authorSignature {
                    peerString = authorName
                } else {
                    peerString = ""
                }
                forwardLabel = item.presentationData.strings.VoiceOver_Chat_ForwardedFrom(peerString).string
            }
            label = "\(forwardLabel). \(label)"
        }
        
        if isSelected == nil {
            var canReply = item.controllerInteraction.canSetupReply(item.message) == .reply
            for media in item.content.firstMessage.media {
                if let _ = media as? TelegramMediaExpiredContent {
                    canReply = false
                }
                else if let media = media as? TelegramMediaAction {
                    if case .phoneCall = media.action {
                    } else if case .conferenceCall = media.action {
                    } else {
                        canReply = false
                    }
                }
            }
            
            if canReply {
                customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.VoiceOver_MessageContextReply, target: nil, selector: #selector(self.noop), action: .reply))
            }
            if let replyMessageId {
                customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.VoiceOver_Chat_GoToOriginalMessage, target: nil, selector: #selector(self.noop), action: .navigateToReply(replyMessageId)))
            }
            if canAddMessageReactions(message: EngineMessage(item.message)) {
                customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.MediaEditor_Shortcut_Reaction, target: nil, selector: #selector(self.noop), action: .react))
            }
            if !item.message.text.isEmpty {
                customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.Conversation_ContextMenuCopy, target: nil, selector: #selector(self.noop), action: .copy))
            }
            if item.controllerInteraction.canPerformAccessibilityMessageActions {
                customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.VoiceOver_MessageContextForward, target: nil, selector: #selector(self.noop), action: .forward))
                customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.VoiceOver_MessageContextDelete, target: nil, selector: #selector(self.noop), action: .delete))
            }
            customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.VoiceOver_MessageContextOpenMessageMenu, target: nil, selector: #selector(self.noop), action: .options))
        }
        
        if let replyValue {
            let replyHint = item.presentationData.strings.VoiceOver_Chat_ReplyingToMessage(replyValue).string
            if let hint, !hint.isEmpty {
                self.hint = "\(hint). \(replyHint)"
            } else {
                self.hint = replyHint
            }
        } else {
            self.hint = hint
        }
        
        self.label = label
        self.value = value
        self.traits = traits
        self.customActions = customActions.isEmpty ? nil : customActions
        self.singleUrl = singleUrl
        self.singleUrlConcealed = singleUrlConcealed
        self.links = links
        self.respondsToUserInteraction = singleUrl != nil || !item.message.media.isEmpty
    }
    
    @objc private func noop() {
    }
}

public enum InternalBubbleTapAction {
    public struct Action {
        public var action: () -> Void
        public var actionWithLongTapRecognizer: ((TapLongTapOrDoubleTapGestureRecognizer) -> Void)?
        public var contextMenuOnLongPress: Bool
        
        public init(_ action: @escaping () -> Void, actionWithLongTapRecognizer: ((TapLongTapOrDoubleTapGestureRecognizer) -> Void)? = nil, contextMenuOnLongPress: Bool = false) {
            self.action = action
            self.actionWithLongTapRecognizer = actionWithLongTapRecognizer
            self.contextMenuOnLongPress = contextMenuOnLongPress
        }
    }
    
    public struct OpenContextMenu {
        public var tapMessage: EngineRawMessage
        public var selectAll: Bool
        public var subFrame: CGRect
        public var disableDefaultPressAnimation: Bool
        
        public init(tapMessage: EngineRawMessage, selectAll: Bool, subFrame: CGRect, disableDefaultPressAnimation: Bool = false) {
            self.tapMessage = tapMessage
            self.selectAll = selectAll
            self.subFrame = subFrame
            self.disableDefaultPressAnimation = disableDefaultPressAnimation
        }
    }
    
    case action(Action)
    case optionalAction(() -> Void)
    case openContextMenu(OpenContextMenu)
}

/// A row whose selection checkmark stays under the chat's visible top without bubbles while a message taller than the
/// screen scrolls (spec 5.8). The history list passes the visible top from the rows' rendered frames.
public protocol ChatMessageBubblelessStickySelectionCheck: AnyObject {
    /// `visibleTop` in the row's own coordinates (its bounds).
    func updateBubblelessSelectionVisibleTop(_ visibleTop: CGFloat)
}

open class ChatMessageItemView: ListViewItemNode, ChatMessageItemNodeProtocol {
    public let layoutConstants = (ChatMessageItemLayoutConstants.compact, ChatMessageItemLayoutConstants.regular)
    
    open var item: ChatMessageItem?
    open var accessibilityData: ChatMessageAccessibilityData?
    private weak var messageAccessibilityNode: AccessibilityAreaNode?
    open var safeInsets = UIEdgeInsets()
    open var scrollTiltProvider: ((CFTimeInterval) -> Float)?
    
    open var awaitingAppliedReaction: (MessageReaction.Reaction?, () -> Void)?
    /// The edge of the message that stays put on screen when its next height change lands (a message widget's resize
    /// anchor); nil leaves the list's own placement. Read when the message asks to be updated.
    open var resizeAnchor: ListViewItemResizeAnchor? {
        return nil
    }

    /// While a streamed message's text is still arriving or being revealed: the chat list then lets it grow below the
    /// screen rather than pushing what is on screen up (`CoreListItemView.growsTowardTopEdge`).
    open var isStreamingContent: Bool {
        return false
    }
    
    private var fetchEffectDisposable: Disposable?
    
    public var playedEffectAnimation: Bool = false
    public var effectAnimationNodes: [ChatMessageTransitionNode.DecorationItemNode] = []
    
    public required init(rotated: Bool) {
        super.init(layerBacked: false, rotated: rotated)
        if rotated {
            self.transform = CATransform3DMakeRotation(CGFloat.pi, 0.0, 0.0, 1.0)
        }
    }

    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.fetchEffectDisposable?.dispose()
    }
    
    override open func reuse() {
        super.reuse()
        
        self.item = nil
        self.scrollTiltProvider = nil
        self.frame = CGRect()
    }
    
    open func setupItem(_ item: ChatMessageItem, synchronousLoad: Bool) {
        self.item = item
    }
    
    open func updateAccessibilityData(_ accessibilityData: ChatMessageAccessibilityData) {
        self.accessibilityData = accessibilityData
    }

    public func updateAccessibilityData(_ accessibilityData: ChatMessageAccessibilityData, accessibilityNode: AccessibilityAreaNode, customActionTarget: Any, customActionSelector: Selector) {
        self.accessibilityData = accessibilityData
        self.messageAccessibilityNode = accessibilityNode

        accessibilityNode.accessibilityLabel = accessibilityData.label
        accessibilityNode.accessibilityValue = accessibilityData.value
        accessibilityNode.accessibilityHint = accessibilityData.hint
        accessibilityNode.accessibilityTraits = accessibilityData.traits
        if let item = self.item {
            accessibilityNode.accessibilityIdentifier = "message.\(item.message.id.peerId.toInt64()).\(item.message.id.namespace).\(item.message.id.id)"
        } else {
            accessibilityNode.accessibilityIdentifier = nil
        }
        accessibilityNode.view.accessibilityRespondsToUserInteraction = accessibilityData.respondsToUserInteraction
        if let customActions = accessibilityData.customActions {
            accessibilityNode.accessibilityCustomActions = customActions.map { action in
                return ChatMessageAccessibilityCustomAction(name: action.name, target: customActionTarget, selector: customActionSelector, action: action.action)
            }
        } else {
            accessibilityNode.accessibilityCustomActions = nil
        }
    }

    public func accessibilityContainsFocus() -> Bool {
        return self.messageAccessibilityNode?.view.accessibilityElementIsFocused() == true || self.view.accessibilityElementIsFocused()
    }

    public func restoreAccessibilityFocus() {
        UIAccessibility.post(notification: .layoutChanged, argument: self.messageAccessibilityNode?.view ?? self.view)
    }

    public func performAccessibilityCustomAction(_ customAction: UIAccessibilityCustomAction, sourceNode: ASDisplayNode, sourceRect: CGRect) -> Bool {
        guard let action = customAction as? ChatMessageAccessibilityCustomAction, let item = self.item else {
            return false
        }

        switch action.action {
        case .reply:
            item.controllerInteraction.setupReply(item.message.id)
        case let .navigateToReply(messageId):
            item.controllerInteraction.accessibilityNavigationTargetMessageId = messageId
            item.controllerInteraction.navigateToMessage(item.message.id, messageId, NavigateToMessageParams(timestamp: nil, quote: nil))
        case .react:
            item.controllerInteraction.updateMessageReaction(item.message, .default, false, nil)
        case .options:
            item.controllerInteraction.openMessageContextMenu(item.message, false, sourceNode, sourceRect, nil, nil)
        case .copy:
            guard !item.message.text.isEmpty else {
                return false
            }
            item.controllerInteraction.copyText(item.message.text)
        case .forward:
            item.controllerInteraction.accessibilityForwardMessage(item.message)
        case .delete:
            item.controllerInteraction.accessibilityDeleteMessage(item.message)
        }
        return true
    }
    
    override open func layoutForParams(_ params: ListViewItemLayoutParams, item: ListViewItem, neighbors: ListViewItemNeighbors) {
        if let item = item as? ChatMessageItem {
            let doLayout = self.asyncLayout()
            let merged = item.merged(with: ChatHistoryItemNeighbors(neighbors), isRotated: item.controllerInteraction.chatIsRotated)
            let (layout, apply) = doLayout(item, params, merged.top, merged.bottom, merged.dateAtBottom)
            self.contentSize = layout.contentSize
            self.insets = layout.insets
            apply(.None, ListViewItemApply(), false)
        }
    }
    
    open func cancelInsertionAnimations() {
    }
    
    /// The message arrived at the chat's newest edge while the chat was open, on the CoreList backend, which calls this
    /// instead of `animateInsertion` (that one's slide is inert there; `docs/chat/corelist-chat-history-backend.md`).
    /// Content that plays once when a message comes in starts here, as it does in `animateInsertion` under `ListViewImpl`:
    /// a received dice's roll.
    open func animateArrival() {
    }
    
    override open func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        if options.short {
            //self.layer.animateBoundsOriginYAdditive(from: -self.bounds.size.height, to: 0.0, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
        } else {
            self.transitionOffset = options.invertOffsetDirection ? self.bounds.size.height * 1.4 : -self.bounds.size.height * 1.6
            self.addTransitionOffsetAnimation(0.0, duration: duration, beginAt: currentTimestamp)
        }
    }
    
    open func asyncLayout() -> (_ item: ChatMessageItem, _ params: ListViewItemLayoutParams, _ mergedTop: ChatMessageMerge, _ mergedBottom: ChatMessageMerge, _ dateHeaderAtBottom: ChatMessageHeaderSpec) -> (ListViewItemNodeLayout, (ListViewItemUpdateAnimation, ListViewItemApply, Bool) -> Void) {
        return { _, _, _, _, _ in
            return (ListViewItemNodeLayout(contentSize: CGSize(width: 32.0, height: 32.0), insets: UIEdgeInsets()), { _, _, _ in
                
            })
        }
    }
    
    public func matchesMessage(id: EngineMessage.Id) -> Bool {
        if let item = self.item {
            for (message, _) in item.content {
                if message.id == id {
                    return true
                }
            }
        }
        return false
    }
    
    public func messages() -> [EngineRawMessage] {
        guard let item = self.item else {
            return []
        }
        var messages: [EngineRawMessage] = []
        for (message, _) in item.content {
            messages.append(message)
        }
        return messages
    }
    
    open func transitionNode(id: EngineMessage.Id, media: EngineRawMedia, adjustRect: Bool) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        return nil
    }
    
    open func makeContentSnapshot() -> (UIImage, CGRect)? {
        return nil
    }

    /// Whether `gesture` at `point` (in this node) is the message's own: a tap on a link, a mention or its media, a
    /// long press on a link. A host laying the message out among its own content (the News tab's post row) leaves
    /// those to the message and takes the rest itself, taps on plain text and long presses included.
    open func ownsGesture(_ gesture: TapLongTapOrDoubleTapGesture, at point: CGPoint) -> Bool {
        return false
    }
    
    open func getMessageContextSourceNode(stableId: UInt32?) -> ContextExtractedContentContainingNode? {
        return nil
    }
    
    open func updateHiddenMedia() {
    }
    
    /// Makes the message's text selectable outside a context menu's extraction, as it is inside one: a host that shows
    /// the bubble on its own preview (a feed post's card) turns it on. Its interaction must provide the selection's
    /// hooks (`chatControllerNode`, `presentGlobalOverlayController`, `performTextSelectionAction`).
    open func setTextSelectionAvailable(_ value: Bool) {
    }
    
    open func updateSelectionState(animated: Bool) {
    }
    
    open func updateSearchTextHighlightState() {
    }
    
    open func updateHighlightedState(animated: Bool) {
        var isHighlightedInOverlay = false
        if let item = self.item, let contextHighlightedState = item.controllerInteraction.contextHighlightedState {
            switch item.content {
                case let .message(message, _, _, _, _):
                    if contextHighlightedState.messageStableId == message.stableId {
                        isHighlightedInOverlay = true
                    }
                case let .group(messages):
                    for (message, _, _, _, _) in messages {
                        if contextHighlightedState.messageStableId == message.stableId {
                            isHighlightedInOverlay = true
                            break
                        }
                    }
            }
        }
        self.isHighlightedInOverlay = isHighlightedInOverlay
    }
    
    open func updateAutomaticMediaDownloadSettings() {
    }
    
    open func updateStickerSettings(forceStopAnimations: Bool) {
    }
    
    open func playMediaWithSound() -> ((Double?) -> Void, Bool, Bool, Bool, ASDisplayNode?)? {
        return nil
    }
    
    override open func headers() -> [ListViewItemHeader]? {
        if let item = self.item {
            return item.headers
        } else {
            return nil
        }
    }
    
    public func performMessageButtonAction(button: ReplyMarkupButton, progress: Promise<Bool>?) {
        if let item = self.item {
            switch button.action {
                case .text:
                    item.controllerInteraction.sendMessage(button.title, item.message.id)
                case let .url(url):
                    var concealed = true
                    if url.hasPrefix("tg://") {
                        concealed = false
                    }
                item.controllerInteraction.openUrl(ChatControllerInteraction.OpenUrl(url: url, concealed: concealed, progress: progress))
                case .requestMap:
                    item.controllerInteraction.shareCurrentLocation(item.message.id)
                case .requestPhone:
                    item.controllerInteraction.shareAccountContact(item.message.id)
                case .openWebApp:
                    item.controllerInteraction.requestMessageActionCallback(item.message, nil, true, false, progress)
                case let .callback(requiresPassword, data):
                    item.controllerInteraction.requestMessageActionCallback(item.message, data, false, requiresPassword, progress)
                case let .switchInline(samePeer, query, peerTypes):
                    var botPeer: EngineRawPeer?
                    
                    var found = false
                    for attribute in item.message.attributes {
                        if let attribute = attribute as? InlineBotMessageAttribute {
                            if let peerId = attribute.peerId {
                                botPeer = item.message.peers[peerId]
                                found = true
                            }
                        }
                    }
                    if !found {
                        botPeer = item.message.author
                    }
                    
                    var peerId: EnginePeer.Id?
                    if samePeer {
                        peerId = item.message.id.peerId
                    }
                    if let botPeer = botPeer, let addressName = botPeer.addressName {
                        item.controllerInteraction.activateSwitchInline(peerId, "@\(addressName) \(query)", peerTypes)
                    }
                case .payment:
                    item.controllerInteraction.openCheckoutOrReceipt(item.message.id, nil)
                case let .urlAuth(url, buttonId):
                    item.controllerInteraction.requestMessageActionUrlAuth(url, .message(id: item.message.callbackTargetMessageId, buttonId: buttonId))
                case .setupPoll:
                    break
                case let .openUserProfile(peerId):
                    let _ = (item.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        if let peer = peer {
                            item.controllerInteraction.openPeer(peer, .info(nil), nil, .default)
                        }
                    })
                case let .openWebView(url, simple):
                    item.controllerInteraction.openWebView(button.title, url, simple, .generic, progress)
                case .requestPeer:
                    break
                case let .copyText(payload):
                    item.controllerInteraction.copyText(payload)
                case .disabled:
                    // A forward stripped this button's behaviour; it renders dimmed and does
                    // nothing. The tap is also blocked upstream in ChatMessageActionButtonsNode.
                    break
            }
        }
    }
    
    open func presentMessageButtonContextMenu(button: ReplyMarkupButton) {
        if let item = self.item {
            switch button.action {
                case let .url(url):
                    item.controllerInteraction.longTap(.url(url), ChatControllerInteraction.LongTapParams(message: item.message))
                default:
                    break
            }
        }
    }
    
    open func openMessageContextMenu() {
    }
    
    open func makeProgress() -> Promise<Bool>? {
        return nil
    }
    
    open func targetReactionView(value: MessageReaction.Reaction) -> UIView? {
        return nil
    }
    
    open func targetForStoryTransition(id: EngineStoryId) -> UIView? {
        return nil
    }
    
    open func getStatusNode() -> ASDisplayNode? {
        return nil
    }
    
    open func getAuthorNameNode() -> ASDisplayNode? {
        return nil
    }

    private var attachedAvatarNodeOffset: CGFloat = 0.0
    private var attachedAvatarNodeIsHidden: Bool = false
    
    private var attachedDateHeader: (hasDate: Bool, hasPeer: Bool) = (false, false)

    override open func attachedHeaderNodesUpdated() {
        if !self.attachedAvatarNodeOffset.isZero {
            self.updateAttachedAvatarNodeOffset(offset: self.attachedAvatarNodeOffset, transition: .immediate)
        } else {
            for headerNode in self.attachedHeaderNodes {
                if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                    headerNode.updateSelectionState(animated: false)
                }
            }
        }
        
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                headerNode.updateAvatarIsHidden(isHidden: self.attachedAvatarNodeIsHidden, transition: .immediate)
            }
        }
        
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageDateHeaderNode {
                headerNode.updateItem(hasDate: self.attachedDateHeader.hasDate, hasPeer: self.attachedDateHeader.hasPeer)
            }
        }
    }

    open func updateAttachedAvatarNodeOffset(offset: CGFloat, transition: ContainedViewLayoutTransition) {
        self.attachedAvatarNodeOffset = offset
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                transition.updateSublayerTransformOffset(layer: headerNode.layer, offset: CGPoint(x: offset, y: 0.0))
            }
        }
    }
    
    open func updateAttachedAvatarNodeIsHidden(isHidden: Bool, transition: ContainedViewLayoutTransition) {
        self.attachedAvatarNodeIsHidden = isHidden
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                headerNode.updateAvatarIsHidden(isHidden: self.attachedAvatarNodeIsHidden, transition: transition)
            }
        }
    }
    
    /// The space this row reserves in its top layout inset for the date (and topic) header attached to it,
    /// which the first message of a day carries. Positioning on the message rather than its row leaves it
    /// out: the header moves to an older message of the same day once that one loads. `compact` and
    /// `regular` agree on both heights. A row that never reports its header here answers 0.
    public var attachedDateHeaderInset: CGFloat {
        let constants = ChatMessageItemLayoutConstants.compact
        switch (self.attachedDateHeader.hasDate, self.attachedDateHeader.hasPeer) {
        case (true, true):
            return constants.timestampDateAndTopicHeaderHeight
        case (true, false), (false, true):
            return constants.timestampHeaderHeight
        case (false, false):
            return 0.0
        }
    }

    /// Bubble mode off: what this row's selection and highlight bands are laid out from, recorded at its last layout.
    /// Nil with bubbles, where no band exists.
    public final var bubblelessRowBandInputs: ChatMessageBubblelessRowBandInputs?
    private var bubblelessSelectionBandNode: ASDisplayNode?
    private var bubblelessHighlightBandNode: ASDisplayNode?
    
    /// Shows, moves or fades out the rounded band behind this row in selection without bubbles (spec 5.8).
    /// `contentShift` is the selection shift the row's content takes now and `previousContentShift` the one it is
    /// animating from: the band gives the shift back, so it stays put while the content moves.
    public final func updateBubblelessSelectionBand(isSelected: Bool, contentShift: CGFloat, previousContentShift: CGFloat, animated: Bool) {
        guard isSelected, let item = self.item, let inputs = self.bubblelessRowBandInputs, inputs.hasSelectionBand else {
            if let bandNode = self.bubblelessSelectionBandNode {
                self.bubblelessSelectionBandNode = nil
                if animated {
                    let slideBack = previousContentShift - contentShift
                    if slideBack != 0.0 {
                        bandNode.layer.animatePosition(from: CGPoint(), to: CGPoint(x: slideBack, y: 0.0), duration: 0.2, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, removeOnCompletion: false, additive: true)
                    }
                    bandNode.layer.animateAlpha(from: CGFloat(bandNode.layer.presentation()?.opacity ?? 1.0), to: 0.0, duration: chatMessageBubblelessSelectionBandFadeOutDuration, removeOnCompletion: false, completion: { [weak bandNode] _ in
                        bandNode?.removeFromSupernode()
                    })
                } else {
                    bandNode.removeFromSupernode()
                }
            }
            return
        }
        let joins = chatMessageBubblelessBandJoins(isSelected: true, aboveSelected: inputs.selectedAbove, belowSelected: inputs.selectedBelow, headerBetweenAbove: false, headerBetweenBelow: false)
        let color = item.presentationData.theme.theme.list.itemAccentColor.withMultipliedAlpha(chatMessageBubblelessSelectionBandAlpha)
        let bandNode: ASDisplayNode
        let isNew: Bool
        if let current = self.bubblelessSelectionBandNode {
            bandNode = current
            isNew = false
        } else {
            bandNode = ASDisplayNode()
            bandNode.isLayerBacked = true
            self.insertSubnode(bandNode, at: 0)
            self.bubblelessSelectionBandNode = bandNode
            isNew = true
        }
        self.layoutBubblelessRowBand(bandNode, inputs: inputs, joins: joins, contentShift: contentShift, color: color, mainRadius: item.presentationData.chatBubbleCorners.mainRadius)
        if isNew && animated {
            let slideIn = contentShift - previousContentShift
            if slideIn != 0.0 {
                bandNode.layer.animatePosition(from: CGPoint(x: slideIn, y: 0.0), to: CGPoint(), duration: 0.2, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, additive: true)
            }
            bandNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: chatMessageBubblelessBandFadeInDuration)
        }
    }
    
    /// Shows, moves or fades out the band that replaces the bubble's flash when a reply or link leads here without
    /// bubbles; `color` nil fades it out.
    public final func updateBubblelessHighlightBand(color: UIColor?, contentShift: CGFloat, animated: Bool) {
        guard let color, let item = self.item, let inputs = self.bubblelessRowBandInputs, inputs.hasHighlightBand else {
            if let bandNode = self.bubblelessHighlightBandNode {
                self.bubblelessHighlightBandNode = nil
                if animated {
                    bandNode.layer.animateAlpha(from: CGFloat(bandNode.layer.presentation()?.opacity ?? 1.0), to: 0.0, duration: chatMessageBubblelessHighlightBandFadeOutDuration, removeOnCompletion: false, completion: { [weak bandNode] _ in
                        bandNode?.removeFromSupernode()
                    })
                } else {
                    bandNode.removeFromSupernode()
                }
            }
            return
        }
        let bandNode: ASDisplayNode
        let isNew: Bool
        if let current = self.bubblelessHighlightBandNode {
            bandNode = current
            isNew = false
        } else {
            bandNode = ASDisplayNode()
            bandNode.isLayerBacked = true
            self.insertSubnode(bandNode, at: 0)
            self.bubblelessHighlightBandNode = bandNode
            isNew = true
        }
        self.layoutBubblelessRowBand(bandNode, inputs: inputs, joins: ChatMessageBubblelessBandJoins(above: false, below: false), contentShift: contentShift, color: color.withMultipliedAlpha(chatMessageBubblelessHighlightBandAlpha), mainRadius: item.presentationData.chatBubbleCorners.mainRadius)
        if isNew && animated {
            bandNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: chatMessageBubblelessBandFadeInDuration)
        }
    }
    
    /// Removes both bands at once (the mode came back to bubbles, or the row cannot have them).
    public final func removeBubblelessRowBands() {
        if let bandNode = self.bubblelessSelectionBandNode {
            self.bubblelessSelectionBandNode = nil
            bandNode.removeFromSupernode()
        }
        if let bandNode = self.bubblelessHighlightBandNode {
            self.bubblelessHighlightBandNode = nil
            bandNode.removeFromSupernode()
        }
    }
    
    private func layoutBubblelessRowBand(_ bandNode: ASDisplayNode, inputs: ChatMessageBubblelessRowBandInputs, joins: ChatMessageBubblelessBandJoins, contentShift: CGFloat, color: UIColor, mainRadius: CGFloat) {
        // The row's own coordinates start `insets.top` above its content; the name's top is in content coordinates.
        let rowBounds = self.bounds
        let top = chatMessageBubblelessRowBandTop(dateHeaderInset: self.attachedDateHeaderInset, nameTop: inputs.nameTop.map { $0 + self.insets.top }, layoutTopInset: self.insets.top, joinsAbove: joins.above)
        var frame = chatMessageBubblelessRowBandFrame(rowSize: rowBounds.size, leftSafeInset: self.safeInsets.left, rightSafeInset: self.safeInsets.right, top: top)
        frame.origin.x += rowBounds.minX - contentShift
        frame.origin.y += rowBounds.minY
        bandNode.frame = frame
        bandNode.backgroundColor = color
        bandNode.cornerRadius = chatMessageBubblelessRowBandCornerRadius(mainRadius: mainRadius, height: frame.height)
        var maskedCorners: CACornerMask = []
        if !joins.above {
            maskedCorners.insert([.layerMinXMinYCorner, .layerMaxXMinYCorner])
        }
        if !joins.below {
            maskedCorners.insert([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        }
        bandNode.layer.maskedCorners = maskedCorners
    }
    
    open func updateAttachedDateHeader(hasDate: Bool, hasPeer: Bool) {
        self.attachedDateHeader = (hasDate, hasPeer)
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageDateHeaderNode {
                headerNode.updateItem(hasDate: hasDate, hasPeer: hasPeer)
            }
        }
    }
    
    open func unreadMessageRangeUpdated() {
    }
    
    open func contentFrame() -> CGRect {
        return self.bounds
    }

    /// The bottom of everything the item draws for its message (in this node): `contentFrame()`'s, or lower where
    /// something hangs under it (the buttons under a bubble). A host laying the message out among its own content (the
    /// News tab's post row) makes room down to here.
    open func contentBottom() -> CGFloat {
        return self.contentFrame().maxY
    }
    
    private func playEffectAnimation(effect: AvailableMessageEffects.MessageEffect, force: Bool) {
        guard let item = self.item else {
            return
        }
        if self.playedEffectAnimation && !force {
            return
        }
        self.playedEffectAnimation = true
        
        if let effectAnimation = effect.effectAnimation?._parse() {
            self.playEffectAnimation(resource: effectAnimation.resource)
            if self.fetchEffectDisposable == nil {
                self.fetchEffectDisposable = freeMediaFileResourceInteractiveFetched(account: item.context.account, userLocation: .other, fileReference: .standalone(media: effectAnimation), resource: effectAnimation.resource).startStrict()
            }
        } else {
            let effectSticker = effect.effectSticker._parse()
            if let effectFile = effectSticker.videoThumbnails.first {
                self.playEffectAnimation(resource: effectFile.resource)
                if self.fetchEffectDisposable == nil {
                    self.fetchEffectDisposable = freeMediaFileResourceInteractiveFetched(account: item.context.account, userLocation: .other, fileReference: .standalone(media: effectSticker), resource: effectFile.resource).startStrict()
                }
            }
        }
    }
    
    open func messageEffectTargetView() -> UIView? {
        return nil
    }
    
    private func playEffectAnimation(resource: EngineRawMediaResource) {
        guard let item = self.item else {
            return
        }
        guard let transitionNode = item.controllerInteraction.getMessageTransitionNode() as? ChatMessageTransitionNode else {
            return
        }
        
        let source = AnimatedStickerResourceSource(account: item.context.account, resource: resource, fitzModifier: nil)
        
        let animationSize = CGSize(width: 380.0, height: 380.0)
        let animationNodeFrame: CGRect
        
        guard let messageEffectView = self.messageEffectTargetView() else {
            return
        }
        
        animationNodeFrame = animationSize.centered(around: messageEffectView.convert(messageEffectView.bounds, to: self.view).center)
        
        if self.effectAnimationNodes.count >= 2 {
            return
        }
        
        let incomingMessage = item.message.effectivelyIncoming(item.context.account.peerId)

        do {
            let pathPrefix = item.context.engine.resources.shortLivedResourceCachePathPrefix(id: EngineMediaResource.Id(resource.id))
            
            let additionalAnimationNode: AnimatedStickerNode
            var effectiveScale: CGFloat = 1.0
            #if targetEnvironment(simulator)
            additionalAnimationNode = DirectAnimatedStickerNode()
            effectiveScale = 1.4
            #else
            additionalAnimationNode = DirectAnimatedStickerNode()
            effectiveScale = 1.4
            #endif
            additionalAnimationNode.updateLayout(size: animationSize)
            additionalAnimationNode.setup(source: source, width: Int(animationSize.width * effectiveScale), height: Int(animationSize.height * effectiveScale), playbackMode: .once, mode: .direct(cachePathPrefix: pathPrefix))
            var animationFrame: CGRect
            let offsetScale: CGFloat = 0.3
            animationFrame = animationNodeFrame.offsetBy(dx: incomingMessage ? animationNodeFrame.width * offsetScale : -animationNodeFrame.width * offsetScale, dy: -10.0)
            
            animationFrame = animationFrame.offsetBy(dx: 0.0, dy: self.insets.top)
            additionalAnimationNode.frame = animationFrame
            if incomingMessage {
                additionalAnimationNode.transform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
            }

            let decorationNode = transitionNode.add(decorationView: additionalAnimationNode.view, itemNode: self, aboveEverything: true)
            additionalAnimationNode.completed = { [weak self, weak decorationNode, weak transitionNode] _ in
                guard let decorationNode = decorationNode else {
                    return
                }
                self?.effectAnimationNodes.removeAll(where: { $0 === decorationNode })
                transitionNode?.remove(decorationNode: decorationNode)
            }
            additionalAnimationNode.isPlayingChanged = { [weak self, weak decorationNode, weak transitionNode] isPlaying in
                if !isPlaying {
                    guard let decorationNode = decorationNode else {
                        return
                    }
                    self?.effectAnimationNodes.removeAll(where: { $0 === decorationNode })
                    transitionNode?.remove(decorationNode: decorationNode)
                }
            }

            self.effectAnimationNodes.append(decorationNode)

            additionalAnimationNode.visibility = true
        }
    }
    
    public func removeEffectAnimations() {
        for decorationNode in self.effectAnimationNodes {
            if let additionalAnimationNode = decorationNode.contentView.asyncdisplaykit_node as? AnimatedStickerNode {
                additionalAnimationNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak additionalAnimationNode] _ in
                    additionalAnimationNode?.visibility = false
                })
            }
        }
    }
    
    public func currentMessageEffect() -> AvailableMessageEffects.MessageEffect? {
        guard let item = self.item else {
            return nil
        }
        var messageEffect: AvailableMessageEffects.MessageEffect?
        for attribute in item.message.attributes {
            if let attribute = attribute as? EffectMessageAttribute {
                if let availableMessageEffects = item.associatedData.availableMessageEffects {
                    for effect in availableMessageEffects.messageEffects {
                        if effect.id == attribute.id {
                            messageEffect = effect
                            break
                        }
                    }
                }
                break
            }
        }
        return messageEffect
    }
    
    public func playMessageEffect(force: Bool) {
        if let messageEffect = self.currentMessageEffect() {
            self.playEffectAnimation(effect: messageEffect, force: force)
        }
    }
}

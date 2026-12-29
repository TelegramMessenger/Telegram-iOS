import Foundation
import Postbox
internal import TelegramApi

public extension MessageFlags {
    var isSending: Bool {
        return (self.contains(.Unsent) || self.contains(.Sending)) && !self.contains(.Failed)
    }
}

public struct EphemeralForwardParams {
    public let botPeerId: PeerId?
    public let authorId: PeerId?
    public let sourceId: PeerId?
    public let sourceMessageId: MessageId?
    public let inlineBotPeerId: PeerId?
}

public func ephemeralForwardParams(_ message: Message) -> EphemeralForwardParams? {
    guard Namespaces.Message.allEphemeral.contains(message.id.namespace) else {
        return nil
    }

    var botPeerId: PeerId?
    if let author = message.author as? TelegramUser, author.botInfo != nil {
        botPeerId = author.id
    } else {
        for attribute in message.attributes {
            let candidateId: PeerId?
            if let attribute = attribute as? EphemeralMessageAttribute, attribute.receiverId != 0 {
                candidateId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(attribute.receiverId))
            } else if let attribute = attribute as? EphemeralOutgoingMessageAttribute {
                candidateId = attribute.botPeerId
            } else {
                candidateId = nil
            }

            if let candidateId, let candidate = message.peers[candidateId] as? TelegramUser, candidate.botInfo != nil {
                botPeerId = candidateId
                break
            }
        }
    }

    if message.id.namespace == Namespaces.Message.EphemeralLocal {
        return EphemeralForwardParams(
            botPeerId: botPeerId,
            authorId: botPeerId ?? message.author?.id,
            sourceId: nil,
            sourceMessageId: nil,
            inlineBotPeerId: nil
        )
    }

    var sourceId: PeerId?
    var sourceMessageId: MessageId?
    if let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
        sourceId = channel.id
        sourceMessageId = message.id
    }

    return EphemeralForwardParams(
        botPeerId: botPeerId,
        authorId: botPeerId != nil ? (sourceId ?? message.author?.id) : message.author?.id,
        sourceId: sourceId,
        sourceMessageId: sourceMessageId,
        inlineBotPeerId: botPeerId
    )
}

/// The bot a reply to a stored `EphemeralLocal` message is sent to: such a reply is itself an ephemeral message, to
/// that bot. An incoming message's bot is its author, an outgoing one's its receiver. nil for any other message, and
/// for an incoming one whose author is not stored: a bot the account never opened sends its ephemeral messages
/// without its user (`apiEphemeralMessagePeerIds` does not require it), and a reply to them can be neither offered
/// nor sent.
public func ephemeralReplyBotPeerId(_ message: Message, accountPeerId: PeerId) -> PeerId? {
    guard message.id.namespace == Namespaces.Message.EphemeralLocal, message.id.id > 0 else {
        return nil
    }

    if message.flags.contains(.Incoming) {
        guard let authorId = message.author?.id, authorId != accountPeerId else {
            return nil
        }
        return authorId
    }

    if let attribute = message.attributes.first(where: { $0 is EphemeralMessageAttribute }) as? EphemeralMessageAttribute, attribute.receiverId != 0 {
        return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(attribute.receiverId))
    }

    return nil
}

public extension Message {
    var activeEphemeralReplacementMessage: Message? {
        for attribute in self.attributes {
            if let attribute = attribute as? EphemeralReplacementMessageAttribute, case .active = attribute.state {
                return self.associatedMessages[attribute.replacementMessageId]
            }
        }
        return nil
    }

    var callbackTargetMessageId: MessageId {
        return self.activeEphemeralReplacementMessage?.id ?? self.id
    }

    func withAppliedEphemeralReplacementMessage() -> Message {
        guard let replacementMessage = self.activeEphemeralReplacementMessage else {
            return self
        }

        func isReplacementContentAttribute(_ attribute: MessageAttribute) -> Bool {
            return attribute is TextEntitiesMessageAttribute
                || attribute is ReplyMarkupMessageAttribute
                || attribute is RichTextMessageAttribute
                || attribute is InvertMediaMessageAttribute
                || attribute is NonPremiumMessageAttribute
                || attribute is MediaSpoilerMessageAttribute
                || attribute is ForwardVideoTimestampAttribute
                || attribute is WebpagePreviewMessageAttribute
        }

        var attributes = self.attributes.filter { !isReplacementContentAttribute($0) }
        attributes.append(contentsOf: replacementMessage.attributes.filter(isReplacementContentAttribute))

        var peers = self.peers
        for (id, peer) in replacementMessage.peers {
            peers[id] = peer
        }

        var associatedMessages = self.associatedMessages
        for (id, message) in replacementMessage.associatedMessages {
            associatedMessages[id] = message
        }

        var associatedMessageIds = self.associatedMessageIds
        for id in replacementMessage.associatedMessageIds where !associatedMessageIds.contains(id) {
            associatedMessageIds.append(id)
        }

        var associatedMedia = self.associatedMedia
        for (id, media) in replacementMessage.associatedMedia {
            associatedMedia[id] = media
        }

        var associatedStories = self.associatedStories
        for (id, story) in replacementMessage.associatedStories {
            associatedStories[id] = story
        }

        return Message(
            stableId: self.stableId,
            stableVersion: self.stableVersion,
            id: self.id,
            globallyUniqueId: self.globallyUniqueId,
            groupingKey: self.groupingKey,
            groupInfo: self.groupInfo,
            threadId: self.threadId,
            timestamp: self.timestamp,
            flags: self.flags,
            tags: self.tags,
            globalTags: self.globalTags,
            localTags: self.localTags,
            customTags: self.customTags,
            forwardInfo: self.forwardInfo,
            author: self.author,
            text: replacementMessage.text,
            attributes: attributes,
            media: replacementMessage.media,
            peers: peers,
            associatedMessages: associatedMessages,
            associatedMessageIds: associatedMessageIds,
            associatedMedia: associatedMedia,
            associatedThreadInfo: self.associatedThreadInfo,
            associatedStories: associatedStories
        )
    }

    var ephemeralOutgoingAttribute: EphemeralOutgoingMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? EphemeralOutgoingMessageAttribute {
                return attribute
            }
        }
        return nil
    }

    var visibleButtonKeyboardMarkup: ReplyMarkupMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? ReplyMarkupMessageAttribute {
                if !attribute.flags.contains(.inline) && !attribute.rows.isEmpty {
                    if attribute.flags.contains(.personal) {
                        if !personal {
                            return nil
                        }
                    }
                    return attribute
                }
            }
        }
        return nil
    }

    var visibleReplyMarkupPlaceholder: String? {
        for attribute in self.attributes {
            if let attribute = attribute as? ReplyMarkupMessageAttribute {
                if !attribute.flags.contains(.inline) {
                    if attribute.flags.contains(.personal) {
                        if !personal {
                            return nil
                        }
                    }
                    return attribute.placeholder
                }
            }
        }
        return nil
    }
    
    var muted: Bool {
        for attribute in self.attributes {
            if let attribute = attribute as? NotificationInfoMessageAttribute {
                return attribute.flags.contains(.muted)
            }
        }
        return false
    }
    
    var personal: Bool {
        for attribute in self.attributes {
            if let attribute = attribute as? NotificationInfoMessageAttribute {
                return attribute.flags.contains(.personal)
            }
        }
        return false
    }
    
    var requestsSetupReply: Bool {
        for attribute in self.attributes {
            if let attribute = attribute as? ReplyMarkupMessageAttribute {
                if !attribute.flags.contains(.inline) {
                    if attribute.flags.contains(.personal) {
                        if !personal {
                            return false
                        }
                    }
                    return attribute.flags.contains(.setupReply)
                }
            }
        }
        return false
    }
    
    var isScam: Bool {
        if let author = self.author, author.isScam {
            return true
        }
        if let forwardAuthor = self.forwardInfo?.author, forwardAuthor.isScam {
            return true
        }
        for attribute in self.attributes {
            if let attribute = attribute as? InlineBotMessageAttribute, let peerId = attribute.peerId, let bot = self.peers[peerId] as? TelegramUser, bot.isScam {
               return true
            }
        }
        return false
    }
    
    var isFake: Bool {
        if let author = self.author, author.isFake {
            return true
        }
        if let forwardAuthor = self.forwardInfo?.author, forwardAuthor.isFake {
            return true
        }
        for attribute in self.attributes {
            if let attribute = attribute as? InlineBotMessageAttribute, let peerId = attribute.peerId, let bot = self.peers[peerId] as? TelegramUser, bot.isFake {
               return true
            }
        }
        return false
    }
    
    var sourceReference: SourceReferenceMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? SourceReferenceMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var sourceAuthorInfo: SourceAuthorInfoMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? SourceAuthorInfoMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var effectiveAuthor: Peer? {
        if let sourceAuthorInfo = self.sourceAuthorInfo {
            if let sourceAuthorId = sourceAuthorInfo.originalAuthor, let peer = self.peers[sourceAuthorId] {
                return peer
            }
        }
        if let forwardInfo = self.forwardInfo, let sourceReference = self.sourceReference, forwardInfo.author?.id == sourceReference.messageId.peerId {
            if let peer = self.peers[sourceReference.messageId.peerId] {
                return peer
            }
        } else if let forwardInfo = self.forwardInfo, forwardInfo.flags.contains(.isImported), let author = forwardInfo.author {
            return author
        }
        return self.author
    }
}

func messagesIdsGroupedByPeerId(_ ids: Set<MessageId>) -> [PeerId: [MessageId]] {
    var dict: [PeerId: [MessageId]] = [:]
    
    for id in ids {
        let peerId = id.peerId
        if dict[peerId] == nil {
            dict[peerId] = [id]
        } else {
            dict[peerId]!.append(id)
        }
    }
    
    return dict
}

func messagesIdsGroupedByPeerId(_ ids: [MessageId]) -> [PeerId: [MessageId]] {
    var dict: [PeerId: [MessageId]] = [:]
    
    for id in ids {
        let peerId = id.peerId
        if dict[peerId] == nil {
            dict[peerId] = [id]
        } else {
            dict[peerId]!.append(id)
        }
    }
    
    return dict
}

func messagesIdsGroupedByPeerId(_ ids: ReferencedReplyMessageIds) -> [PeerId: ReferencedReplyMessageIds] {
    var dict: [PeerId: ReferencedReplyMessageIds] = [:]
    
    for (targetId, sourceId) in ids.targetIdsBySourceId {
        let peerId = sourceId.peerId
        dict[peerId, default: ReferencedReplyMessageIds()].add(sourceId: sourceId, targetId: targetId)
    }
    
    return dict
}

func messagesIdsGroupedByPeerId(_ ids: Set<MessageAndThreadId>) -> [PeerAndThreadId: [MessageId]] {
    var dict: [PeerAndThreadId: [MessageId]] = [:]
    
    for id in ids {
        let peerAndThreadId = PeerAndThreadId(peerId: id.messageId.peerId, threadId: id.threadId)
        if dict[peerAndThreadId] == nil {
            dict[peerAndThreadId] = [id.messageId]
        } else {
            dict[peerAndThreadId]!.append(id.messageId)
        }
    }
    
    return dict
}

func messagesIdsGroupedByPeerId(_ ids: [MessageAndThreadId]) -> [PeerAndThreadId: [MessageId]] {
    var dict: [PeerAndThreadId: [MessageId]] = [:]
    
    for id in ids {
        let peerAndThreadId = PeerAndThreadId(peerId: id.messageId.peerId, threadId: id.threadId)
        if dict[peerAndThreadId] == nil {
            dict[peerAndThreadId] = [id.messageId]
        } else {
            dict[peerAndThreadId]!.append(id.messageId)
        }
    }
    
    return dict
}

func locallyRenderedMessage(message: StoreMessage, peers: [PeerId: Peer], associatedThreadInfo: Message.AssociatedThreadInfo? = nil, associatedMessages: SimpleDictionary<MessageId, Message> = SimpleDictionary()) -> Message? {
    guard case let .Id(id) = message.id else {
        return nil
    }
    
    var messagePeers = SimpleDictionary<PeerId, Peer>()
    
    var author: Peer?
    if let authorId = message.authorId {
        author = peers[authorId]
        if let author = author {
            messagePeers[author.id] = author
        }
    }
    
    if let peer = peers[id.peerId] {
        messagePeers[peer.id] = peer
        
        if let group = peer as? TelegramGroup, let migrationReference = group.migrationReference {
            if let channelPeer = peers[migrationReference.peerId] {
                messagePeers[channelPeer.id] = channelPeer
            }
        }
        
        if let channel = peer as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId {
            if let channelPeer = peers[linkedMonoforumId] {
                messagePeers[channelPeer.id] = channelPeer
            }
            
            if let threadId = message.threadId {
                if let threadPeer = peers[PeerId(threadId)] {
                    messagePeers[threadPeer.id] = threadPeer
                }
            }
        }
    }
    
    for media in message.media {
        for peerId in media.peerIds {
            if let peer = peers[peerId] {
                messagePeers[peer.id] = peer
            }
        }
    }
    
    var forwardInfo: MessageForwardInfo?
    if let info = message.forwardInfo {
        forwardInfo = MessageForwardInfo(author: info.authorId.flatMap({ peers[$0] }), source: info.sourceId.flatMap({ peers[$0] }), sourceMessageId: info.sourceMessageId, date: info.date, authorSignature: info.authorSignature, psaType: info.psaType, flags: info.flags)
        if let author = forwardInfo?.author {
            messagePeers[author.id] = author
        }
        if let source = forwardInfo?.source {
            messagePeers[source.id] = source
        }
    }

    var hasher = Hasher()
    hasher.combine(id.id)
    hasher.combine(id.peerId)
    
    let hashValue = Int64(hasher.finalize())
    let first = UInt32((hashValue >> 32) & 0xffffffff)
    let second = UInt32(hashValue & 0xffffffff)
    let stableId = first &+ second
        
    return Message(stableId: stableId, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: message.threadId, timestamp: message.timestamp, flags: MessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: [], forwardInfo: forwardInfo, author: author, text: message.text, attributes: message.attributes, media: message.media, peers: messagePeers, associatedMessages: associatedMessages, associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: associatedThreadInfo, associatedStories: [:])
}

func locallyRenderedMessage(message: StoreMessage, peers: AccumulatedPeers, associatedThreadInfo: Message.AssociatedThreadInfo? = nil) -> Message? {
    guard case let .Id(id) = message.id else {
        return nil
    }
    
    var messagePeers = SimpleDictionary<PeerId, Peer>()
    
    var author: Peer?
    if let authorId = message.authorId {
        author = peers.get(authorId)
        if let author = author {
            messagePeers[author.id] = author
        }
    }
    
    if let peer = peers.get(id.peerId) {
        messagePeers[peer.id] = peer
        
        if let group = peer as? TelegramGroup, let migrationReference = group.migrationReference {
            if let channelPeer = peers.get(migrationReference.peerId) {
                messagePeers[channelPeer.id] = channelPeer
            }
        }
    }
    
    for media in message.media {
        for peerId in media.peerIds {
            if let peer = peers.get(peerId) {
                messagePeers[peer.id] = peer
            }
        }
    }
    
    var forwardInfo: MessageForwardInfo?
    if let info = message.forwardInfo {
        forwardInfo = MessageForwardInfo(author: info.authorId.flatMap({ peers.get($0) }), source: info.sourceId.flatMap({ peers.get($0) }), sourceMessageId: info.sourceMessageId, date: info.date, authorSignature: info.authorSignature, psaType: info.psaType, flags: info.flags)
        if let author = forwardInfo?.author {
            messagePeers[author.id] = author
        }
        if let source = forwardInfo?.source {
            messagePeers[source.id] = source
        }
    }

    var hasher = Hasher()
    hasher.combine(id.id)
    hasher.combine(id.peerId)
    
    let hashValue = Int64(hasher.finalize())
    let first = UInt32((hashValue >> 32) & 0xffffffff)
    let second = UInt32(hashValue & 0xffffffff)
    let stableId = first &+ second
        
    return Message(stableId: stableId, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: message.threadId, timestamp: message.timestamp, flags: MessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: [], forwardInfo: forwardInfo, author: author, text: message.text, attributes: message.attributes, media: message.media, peers: messagePeers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: associatedThreadInfo, associatedStories: [:])
}

public extension Message {
    func effectivelyIncoming(_ accountPeerId: PeerId) -> Bool {
        if self.id.peerId == accountPeerId {
            if let sourceAuthorInfo = self.sourceAuthorInfo {
                if sourceAuthorInfo.originalOutgoing {
                    return false
                } else if let originalAuthor = sourceAuthorInfo.originalAuthor, originalAuthor == accountPeerId {
                    return false
                }
            } else if let forwardInfo = self.forwardInfo {
                if let author = forwardInfo.author, author.id == accountPeerId {
                    return false
                }
            }
            
            if self.forwardInfo != nil {
                return true
            } else {
                return false
            }
        } else if self.author?.id == accountPeerId {
            if let channel = self.peers[self.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
                return true
            }
            return false
        } else if self.flags.contains(.Incoming) {
            return true
        } else if let channel = self.peers[self.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
            return true
        } else {
            return false
        }
    }
    
    func effectivelyFailed(timestamp: Int32) -> Bool {
        if self.flags.contains(.Failed) {
            return true
        } else if self.ephemeralOutgoingAttribute?.state == .failed {
            return true
        } else if self.id.namespace == Namespaces.Message.ScheduledCloud && self.timestamp != scheduleWhenOnlineTimestamp {
            return timestamp > self.timestamp + 60
        } else {
            return false
        }
    }
    
    func isCopyProtected() -> Bool {
        if self.flags.contains(.CopyProtected) {
            return true
        } else if let group = self.peers[self.id.peerId] as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
            return true
        } else if let channel = self.peers[self.id.peerId] as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
            return true
        } else {
            return false
        }
    }
    
    func isSensitiveContent(platform: String, contentSettings: ContentSettings) -> Bool {
        if let rules = self.restrictedContentAttribute?.rules, rules.containsSensitiveRule(platform: platform, contentSettings: contentSettings) {
            return true
        }
        if let peer = self.peers[self.id.peerId], peer.hasSensitiveContent(platform: platform, contentSettings: contentSettings) {
            return true
        }
        return false
    }
}

public extension Message {
    var secretMediaDuration: Double? {
        var found = false
        for attribute in self.attributes {
            if let _ = attribute as? AutoremoveTimeoutMessageAttribute {
                found = true
                break
            } else if let _ = attribute as? AutoclearTimeoutMessageAttribute {
                found = true
                break
            }
        }
        
        if !found {
            return nil
        }
        
        return mediaTimerDuration(media: self.media)
    }
}

public extension Message {
    var isSentOrAcknowledged: Bool {
        if self.flags.contains(.Failed) {
            return false
        } else if self.ephemeralOutgoingAttribute?.state == .failed {
            return false
        } else if self.flags.isSending {
            for attribute in self.attributes {
                if let attribute = attribute as? OutgoingMessageInfoAttribute {
                    if attribute.acknowledged {
                        return true
                    }
                }
            }
            return false
        } else {
            return true
        }
    }
}

public extension Message {
    var adAttribute: AdMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? AdMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var factCheckAttribute: FactCheckMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? FactCheckMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var inlineBotAttribute: InlineBusinessBotMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? InlineBusinessBotMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var derivedDataAttribute: DerivedDataMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? DerivedDataMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var forwardVideoTimestampAttribute: ForwardVideoTimestampAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? ForwardVideoTimestampAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var guestChatAttribute: GuestChatMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? GuestChatMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    var isEphemeral: Bool {
        for attribute in self.attributes {
            if attribute is EphemeralMessageAttribute || attribute is EphemeralOutgoingMessageAttribute {
                return true
            }
        }
        return false
    }
}

public extension Message {
    var reactionsAttribute: ReactionsMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? ReactionsMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    func effectiveReactionsAttribute(isTags: Bool) -> ReactionsMessageAttribute? {
        if !self.hasReactions {
            return nil
        }
        
        if let result = mergedMessageReactions(attributes: self.attributes, isTags: isTags) {
            return result
        } else {
            return nil
        }
    }
    func effectiveReactions(isTags: Bool) -> [MessageReaction]? {
        if !self.hasReactions {
            return nil
        }
        
        if let result = mergedMessageReactions(attributes: self.attributes, isTags: isTags) {
            return result.reactions
        } else {
            return nil
        }
    }
    var hasReactions: Bool {
        for attribute in self.attributes {
            if let attribute = attribute as? ReactionsMessageAttribute {
                if !attribute.reactions.isEmpty {
                    return true
                }
            }
        }
        for attribute in self.attributes {
            if let attribute = attribute as? PendingReactionsMessageAttribute {
                if !attribute.reactions.isEmpty {
                    return true
                }
            }
        }
        return false
    }
    
    var textEntitiesAttribute: TextEntitiesMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? TextEntitiesMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var restrictedContentAttribute: RestrictedContentMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? RestrictedContentMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var paidContent: TelegramMediaPaidContent? {
        return self.media.first(where: { $0 is TelegramMediaPaidContent }) as? TelegramMediaPaidContent
    }
    
    var authorSignatureAttribute: AuthorSignatureMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? AuthorSignatureMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    
    var paidStarsAttribute: PaidStarsMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? PaidStarsMessageAttribute {
                return attribute
            }
        }
        return nil
    }
}

public extension Message {
    var webpagePreviewAttribute: WebpagePreviewMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? WebpagePreviewMessageAttribute {
                return attribute
            }
        }
        return nil
    }
    var invertMedia: Bool {
        for attribute in self.attributes {
            if let _ = attribute as? InvertMediaMessageAttribute {
                return true
            }
        }
        return false
    }
    var invertMediaAttribute: InvertMediaMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? InvertMediaMessageAttribute {
                return attribute
            }
        }
        return nil
    }
}

public extension Message {
    var pendingProcessingAttribute: PendingProcessingMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? PendingProcessingMessageAttribute {
                return attribute
            }
        }
        return nil
    }
}

public extension Message {
    func areReactionsTags(accountPeerId: PeerId) -> Bool {
        if self.id.peerId == accountPeerId {
            if let reactionsAttribute = self.reactionsAttribute, !reactionsAttribute.reactions.isEmpty {
                return reactionsAttribute.isTags
            } else {
                return true
            }
        }
        return false
    }
}

public extension Message {
    var richText: RichTextMessageAttribute? {
        for attribute in self.attributes {
            if let attribute = attribute as? RichTextMessageAttribute {
                return attribute
            }
        }
        return nil
    }
}

public extension Message {
    /// The caption of a voice or round video message, nil without one and for any other message. It takes the
    /// transcription's place everywhere: the message is not transcribed, and what reads its spoken
    /// text reads this.
    var voiceOrRoundVideoCaption: String? {
        guard !self.text.isEmpty else {
            return nil
        }
        let isVoiceOrRoundVideo = self.media.contains(where: { media in
            guard let file = media as? TelegramMediaFile else {
                return false
            }
            return file.isVoice || file.isInstantVideo
        })
        return isVoiceOrRoundVideo ? self.text : nil
    }

    /// The transcription a voice or round video message shows: none beside a caption. A stored one stays stored, and shows
    /// again should the caption be edited away.
    var audioTranscription: AudioTranscriptionMessageAttribute? {
        if self.voiceOrRoundVideoCaption != nil {
            return nil
        }
        return self.attributes.first(where: { $0 is AudioTranscriptionMessageAttribute }) as? AudioTranscriptionMessageAttribute
    }
}

public extension EngineMessage {
    var voiceOrRoundVideoCaption: String? {
        return self._asMessage().voiceOrRoundVideoCaption
    }

    var audioTranscription: AudioTranscriptionMessageAttribute? {
        return self._asMessage().audioTranscription
    }
}

public extension Message {
    /// The media that should drive gallery / shared-media / preview surfaces for this message.
    /// For a normal message this is exactly `self.media`. For a rich message (`text == ""`,
    /// empty `media`, carrying a `RichTextMessageAttribute`) the media lives inside the
    /// instant page, so fall back to it. Scope note: callers take the FIRST media for now.
    var effectiveMedia: [Media] {
        if !self.media.isEmpty {
            return self.media
        }
        if let richText = self.richText {
            return richText.instantPage.allMedia()
        }
        return self.media
    }
}

public extension EngineMessage {
    var effectiveMedia: [Media] {
        return self._asMessage().effectiveMedia
    }
}

public func _internal_parseMediaAttachment(data: Data) -> Media? {
    guard let object = Api.parse(Buffer(buffer: MemoryBuffer(data: data))) else {
        return nil
    }
    if let photo = object as? Api.Photo {
        return telegramMediaImageFromApiPhoto(photo)
    } else if let file = object as? Api.Document {
        return telegramMediaFileFromApiDocument(file, altDocuments: [])
    } else {
        return nil
    }
}

public extension Message {
    func messageEffect(availableMessageEffects: AvailableMessageEffects?) -> AvailableMessageEffects.MessageEffect? {
        guard let availableMessageEffects else {
            return nil
        }
        for attribute in self.attributes {
            if let attribute = attribute as? EffectMessageAttribute {
                for effect in availableMessageEffects.messageEffects {
                    if effect.id == attribute.id {
                        return effect
                    }
                }
                break
            }
        }
        return nil
    }
}

public extension Message {
    /// Whether a notification of this message (the in-app notification banner, a push notification's attachment) shows
    /// no image of its media, where the bubble's own spoiler and timer covers are absent: media under a spoiler,
    /// self-destructing media, and paid media. Paid media is hidden even once purchased, when the bubble shows it: a
    /// notification is for media just received, which is not purchased yet.
    var hidesMediaInNotifications: Bool {
        if self.containsSecretMedia || self.media.contains(where: { $0 is TelegramMediaPaidContent }) {
            return true
        }
        return self.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute })
    }
}

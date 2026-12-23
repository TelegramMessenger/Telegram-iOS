import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit


public enum StandaloneMedia {
    case image(Data)
    case file(data: Data, mimeType: String, attributes: [TelegramMediaFileAttribute])
}

private enum StandaloneMessageContent {
    case text(String)
    case media(Api.InputMedia, String)
}

private enum StandaloneSendMessageEvent {
    case result(StandaloneMessageContent)
    case progress(Float)
}

public enum StandaloneSendMessageError {
    case generic
}

public enum StandaloneSendMessageStatus {
    case progress(Float)
    case done
}

public struct StandaloneSendMessagesError {
    public var peerId: PeerId
    public var reason: PendingMessageFailureReason?
    
    public init(
        peerId: PeerId,
        reason: PendingMessageFailureReason?
    ) {
        self.peerId = peerId
        self.reason = reason
    }
}

public struct StandaloneSendEnqueueMessage {
    public struct Text {
        public var string: String
        public var entities: [MessageTextEntity]
        
        public init(
            string: String,
            entities: [MessageTextEntity]
        ) {
            self.string = string
            self.entities = entities
        }
    }
    
    public struct Image {
        public var representation: TelegramMediaImageRepresentation
        
        public init(
            representation: TelegramMediaImageRepresentation
        ) {
            self.representation = representation
        }
    }
    
    public struct Forward {
        public var sourceId: MessageId
        public var threadId: Int64?
        
        public init(
            sourceId: MessageId,
            threadId: Int64?
        ) {
            self.sourceId = sourceId
            self.threadId = threadId
        }
    }
    
    public struct ForwardOptions {
        public var hideNames: Bool
        public var hideCaptions: Bool
        
        public init(
            hideNames: Bool,
            hideCaptions: Bool
        ) {
            self.hideNames = hideNames
            self.hideCaptions = hideCaptions
        }
    }
    
    public enum Content {
        case text(text: Text)
        case image(image: Image, text: Text)
        case map(map: TelegramMediaMap)
        case arbitraryMedia(media: AnyMediaReference, text: Text)
        case forward(forward: Forward)
    }
    
    public var content: Content
    public var replyToMessageId: MessageId?
    public var forwardOptions: ForwardOptions?
    public var isSilent: Bool = false
    public var groupingKey: Int64? = nil
    public var sendPaidMessageStars: StarsAmount? = nil
    
    public init(
        content: Content,
        replyToMessageId: MessageId?
    ) {
        self.content = content
        self.replyToMessageId = replyToMessageId
    }
}

private let standaloneSendMaxAlbumSize = 10

/// Splits messages into the requests that send them, in order: a run of consecutive messages with one non-nil
/// grouping key is one album (`messages.sendMultiMedia`, at most 10 media), every other message is sent alone.
func standaloneSendBatches(groupingKeys: [Int64?]) -> [Range<Int>] {
    var result: [Range<Int>] = []
    var start = 0
    while start < groupingKeys.count {
        var end = start + 1
        if let groupingKey = groupingKeys[start] {
            while end < groupingKeys.count && end - start < standaloneSendMaxAlbumSize && groupingKeys[end] == groupingKey {
                end += 1
            }
        }
        result.append(start ..< end)
        start = end
    }
    return result
}

public func standaloneSendEnqueueMessages(
    accountPeerId: PeerId,
    postbox: Postbox,
    network: Network,
    stateManager: AccountStateManager,
    auxiliaryMethods: AccountAuxiliaryMethods,
    peerId: PeerId,
    threadId: Int64?,
    messages: [StandaloneSendEnqueueMessage]
) -> Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError> {
    return postbox.transaction { transaction -> Bool in
        if isSupportAccount(transaction: transaction, accountPeerId: accountPeerId) {
            supportApplyReadOnSend(transaction: transaction, network: network, stateManager: stateManager, peerId: peerId, sends: [SupportSendReadInfo(isDeferred: false, threadId: threadId, replyThreadId: nil)])
        }
        return supportSendsAllSilently(transaction: transaction, accountPeerId: accountPeerId)
    }
    |> castError(StandaloneSendMessagesError.self)
    |> mapToSignal { sendsAllSilently -> Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError> in
        var messages = messages
        if sendsAllSilently {
            for i in messages.indices {
                messages[i].isSilent = true
            }
        }
        return standaloneSendEnqueueMessagesUploadingContent(accountPeerId: accountPeerId, postbox: postbox, network: network, stateManager: stateManager, auxiliaryMethods: auxiliaryMethods, peerId: peerId, threadId: threadId, messages: messages)
    }
}

private func standaloneSendEnqueueMessagesUploadingContent(
    accountPeerId: PeerId,
    postbox: Postbox,
    network: Network,
    stateManager: AccountStateManager,
    auxiliaryMethods: AccountAuxiliaryMethods,
    peerId: PeerId,
    threadId: Int64?,
    messages: [StandaloneSendEnqueueMessage]
) -> Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError> {
    struct MessageResult {
        var result: PendingMessageUploadedContentResult
        var media: [Media]
        var attributes: [MessageAttribute]
        var groupingKey: Int64?
    }
    
    let signals: [Signal<MessageResult, PendingMessageUploadError>] = messages.map { message in
        var attributes: [MessageAttribute] = []
        var text: String = ""
        var media: [Media] = []
        
        switch message.content {
        case let .text(textValue):
            text = textValue.string
            if !textValue.entities.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: textValue.entities))
            }
        case let .image(image, textValue):
            media.append(TelegramMediaImage(
                imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: MediaId.Id.random(in: Int64.min ... Int64.max)),
                representations: [image.representation],
                immediateThumbnailData: nil,
                reference: nil,
                partialReference: nil,
                flags: []
            ))
            
            text = textValue.string
            if !textValue.entities.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: textValue.entities))
            }
        case let .map(mapValue):
            media.append(mapValue)
        case let .arbitraryMedia(mediaValue, textValue):
            media.append(mediaValue.media)
            
            text = textValue.string
            if !textValue.entities.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: textValue.entities))
            }
        case let .forward(forwardValue):
            attributes.append(ForwardSourceInfoAttribute(messageId: forwardValue.sourceId))
        }
        
        if let replyToMessageId = message.replyToMessageId {
            attributes.append(ReplyMessageAttribute(messageId: replyToMessageId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
        }
        if let forwardOptions = message.forwardOptions {
            attributes.append(ForwardOptionsMessageAttribute(hideNames: forwardOptions.hideNames, hideCaptions: forwardOptions.hideCaptions))
        }
        if message.isSilent {
            attributes.append(NotificationInfoMessageAttribute(flags: .muted))
        }
        if let sendPaidMessageStars = message.sendPaidMessageStars {
            attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
        }
                
        let content = messageContentToUpload(accountPeerId: accountPeerId, network: network, postbox: postbox, auxiliaryMethods: auxiliaryMethods, transformOutgoingMessageMedia: { _, _, _, _ in
            return .single(nil)
        }, messageMediaPreuploadManager: MessageMediaPreuploadManager(), revalidationContext: MediaReferenceRevalidationContext(), forceReupload: false, isGrouped: message.groupingKey != nil, passFetchProgress: true, forceNoBigParts: false, peerId: peerId, messageId: nil, attributes: attributes, text: text, media: media)
        let contentResult: Signal<PendingMessageUploadedContentResult, PendingMessageUploadError>
        switch content {
        case let .signal(value, _):
            contentResult = value
        case let .immediate(value, _):
            contentResult = .single(value)
        }
        return contentResult
        |> map { contentResult in
            return MessageResult(result: contentResult, media: media, attributes: attributes, groupingKey: message.groupingKey)
        }
    }
    
    return combineLatest(signals)
    |> mapError { _ -> StandaloneSendMessagesError in
        return StandaloneSendMessagesError(peerId: peerId, reason: nil)
    }
    |> mapToSignal { contentResults -> Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError> in
        var progressSum: Float = 0.0
        var allResults: [(result: PendingMessageUploadedContentAndReuploadInfo, media: [Media], attributes: [MessageAttribute], groupingKey: Int64?)] = []
        var allDone = true
        for result in contentResults {
            switch result.result {
            case let .progress(value):
                allDone = false
                progressSum += value.progress
            case let .content(content):
                allResults.append((content, result.media, result.attributes, result.groupingKey))
            }
        }
        if allDone {
            if peerId.namespace == Namespaces.Peer.SecretChat {
                return postbox.transaction { transaction -> Signal<Never, StandaloneSendMessagesError> in
                    var state = transaction.getPeerChatState(peerId) as? SecretChatState

                    for (content, media, attributes, _) in allResults {
                        var text: String = ""
                        switch content.content {
                        case let .text(textValue):
                            text = textValue
                        case let .media(_, textValue):
                            text = textValue
                        default:
                            break
                        }

                        if let currentState = state, let updatedState = enqueueSecretChatUploadedMessageContent(
                            transaction: transaction,
                            peerId: peerId,
                            state: currentState,
                            content: content,
                            text: text,
                            attributes: attributes,
                            media: media
                        ) {
                            state = updatedState
                        } else {
                            return .fail(StandaloneSendMessagesError(peerId: peerId, reason: .none))
                        }
                    }

                    return managedSecretChatOutgoingOperations(
                        auxiliaryMethods: auxiliaryMethods,
                        postbox: postbox,
                        network: network,
                        accountPeerId: accountPeerId,
                        mode: .standaloneComplete(peerId: peerId)
                    )
                    |> castError(StandaloneSendMessagesError.self)
                    |> ignoreValues
                }
                |> castError(StandaloneSendMessagesError.self)
                |> switchToLatest
                |> map { _ -> StandaloneSendMessageStatus in
                }
                |> then(.single(.done))
            }

            // Only media can go out in an album; the batches are sent one after another so that the messages
            // arrive in the order they were given.
            let groupingKeys = allResults.map { result -> Int64? in
                if case .media = result.result.content {
                    return result.groupingKey
                } else {
                    return nil
                }
            }
            var sendSignal: Signal<Never, StandaloneSendMessagesError> = .complete()
            for batch in standaloneSendBatches(groupingKeys: groupingKeys) {
                if batch.count > 1 {
                    sendSignal = sendSignal |> then(sendUploadedGroupedMessageContent(
                        postbox: postbox,
                        network: network,
                        stateManager: stateManager,
                        accountPeerId: accountPeerId,
                        peerId: peerId,
                        contents: allResults[batch].map { ($0.result, $0.attributes) },
                        threadId: threadId
                    ))
                } else {
                    let (content, media, attributes, _) = allResults[batch.lowerBound]
                    var text: String = ""
                    switch content.content {
                    case let .text(textValue):
                        text = textValue
                    case let .media(_, textValue):
                        text = textValue
                    default:
                        break
                    }
                    
                    sendSignal = sendSignal |> then(sendUploadedMessageContent(
                        postbox: postbox,
                        network: network,
                        stateManager: stateManager,
                        accountPeerId: accountPeerId,
                        peerId: peerId,
                        content: content,
                        text: text,
                        attributes: attributes,
                        media: media,
                        threadId: threadId
                    ))
                }
            }
            
            return sendSignal
            |> map { _ -> StandaloneSendMessageStatus in
            }
            |> then(.single(.done))
        } else {
            return .single(.progress(progressSum / max(1.0, Float(contentResults.count))))
        }
    }
}

private func enqueueSecretChatUploadedMessageContent(
    transaction: Transaction,
    peerId: PeerId,
    state: SecretChatState,
    content: PendingMessageUploadedContentAndReuploadInfo,
    text: String,
    attributes: [MessageAttribute],
    media: [Media]
) -> SecretChatState? {
    var secretFile: SecretChatOutgoingFile?
    switch content.content {
    case let .secretMedia(file, size, key):
        if let fileReference = SecretChatOutgoingFileReference(file) {
            secretFile = SecretChatOutgoingFile(reference: fileReference, size: size, key: key)
        }
    default:
        break
    }

    let layer: SecretChatLayer
    switch state.embeddedState {
    case .terminated, .handshake:
        return nil
    case .basicLayer:
        layer = .layer8
    case let .sequenceBasedLayer(sequenceState):
        layer = sequenceState.layerNegotiationState.activeLayer.secretChatLayer
    }

    let messageContents = StandaloneSecretMessageContents(
        id: Int64.random(in: Int64.min ... Int64.max),
        text: text,
        attributes: attributes,
        media: media.first,
        file: secretFile
    )

    let updatedState = addSecretChatOutgoingOperation(transaction: transaction, peerId: peerId, operation: .sendStandaloneMessage(layer: layer, contents: messageContents), state: state)
    if updatedState != state {
        transaction.setPeerChatState(peerId, state: updatedState)
    }

    return updatedState
}

private func sendUploadedMessageContent(
    postbox: Postbox,
    network: Network,
    stateManager: AccountStateManager,
    accountPeerId: PeerId,
    peerId: PeerId,
    content: PendingMessageUploadedContentAndReuploadInfo,
    text: String,
    attributes: [MessageAttribute],
    media: [Media],
    threadId: Int64?
) -> Signal<Never, StandaloneSendMessagesError> {
    return postbox.transaction { transaction -> Signal<Never, StandaloneSendMessagesError> in
        if peerId.namespace == Namespaces.Peer.SecretChat {
            return .fail(StandaloneSendMessagesError(peerId: peerId, reason: .none))
        } else if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
            var uniqueId: Int64 = 0
            var forwardSourceInfoAttribute: ForwardSourceInfoAttribute?
            var messageEntities: [Api.MessageEntity]?
            var apiRichMessage: Api.InputRichMessage?
            var replyMessageId: Int32?
            var topMsgId: Int32?
            var monoforumPeerId: Api.InputPeer?
            if let threadId {
                if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
                    if let monoforumTargetPeer = transaction.getPeer(PeerId(threadId)) {
                        monoforumPeerId = apiInputPeer(monoforumTargetPeer)
                    }
                } else {
                    replyMessageId = Int32(clamping: threadId)
                    topMsgId = Int32(clamping: threadId)
                }
            }
            var replyToStoryId: StoryId?
            var replyTodoItemId: Int32?
            var replyPollOption: Buffer?
            var scheduleTime: Int32?
            var scheduleRepeatPeriod: Int32?
            var videoTimestamp: Int32?
            var sendAsPeerId: PeerId?
            var bubbleUpEmojiOrStickersets = false
            var allowPaidStars: Int64?
            var suggestedPost: Api.SuggestedPost?
            
            var flags: Int32 = 0

            for attribute in attributes {
                if let replyAttribute = attribute as? ReplyMessageAttribute {
                    replyMessageId = replyAttribute.messageId.id
                    switch replyAttribute.innerSubject {
                    case let .todoItem(todoItemId):
                        replyTodoItemId = todoItemId
                    case let .pollOption(pollOption):
                        replyPollOption = Buffer(data: pollOption)
                    default:
                        break
                    }
                } else if let attribute = attribute as? ReplyStoryAttribute {
                    replyToStoryId = attribute.storyId
                } else if let outgoingInfo = attribute as? OutgoingMessageInfoAttribute {
                    uniqueId = outgoingInfo.uniqueId
                    bubbleUpEmojiOrStickersets = !outgoingInfo.bubbleUpEmojiOrStickersets.isEmpty
                } else if let attribute = attribute as? ForwardSourceInfoAttribute {
                    forwardSourceInfoAttribute = attribute
                } else if let attribute = attribute as? TextEntitiesMessageAttribute {
                    var associatedPeers = SimpleDictionary<PeerId, Peer>()
                    for attributePeerId in attribute.associatedPeerIds {
                        if let peer = transaction.getPeer(attributePeerId) {
                            associatedPeers[peer.id] = peer
                        }
                    }
                    messageEntities = apiTextAttributeEntities(attribute, associatedPeers: associatedPeers)
                } else if let attribute = attribute as? OutgoingContentInfoMessageAttribute {
                    if attribute.flags.contains(.disableLinkPreviews) {
                        flags |= Int32(1 << 1)
                    }
                } else if let attribute = attribute as? NotificationInfoMessageAttribute {
                    if attribute.flags.contains(.muted) {
                        flags |= Int32(1 << 5)
                    }
                } else if let attribute = attribute as? OutgoingScheduleInfoMessageAttribute {
                    flags |= Int32(1 << 10)
                    scheduleTime = attribute.scheduleTime
                    if let repeatPeriod = attribute.repeatPeriod {
                        flags |= Int32(1 << 24)
                        scheduleRepeatPeriod = repeatPeriod
                    }
                } else if let attribute = attribute as? SendAsMessageAttribute {
                    sendAsPeerId = attribute.peerId
                } else if let attribute = attribute as? ForwardVideoTimestampAttribute {
                    flags |= Int32(1 << 20)
                    videoTimestamp = attribute.timestamp
                } else if let attribute = attribute as? PaidStarsMessageAttribute {
                    allowPaidStars = attribute.stars.value
                } else if let attribute = attribute as? SuggestedPostMessageAttribute {
                    suggestedPost = attribute.apiSuggestedPost(fixMinTime: Int32(Date().timeIntervalSince1970 + 10))
                } else if let attribute = attribute as? RichTextMessageAttribute {
                    apiRichMessage = attribute.apiInputRichMessage(users: apiInputRichMessageUsers(attribute.instantPage, peer: transaction.getPeer))
                    flags |= Int32(1 << 23)
                }
            }
            
            if uniqueId == 0 {
                uniqueId = Int64.random(in: Int64.min ... Int64.max)
            }
            
            if case .forward = content.content {
            } else {
                flags |= (1 << 7)
                
                if let _ = replyMessageId {
                    flags |= Int32(1 << 0)
                }
                if let _ = messageEntities {
                    flags |= Int32(1 << 3)
                }
            }
            
            var sendAsInputPeer: Api.InputPeer?
            if let sendAsPeerId = sendAsPeerId, let sendAsPeer = transaction.getPeer(sendAsPeerId), let inputPeer = apiInputPeerOrSelf(sendAsPeer, accountPeerId: accountPeerId) {
                sendAsInputPeer = inputPeer
                flags |= (1 << 13)
            }
            
            if let _ = allowPaidStars {
                flags |= 1 << 21
            }
            
            
            let dependencyTag: PendingMessageRequestDependencyTag? = nil//(messageId: messageId)
            
            let sendMessageRequest: Signal<NetworkRequestResult<Api.Updates>, MTRpcError>
            switch content.content {
                case let .richMessage(assembledRichMessage):
                    apiRichMessage = assembledRichMessage
                    fallthrough
                case .text:
                    if bubbleUpEmojiOrStickersets {
                        flags |= Int32(1 << 15)
                    }
                
                    var replyTo: Api.InputReplyTo?
                    if let replyMessageId {
                        flags |= 1 << 0
                        
                        var replyFlags: Int32 = 0
                        if topMsgId != nil {
                            replyFlags |= 1 << 0
                        }
                        if monoforumPeerId != nil {
                            replyFlags |= 1 << 5
                        }
                        if let _ = replyTodoItemId {
                            replyFlags |= 1 << 6
                        }
                        if let _ = replyPollOption {
                            replyFlags |= 1 << 7
                        }
                        replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: replyMessageId, topMsgId: topMsgId, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: monoforumPeerId, todoItemId: replyTodoItemId, pollOption: replyPollOption, quoteRich: nil))
                    } else if let replyToStoryId {
                        if let inputPeer = transaction.getPeer(replyToStoryId.peerId).flatMap(apiInputPeer) {
                            flags |= 1 << 0
                            replyTo = .inputReplyToStory(.init(peer: inputPeer, storyId: replyToStoryId.id))
                        }
                    } else if let monoforumPeerId {
                        replyTo = .inputReplyToMonoForum(.init(monoforumPeerId: monoforumPeerId))
                    }
                
                    if suggestedPost != nil {
                        flags |= 1 << 22
                    }
                
                    sendMessageRequest = network.requestWithAdditionalInfo(Api.functions.messages.sendMessage(flags: flags, peer: inputPeer, replyTo: replyTo, message: text, randomId: uniqueId, replyMarkup: nil, entities: messageEntities, scheduleDate: scheduleTime, scheduleRepeatPeriod: scheduleRepeatPeriod, sendAs: sendAsInputPeer, quickReplyShortcut: nil, effect: nil, allowPaidStars: allowPaidStars, suggestedPost: suggestedPost, richMessage: apiRichMessage), info: .acknowledgement, tag: dependencyTag)
                case let .media(inputMedia, text):
                    if bubbleUpEmojiOrStickersets {
                        flags |= Int32(1 << 15)
                    }
                
                    var replyTo: Api.InputReplyTo?
                    if let replyMessageId = replyMessageId {
                        flags |= 1 << 0
                        
                        var replyFlags: Int32 = 0
                        if topMsgId != nil {
                            replyFlags |= 1 << 0
                        }
                        if monoforumPeerId != nil {
                            replyFlags |= 1 << 5
                        }
                        if let _ = replyTodoItemId {
                            replyFlags |= 1 << 6
                        }
                        if let _ = replyPollOption {
                            replyFlags |= 1 << 7
                        }
                        replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: replyMessageId, topMsgId: topMsgId, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: monoforumPeerId, todoItemId: replyTodoItemId, pollOption: replyPollOption, quoteRich: nil))
                    } else if let replyToStoryId = replyToStoryId {
                        if let inputPeer = transaction.getPeer(replyToStoryId.peerId).flatMap(apiInputPeer) {
                            flags |= 1 << 0
                            replyTo = .inputReplyToStory(.init(peer: inputPeer, storyId: replyToStoryId.id))
                        }
                    }
                
                    if suggestedPost != nil {
                        flags |= 1 << 22
                    }
                    
                    sendMessageRequest = network.request(Api.functions.messages.sendMedia(flags: flags, peer: inputPeer, replyTo: replyTo, media: inputMedia, message: text, randomId: uniqueId, replyMarkup: nil, entities: messageEntities, scheduleDate: scheduleTime, scheduleRepeatPeriod: scheduleRepeatPeriod, sendAs: sendAsInputPeer, quickReplyShortcut: nil, effect: nil, allowPaidStars: allowPaidStars, suggestedPost: suggestedPost), tag: dependencyTag)
                    |> map(NetworkRequestResult.result)
                case let .forward(sourceInfo):
                    if topMsgId != nil {
                        flags |= Int32(1 << 9)
                    }
                    if Namespaces.Message.allEphemeral.contains(sourceInfo.messageId.namespace) {
                        flags |= 1 << 25
                    }
                
                    if let forwardSourceInfoAttribute = forwardSourceInfoAttribute, let sourcePeer = transaction.getPeer(forwardSourceInfoAttribute.messageId.peerId), let sourceInputPeer = apiInputPeer(sourcePeer) {
                        sendMessageRequest = network.request(Api.functions.messages.forwardMessages(flags: flags, fromPeer: sourceInputPeer, id: [sourceInfo.messageId.id], randomId: [uniqueId], toPeer: inputPeer, topMsgId: topMsgId, replyTo: nil, scheduleDate: scheduleTime, scheduleRepeatPeriod: scheduleRepeatPeriod, sendAs: sendAsInputPeer, quickReplyShortcut: nil, effect: nil, videoTimestamp: videoTimestamp, allowPaidStars: allowPaidStars, suggestedPost: nil), tag: dependencyTag)
                        |> map(NetworkRequestResult.result)
                    } else {
                        sendMessageRequest = .fail(MTRpcError(errorCode: 400, errorDescription: "internal"))
                    }
                case let .chatContextResult(chatContextResult):
                    if chatContextResult.hideVia {
                        flags |= Int32(1 << 11)
                    }
                
                    var replyTo: Api.InputReplyTo?
                    if let replyMessageId = replyMessageId {
                        flags |= 1 << 0
                        
                        var replyFlags: Int32 = 0
                        if topMsgId != nil {
                            replyFlags |= 1 << 0
                        }
                        if monoforumPeerId != nil {
                            replyFlags |= 1 << 5
                        }
                        replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: replyMessageId, topMsgId: topMsgId, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: monoforumPeerId, todoItemId: nil, pollOption: nil, quoteRich: nil))
                    } else if let replyToStoryId = replyToStoryId {
                        if let inputPeer = transaction.getPeer(replyToStoryId.peerId).flatMap(apiInputPeer) {
                            flags |= 1 << 0
                            replyTo = .inputReplyToStory(.init(peer: inputPeer, storyId: replyToStoryId.id))
                        }
                    }

                    sendMessageRequest = network.request(Api.functions.messages.sendInlineBotResult(flags: flags, peer: inputPeer, replyTo: replyTo, randomId: uniqueId, queryId: chatContextResult.queryId, id: chatContextResult.id, scheduleDate: scheduleTime, sendAs: sendAsInputPeer, quickReplyShortcut: nil, allowPaidStars: allowPaidStars))
                    |> map(NetworkRequestResult.result)
                case .messageScreenshot:
                    let replyTo: Api.InputReplyTo

                    if let replyMessageId = replyMessageId {
                        let replyFlags: Int32 = 0
                        replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: replyMessageId, topMsgId: nil, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                    } else if let replyToStoryId = replyToStoryId {
                        if let inputPeer = transaction.getPeer(replyToStoryId.peerId).flatMap(apiInputPeer) {
                            flags |= 1 << 0
                            replyTo = .inputReplyToStory(.init(peer: inputPeer, storyId: replyToStoryId.id))
                        } else {
                            let replyFlags: Int32 = 0
                            replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: 0, topMsgId: nil, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                        }
                    } else {
                        let replyFlags: Int32 = 0
                        replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: 0, topMsgId: nil, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                    }
                
                    sendMessageRequest = network.request(Api.functions.messages.sendScreenshotNotification(peer: inputPeer, replyTo: replyTo, randomId: uniqueId))
                    |> map(NetworkRequestResult.result)
                case .secretMedia:
                    assertionFailure()
                    sendMessageRequest = .fail(MTRpcError(errorCode: 400, errorDescription: "internal"))
            }
            
            return sendMessageRequest
            |> mapToSignal { result -> Signal<Never, MTRpcError> in
                switch result {
                case .progress:
                    return .complete()
                case .acknowledged:
                    return .complete()
                case let .result(result):
                    stateManager.subtractPaidMessageStars(attributes: attributes)
                    stateManager.addUpdates(result)
                    return .complete()
                }
            }
            |> mapError { error -> StandaloneSendMessagesError in
                if error.errorDescription.hasPrefix("FILEREF_INVALID") || error.errorDescription.hasPrefix("FILE_REFERENCE_") {
                    return StandaloneSendMessagesError(peerId: peerId, reason: nil)
                } else if let failureReason = sendMessageReasonForError(error.errorDescription) {
                    return StandaloneSendMessagesError(peerId: peerId, reason: failureReason)
                }
                return StandaloneSendMessagesError(peerId: peerId, reason: nil)
            }
        } else {
            return .complete()
        }
    }
    |> castError(StandaloneSendMessagesError.self)
    |> switchToLatest
}

/// Sends uploaded media messages as one album (`messages.sendMultiMedia`). The request-wide options (reply, silent,
/// schedule, send-as) come from the first message, as in `PendingMessageManager.sendGroupMessagesContent`; the paid
/// message price is per message.
private func sendUploadedGroupedMessageContent(
    postbox: Postbox,
    network: Network,
    stateManager: AccountStateManager,
    accountPeerId: PeerId,
    peerId: PeerId,
    contents: [(content: PendingMessageUploadedContentAndReuploadInfo, attributes: [MessageAttribute])],
    threadId: Int64?
) -> Signal<Never, StandaloneSendMessagesError> {
    return postbox.transaction { transaction -> Signal<Never, StandaloneSendMessagesError> in
        guard let firstAttributes = contents.first?.attributes, peerId.namespace != Namespaces.Peer.SecretChat, let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) else {
            return .fail(StandaloneSendMessagesError(peerId: peerId, reason: .none))
        }

        var replyMessageId: Int32?
        var topMsgId: Int32?
        var monoforumPeerId: Api.InputPeer?
        if let threadId {
            if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
                if let monoforumTargetPeer = transaction.getPeer(PeerId(threadId)) {
                    monoforumPeerId = apiInputPeer(monoforumTargetPeer)
                }
            } else {
                replyMessageId = Int32(clamping: threadId)
                topMsgId = Int32(clamping: threadId)
            }
        }
        var replyToStoryId: StoryId?
        var scheduleTime: Int32?
        var sendAsPeerId: PeerId?
        var allowPaidStars: Int64?

        var flags: Int32 = 0
        flags |= (1 << 7)

        for attribute in firstAttributes {
            if let replyAttribute = attribute as? ReplyMessageAttribute {
                replyMessageId = replyAttribute.messageId.id
            } else if let attribute = attribute as? ReplyStoryAttribute {
                replyToStoryId = attribute.storyId
            } else if let attribute = attribute as? NotificationInfoMessageAttribute {
                if attribute.flags.contains(.muted) {
                    flags |= Int32(1 << 5)
                }
            } else if let attribute = attribute as? OutgoingScheduleInfoMessageAttribute {
                flags |= Int32(1 << 10)
                scheduleTime = attribute.scheduleTime
            } else if let attribute = attribute as? SendAsMessageAttribute {
                sendAsPeerId = attribute.peerId
            } else if let attribute = attribute as? PaidStarsMessageAttribute {
                allowPaidStars = attribute.stars.value * Int64(contents.count)
            }
        }

        var bubbleUpEmojiOrStickersets = false
        var singleMedias: [Api.InputSingleMedia] = []
        for (content, attributes) in contents {
            guard case let .media(inputMedia, text) = content.content else {
                return .fail(StandaloneSendMessagesError(peerId: peerId, reason: .none))
            }
            var uniqueId: Int64 = 0
            var messageEntities: [Api.MessageEntity]?
            for attribute in attributes {
                if let outgoingInfo = attribute as? OutgoingMessageInfoAttribute {
                    uniqueId = outgoingInfo.uniqueId
                    if !outgoingInfo.bubbleUpEmojiOrStickersets.isEmpty {
                        bubbleUpEmojiOrStickersets = true
                    }
                } else if let attribute = attribute as? TextEntitiesMessageAttribute {
                    var associatedPeers = SimpleDictionary<PeerId, Peer>()
                    for attributePeerId in attribute.associatedPeerIds {
                        if let peer = transaction.getPeer(attributePeerId) {
                            associatedPeers[peer.id] = peer
                        }
                    }
                    messageEntities = apiTextAttributeEntities(attribute, associatedPeers: associatedPeers)
                }
            }
            if uniqueId == 0 {
                uniqueId = Int64.random(in: Int64.min ... Int64.max)
            }

            var singleFlags: Int32 = 0
            if let _ = messageEntities {
                singleFlags |= 1 << 0
            }
            singleMedias.append(.inputSingleMedia(.init(flags: singleFlags, media: inputMedia, randomId: uniqueId, message: text, entities: messageEntities)))
        }

        if bubbleUpEmojiOrStickersets {
            flags |= Int32(1 << 15)
        }

        var sendAsInputPeer: Api.InputPeer?
        if let sendAsPeerId = sendAsPeerId, let sendAsPeer = transaction.getPeer(sendAsPeerId), let inputPeer = apiInputPeerOrSelf(sendAsPeer, accountPeerId: accountPeerId) {
            sendAsInputPeer = inputPeer
            flags |= (1 << 13)
        }

        if let _ = allowPaidStars {
            flags |= 1 << 21
        }

        var replyTo: Api.InputReplyTo?
        if let replyMessageId {
            flags |= 1 << 0

            var replyFlags: Int32 = 0
            if topMsgId != nil {
                replyFlags |= 1 << 0
            }
            if monoforumPeerId != nil {
                replyFlags |= 1 << 5
            }
            replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: replyMessageId, topMsgId: topMsgId, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: monoforumPeerId, todoItemId: nil, pollOption: nil, quoteRich: nil))
        } else if let replyToStoryId {
            if let inputPeer = transaction.getPeer(replyToStoryId.peerId).flatMap(apiInputPeer) {
                flags |= 1 << 0
                replyTo = .inputReplyToStory(.init(peer: inputPeer, storyId: replyToStoryId.id))
            }
        } else if let monoforumPeerId {
            flags |= 1 << 0
            replyTo = .inputReplyToMonoForum(.init(monoforumPeerId: monoforumPeerId))
        }

        return network.request(Api.functions.messages.sendMultiMedia(flags: flags, peer: inputPeer, replyTo: replyTo, multiMedia: singleMedias, scheduleDate: scheduleTime, sendAs: sendAsInputPeer, quickReplyShortcut: nil, effect: nil, allowPaidStars: allowPaidStars))
        |> mapToSignal { result -> Signal<Never, MTRpcError> in
            for content in contents {
                stateManager.subtractPaidMessageStars(attributes: content.attributes)
            }
            stateManager.addUpdates(result)
            return .complete()
        }
        |> mapError { error -> StandaloneSendMessagesError in
            if let failureReason = sendMessageReasonForError(error.errorDescription) {
                return StandaloneSendMessagesError(peerId: peerId, reason: failureReason)
            }
            return StandaloneSendMessagesError(peerId: peerId, reason: nil)
        }
    }
    |> castError(StandaloneSendMessagesError.self)
    |> switchToLatest
}

public func standaloneSendMessage(account: Account, peerId: PeerId, text: String, attributes: [MessageAttribute], media: StandaloneMedia?, replyToMessageId: MessageId?, threadId: Int32? = nil) -> Signal<Float, StandaloneSendMessageError> {
    let content: Signal<StandaloneSendMessageEvent, StandaloneSendMessageError>
    if let media = media {
        switch media {
            case let .image(data):
                content = uploadedImage(account: account, data: data)
                    |> mapError { _ -> StandaloneSendMessageError in return .generic }
                    |> map { next -> StandaloneSendMessageEvent in
                        switch next {
                            case let .progress(progress):
                                return .progress(progress)
                            case let .result(media):
                                return .result(.media(media, text))
                        }
                    }
            case let .file(data, mimeType, attributes):
                content = uploadedFile(account: account, data: data, mimeType: mimeType, attributes: attributes)
                    |> mapError { _ -> StandaloneSendMessageError in return .generic }
                    |> map { next -> StandaloneSendMessageEvent in
                        switch next {
                            case let .progress(progress):
                                return .progress(progress)
                            case let .result(media):
                                return .result(.media(media, text))
                        }
                    }
        }
    } else {
        content = .single(.result(.text(text)))
    }
    
    return content
        |> mapToSignal { event -> Signal<Float, StandaloneSendMessageError> in
            switch event {
                case let .progress(progress):
                    return .single(progress)
                case let .result(result):
                    // The server's refusal (a blocked user, a restriction, a fee, flood) fails
                    // the send, so the caller never reports as sent what was not.
                    let sendContent = sendMessageContent(account: account, peerId: peerId, attributes: attributes, content: result, threadId: threadId) |> map({ _ -> Float in return 1.0 })
                    return .single(1.0) |> then(sendContent)
                
            }
        }
}

private func sendMessageContent(account: Account, peerId: PeerId, attributes: [MessageAttribute], content: StandaloneMessageContent, threadId: Int32?) -> Signal<Void, StandaloneSendMessageError> {
    return account.postbox.transaction { transaction -> Signal<Void, StandaloneSendMessageError> in
        if peerId.namespace == Namespaces.Peer.SecretChat {
            // Secret chats cannot be written to from here.
            return .fail(.generic)
        } else if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
            var uniqueId: Int64 = Int64.random(in: Int64.min ... Int64.max)
            //var forwardSourceInfoAttribute: ForwardSourceInfoAttribute?
            var messageEntities: [Api.MessageEntity]?
            var apiRichMessage: Api.InputRichMessage?
            var replyMessageId: Int32?
            var replyToStoryId: StoryId?
            var scheduleTime: Int32?
            var scheduleRepeatPeriod: Int32?
            var sendAsPeerId: PeerId?
            var allowPaidStars: Int64?
            var suggestedPost: Api.SuggestedPost?
            
            var flags: Int32 = 0
            flags |= (1 << 7)
            if account.isSupportUser && supportSettings(transaction: transaction).sendAllSilently {
                flags |= Int32(1 << 5)
            }
            if account.isSupportUser {
                supportApplyReadOnSend(transaction: transaction, network: account.network, stateManager: account.stateManager, peerId: peerId, sends: [SupportSendReadInfo(isDeferred: supportSendIsDeferred(attributes: attributes), threadId: threadId.flatMap(Int64.init), replyThreadId: nil)])
            }
            
            for attribute in attributes {
                if let replyAttribute = attribute as? ReplyMessageAttribute {
                    replyMessageId = replyAttribute.messageId.id
                } else if let attribute = attribute as? ReplyStoryAttribute {
                    replyToStoryId = attribute.storyId
                } else if let outgoingInfo = attribute as? OutgoingMessageInfoAttribute {
                    uniqueId = outgoingInfo.uniqueId
                } else if let _ = attribute as? ForwardSourceInfoAttribute {
                    //forwardSourceInfoAttribute = attribute
                } else if let attribute = attribute as? TextEntitiesMessageAttribute {
                    messageEntities = apiTextAttributeEntities(attribute, associatedPeers: SimpleDictionary())
                } else if let attribute = attribute as? OutgoingContentInfoMessageAttribute {
                    if attribute.flags.contains(.disableLinkPreviews) {
                        flags |= Int32(1 << 1)
                    }
                } else if let attribute = attribute as? OutgoingScheduleInfoMessageAttribute {
                    flags |= Int32(1 << 10)
                    scheduleTime = attribute.scheduleTime
                    if let repeatPeriod = attribute.repeatPeriod {
                        flags |= Int32(1 << 24)
                        scheduleRepeatPeriod = repeatPeriod
                    }
                } else if let attribute = attribute as? SendAsMessageAttribute {
                    sendAsPeerId = attribute.peerId
                } else if let attribute = attribute as? PaidStarsMessageAttribute {
                    allowPaidStars = attribute.stars.value
                } else if let attribute = attribute as? SuggestedPostMessageAttribute {
                    suggestedPost = attribute.apiSuggestedPost(fixMinTime: Int32(Date().timeIntervalSince1970 + 10))
                } else if let attribute = attribute as? RichTextMessageAttribute {
                    apiRichMessage = attribute.apiInputRichMessage(users: apiInputRichMessageUsers(attribute.instantPage, peer: transaction.getPeer))
                    flags |= Int32(1 << 23)
                }
            }
            
            if let _ = messageEntities {
                flags |= Int32(1 << 3)
            }
            
            var sendAsInputPeer: Api.InputPeer?
            if let sendAsPeerId = sendAsPeerId, let sendAsPeer = transaction.getPeer(sendAsPeerId), let inputPeer = apiInputPeerOrSelf(sendAsPeer, accountPeerId: account.peerId) {
                sendAsInputPeer = inputPeer
                flags |= (1 << 13)
            }
            
            if let _ = allowPaidStars {
                flags |= 1 << 21
            }
            
            let sendMessageRequest: Signal<Api.Updates, StandaloneSendMessageError>
            switch content {
                case let .text(text):
                    var replyTo: Api.InputReplyTo?
                    if let replyMessageId = replyMessageId {
                        flags |= 1 << 0

                        let replyFlags: Int32 = 0
                        replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: replyMessageId, topMsgId: nil, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                    } else if let replyToStoryId = replyToStoryId {
                        if let inputPeer = transaction.getPeer(replyToStoryId.peerId).flatMap(apiInputPeer) {
                            flags |= 1 << 0
                            replyTo = .inputReplyToStory(.init(peer: inputPeer, storyId: replyToStoryId.id))
                        }
                    } else if let threadId {
                        flags |= 1 << 0
                        replyTo = .inputReplyToMessage(.init(flags: flags, replyToMsgId: threadId, topMsgId: threadId, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                    }

                    sendMessageRequest = account.network.request(Api.functions.messages.sendMessage(flags: flags, peer: inputPeer, replyTo: replyTo, message: text, randomId: uniqueId, replyMarkup: nil, entities: messageEntities, scheduleDate: scheduleTime, scheduleRepeatPeriod: scheduleRepeatPeriod, sendAs: sendAsInputPeer, quickReplyShortcut: nil, effect: nil, allowPaidStars: allowPaidStars, suggestedPost: nil, richMessage: apiRichMessage))
                    |> mapError { _ -> StandaloneSendMessageError in
                        return .generic
                    }
                case let .media(inputMedia, text):
                    var replyTo: Api.InputReplyTo?
                    if let replyMessageId = replyMessageId {
                        flags |= 1 << 0

                        let replyFlags: Int32 = 0
                        replyTo = .inputReplyToMessage(.init(flags: replyFlags, replyToMsgId: replyMessageId, topMsgId: nil, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                    } else if let replyToStoryId = replyToStoryId {
                        if let inputPeer = transaction.getPeer(replyToStoryId.peerId).flatMap(apiInputPeer) {
                            flags |= 1 << 0
                            replyTo = .inputReplyToStory(.init(peer: inputPeer, storyId: replyToStoryId.id))
                        }
                    } else if let threadId {
                        flags |= 1 << 0
                        replyTo = .inputReplyToMessage(.init(flags: flags, replyToMsgId: threadId, topMsgId: threadId, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                    }
                
                    if suggestedPost != nil {
                        flags |= 1 << 22
                    }
                
                    sendMessageRequest = account.network.request(Api.functions.messages.sendMedia(flags: flags, peer: inputPeer, replyTo: replyTo, media: inputMedia, message: text, randomId: uniqueId, replyMarkup: nil, entities: messageEntities, scheduleDate: scheduleTime, scheduleRepeatPeriod: scheduleRepeatPeriod, sendAs: sendAsInputPeer, quickReplyShortcut: nil, effect: nil, allowPaidStars: allowPaidStars, suggestedPost: suggestedPost))
                    |> mapError { _ -> StandaloneSendMessageError in
                        return .generic
                    }
            }
            
            return sendMessageRequest
            |> mapToSignal { result -> Signal<Void, StandaloneSendMessageError> in
                account.stateManager.subtractPaidMessageStars(attributes: attributes)
                return .complete()
            }
        } else {
            // No such peer in the store, or one that cannot be addressed.
            return .fail(.generic)
        }
    }
    |> castError(StandaloneSendMessageError.self)
    |> switchToLatest
}

private enum UploadMediaEvent {
    case progress(Float)
    case result(Api.InputMedia)
}

private func uploadedImage(account: Account, data: Data) -> Signal<UploadMediaEvent, StandaloneSendMessageError> {
    return multipartUpload(network: account.network, postbox: account.postbox, source: .data(data), encrypt: false, tag: TelegramMediaResourceFetchTag(statsCategory: .image, userContentType: .image), hintFileSize: nil, hintFileIsLarge: false, forceNoBigParts: false)
        |> mapError { _ -> StandaloneSendMessageError in return .generic }
        |> map { next -> UploadMediaEvent in
            switch next {
                case let .inputFile(inputFileData):
                    let inputFile = inputFileData
                    return .result(Api.InputMedia.inputMediaUploadedPhoto(.init(flags: 0, file: inputFile, stickers: nil, ttlSeconds: nil, video: nil)))
                case .inputSecretFile:
                        preconditionFailure()
                case let .progress(progress):
                    return .progress(progress)
            }
        }
}

private func uploadedFile(account: Account, data: Data, mimeType: String, attributes: [TelegramMediaFileAttribute]) -> Signal<UploadMediaEvent, PendingMessageUploadError> {
    return multipartUpload(network: account.network, postbox: account.postbox, source: .data(data), encrypt: false, tag: TelegramMediaResourceFetchTag(statsCategory: statsCategoryForFileWithAttributes(attributes), userContentType: nil), hintFileSize: Int64(data.count), hintFileIsLarge: false, forceNoBigParts: false)
        |> mapError { _ -> PendingMessageUploadError in return .generic }
        |> map { next -> UploadMediaEvent in
            switch next {
                case let .inputFile(inputFileData):
                    let inputFile = inputFileData
                    return .result(Api.InputMedia.inputMediaUploadedDocument(.init(flags: 0, file: inputFile, thumb: nil, mimeType: mimeType, attributes: inputDocumentAttributesFromFileAttributes(attributes), stickers: nil, videoCover: nil, videoTimestamp: nil, ttlSeconds: nil)))
                case .inputSecretFile:
                    preconditionFailure()
                case let .progress(progress):
                    return .progress(progress)
            }
        }
}

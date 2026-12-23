import Foundation
import Postbox
internal import TelegramApi

func _internal_synchronizeableChatInputState(accountPeerId: PeerId, peerId: PeerId, apiDraft: Api.DraftMessage) -> SynchronizeableChatInputState? {
    switch apiDraft {
    case .draftMessageEmpty:
        return nil
    case let .draftMessage(draftMessageData):
        let (replyToMsgHeader, message, entities, media, date, messageEffectId, suggestedPost) = (draftMessageData.replyTo, draftMessageData.message, draftMessageData.entities, draftMessageData.media, draftMessageData.date, draftMessageData.effect, draftMessageData.suggestedPost)
        let _ = media
        var replySubject: EngineMessageReplySubject?
        var parsedSuggestedPost: SynchronizeableChatInputState.SuggestedPost?
        if let suggestedPost {
            switch suggestedPost {
            case let .suggestedPost(suggestedPostData):
                parsedSuggestedPost = SynchronizeableChatInputState.SuggestedPost(price: suggestedPostData.price.flatMap(CurrencyAmount.init(apiAmount:)), timestamp: suggestedPostData.scheduleDate)
            }
        }
        if let replyToMsgHeader {
            switch replyToMsgHeader {
            case let .inputReplyToMessage(inputReplyToMessageData):
                let (replyToMsgId, topMsgId, replyToPeerId, quoteText, quoteEntities, quoteOffset, monoforumPeerId, todoItemId, pollOption, quoteRich) = (inputReplyToMessageData.replyToMsgId, inputReplyToMessageData.topMsgId, inputReplyToMessageData.replyToPeerId, inputReplyToMessageData.quoteText, inputReplyToMessageData.quoteEntities, inputReplyToMessageData.quoteOffset, inputReplyToMessageData.monoforumPeerId, inputReplyToMessageData.todoItemId, inputReplyToMessageData.pollOption, inputReplyToMessageData.quoteRich)
                let _ = topMsgId
                let _ = monoforumPeerId

                // A draft keeps `quote_rich` as it was saved; the server validates it only on send.
                let quote = engineReplyQuote(text: quoteText, entities: quoteEntities, offset: quoteOffset, rich: quoteRich, media: nil)

                var parsedReplyToPeerId: PeerId?
                switch replyToPeerId {
                case let .inputPeerChannel(inputPeerChannelData):
                    let channelId = inputPeerChannelData.channelId
                    parsedReplyToPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                case let .inputPeerChannelFromMessage(inputPeerChannelFromMessageData):
                    let channelId = inputPeerChannelFromMessageData.channelId
                    parsedReplyToPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                case let .inputPeerChat(inputPeerChatData):
                    let chatId = inputPeerChatData.chatId
                    parsedReplyToPeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                case .inputPeerEmpty:
                    break
                case .inputPeerSelf:
                    parsedReplyToPeerId = accountPeerId
                case let .inputPeerUser(inputPeerUserData):
                    let userId = inputPeerUserData.userId
                    parsedReplyToPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                case let .inputPeerUserFromMessage(inputPeerUserFromMessageData):
                    let userId = inputPeerUserFromMessageData.userId
                    parsedReplyToPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                case .none:
                    break
                }

                var innerSubject: EngineMessageReplyInnerSubject?
                if let todoItemId {
                    innerSubject = .todoItem(todoItemId)
                } else if let pollOption {
                    innerSubject = .pollOption(pollOption.makeData())
                }

                replySubject = EngineMessageReplySubject(
                    messageId: MessageId(peerId: parsedReplyToPeerId ?? peerId, namespace: Namespaces.Message.Cloud, id: replyToMsgId),
                    quote: quote,
                    innerSubject: innerSubject
                )
            case .inputReplyToStory:
                break
            case .inputReplyToMonoForum:
                break
            case .inputReplyToEphemeralMessage(_):
                break
            }
        }
        let syncContent: SynchronizeableChatInputState.Content
        if let apiRichMessage = draftMessageData.richMessage {
            syncContent = .instantPage(RichTextMessageAttribute(apiRichMessage: apiRichMessage).instantPage)
        } else {
            syncContent = .textEntities(text: message, entities: messageTextEntitiesFromApiEntities(entities ?? []))
        }
        return SynchronizeableChatInputState(replySubject: replySubject, content: syncContent, timestamp: date, textSelection: nil, messageEffectId: messageEffectId, suggestedPost: parsedSuggestedPost)
    }
}

// Applies drafts fetched via fetchChatList (regular dialogs, threadId nil) with a newer-wins guard:
// a fetched draft is written only when the peer has no local draft, or the fetched draft's `date` is
// strictly newer than the local draft's timestamp. So a fresh login restores everything, and a live-session
// hole-fill never clobbers a newer local edit. Every dialog is passed in (one without a draft as an empty one), for
// the chat's AI composer style; only a non-empty `.draftMessage` is written as a draft, so a fetch never clears a
// draft (clearing stays with the real-time updateDraftMessage path).
//
// A support account keeps its main-thread drafts local: the non-empty ones of the chats its occupation tracks are
// returned for it instead of being written.
@discardableResult
func _internal_applyFetchedChatInputStates(transaction: Transaction, accountPeerId: PeerId, inputStates: [(PeerId, Api.DraftMessage)]) -> [SupportReceivedDraft] {
    let keepsDraftsLocal = supportKeepsDraftLocal(transaction: transaction, accountPeerId: accountPeerId, threadId: nil)
    var supportReceivedDrafts: [SupportReceivedDraft] = []
    for (peerId, apiDraft) in inputStates {
        _internal_applyFetchedDialogDraft(transaction: transaction, accountPeerId: accountPeerId, peerId: peerId, threadId: nil, draft: apiDraft)
        if keepsDraftsLocal, case .draftMessage = apiDraft, supportTracksOccupation(transaction: transaction, peerId: peerId, accountPeerId: accountPeerId) {
            let inputState = _internal_synchronizeableChatInputState(accountPeerId: accountPeerId, peerId: peerId, apiDraft: apiDraft)
            supportReceivedDrafts.append(SupportReceivedDraft(peerId: peerId, text: supportReceivedDraftText(inputState)))
        }
    }
    return supportReceivedDrafts
}

/// A fetched dialog's draft (a chat-list page's, an account reset's, and a `messages.getPeerDialogs` dialog's or a
/// monoforum dialog's: the truth server's drafts, finding A; owner, 2026-11-05: "Apply it (Recommended)"), with the page's
/// guard: only a non-empty draft, written only when the chat (or thread) has no local draft or this one is strictly newer
/// than it, a local clear's time included (`localDraftTimestamp`, finding C').
///
/// A chat's own draft (no thread) also carries the chat's AI composer style (`ai_style`), stored whatever the draft is:
/// the style lives apart from it, and a dialog with no draft has no style either.
func _internal_applyFetchedDialogDraft(transaction: Transaction, accountPeerId: PeerId, peerId: PeerId, threadId: Int64?, draft apiDraft: Api.DraftMessage?) {
    if threadId == nil {
        _internal_storeAiComposeChatStyle(transaction: transaction, peerId: peerId, style: _internal_aiComposeChatStyle(apiDraft: apiDraft))
    }
    if supportKeepsDraftLocal(transaction: transaction, accountPeerId: accountPeerId, threadId: threadId) {
        return
    }
    guard let apiDraft, case .draftMessage = apiDraft, let parsed = _internal_synchronizeableChatInputState(accountPeerId: accountPeerId, peerId: peerId, apiDraft: apiDraft) else {
        return
    }
    let stored: StoredPeerChatInterfaceState?
    if let threadId {
        stored = transaction.getPeerChatThreadInterfaceState(peerId, threadId: threadId)
    } else {
        stored = transaction.getPeerChatInterfaceState(peerId)
    }
    var localTimestamp: Int32?
    if let data = stored?.data {
        localTimestamp = (try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data))?.localDraftTimestamp
    }
    if let localTimestamp, parsed.timestamp <= localTimestamp {
        return
    }
    _internal_updateChatInputState(transaction: transaction, peerId: peerId, threadId: threadId, inputState: parsed)
}

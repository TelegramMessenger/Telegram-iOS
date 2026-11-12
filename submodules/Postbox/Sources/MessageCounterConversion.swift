import Foundation

/// Once per database (the metadata's `MessageCountersConverted`), in Postbox's first transaction at open: the old
/// unseen-tag summaries (`SeedConfiguration.legacyMessageCounterTags`, the tags named by their raw bits) become counter
/// keys (the spec's "Migration"). No version bump: a database converted by this build and opened by an older one keeps
/// working there (it rebuilds its summaries from the server), where a bump would drop it.
///
/// - A chat's or a thread's summary becomes its key, unless the key has stats (plan 2a's writers set it) or its chat or
///   thread keeps no key of the kind (the seed's `messageCounterKeptKinds`: an ordinary reply thread keeps none): one hole up to
///   the summary's top or the chat's newest stored message, whichever is higher (a stored message above the summary's
///   top was counted locally, so it must stay unknown), the summary's count, unconfirmed (a confirmation on screen
///   asks the server). A summary with no top in a chat with no message counts nothing it can place: only a count of 0
///   becomes a key.
/// - The tags leave the stored messages that carry them (through the tag index; a message update, so membership stays
///   with the attributes), and the summaries, their tag-space holes and their invalidations are removed.
func convertLegacyMessageCountersIfNeeded(postbox: PostboxImpl, transaction: Transaction) {
    if postbox.metadataTable.messageCountersConverted() {
        return
    }
    convertLegacyMessageCounters(postbox: postbox, transaction: transaction)
    postbox.metadataTable.setMessageCountersConverted(true)
}

private func convertLegacyMessageCounters(postbox: PostboxImpl, transaction: Transaction) {
    let legacyTags = postbox.seedConfiguration.legacyMessageCounterTags
    if legacyTags.isEmpty {
        return
    }
    let counterNamespace = postbox.seedConfiguration.messageCounterNamespace
    var converted = 0
    for kind in MessageCounterKind.all {
        guard let tag = legacyTags[kind] else {
            continue
        }
        let summaries = postbox.messageHistoryTagsSummaryTable.removeAllSummaries(tag: tag)
        var namespaces = Set(postbox.seedConfiguration.chatMessagesNamespaces)
        var chats = Set<PeerIdAndNamespace>()
        for (summaryKey, summary) in summaries {
            namespaces.insert(summaryKey.namespace)
            // A thread's tagged messages are in its chat's tag index too.
            chats.insert(PeerIdAndNamespace(peerId: summaryKey.peerId, namespace: summaryKey.namespace))
            guard summaryKey.namespace == counterNamespace else {
                continue
            }
            if !postbox.seedConfiguration.messageCounterKeptKinds(summaryKey.peerId, transaction.getPeer(summaryKey.peerId), summaryKey.threadId).contains(kind) {
                continue
            }
            let key = MessageCounterKey(peerId: summaryKey.peerId, threadId: summaryKey.threadId, kind: kind)
            if transaction.getMessageCounterStats(key) != nil {
                continue
            }
            let topStoredId = transaction.getTopPeerMessageIndex(peerId: summaryKey.peerId, namespace: counterNamespace)?.id.id ?? 0
            let holeUpperBound = max(summary.range.maxId, topStoredId)
            let count = max(0, summary.count)
            if holeUpperBound <= 0 && count != 0 {
                continue
            }
            transaction.resetMessageCounter(key, holeUpperBound: holeUpperBound, count: count, confirmed: false, answerMessageIds: [])
            converted += 1
        }
        for chat in chats {
            for index in postbox.messageHistoryTagsTable.allIndices(tag: tag, peerId: chat.peerId, namespace: chat.namespace) {
                transaction.updateMessage(index.id, update: { message in
                    var storeForwardInfo: StoreMessageForwardInfo?
                    if let forwardInfo = message.forwardInfo {
                        storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                    }
                    var tags = message.tags
                    tags.remove(tag)
                    return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: storeForwardInfo, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: message.media))
                })
            }
        }
        for chat in postbox.messageHistoryHoleIndexTable.peerNamespaces(space: .tag(tag)) {
            transaction.removeHole(peerId: chat.peerId, threadId: nil, namespace: chat.namespace, space: .tag(tag), range: 1 ... (Int32.max - 1))
        }
        for thread in postbox.messageHistoryThreadHoleIndexTable.threads(space: .tag(tag)) {
            transaction.removeHole(peerId: thread.peerId, threadId: thread.threadId, namespace: thread.namespace, space: .tag(tag), range: 1 ... (Int32.max - 1))
        }
        postbox.removeInvalidatedMessageTagSummaries(tag: tag, namespaces: namespaces)
    }
    postboxLog("MessageCounterConversion: \(converted) keys from the unseen-tag summaries")
}

struct PeerIdThreadIdAndNamespace: Hashable {
    let peerId: PeerId
    let threadId: Int64
    let namespace: MessageId.Namespace
}

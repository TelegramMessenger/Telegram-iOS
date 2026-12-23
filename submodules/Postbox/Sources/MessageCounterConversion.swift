import Foundation

/// Once per database (the metadata's `MessageCountersConverted`), in the main app's first transaction at open: the old
/// unseen-tag summaries (`SeedConfiguration.legacyMessageCounterTags`, the tags named by their raw bits) become counter
/// keys (the spec's "Migration"). No version bump: a database converted by this build and opened by an older one keeps
/// working there (it rebuilds its summaries from the server), where a bump would drop it. An extension that opens the
/// database first (the notification extension, for a push after the update and before the app runs) leaves it as it is,
/// unmarked: a large account's conversion must not run within an extension's memory and time limits. What the
/// extension stores meanwhile carries no old tag, and a key without stats ignores it; a message it stored above a
/// summary's top falls in that key's hole, unknown, as any stored message above the top does.
///
/// - A chat's or a thread's summary becomes its key, unless the key has stats (plan 2a's writers set it) or its chat or
///   thread keeps no key of the kind (the seed's `messageCounterKeptKinds`: an ordinary reply thread keeps none): one hole up to
///   the summary's top or the chat's newest stored message, whichever is higher (a stored message above the summary's
///   top was counted locally, so it must stay unknown), the summary's count less the reads here still pending on
///   messages that carry its tag (as the old UI showed it), unconfirmed (a confirmation on screen asks the server). A summary with no top in a chat with no message counts nothing it can place: only a count of 0
///   becomes a key.
/// - The tags leave the stored messages that carry them (through the tag index; a message update, so membership stays
///   with the attributes), and the summaries, their tag-space holes and their invalidations are removed.
func convertLegacyMessageCountersIfNeeded(postbox: PostboxImpl, transaction: Transaction) {
    if !postbox.isMainProcess || postbox.metadataTable.messageCountersConverted() {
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
    // A read here not yet acknowledged left its message tagged (the old local reads kept the attribute unseen, pending)
    // and counted in the summary, which the old UI showed less the pending reads: it comes off the converted count of
    // each kind its pending action covers whose old tag the message still carries, its chat's and its thread's.
    var pendingCounted: [MessageCounterKey: Int32] = [:]
    for (type, kinds) in postbox.seedConfiguration.messageCounterPendingReads {
        for id in postbox.pendingMessageActionsTable.actionIds(type: type) {
            guard id.namespace == counterNamespace, let message = transaction.getMessage(id) else {
                continue
            }
            for kind in MessageCounterKind.all where kinds.contains(kind) {
                guard let tag = legacyTags[kind], message.tags.contains(tag) else {
                    continue
                }
                pendingCounted[MessageCounterKey(peerId: id.peerId, threadId: nil, kind: kind), default: 0] += 1
                if let threadId = message.threadId {
                    pendingCounted[MessageCounterKey(peerId: id.peerId, threadId: threadId, kind: kind), default: 0] += 1
                }
            }
        }
    }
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
            let count = max(0, summary.count - (pendingCounted[key] ?? 0))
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

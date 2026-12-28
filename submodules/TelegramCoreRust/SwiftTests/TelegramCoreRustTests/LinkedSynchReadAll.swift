#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func readAllKind(_ value: Any) -> MessageCounterKind {
    switch value as! String {
    case "mention": return .mention
    case "reaction": return .reaction
    default: return .pollVote
    }
}

private func readAllTag(_ value: Any) -> PeerOperationLogTag {
    switch value as! String {
    case "mention": return OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
    case "reaction": return OperationLogTags.SynchronizeMarkAllUnseenReactions
    default: return OperationLogTags.SynchronizeMarkAllUnseenPollVotes
    }
}

private func readAllThread(_ value: Any) -> Int64? {
    value is NSNull ? nil : synchNumber(value)
}

private func readAllAdd(_ transaction: Transaction, kind: String, peerId: PeerId, maxId: Int32, threadId: Int64?, version: Int32?) {
    switch kind {
    case "mention":
        addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: version)
    case "reaction":
        addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: version)
    default:
        addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: version)
    }
}

private func readAllMessageId(_ action: [Any]) -> MessageId {
    MessageId(peerId: synchPeerId(action[1]), namespace: Namespaces.Message.Cloud, id: synchInt(action[2]))
}

private func readAllStoreMessage(_ environment: LinkedSynchEnvironment, _ action: [Any]) throws {
    let id = readAllMessageId(action)
    let unseenReaction = synchBool(action[3])
    let unseenVotes: Bool? = action[4] is NSNull ? nil : synchBool(action[4])
    let reactions = ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("a"), isLarge: false, isUnseen: unseenReaction, isMy: false, peerId: id.peerId, timestamp: 7)], topPeers: [])
    var media: [Media] = []
    if let unseenVotes {
        let results = TelegramMediaPollResults(voters: nil, totalVoters: 3, recentVoters: [], solution: nil, hasUnseenVotes: unseenVotes, canViewStats: false)
        media.append(TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 11), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0))
    }
    let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "m", attributes: [reactions], media: media)
    try environment.transaction { transaction in
        _ = transaction.addMessages([message], location: .Random)
    }
}

private func readAllMessageState(_ environment: LinkedSynchEnvironment, _ id: MessageId) throws -> Any {
    try environment.transaction { transaction -> Any in
        guard let message = transaction.getMessage(id) else {
            return NSNull()
        }
        let reaction = message.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first?.hasUnseen
        let votes = message.media.compactMap { $0 as? TelegramMediaPoll }.first?.results.hasUnseenVotes
        let pending = transaction.getPendingMessageAction(type: .readReactionOrPollVote, id: id) != nil
        return [reaction.map { $0 as Any } ?? NSNull(), votes.map { $0 as Any } ?? NSNull(), pending] as [Any]
    }
}

func observeLinkedSynchReadAll(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try LinkedSynchEnvironment.observe(input, host: host, configure: { environment in
        for kind in ["mention", "reaction", "poll"] {
            environment.tags[kind] = readAllTag(kind)
        }
        environment.describe = { contents in
            if let operation = contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation {
                return ["mentions", operation.threadId.map { $0 as Any } ?? NSNull(), operation.maxId, operation.counterVersion.map { $0 as Any } ?? NSNull()] as [Any]
            }
            if let operation = contents as? SynchronizeMarkAllUnseenReactionsOperation {
                return ["thread", operation.threadId.map { $0 as Any } ?? NSNull(), operation.maxId, operation.counterVersion.map { $0 as Any } ?? NSNull()] as [Any]
            }
            return "other"
        }
        environment.loops["mention"] = { [unowned environment] core in
            managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core))
        }
        environment.loops["reaction"] = { [unowned environment] core in
            managedSynchronizeMarkAllUnseenReactionsOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core))
        }
        environment.loops["poll"] = { [unowned environment] core in
            managedSynchronizeMarkAllUnseenPollVotesOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core))
        }
    }, perform: { name, action, environment in
        switch name {
        case "add":
            let kind = action[1] as! String
            let peerId = synchPeerId(action[2])
            let maxId = synchInt(action[3])
            let threadId = readAllThread(action[4])
            let version = action[5] is NSNull ? nil : synchInt(action[5])
            try environment.transaction { readAllAdd($0, kind: kind, peerId: peerId, maxId: maxId, threadId: threadId, version: version) }
        case "addZeroed":
            let kind = action[1] as! String
            let peerId = synchPeerId(action[2])
            let maxId = synchInt(action[3])
            let counterKind = readAllKind(action[1])
            try environment.transaction { transaction in
                let version = zeroMessageCounterForReadAll(transaction: transaction, peerId: peerId, threadId: nil, kind: counterKind)
                readAllAdd(transaction, kind: kind, peerId: peerId, maxId: maxId, threadId: nil, version: version)
            }
        case "raw":
            let peerId = synchPeerId(action[2])
            let localIndex = synchInt(action[3])
            let maxId = synchInt(action[4])
            let contents: PostboxCoding = (action[1] as! String) == "mention" ? SynchronizeMarkAllUnseenPersonalMessagesOperation(threadId: nil, maxId: maxId, counterVersion: nil) : SynchronizeMarkAllUnseenReactionsOperation(threadId: nil, maxId: maxId)
            let tag = readAllTag(action[1])
            try environment.transaction { $0.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .manual(localIndex), tagMergedIndex: .automatic, contents: contents) }
        case "counter", "touch", "stats":
            let key = MessageCounterKey(peerId: synchPeerId(action[2]), threadId: nil, kind: readAllKind(action[1]))
            if name == "counter" {
                let count = synchInt(action[3])
                try environment.transaction { $0.resetMessageCounter(key, holeUpperBound: 0, count: count, confirmed: true, answerMessageIds: []) }
            } else if name == "touch" {
                try environment.transaction { $0.touchMessageCounter(key) }
            } else {
                environment.trace.append(try environment.transaction { transaction -> Any in
                    guard let stats = transaction.getMessageCounterStats(key) else {
                        return NSNull()
                    }
                    return [stats.count, stats.confirmed] as [Any]
                })
            }
        case "message":
            try readAllStoreMessage(environment, action)
        case "markSeen":
            let id = readAllMessageId(action)
            let addAction = synchBool(action[3])
            try environment.transaction { markUnseenReactionOrPollVotesMessage(transaction: $0, id: id, addSynchronizeAction: addAction) }
            environment.trace.append(try readAllMessageState(environment, id))
        default:
            throw CocoaError(.featureUnsupported)
        }
    })
}
#endif

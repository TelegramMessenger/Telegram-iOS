#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias FillsFields = [String: Any]

private func fillsNumber(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func fillsInt32(_ value: Any?) -> Int32 {
    Int32((value as! NSNumber).intValue)
}

private func fillsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func fillsData(_ value: Any?) -> Data {
    let characters = Array(value as! String)
    return Data(stride(from: 0, to: characters.count, by: 2).map { UInt8(String(characters[$0 ... $0 + 1]), radix: 16)! })
}

private func fillsApi<T>(_ value: Any?) -> T {
    Api.parse(TelegramApi.Buffer(data: fillsData(value))) as! T
}

private let fillsPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(10))

private func fillsId(_ value: Any?) -> MessageId {
    MessageId(peerId: fillsPeerId, namespace: Namespaces.Message.Cloud, id: fillsInt32(value))
}

private func fillsSpace(_ value: Any) -> MessageHistoryHoleOperationSpace {
    if let tag = value as? [Any] { return .tag(MessageTags(rawValue: UInt32(fillsNumber(tag[1])))) }
    return value as! String == "custom" ? .customTag(MemoryBuffer(data: Data([1])), nil) : .everywhere
}

private func fillsMessage(_ spec: Any) -> StoreMessage {
    let fields = spec as! FillsFields
    var attributes: [MessageAttribute] = []
    if let reaction = fields["reaction"] as? String {
        attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .builtin(reaction), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: []))
    }
    var media: [Media] = []
    if fields["poll"] as? Bool == true {
        let options = (0 ..< 2).map { TelegramMediaPollOption(text: "o\($0)", entities: [], opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil) }
        let results = TelegramMediaPollResults(voters: [TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: Data([0]), count: 1, isCorrect: false),
                                                        TelegramMediaPollOptionVoters(selected: false, opaqueIdentifier: Data([1]), count: 0, isCorrect: false)],
                                               totalVoters: 1, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false)
        media.append(TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 55), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "q",
                                       textEntities: [], options: options, correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0))
    }
    let text = fields["text"] as! String
    if fields["id"] is NSNull {
        return StoreMessage(peerId: fillsPeerId, namespace: Namespaces.Message.Cloud, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100,
                            flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: text, attributes: attributes, media: media)
    }
    return StoreMessage(id: fillsId(fields["id"]), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100 + fillsInt32(fields["id"]),
                        flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: text, attributes: attributes, media: media)
}

private func fillsDescribe(_ message: StoreMessage) -> [Any] {
    let id: Any
    if case let .Id(value) = message.id { id = value.id } else { id = NSNull() }
    let reactions = message.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first.map { attribute in
        attribute.reactions.map { reaction -> String in
            guard case let .builtin(text) = reaction.value else { return "other" }
            return "\(text)=\(reaction.count)" + (reaction.chosenOrder.map { "@\($0)" } ?? "")
        }.joined(separator: ",")
    }
    let poll = message.media.compactMap { $0 as? TelegramMediaPoll }.first.map { poll -> [Any] in
        [(poll.results.voters ?? []).map { [$0.opaqueIdentifier.map { Int($0) }, fillsOptional($0.count), $0.selected] as [Any] }, fillsOptional(poll.results.totalVoters)]
    }
    return [id, message.text, fillsOptional(reactions), fillsOptional(poll)]
}

func observeLinkedRestmoreFills(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        try host.seedUsers([fillsPeerId.toInt64()], in: account)
        var versions: [MessageId: UInt32] = [:]
        var mark = FetchedAnswerAge.now()
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "reconciles":
                let namespaces = ["user": Namespaces.Peer.CloudUser, "group": Namespaces.Peer.CloudGroup, "channel": Namespaces.Peer.CloudChannel, "secret": Namespaces.Peer.SecretChat]
                let peerId = PeerId(namespace: namespaces[step[2] as! String]!, id: PeerId.Id._internalFromInt64Value(10))
                let thread: FetchMessageHistoryHoleThreadInput = step[1] as! String == "comments"
                    ? .threadFromChannel(channelMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1))
                    : .direct(peerId: peerId, threadId: step[1] as! String == "thread" ? 5 : nil)
                trace.append(historyFillReconciles(peerInput: thread, namespace: fillsInt32(step[3]), space: fillsSpace(step[4])))
            case "plan":
                let direction = step[2] as! [Any]
                let relative: MessageHistoryViewRelativeHoleDirection = direction[0] as! String == "around"
                    ? .aroundId(fillsId(direction[1])) : .range(start: fillsId(direction[1]), end: fillsId(direction[2]))
                let range = step[3] as! [Any]
                let plan = historyFillConfirmationPlan(candidates: (step[1] as! [Any]).map(fillsId), direction: relative,
                    filledRange: fillsInt32(range[0]) ... fillsInt32(range[1]), limit: Int(fillsNumber(step[4])))
                trace.append([plan.batch.map { $0.id }, [plan.closedRange.lowerBound, plan.closedRange.upperBound]] as [Any])
            case "add":
                let messages = (step[1] as! [Any]).map(fillsMessage)
                trace.append(try transaction { t -> Int in _ = t.addMessages(messages, location: .Random); return messages.count })
            case "edit":
                let id = fillsId(step[1]), text = step[2] as! String
                _ = try transaction { t -> Bool in
                    t.updateMessage(id, update: { current in
                        .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId,
                            timestamp: current.timestamp, flags: [], tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: nil, authorId: nil,
                            text: text, attributes: current.attributes, media: current.media))
                    })
                    return true
                }
            case "delete":
                let ids = (step[1] as! [Any]).map(fillsId)
                _ = try transaction { t -> Bool in t.deleteMessages(ids, forEachMedia: nil); return true }
            case "queueRemove":
                let ids = (step[1] as! [Any]).map(fillsId)
                _ = try transaction { t -> Bool in
                    cloudChatAddRemoveMessagesOperation(transaction: t, peerId: fillsPeerId, threadId: nil, messageIds: ids, type: .forEveryone)
                    return true
                }
            case "queueRemoveChat":
                _ = try transaction { t -> Bool in
                    cloudChatAddRemoveChatOperation(transaction: t, peerId: fillsPeerId, reportChatSpam: false, deleteGloballyIfPossible: false)
                    return true
                }
            case "queueClear":
                let top = fillsId(step[1])
                let thread = (step[2] as? NSNumber)?.int64Value
                let minimum = (step[3] as? NSNumber)?.int32Value
                _ = try transaction { t -> Bool in
                    cloudChatAddClearHistoryOperation(transaction: t, peerId: fillsPeerId, threadId: thread, explicitTopMessageId: top, minTimestamp: minimum, maxTimestamp: nil, type: .forLocalPeer)
                    return true
                }
            case "snapshot":
                let messages = (step[1] as! [Any]).map(fillsMessage)
                versions = try transaction { historyFillAnswerVersions(transaction: $0, storeMessages: messages) }
                trace.append(versions.keys.map { $0.id }.sorted())
            case "answer":
                let messages = (step[1] as! [Any]).map(fillsMessage)
                let read = versions
                trace.append(try transaction { historyFillAnswerToStore(transaction: $0, storeMessages: messages, answerVersions: read).map(fillsDescribe) })
            case "filter":
                let messages = (step[1] as! [Any]).map(fillsMessage)
                let keeping = fillsNumber(step[2]) != 0
                trace.append(try transaction { fetchedMessagesWithoutRecentDeletions(transaction: $0, messages: messages, logTag: "Fills", logPrefix: "test", keepingStored: keeping).map(fillsDescribe) })
            case "mark":
                mark = FetchedAnswerAge.now()
            case "recordEdit":
                let message = fillsMessage(step[1])
                _ = try transaction { t -> Bool in t.recordMessageEdit(message); return true }
            case "recordReactions":
                let id = fillsId(step[1]), hex = step[2]
                _ = try transaction { t -> Bool in
                    recordRecentReactions(transaction: t, id: id, reactions: fillsApi(hex))
                    return true
                }
            case "recordPoll":
                let id = fillsId(step[1]), hex = step[2]
                _ = try transaction { t -> Bool in
                    recordRecentPollResults(transaction: t, id: id, results: fillsApi(hex))
                    return true
                }
            case "edits":
                let messages = (step[1] as! [Any]).map(fillsMessage)
                let since = mark
                trace.append(try transaction { fetchedMessagesWithRecentEdits(transaction: $0, messages: messages, since: since, logTag: "Fills", logPrefix: "test").map(fillsDescribe) })
            case "age":
                let delays = (step[1] as! [Any]).map { FetchedAnswerAge.staleRestartDelay(Int(fillsNumber($0))) }
                let old = (step[2] as! [Any]).map { FetchedAnswerAge.isTooOldToStore(answeredAt: FetchedAnswerAge.now() - Double(fillsNumber($0))) }
                trace.append([FetchedAnswerAge.defaultMaximum, delays, old] as [Any])
            default:
                preconditionFailure()
            }
        }
    }
    return trace
}
#endif

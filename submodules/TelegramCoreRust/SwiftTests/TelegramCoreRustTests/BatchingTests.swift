import XCTest
import Postbox
@testable import TelegramCore

private func encodeBatch(_ operation: AccountStateMutationOperation) -> [Any] {
    func ids(_ messages: [StoreMessage]) -> [Int32] {
        messages.map {
            guard case let .Id(id) = $0.id else { preconditionFailure() }
            return id.id
        }
    }
    switch operation {
    case let .AddMessages(messages, location): return ["messages", ids(messages), String(describing: location)]
    case let .AddScheduledMessages(messages): return ["scheduled", ids(messages)]
    case let .AddQuickReplyMessages(messages): return ["quick", ids(messages)]
    case .DeleteMessages: return ["delete"]
    case .UpdateConfig: return ["config"]
    default: return ["unexpected"]
    }
}

final class BatchingTests: XCTestCase {
    func testBatchContentAndDeferStateOperations() throws {
        try replay("replay-batching") { x in
            var labels: [PeerId: String] = [:]
            let operations = (x["operations"] as! [[Any]]).map { args -> AccountStateMutationOperation in
                func channel() -> PeerId {
                    let label = args[1] as! String
                    if let peer = labels.first(where: { $0.value == label })?.key { return peer }
                    let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(Int64(labels.count + 1)))
                    labels[peer] = label
                    return peer
                }
                func messages(_ namespace: Int32) -> [StoreMessage] {
                    (args[1] as! [Int32]).map {
                        let id = MessageId(peerId: PeerId(1), namespace: namespace, id: $0)
                        return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [])
                    }
                }
                switch args[0] as! String {
                case "messages": return .AddMessages(messages(Namespaces.Message.Cloud), args[2] as! String == "Random" ? .Random : .UpperHistoryBlock)
                case "scheduled": return .AddScheduledMessages(messages(Namespaces.Message.ScheduledCloud))
                case "quick": return .AddQuickReplyMessages(messages(Namespaces.Message.QuickReplyCloud))
                case "account": return .UpdateState(.init(pts: args[1] as! Int32, qts: 0, date: 1, seq: 0))
                case "channel": return .UpdateChannelState(channel(), args[2] as! Int32)
                case "invalidated": return .UpdateChannelInvalidationPts(channel(), args[2] as! Int32)
                case "until": return .UpdateChannelSynchronizedUntilMessage(channel(), args[2] as! Int32)
                case "delete": return .DeleteMessages([])
                case "config": return .UpdateConfig
                default: preconditionFailure()
                }
            }
            func named(_ values: [PeerId: Int32]) -> [String: Int32] {
                Dictionary(uniqueKeysWithValues: values.map { (labels[$0.key]!, $0.value) })
            }
            let batch = batchContentAndDeferStateOperations(operations)
            let advance = batch.stateAdvance
            return [
                "content": batch.content.map(encodeBatch),
                "account": advance.accountState?.pts as Any? ?? NSNull(),
                "channel": named(advance.channelStates.mapValues { $0.pts }),
                "invalidated": named(advance.invalidatedChannelPts),
                "until": named(advance.channelSynchronizedUntilMessageIds)
            ] as [String: Any]
        }
    }
}

#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private enum RootSmallConfiguration: SplitTestConfiguration {
    case value

    static var defaultValue: RootSmallConfiguration {
        return .value
    }
}

private struct RootSmallEvent: SplitTestEvent {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }
}

private struct RootSmallSplitTest: SplitTest {
    typealias Configuration = RootSmallConfiguration
    typealias Event = RootSmallEvent

    let postbox: Postbox
    let bucket: String?
    let configuration: RootSmallConfiguration

    init(postbox: Postbox, bucket: String?, configuration: RootSmallConfiguration) {
        self.postbox = postbox
        self.bucket = bucket
        self.configuration = configuration
    }
}

func observeLinkedStateRootSmall(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        var trace: [Any] = []
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "split":
                let test = RootSmallSplitTest(postbox: account.postbox, bucket: step[2] as? String, configuration: .defaultValue)
                let type = step[1] as! String
                test.addEvent(RootSmallEvent(rawValue: type))
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    var rows: [Any] = []
                    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents) { entry in
                        if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case let .add(_, eventType, _, data) = operation.content, eventType == type {
                            if case let .dictionary(values) = data, case let .string(bucket)? = values["bucket"] {
                                rows.append([eventType, bucket, values.count] as [Any])
                            }
                        }
                        return true
                    }
                    return rows
                }))
            case "dismiss":
                let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value((step[1] as! NSNumber).int64Value))
                let channel = TelegramChannel(id: id, accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                })
                let ended = Atomic<Bool>(value: false)
                let subscription = _internal_dismissPeerSpecificServerProvidedSuggestion(account: account, peerId: id, suggestion: .convertToGigagroup).start(completed: {
                    _ = ended.swap(true)
                })
                for _ in 0 ..< 3 {
                    _ = try host.first(account.postbox.transaction { _ in true })
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                trace.append(ended.with { $0 })
                subscription.dispose()
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["dismissals"] = engine.payloads("help.dismissSuggestion").count
    }
    return result
}
#endif

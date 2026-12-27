import XCTest
import Postbox
@testable import TelegramCore

final class PendingTests: XCTestCase {
    func testPendingMessageReferences() throws {
        try replay("pending-references") { input in
            func messageId(_ fields: [Any]) -> MessageId {
                let peer = PeerId(
                    namespace: ._internalFromInt32Value(fields[0] as! Int32),
                    id: ._internalFromInt64Value(Int64(fields[1] as! String)!)
                )
                return MessageId(peerId: peer, namespace: fields[2] as! Int32, id: fields[3] as! Int32)
            }

            let steps = input["steps"] as! [[String: Any]]
            let names = Set(steps.map { $0["registry"] as? String ?? "default" })
            let registries = Dictionary(uniqueKeysWithValues: names.map { ($0, PendingMessageReferences()) })
            var registrations: [String: PendingMessageReferences.Registration] = [:]
            var results: [Any] = []
            for step in steps {
                let registry = registries[step["registry"] as? String ?? "default"]!
                if let token = step["register"] as? String {
                    let sources = Set((step["ids"] as! [[Any]]).map(messageId))
                    let registration = registry.register(sourceIds: sources)
                    registrations[token] = registration
                    results.append(registration != nil)
                } else if let token = step["release"] as? String {
                    registry.release(try XCTUnwrap(registrations[token]))
                } else {
                    let ids = (step["loading"] as! [[Any]]).map(messageId)
                    results.append(ids.map { registry.hasLoadingReferences(messageId: $0) })
                }
            }
            return results
        }
    }

    func testOutgoingReplyPeer() throws {
        try replay("replypeer") { input in
            func peerId(_ key: String) -> PeerId {
                return PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(Int64(input[key] as! String)!))
            }

            let isForum = input["destinationIsForum"] as! Bool
            let destination = TelegramChannel(
                id: peerId("destinationPeerId"),
                accessHash: nil,
                title: "Forum reply destination",
                username: nil,
                photo: [],
                creationDate: 0,
                version: 0,
                participationStatus: .member,
                info: .group(TelegramChannelGroupInfo(flags: [])),
                flags: isForum ? [.isForum] : [],
                restrictionInfo: nil,
                adminRights: nil,
                bannedRights: nil,
                defaultBannedRights: nil,
                usernames: [],
                storiesHidden: nil,
                nameColor: nil,
                backgroundEmojiId: nil,
                profileColor: nil,
                profileBackgroundEmojiId: nil,
                emojiStatus: nil,
                approximateBoostLevel: nil,
                subscriptionUntilDate: nil,
                verificationIconFileId: nil,
                sendPaidMessageStars: nil,
                linkedMonoforumId: nil
            )
            let replyMessage = MessageId(peerId: peerId("replyPeerId"), namespace: Namespaces.Message.Cloud, id: 1)
            return outgoingReplyRequiresExplicitPeer(
                destinationPeer: destination,
                destinationThreadId: (input["destinationThreadId"] as? String).map { Int64($0)! },
                replyMessageId: replyMessage,
                replyThreadId: (input["replyThreadId"] as? String).map { Int64($0)! }
            )
        }
    }
}

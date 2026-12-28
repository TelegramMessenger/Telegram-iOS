#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private struct Z3eStoriesSnapshot {
    let feedRequests: [[UInt8]]
    let peerRequests: [[UInt8]]
    let cursor: String?
    let storyIds: [Int32]
    let maxReadId: Int32?

    var fields: [String: Any] {
        return [
            "feedRequests": self.feedRequests,
            "peerRequests": self.peerRequests,
            "cursor": self.cursor ?? NSNull(),
            "storyIds": self.storyIds,
            "maxReadId": self.maxReadId ?? NSNull()
        ]
    }
}

func observeLinkedZ3eStoriesWait(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in try XCTUnwrap(input["replies"] as? [String: [[NSNumber]]]) {
            engine.enqueue(method, replies.map { .value(Data($0.map(\.uint8Value))) })
        }
        try host.seedUsers([41], in: account)
        let peerId = PeerId(41)
        func snapshot() throws -> Z3eStoriesSnapshot {
            let feedRequests = engine.payloads("stories.getAllStories").map { [UInt8]($0) }
            let peerRequests = engine.payloads("stories.getPeerStories").map { [UInt8]($0) }
            return try host.first(account.postbox.transaction { transaction -> Z3eStoriesSnapshot in
                return Z3eStoriesSnapshot(
                    feedRequests: feedRequests,
                    peerRequests: peerRequests,
                    cursor: transaction.getAllStorySubscriptions(key: .filtered).0?.get(Stories.SubscriptionsState.self)?.opaqueState,
                    storyIds: transaction.getStoryItems(peerId: peerId).map { $0.id },
                    maxReadId: transaction.getPeerStoryState(peerId: peerId)?.entry.get(Stories.PeerState.self)?.maxReadId
                )
            })
        }
        func wait(seconds: TimeInterval = 30, _ condition: () throws -> Bool) throws {
            let deadline = Date(timeIntervalSinceNow: seconds)
            while try !condition() {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            }
        }
        let started = CFAbsoluteTimeGetCurrent()
        var feed: StorySubscriptionsContext? = StorySubscriptionsContext(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, isHidden: false)
        var list: PeerExpiringStoryListContext? = PeerExpiringStoryListContext(account: account, peerId: peerId)
        defer {
            feed = nil
            list = nil
        }
        try wait {
            let current = try snapshot()
            return current.cursor == "first" && current.storyIds == [7]
        }
        output["before"] = try snapshot().fields
        var feedElapsed: CFAbsoluteTime?
        var peerElapsed: CFAbsoluteTime?
        try wait(seconds: 90) {
            let elapsed = CFAbsoluteTimeGetCurrent() - started
            if feedElapsed == nil && engine.payloads("stories.getAllStories").count >= 2 {
                feedElapsed = elapsed
            }
            if peerElapsed == nil && engine.payloads("stories.getPeerStories").count >= 2 {
                peerElapsed = elapsed
            }
            return feedElapsed != nil && peerElapsed != nil
        }
        try wait {
            let current = try snapshot()
            return current.cursor == "second" && current.storyIds == [8]
        }
        output["after"] = try snapshot().fields
        output["feedWaitedFullDelay"] = try XCTUnwrap(feedElapsed) >= 59.0
        output["peerWaitedFullDelay"] = try XCTUnwrap(peerElapsed) >= 59.0
        XCTAssertNotNil(feed)
        XCTAssertNotNil(list)
    }
    return output
}
#endif

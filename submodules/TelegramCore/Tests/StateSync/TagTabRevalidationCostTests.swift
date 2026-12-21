import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let search = "messages.search"

/// Phase C4j: what revalidating every tag tab costs on a chat's open, on every target. A channel after a gap
/// (every stored post below its `invalidatedPts`) is opened as the chat screen opens it: the main history and the
/// profile warmup's seven tag views (`peerInfoAvailableMediaPanes`: 20 posts each from the top). The server finds
/// nothing changed (`messagesNotModified`, which settles every post of a batch), so each count is one request per batch.
/// Before C4j only the main history, music and pinned revalidated: one getHistory and one search (music) here.
final class TagTabRevalidationCostTests: StateSyncTestCase {
    /// The warmup's tags, in its order.
    private let warmupTags: [MessageTags] = [.photoOrVideo, .file, .music, .voiceOrInstantVideo, .webPage, .gif, .polls]

    /// Posts 1...120 of channel 301, none current: 1...70 tagged in turn with the warmup's seven tags (10 each), 71...120
    /// untagged, so the main view's 50 newest posts hold no tagged one and each tag view's 20 hold its 10.
    private func seedChannelAfterGap(invalidated: Bool = true) -> PeerId {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 60, invalidatedPts: invalidated ? 60 : nil, synchronizedUntilMessageId: nil))
            let messages = (Int32(1) ... 120).map { id -> StoreMessage in
                let tags: MessageTags = id <= 70 ? self.warmupTags[Int(id - 1) % self.warmupTags.count] : []
                return StoreMessage(id: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + id, flags: [.Incoming], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post", attributes: [], media: [])
            }
            let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        }
        self.fixture.removeAllHoles(peerId: channel)
        return channel
    }

    private func isCurrent(_ id: MessageId) -> Bool {
        guard let message = self.fixture.message(id) else {
            return false
        }
        return message.attributes.contains(where: { $0 is ChannelMessageStateVersionAttribute })
    }

    /// The requests one open sends: the main view (50) and the seven tag views (20 each), each validated as
    /// `AccountViewTracker` validates it on this target, kept until no request came for 0.5 s (at most 10 s).
    private func open(_ peerId: PeerId) -> (getHistory: Int, search: Int, other: [String]) {
        let before = self.server.requests.count
        let queue = Queue(name: "TagTabRevalidationCostTests")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager)
        let location = ChatLocationInput.peer(peerId: peerId, threadId: nil)
        let views: [(tag: MessageTags?, count: Int)] = [(nil, 50)] + self.warmupTags.map { ($0, 20) }
        var disposables: [Disposable] = []
        for (index, view) in views.enumerated() {
            let viewId = Int32(index + 1)
            disposables.append(self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: view.count, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: view.tag.map { .tag($0) }, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(peerId)]).start(next: { value, _, _ in
                queue.async {
                    contexts.updateView(id: viewId, view: value, location: location)
                }
            }))
        }
        let deadline = Date().addingTimeInterval(10.0)
        var lastCount = -1
        var quietSince = Date()
        while Date() < deadline {
            self.server.flush()
            let count = self.server.requests.count
            if count != lastCount {
                lastCount = count
                quietSince = Date()
            } else if Date().timeIntervalSince(quietSince) > 0.5 {
                break
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        for disposable in disposables {
            disposable.dispose()
        }
        queue.sync {
            for index in views.indices {
                contexts.updateView(id: Int32(index + 1), view: nil, location: location)
            }
        }
        let names = self.server.requests.dropFirst(before).map { $0.name }
        return (names.filter { $0 == getHistory }.count, names.filter { $0 == search }.count, names.filter { $0 != getHistory && $0 != search })
    }

    private func measure(invalidated: Bool = true) -> (counts: [(getHistory: Int, search: Int, other: [String])], channel: PeerId) {
        let channel = self.seedChannelAfterGap(invalidated: invalidated)
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(Api.messages.Messages.messagesNotModified(.init(count: 120))) })
        self.server.always(search, { _ in .result(Api.messages.Messages.messagesNotModified(.init(count: 10))) })
        let first = self.open(channel)
        let second = self.open(channel)
        let path = StateSyncFixture.useLeanSyncCore ? "core" : "old"
        print("C4J COST path=\(path) invalidated=\(invalidated) first: getHistory=\(first.getHistory) search=\(first.search) other=\(first.other) second: getHistory=\(second.getHistory) search=\(second.search) other=\(second.other) current=\((Int32(1) ... 120).filter { self.isCurrent(self.messageId(channel, $0)) }.count)")
        return ([first, second], channel)
    }

    /// The main view's batch and one per warmup tab, every post settled; a second open asks nothing.
    func testAnOpenAfterAGapRevalidatesEachWarmupTab() {
        let (counts, channel) = self.measure()
        XCTAssertEqual(counts[0].getHistory, 1)
        XCTAssertEqual(counts[0].search, self.warmupTags.count)
        XCTAssertEqual(counts[1].getHistory + counts[1].search, 0, "a second open asked again")
        XCTAssertEqual((Int32(1) ... 120).filter { !self.isCurrent(self.messageId(channel, $0)) }, [], "posts left unsettled")
    }

    /// Without a gap nothing is asked.
    func testAnOpenWithoutAGapAsksNothing() {
        let (counts, _) = self.measure(invalidated: false)
        XCTAssertEqual(counts[0].getHistory + counts[0].search, 0)
        XCTAssertEqual(counts[1].getHistory + counts[1].search, 0)
    }
}

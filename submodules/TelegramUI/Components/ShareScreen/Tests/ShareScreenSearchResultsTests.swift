import XCTest
import SwiftSignalKit
import TelegramCore
@testable import ShareScreen

final class ShareScreenSearchResultsTests: XCTestCase {
    private func collect(delaysPartialResults: Bool = true, _ emit: @escaping (ValuePipe<(String, Bool)>) -> Void, wait: Double) -> [(String, Bool)] {
        let pipe = ValuePipe<(String, Bool)>()
        let queue = Queue()
        var received: [(String, Bool)] = []
        let disposable = (shareScreenSearchResults(pipe.signal(), partialResultsDelay: 0.3, queue: queue, delaysPartialResults: { delaysPartialResults })).start(next: { value in
            DispatchQueue.main.async {
                received.append(value)
            }
        })
        emit(pipe)
        let done = self.expectation(description: "waited")
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            done.fulfill()
        }
        self.wait(for: [done], timeout: wait + 2.0)
        disposable.dispose()
        return received
    }

    // #144, #145: the local results must not be shown on their way to the complete ones.
    func testCompleteResultsReplacePendingPartialOnes() {
        let received = self.collect({ pipe in
            pipe.putNext(("local", false))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                pipe.putNext(("local+remote", true))
            }
        }, wait: 0.8)
        XCTAssertEqual(received.map(\.0), ["local+remote"])
        XCTAssertEqual(received.map(\.1), [true])
    }

    func testCompleteResultsAreDeliveredAtOnce() {
        let received = self.collect({ pipe in
            pipe.putNext(("all", true))
        }, wait: 0.1)
        XCTAssertEqual(received.map(\.0), ["all"])
    }

    // A remote search that does not finish (offline) must not hide the local results for good.
    func testPartialResultsAreDeliveredWhenTheRestIsSlow() {
        let received = self.collect({ pipe in
            pipe.putNext(("local", false))
        }, wait: 0.8)
        XCTAssertEqual(received.map(\.0), ["local"])
        XCTAssertEqual(received.map(\.1), [false])
    }

    // Nothing on screen (a previous query found nothing): the local results replace "no results" at once.
    func testPartialResultsAreDeliveredAtOnceWhenNothingIsShown() {
        let received = self.collect(delaysPartialResults: false, { pipe in
            pipe.putNext(("local", false))
        }, wait: 0.1)
        XCTAssertEqual(received.map(\.0), ["local"])
    }
}

final class ShareScreenFolderPageTests: XCTestCase {
    private func peer(_ id: Int64) -> EnginePeer {
        return EnginePeer(TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id)), accessHash: nil, firstName: "User \(id)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    // #145: no "no results" while the remote search may still find something.
    func testIncompleteEmptyResultsKeepTheShownOnes() {
        var page = ShareScreenState.FolderPage(peers: [self.peer(1)], isLoading: false, query: "Moskovs")
        XCTAssertFalse(page.apply(peers: [], isComplete: false, query: "Moskovse"))
        XCTAssertEqual(page.peers.map(\.id), [self.peer(1).id])
        XCTAssertEqual(page.query, "Moskovs")
        XCTAssertFalse(page.isLoading)
    }

    func testCompleteEmptyResultsReplaceTheShownOnes() {
        var page = ShareScreenState.FolderPage(peers: [self.peer(1)], isLoading: false, query: "Moskovs")
        XCTAssertTrue(page.apply(peers: [], isComplete: true, query: "Moskovse"))
        XCTAssertTrue(page.peers.isEmpty)
        XCTAssertEqual(page.query, "Moskovse")
        XCTAssertFalse(page.isLoading)
    }

    func testIncompleteResultsAreShownWhenThereAreAny() {
        var page = ShareScreenState.FolderPage(peers: [], isLoading: true, query: "M")
        XCTAssertTrue(page.apply(peers: [self.peer(2)], isComplete: false, query: "Mo"))
        XCTAssertEqual(page.peers.map(\.id), [self.peer(2).id])
        XCTAssertEqual(page.query, "Mo")
        XCTAssertFalse(page.isLoading)
    }
}

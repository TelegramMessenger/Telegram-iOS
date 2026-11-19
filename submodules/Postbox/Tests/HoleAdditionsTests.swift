import Foundation
import XCTest
@testable import Postbox

/// `PostboxHoleAdditions`, the in-memory record the Lean sync core's history commit reads (`Transaction.holeAdded`):
/// an addition since a sequence over an intersecting range of the same peer and namespace counts, and a sequence
/// older than what the record keeps answers true.
final class HoleAdditionsTests: XCTestCase {
    private let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(1))
    private let otherPeerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(2))

    func testAnAdditionCountsOnlyAfterItsSequenceOverItsPeerAndRange() {
        var additions = PostboxHoleAdditions()
        let before = additions.sequence
        additions.record(peerId: self.peerId, namespace: 0, range: 5 ... 15)
        let after = additions.sequence

        XCTAssertTrue(additions.added(peerId: self.peerId, namespace: 0, intersecting: 15 ... 20, since: before))
        XCTAssertFalse(additions.added(peerId: self.peerId, namespace: 0, intersecting: 16 ... 20, since: before))
        XCTAssertFalse(additions.added(peerId: self.peerId, namespace: 1, intersecting: 1 ... 20, since: before))
        XCTAssertFalse(additions.added(peerId: self.otherPeerId, namespace: 0, intersecting: 1 ... 20, since: before))
        XCTAssertFalse(additions.added(peerId: self.peerId, namespace: 0, intersecting: 1 ... 20, since: after))
    }

    func testAnAdditionOfEveryPeerCounts() {
        var additions = PostboxHoleAdditions()
        let before = additions.sequence
        additions.record(peerId: nil, namespace: nil, range: 1 ... (Int32.max - 1))
        XCTAssertTrue(additions.added(peerId: self.otherPeerId, namespace: 3, intersecting: 7 ... 7, since: before))
    }

    func testAForgottenSequenceAnswersTrue() {
        var additions = PostboxHoleAdditions()
        let before = additions.sequence
        for _ in 0 ..< 2000 {
            additions.record(peerId: self.otherPeerId, namespace: 0, range: 1 ... 1)
        }
        XCTAssertTrue(additions.added(peerId: self.peerId, namespace: 0, intersecting: 100 ... 200, since: before))
        XCTAssertFalse(additions.added(peerId: self.peerId, namespace: 0, intersecting: 100 ... 200, since: additions.sequence))
    }
}

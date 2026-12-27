import XCTest
import Postbox
@testable import TelegramCore

final class LoadMessagesIfNecessaryTests: XCTestCase {
    private func message(_ channel: Int64, _ id: Int32, namespace: Int32 = Namespaces.Message.Cloud) -> MessageId {
        return MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(channel)), namespace: namespace, id: id)
    }

    func testKeepsMessagesAboveTheClearedRange() {
        let ids = [message(1, 99), message(1, 100), message(1, 101), message(1, 142)]
        let result = availableMessageIds(ids) { _ in self.message(1, 100) }
        XCTAssertEqual(result, [message(1, 101), message(1, 142)])
    }

    func testEachPeerUsesItsOwnRangeAndKeepsInputOrder() {
        let ids = [message(1, 101), message(2, 10), message(3, 1), message(1, 100), message(2, 9), message(1, 101)]
        let limits = [message(1, 100), message(2, 9)]
        let result = availableMessageIds(ids) { peerId in limits.first { $0.peerId == peerId } }
        XCTAssertEqual(result, [message(1, 101), message(2, 10), message(3, 1), message(1, 101)])
    }

    func testCloudRangeDoesNotDiscardLocalMessages() {
        let local = message(1, 1, namespace: Namespaces.Message.Local)
        XCTAssertEqual(availableMessageIds([local]) { _ in self.message(1, 100) }, [local])
    }

    func testEmptyRequestDoesNotLookUpAnyPeer() {
        XCTAssertEqual(availableMessageIds([]) { _ in
            XCTFail("No peer was requested")
            return nil
        }, [])
    }
}

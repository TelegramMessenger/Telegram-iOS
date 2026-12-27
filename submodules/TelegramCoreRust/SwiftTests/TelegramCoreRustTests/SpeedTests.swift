import Postbox
import XCTest
@testable import TelegramCore

final class SpeedTests: XCTestCase {
    func testSpeedLimitNotificationClaims() throws {
        try replay("speed-limit") { input in
            let state = NetworkSpeedLimitedEventState()
            if let interval = input["interval"] as? Double {
                state.notifyInterval = interval
            }
            let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
            let steps = try XCTUnwrap(input["steps"] as? [[String: Any]])
            var results: [Bool] = []
            for step in steps {
                let operation = try XCTUnwrap(step["op"] as? String)
                switch operation {
                case "reset":
                    state.reset()
                case "setInterval":
                    state.notifyInterval = try XCTUnwrap(step["interval"] as? Double)
                case "claim", "canNotify":
                    let event: NetworkSpeedLimitedEvent
                    switch try XCTUnwrap(step["direction"] as? String) {
                    case "upload":
                        event = .upload
                    case "download":
                        let id = try XCTUnwrap(step["messageId"] as? Int32)
                        event = .download(.message(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)))
                    case let direction:
                        XCTFail("Unexpected speed-limit fixture direction: \(direction)")
                        continue
                    }
                    let timestamp = try XCTUnwrap(step["at"] as? Double)
                    results.append(operation == "claim" ? state.claim(event, at: timestamp) : state.canNotify(event, at: timestamp))
                default:
                    XCTFail("Unexpected speed-limit fixture operation: \(operation)")
                }
            }
            return results
        }
    }
}

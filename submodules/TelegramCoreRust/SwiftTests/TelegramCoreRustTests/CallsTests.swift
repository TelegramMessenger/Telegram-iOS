import Postbox
import XCTest
@testable import TelegramCore

final class CallsTests: XCTestCase {
    private struct DisplayPeersWire: Decodable {
        let peerIds: [Int64]
        let timestamp: Int32
    }

    func testDisplayAsPeerCacheCodec() throws {
        try replay("calls", evaluate: observeDisplayAsPeerCacheCodec)
    }

    func observeDisplayAsPeerCacheCodec(_ input: [String: Any]) throws -> Any {
        let decoder = JSONDecoder()
        do {
            switch input["operation"] as! String {
            case "encode":
                let peerIds = (input["peerIds"] as! [String]).map { PeerId(Int64($0)!) }
                let value = CachedDisplayAsPeers(peerIds: peerIds, timestamp: input["timestamp"] as! Int32)
                let wire = try decoder.decode(DisplayPeersWire.self, from: JSONEncoder().encode(value))
                return ["peerIds": wire.peerIds.map { String($0) }, "timestamp": wire.timestamp] as [String: Any]
            case "decode":
                var payload = input["payload"] as! [String: Any]
                if let peerIds = payload["peerIds"] as? [Any] {
                    payload["peerIds"] = peerIds.map { value -> Any in
                        if let string = value as? String, let packed = Int64(string) { return packed }
                        return value
                    }
                }
                let value = try decoder.decode(CachedDisplayAsPeers.self, from: JSONSerialization.data(withJSONObject: payload))
                return ["peerIds": value.peerIds.map { String($0.toInt64()) }, "timestamp": value.timestamp] as [String: Any]
            default:
                preconditionFailure("Unknown display-as cache operation")
            }
        } catch is DecodingError {
            return ["rejected": true]
        }
    }
}

import XCTest
import Postbox
@testable import TelegramCore

final class FeedTests: XCTestCase {
    func testFeed() throws {
        try replay("feed") { x in
            func channel(_ raw: Any?) -> PeerId {
                PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(Int64(raw as! String)!))
            }
            func position(_ raw: Any) -> EngineFeedPosition {
                let p = raw as! [String: Any]
                return EngineFeedPosition(date: p["date"] as! Int32, peerId: channel(p["peer"]), id: p["id"] as! Int32)
            }
            switch x["op"] as! String {
            case "describe": return position(x["candidate"]!).description
            case "read":
                let current = x["current"].map { FeedReadState(maxPosition: position($0)) }
                guard let mark = updatedFeedReadState(current: current, maxPosition: position(x["candidate"]!))?.maxPosition else { return NSNull() }
                return ["date": mark.date, "peer": String(mark.peerId.id._internalGetInt64Value()), "id": mark.id] as [String: Any]
            case "revalidate":
                return String(describing: addedFeedRevalidation(hasEntries: x["entries"] as! Bool, isLoadingInitial: x["loading"] as! Bool, hasNewer: x["newer"] as! Bool))
            case "visit":
                let peer = channel(x["peer"])
                let ids = (x["album"] as! [Int32]).map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) }
                let recommendation = EngineFeedRecommendation(messageId: ids[0], id: (x["recommendation"] as? String).map { Int64($0)! }, rank: x["rank"] as! Int32)
                let visit = EngineFeedRecommendationVisit(peerId: peer, messageIds: ids, recommendation: recommendation)
                let read = MessageId(peerId: channel(x["readPeer"]), namespace: Namespaces.Message.Cloud, id: x["readId"] as! Int32)
                guard let attribution = visit.attribution(for: read) else { return NSNull() }
                let result = attribution.recommendation
                return ["role": attribution.role.rawValue, "source": result.messageId.id, "rank": result.rank, "recommendation": result.id.map { String($0) } as Any] as [String: Any]
            case "background":
                return EngineFeedRecommendationVisit.survivesBackground(duration: x["seconds"] as! Double)
            default:
                preconditionFailure("Unknown feed operation")
            }
        }
    }
}

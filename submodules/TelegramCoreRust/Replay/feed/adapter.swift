public enum EnginePeer {
    public struct Id: Comparable, Hashable, Codable, CustomStringConvertible {
        let value: Int64
        init(_ value: Int64) { self.value = value }
        public static func <(lhs: Id, rhs: Id) -> Bool { lhs.value < rhs.value }
        public var description: String { "2:Id(rawValue: \(value))" }
    }
}

public enum EngineMessage {
    public struct Id: Codable, Hashable {
        let peerId: EnginePeer.Id
        let id: Int32
    }
}

func run(_ x: [String: Any]) -> Any {
    func position(_ raw: Any) -> EngineFeedPosition {
        let data = raw as! [String: Any]
        return EngineFeedPosition(date: (data["date"] as! NSNumber).int32Value, peerId: EnginePeer.Id(Int64(data["peer"] as! String)!), id: (data["id"] as! NSNumber).int32Value)
    }
    switch x["op"] as! String {
    case "describe": return position(x["candidate"]!).description
    case "read":
        let current = x["current"].map { FeedReadState(maxPosition: position($0)) }
        guard let next = updatedFeedReadState(current: current, maxPosition: position(x["candidate"]!)) else {
            return NSNull()
        }
        let mark = next.maxPosition
        return ["date": mark.date, "peer": String(mark.peerId.value), "id": mark.id] as [String: Any]
    case "revalidate":
        return String(describing: addedFeedRevalidation(hasEntries: x["entries"] as! Bool, isLoadingInitial: x["loading"] as! Bool, hasNewer: x["newer"] as! Bool))
    case "visit":
        let peer = EnginePeer.Id(Int64(x["peer"] as! String)!)
        let ids = (x["album"] as! [NSNumber]).map { EngineMessage.Id(peerId: peer, id: $0.int32Value) }
        let rec = EngineFeedRecommendation(messageId: ids[0], id: (x["recommendation"] as? String).flatMap { Int64($0) }, rank: (x["rank"] as! NSNumber).int32Value)
        let visit = EngineFeedRecommendationVisit(peerId: peer, messageIds: ids, recommendation: rec)
        let read = EngineMessage.Id(peerId: EnginePeer.Id(Int64(x["readPeer"] as! String)!), id: (x["readId"] as! NSNumber).int32Value)
        guard let attribution = visit.attribution(for: read) else { return NSNull() }
        let result = attribution.recommendation
        return ["role": attribution.role.rawValue, "source": result.messageId.id, "rank": result.rank, "recommendation": result.id.map { String($0) } as Any] as [String: Any]
    case "background":
        return EngineFeedRecommendationVisit.survivesBackground(duration: (x["seconds"] as! NSNumber).doubleValue)
    default:
        preconditionFailure("Unknown feed operation")
    }
}

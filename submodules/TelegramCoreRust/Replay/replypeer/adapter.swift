struct Peer {
    let id: Int64
    let isForum: Bool
}

struct MessageId {
    let peerId: Int64
}

func run(_ x: [String: Any]) -> Any {
    let destination = Peer(
        id: Int64(x["destinationPeerId"] as! String)!,
        isForum: x["destinationIsForum"] as! Bool
    )
    let replyMessage = MessageId(peerId: Int64(x["replyPeerId"] as! String)!)
    let destinationThreadId = (x["destinationThreadId"] as? String).map { Int64($0)! }
    let replyThreadId = (x["replyThreadId"] as? String).map { Int64($0)! }
    return outgoingReplyRequiresExplicitPeer(
        destinationPeer: destination,
        destinationThreadId: destinationThreadId,
        replyMessageId: replyMessage,
        replyThreadId: replyThreadId
    )
}

import XCTest
import Postbox
@testable import TelegramCore

private func encodeTarget(_ target: ReplyThreadFillTarget) -> Any {
    switch target {
    case let .channelPost(m): return ["channelPost", String(m.peerId.toInt64()), m.namespace, m.id] as [Any]
    case let .groupThread(peer, thread): return ["groupThread", String(peer.toInt64()), String(thread)]
    }
}

private func encodeAnchor(_ anchor: ReplyThreadFillAnchor) -> Any {
    switch anchor {
    case .oldest: return "oldest"
    case let .around(id): return ["around", id] as [Any]
    }
}

private func encodePlan(_ plan: ReplyThreadOpenPlan) -> Any {
    switch plan {
    case .sequential: return "sequential"
    case .discussionOnly: return "discussionOnly"
    case let .parallel(target, anchor): return ["parallel", encodeTarget(target), encodeAnchor(anchor)]
    }
}

final class ThreadTests: XCTestCase {
    func testReplyThreadOpenPlan() throws {
        try replay("thread") { x in
            func long(_ key: String) -> Int64? { (x[key] as? String).map { Int64($0)! } }
            func peer(_ key: String) -> PeerId? { long(key).map { PeerId($0) } }
            func anchor(_ key: String) -> ReplyThreadFillAnchor {
                if let id = x[key] as? Int32 { return .around(id) }
                precondition(x[key] as? String == "oldest")
                return .oldest
            }
            let op = x["op"] as! String
            if op == "reconcile" {
                let fill: ReplyThreadFillOutcome
                switch x["fill"] as! String {
                case "notSent": fill = .notSent
                case "failed": fill = .failed
                case "succeeded": fill = .succeeded(usedAnchor: anchor("used"), matchesServerThread: x["matches"] as! Bool)
                default: fatalError()
                }
                switch replyThreadReconcile(serverHasComments: x["comments"] as! Bool, serverAnchor: anchor("server"), fill: fill) {
                case .empty: return "empty"
                case .accept: return "accept"
                case let .refill(a): return ["refill", encodeAnchor(a)]
                }
            }
            if op == "anchor" {
                return encodeAnchor(replyThreadServerAnchor(linkedCommentId: x["link"] as? Int32, readInboxMaxId: x["read"] as? Int32))
            }
            let chat: ReplyThreadSubjectChat
            switch x["chat"] as! String {
            case "channel": chat = .broadcastChannel
            case "group": chat = .nonForumGroup
            case "other": chat = .other
            default: fatalError()
            }
            let message = MessageId(peerId: peer("peer")!, namespace: x["namespace"] as! Int32, id: x["message"] as! Int32)
            let target = replyThreadFillTarget(chat: chat, messageId: message, subjectThreadId: long("thread"))
            switch op {
            case "target": return target.map(encodeTarget) ?? NSNull()
            case "match":
                return replyThreadFillMatchesServerThread(target: target!, actualPeerId: peer("actualPeer"), actualThreadId: long("actualThread"), serverPeerId: peer("serverPeer")!, serverThreadId: long("serverThread")!)
            case "open", "core":
                let stored = (x["stored"] as? [String: Any]).map {
                    ReplyThreadStoredReplies(maxMessageId: $0["max"] as? Int32, maxReadMessageId: $0["read"] as? Int32)
                }
                let plan = replyThreadOpenPlan(target: target, storedReplies: stored, linkedCommentId: x["link"] as? Int32, cachedWindowIsComplete: x["cached"] as? Bool)
                if op == "core" {
                    return encodePlan(replyThreadCorePlan(plan, commentsPeerId: peer("commentsPeer"), knownThreadId: long("knownThread")))
                }
                return encodePlan(plan)
            default: fatalError()
            }
        }
    }
}

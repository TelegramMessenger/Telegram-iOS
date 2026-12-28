#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func reportsData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func reportsBytes(_ value: Any?) -> Data? {
    (value as? [NSNumber]).map { _ in reportsData(value) }
}

private func reportsPeerId(_ value: Any?) -> PeerId {
    PeerId((value as! NSNumber).int64Value)
}

private func reportsMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func reportsSubject(_ fields: Fields) -> ReportContentSubject {
    switch fields["kind"] as! String {
    case "peer":
        return .peer(reportsPeerId(fields["peer"]), sourceMessageId: (fields["source"] as? [NSNumber]).map { _ in reportsMessageId(fields["source"]) })
    case "messages":
        return .messages((fields["ids"] as! [Any]).map(reportsMessageId))
    default:
        return .stories(reportsPeerId(fields["peer"]), (fields["ids"] as! [NSNumber]).map { $0.int32Value })
    }
}

private func reportsResult<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [Any] {
    let done = DispatchSemaphore(value: 0)
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        let described = describe(value)
        _ = events.modify { $0 + [described] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)]] }
        done.signal()
    }, completed: {
        _ = events.modify { $0 + ["completed"] }
        done.signal()
    })
    defer { disposable.dispose() }
    _ = done.wait(timeout: .now() + 20)
    return events.with { $0 }
}

private func reportsContent(_ value: ReportContentResult) -> Any {
    switch value {
    case let .options(title, options):
        return ["options", title, options.map { [$0.text, Array($0.option)] as [Any] }, options == options] as [Any]
    case let .addComment(optional, option):
        return ["comment", optional, Array(option)] as [Any]
    case .reported:
        return "reported"
    }
}

private func reportsAd(_ value: ReportAdMessageResult) -> Any {
    switch value {
    case let .options(title, options):
        return ["options", title, options.map { [$0.text, Array($0.option)] as [Any] }] as [Any]
    case .adsHidden:
        return "adsHidden"
    case .reported:
        return "reported"
    }
}

func observeLinkedMsglastReports(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(reportsData(value))
            })
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            let peers = (input["users"] as! [Fields]).map { fields -> Peer in
                let id = reportsPeerId(fields["id"])
                let access: TelegramPeerAccessHash?
                switch fields["access"] as! String {
                case "personal": access = .personal(id.id._internalGetInt64Value() + 1000)
                case "public": access = .genericPublic(id.id._internalGetInt64Value() + 2000)
                default: access = nil
                }
                return TelegramUser(id: id, accessHash: access, firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            }
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            for message in input["messages"] as! [Fields] {
                let id = reportsMessageId(message["id"])
                var attributes: [MessageAttribute] = []
                if let receiver = message["ephemeral"] as? NSNumber {
                    attributes.append(EphemeralMessageAttribute(receiverId: receiver.int64Value))
                }
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "m", attributes: attributes, media: [])], location: .UpperHistoryBlock)
            }
            return true
        })
        let messages = TelegramEngine(account: account).messages
        for action in input["actions"] as! [Fields] {
            switch action["do"] as! String {
            case "content":
                let subject = reportsSubject(action["subject"] as! Fields)
                let signal = messages.reportContent(subject: subject, option: reportsBytes(action["option"]), message: action["comment"] as? String)
                trace.append([subject.peerId.toInt64(), subject == subject, reportsResult(signal, reportsContent)] as [Any])
            case "ad":
                let signal = messages.reportAdMessage(opaqueId: reportsData(action["id"]), option: reportsBytes(action["option"]))
                trace.append(reportsResult(signal, reportsAd))
            case "delivery":
                let ids = (action["ids"] as! [Any]).map(reportsMessageId)
                trace.append(reportsResult(_internal_reportMessageDelivery(postbox: account.postbox, network: account.network, messageIds: ids, fromPushNotification: action["push"] as! Bool), { $0 }))
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif

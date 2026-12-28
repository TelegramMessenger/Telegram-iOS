#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias TonFields = [String: Any]

private func tonSession(_ value: WalletTonConnectSession) -> [Any] {
    let manifest = value.manifest.map { manifest -> [Any] in
        [manifest.url, manifest.name, manifest.icon.map { [$0.url, $0.accessHash, $0.size, $0.mimeType] as [Any] } as Any]
    }
    return [value.flags, value.id, value.dappClientId, value.clientId as Any, Array(value.nonce), manifest as Any,
        value.manifestError as Any, value.date, [value.isPending, value.isClosing, value.isClosed, value.isActive]]
}

private func tonRequest(_ value: WalletTonConnectRequest) -> [Any] {
    [value.flags, value.sessionId, value.msgId, Array(value.body), value.expires, value.topic as Any, value.traceId as Any]
}

private func tonEvent(_ value: WalletTonConnectEvent) -> [Any] {
    switch value {
    case let .session(session): return ["session", tonSession(session)]
    case let .pendingDisconnect(ids): return ["disconnect", ids]
    case let .request(request):
        return ["request", request.messageId.peerId.toInt64(), request.messageId.namespace, request.messageId.id, request.msgId,
            request.flags, request.sessionId, request.expires, request.topic as Any, request.traceId as Any,
            request.dappName as Any, request.isAccepted, request.isDeclined]
    }
}

private func tonMessage(_ fields: TonFields) -> StoreMessage {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(fields["peer"] as! Int64))
    let authorId = (fields["author"] as? Int64).map { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0)) }
    let media: [Media] = (fields["media"] as! [TonFields]).map { item in
        if item["kind"] as! String == "request" {
            return TelegramMediaAction(action: .walletTonConnectRequest(flags: item["flags"] as! Int32, sessionId: item["session"] as! Int64,
                expires: item["expires"] as! Int32, topic: item["topic"] as? String, traceId: item["trace"] as? String, dappName: item["dapp"] as? String))
        }
        return TelegramMediaAction(action: .pinnedMessageUpdated)
    }
    let id = MessageId(peerId: peerId, namespace: fields["namespace"] as! Int32, id: fields["id"] as! Int32)
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1,
        flags: (fields["incoming"] as! Bool) ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
        authorId: authorId, text: "", attributes: [], media: media)
}

func observeLinkedWalletTonconnect(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: TonFields = [:]
    var sizes: TonFields = [:]
    try host.withAccount { account, engine in
        let wallet = TelegramEngine.Wallet(account: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? TonFields { return .rpcError(error["code"] as! Int32, error["text"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func outcome<T>(_ signal: Signal<T, WalletTonConnectError>, _ encode: (T) -> Any) throws -> Any {
            switch try host.first(dematerialize(signal: signal)) {
            case let .Next(value): return encode(value)
            case .Completion: return "completed"
            case let .Error(error): return ["error": String(describing: error)]
            }
        }
        let subscription = wallet.tonConnectUpdates().start()
        defer { subscription.dispose() }
        for a in input["actions"] as! [TonFields] {
            var session: Int64 { a["session"] as! Int64 }
            var message: Int32 { a["message"] as! Int32 }
            let body = (a["body"] as? [UInt8]).map { Data($0) } ?? (a["bodyCount"] as? Int).map { Data(repeating: 1, count: $0) }
            let traceId = (a["trace"] as? String) ?? (a["traceCount"] as? Int).map { String(repeating: "t", count: $0) }
            let answer = (a["answer"] as? [UInt8]).map { Data($0) }
            switch a["op"] as! String {
            case "create":
                trace.append(try outcome(wallet.tonConnectCreateSession(dappClientId: a["dapp"] as! String, manifestUrl: a["url"] as! String), tonSession))
            case "register":
                trace.append(try outcome(wallet.tonConnectRegisterKey(sessionId: session, clientId: a["client"] as! String)) { [Array($0.challenge), $0.eventId] as [Any] })
            case "connect":
                let signal: Signal<Bool, WalletTonConnectError>
                if let isError = a["error"] as? Bool {
                    signal = wallet.tonConnectSubmitConnectResult(sessionId: session, challengeAnswer: answer!, body: body!, isError: isError, traceId: traceId)
                } else {
                    signal = wallet.tonConnectSubmitConnectResult(sessionId: session, challengeAnswer: answer!, body: body!)
                }
                trace.append(try outcome(signal) { $0 })
            case "pending":
                let lookup: WalletTonConnectLookup = (a["dapp"] as? String).map { .dappClientId($0) } ?? .sessionId(session)
                trace.append(try outcome(wallet.tonConnectGetPending(lookup: lookup)) { [tonSession($0.session), $0.requests.map(tonRequest)] as [Any] })
            case "claim":
                let signal = wallet.tonConnectClaimRequest(sessionId: session, msgId: message, appRequestId: a["request"] as! String,
                    challengeAnswer: answer, declined: a["declined"] as? Bool ?? false)
                trace.append(try outcome(signal) { $0 })
            case "respond":
                trace.append(try outcome(wallet.tonConnectSubmitResponse(sessionId: session, msgId: message, body: body!, traceId: traceId)) { $0 })
            case "event": trace.append(try outcome(wallet.tonConnectNextEventId(sessionId: session)) { $0 })
            case "close": trace.append(try outcome(wallet.tonConnectCloseSession(sessionId: session, body: body)) { $0 })
            case "sessions": trace.append(try outcome(wallet.tonConnectGetSessions()) { $0.map(tonSession) })
            case "collect":
                let messages = (a["messages"] as! [TonFields]).map(tonMessage)
                let operation: AccountStateMutationOperation
                switch a["kind"] as! String {
                case "add": operation = .AddMessages(messages, .UpperHistoryBlock)
                case "edit":
                    guard case let .Id(id) = messages[0].id else { throw CocoaError(.coderInvalidValue) }
                    operation = .EditMessage(id, messages[0])
                case "disconnect": operation = .UpdateWalletTonConnectEvent(.pendingDisconnect(sessionIds: a["ids"] as! [Int64]))
                default: operation = .DeleteMessagesWithGlobalIds([1])
                }
                trace.append(walletTonConnectEvents(operation: operation).map(tonEvent))
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        let measured = input["measured"] as! [String]
        for method in replies.keys {
            if measured.contains(method) {
                sizes[method] = engine.payloads(method).map { $0.count }
            } else {
                requests[method] = engine.payloads(method).map { Array($0) }
            }
        }
    }
    return ["trace": trace, "requests": requests, "sizes": sizes] as TonFields
}
#endif

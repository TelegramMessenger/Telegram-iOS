#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z2ICData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

private func z2ICParse<T>(_ value: Any?) throws -> T {
    let parsed = Api.parse(TelegramApi.Buffer(data: z2ICData(value as! String)))
    guard let typed = parsed as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return typed
}

private func z2ICReply(_ value: Any) -> ScriptedEngine.Reply {
    if let hex = value as? String {
        return .value(z2ICData(hex))
    }
    let dict = value as! [String: Any]
    return .rpcError(Int32(dict["code"] as? Int ?? 400), dict["error"] as! String)
}

private func z2ICPeerId(_ value: Any?) -> PeerId {
    let parts = (value as! String).split(separator: ":")
    let id = PeerId.Id._internalFromInt64Value(Int64(parts[1])!)
    switch parts[0] {
    case "u": return PeerId(namespace: Namespaces.Peer.CloudUser, id: id)
    case "g": return PeerId(namespace: Namespaces.Peer.CloudGroup, id: id)
    case "c": return PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
    default: return PeerId(namespace: Namespaces.Peer.SecretChat, id: id)
    }
}

private func z2ICSummary(_ finalState: AccountFinalState) -> [String: Any] {
    var opKinds: [String] = []
    for op in finalState.state.operations {
        switch op {
        case let .AddMessages(msgs, _): opKinds.append("add:\(msgs.count)")
        case let .EditMessage(id, _): opKinds.append("edit:\(id.peerId.id._internalGetInt64Value())/\(id.id)")
        case let .DeleteMessages(ids): opKinds.append("del:\(ids.count)")
        case let .UpdateMedia(id, media): opKinds.append("media:\(id.id):\(media != nil)")
        case let .UpdateMessagesPinned(ids, pinned): opKinds.append("pin:\(ids.count):\(pinned)")
        case let .AddSecretMessages(msgs): opKinds.append("secret:\(msgs.count)")
        case let .UpdateMinAvailableMessage(id): opKinds.append("avail:\(id.peerId.id._internalGetInt64Value())/\(id.id)")
        case let .UpdateChannelState(peerId, pts): opKinds.append("chpts:\(peerId.id._internalGetInt64Value())=\(pts)")
        case let .UpdateState(st): opKinds.append("state:\(st.pts)/\(st.qts)/\(st.seq)")
        case let .EditForumTopic(peerId, threadId, _): opKinds.append("topic:\(peerId.id._internalGetInt64Value())/\(threadId)")
        default: break
        }
    }
    return [
        "ops": opKinds,
        "preResources": finalState.state.preCachedResources.count,
        "preStories": finalState.state.preCachedStories.count,
        "incomplete": finalState.incomplete,
        "shouldPoll": finalState.shouldPoll,
        "inlineResets": finalState.inlineChannelResets.map { "\($0.peerId.id._internalGetInt64Value())" }.sorted(),
        "statePts": finalState.state.state.pts,
        "stateQts": finalState.state.state.qts,
    ]
}

func observeLinkedZ2InterpChannels(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["case"] as! String
    var output: [String: Any] = [:]
    try host.withAccount { account, engine in
        let accountPeerId = account.peerId
        let users: [Api.User] = try (input["users"] as? [String] ?? []).map(z2ICParse)
        let chats: [Api.Chat] = try (input["chats"] as? [String] ?? []).map(z2ICParse)
        let initialPts = Int32((input["pts"] as? NSNumber)?.intValue ?? 10)
        let initialQts = Int32((input["qts"] as? NSNumber)?.intValue ?? 5)
        let initialSeq = Int32((input["seq"] as? NSNumber)?.intValue ?? 1)
        let channelPtsMap = input["channelPts"] as? [String: NSNumber] ?? [:]
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map(z2ICReply))
        }
        try host.first(account.postbox.transaction { transaction -> Void in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: initialPts, qts: initialQts, date: 1000, seq: initialSeq), invalidatedChannels: []))
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
            for (peerStr, ptsVal) in channelPtsMap {
                transaction.setPeerChatState(z2ICPeerId(peerStr), state: ChannelState(pts: Int32(ptsVal.intValue), invalidatedPts: nil, synchronizedUntilMessageId: nil))
            }
        })

        let previousRedact = Logger.shared.redactSensitiveData
        if let redact = input["redact"] as? Bool {
            Logger.shared.redactSensitiveData = redact
        }
        defer { Logger.shared.redactSensitiveData = previousRedact }

        switch kind {
        case "updates_direct":
            let apiUpdates: [Api.Update] = try (input["updates"] as! [String]).map(z2ICParse)
            let peerIds = Set((input["statePeers"] as? [String] ?? []).map(z2ICPeerId))
            let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
                initialStateWithPeerIds(transaction, peerIds: peerIds, activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
            })
            var asyncResets: [String] = []
            let finalState = try host.first(finalStateWithUpdates(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, updates: apiUpdates, shouldPoll: false, missingUpdates: false, shouldResetChannels: false, updatesDate: nil, asyncResetChannels: { peers in
                asyncResets.append(contentsOf: peers.map { "\($0.peer.id.id._internalGetInt64Value())" }.sorted())
            }))
            output = z2ICSummary(finalState)
            output["asyncResets"] = asyncResets

        case "groups":
            let wires = input["wire"] as! [String]
            var groups: [UpdateGroup] = []
            let service = UpdateMessageService(peerId: accountPeerId, ignoresShortSentMessages: false)
            let disp = service.pipe.signal().start(next: { groups.append(contentsOf: $0) })
            defer { disp.dispose() }
            for wire in wires {
                service.addUpdates(try z2ICParse(wire) as Api.Updates)
            }
            let state = try host.first(initialStateWithUpdateGroups(postbox: account.postbox, groups: groups))!
            let finalState = try host.first(finalStateWithUpdateGroups(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, groups: groups, asyncResetChannels: nil))
            output = z2ICSummary(finalState)

        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return output
}
#endif

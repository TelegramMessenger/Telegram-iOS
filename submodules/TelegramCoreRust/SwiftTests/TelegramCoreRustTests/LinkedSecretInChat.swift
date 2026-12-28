#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func secretInReplay(_ step: [String: Any], account: Account, host: OfflineAccountCase) throws -> Any {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secret-in-replay-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var manager: AccountManager<TelegramAccountManagerTypes>? = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    defer {
        host.drainManager(manager!)
        manager = nil
        try? FileManager.default.removeItem(at: directory)
    }
    let initial = AccountInitialState(state: .init(pts: 1, qts: 0, date: 1, seq: 0), peerIds: [], peerIdsRequiringLocalChatState: [], channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: [])
    var state = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: .init(), initialReferencedGeneralMessageIds: [], initialStoredMessages: [], initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: [])
    let messages = (step["messages"] as? [String] ?? []).map { Api.parse(Buffer(data: secretInBytes($0))) as! Api.EncryptedMessage }
    if !messages.isEmpty {
        state.addSecretMessages(messages)
    }
    for read in step["read"] as? [[NSNumber]] ?? [] {
        state.readSecretOutbox(peerId: secretInPeer, timestamp: read[0].int32Value, actionTimestamp: read[1].int32Value)
    }
    let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
    let current = manager!
    return try host.first(account.postbox.transaction { transaction in
        replayFinalState(accountManager: current, postbox: account.postbox, accountPeerId: account.peerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .unverifiedChannelReset) != nil
    })
}

private func secretInFetch(_ step: [String: Any], account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Any {
    let fields = step["resource"] as! [NSNumber]
    let key = SecretFileEncryptionKey(aesKey: secretInBytes(step["key"] as! String), aesIv: secretInBytes(step["iv"] as! String))
    let resource = SecretFileMediaResource(fileId: fields[0].int64Value, accessHash: fields[1].int64Value, containerSize: fields[2].int64Value, decryptedSize: fields[3].int64Value, datacenterId: fields[4].intValue, key: key)
    let reply = secretInBytes(step["reply"] as! String)
    engine.route("upload.getFile") { _ in .value(reply) }
    let ended = host.expectation(description: "Secret file fetched")
    let parts = Atomic<[[Any]]>(value: [])
    let disposable = fetchSecretFileResource(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, mediaReferenceRevalidationContext: MediaReferenceRevalidationContext(), networkStatsContext: account.networkStatsContext, resource: resource, intervals: .single([(0 ..< Int64.max, .default)]), parameters: nil).start(next: { result in
        let event: [Any]
        switch result {
        case .reset: event = ["reset"]
        case let .resourceSizeUpdated(size): event = ["size", size]
        case let .dataPart(offset, data, range, complete): event = ["data", offset, secretInHex(data.subdata(in: Int(range.lowerBound) ..< Int(range.upperBound))), complete]
        default: event = ["other"]
        }
        _ = parts.modify { $0 + [event] }
    }, completed: {
        ended.fulfill()
    })
    defer { disposable.dispose() }
    let outcome = XCTWaiter().wait(for: [ended], timeout: 5)
    let requests = engine.payloads("upload.getFile").map { secretInHex($0) }
    return ["events": parts.with { $0 }, "requests": requests, "completed": outcome == .completed] as [String: Any]
}

private func secretInSeed(_ step: [String: Any], account: Account, host: OfflineAccountCase) throws {
    _ = try host.first(account.postbox.transaction { transaction in
        let messages = (step["messages"] as! [[String: Any]]).map { row -> StoreMessage in
            let timeout = (row["timeout"] as! NSNumber).int32Value
            return StoreMessage(id: MessageId(peerId: secretInPeer, namespace: Namespaces.Message.Local, id: (row["id"] as! NSNumber).int32Value), customStableId: nil, globallyUniqueId: (row["guid"] as! NSNumber).int64Value, groupingKey: nil, threadId: nil, timestamp: (row["date"] as! NSNumber).int32Value, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "mine", attributes: [AutoremoveTimeoutMessageAttribute(timeout: timeout, countdownBeginTime: nil)], media: [])
        }
        let unread = PeerReadState.indexBased(maxIncomingReadIndex: MessageIndex.lowerBound(peerId: secretInPeer), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: secretInPeer), count: 0, markedUnread: false)
        transaction.resetIncomingReadStates([secretInPeer: [Namespaces.Message.SecretIncoming: unread, Namespaces.Message.Local: unread]])
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
    })
}

private func secretInNegotiate(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try secretInWithPostbox(host) { postbox in
        try secretInSetup(input, postbox: postbox, host: host)
        results.append(try host.first(postbox.transaction { transaction -> [String: Any] in
            var state = transaction.getPeerChatState(secretInPeer) as! SecretChatState
            state = secretChatAddReportCurrentLayerSupportOperationAndUpdateRequestedLayer(transaction: transaction, peerId: secretInPeer, state: state)
            transaction.setPeerChatState(secretInPeer, state: state)
            return secretInDump(["state", "outgoing"], postbox: postbox, transaction: transaction)
        }))
    }
    return results
}

func observeLinkedSecretInChat(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if input["negotiate"] as? Bool == true {
        return try secretInNegotiate(input, host: host)
    }
    var results: [Any] = []
    try host.withAccount { account, engine in
        try secretInSetup(input, postbox: account.postbox, host: host)
        for step in input["steps"] as! [[String: Any]] {
            switch step["do"] as! String {
            case "seed":
                try secretInSeed(step, account: account, host: host)
            case "replay":
                results.append(try secretInReplay(step, account: account, host: host))
            case "fetch":
                results.append(try secretInFetch(step, account: account, engine: engine, host: host))
            default:
                if let result = try secretInStep(step, postbox: account.postbox, host: host, provider: account.network.encryptionProvider) {
                    results.append(result)
                }
            }
        }
    }
    return results
}
#endif

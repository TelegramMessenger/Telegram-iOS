#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let x3StateSecret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))
private let x3StateUser = PeerId(4000)

private func x3StateTransaction(_ account: Account, _ host: OfflineAccountCase, _ body: @escaping (Transaction) -> Void) throws {
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        body(transaction)
        return true
    })
}

private func x3StateWait() -> String {
    Thread.sleep(forTimeInterval: 20)
    return "alive"
}

private func x3StateContacts(_ account: Account, engine: ScriptedEngine, host: OfflineAccountCase, unreadableKey: Bool) throws -> String {
    engine.route("contacts.getStatuses") { _ in .value(wireVector([])) }
    engine.route("contacts.getContacts") { _ in .value(wireWords(0xb74ba9d2)) }
    let number = DeviceContactNormalizedPhoneNumber(rawValue: "+10000000000")
    try x3StateTransaction(account, host) { transaction in
        if unreadableKey {
            transaction.setDeviceContactImportInfo(ValueBoxKey("x3"), value: SynchronizeLocalizationUpdatesOperation())
        } else {
            transaction.setDeviceContactImportInfo(TelegramDeviceContactImportIdentifier.phoneNumber(number).key, value: SynchronizeLocalizationUpdatesOperation())
        }
    }
    engine.route("updates.getDifference") { _ in .value(wireWords(0x5d75a138, 100, 1)) }
    try x3StateTransaction(account, host) { transaction in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: []))
    }
    account.stateManager.reset()
    let manager = ContactSyncManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager)
    manager.beginSync(importableContacts: .single([number: ImportableDeviceContactData(firstName: "A", lastName: "B", localIdentifiers: [])]))
    let result = x3StateWait()
    withExtendedLifetime(manager) {}
    return result
}

private func x3StateCall(_ account: Account, host: OfflineAccountCase, item: String) throws -> String {
    let manager = CallSessionManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, maxLayer: 92, versions: [CallSessionManagerImplementationVersion(version: "x3", supportsVideo: false)], addUpdates: { _ in })
    let proto = Api.PhoneCallProtocol.phoneCallProtocol(.init(flags: 0, minLayer: 65, maxLayer: 92, libraryVersions: ["x3"]))
    let update: (Api.PhoneCall) -> Void = { call in
        let done = DispatchSemaphore(value: 0)
        manager.updateSession(call, completion: { _ in done.signal() })
        _ = done.wait(timeout: .now() + 10)
    }
    update(.phoneCallRequested(.init(flags: 0, id: 5001, accessHash: 6001, date: 100, adminId: 21, participantId: 1000, gAHash: Buffer(data: Data(count: 32)), protocol: proto)))
    update(.phoneCallDiscarded(.init(flags: 0, id: 5001, reason: nil, duration: nil)))
    let seen = DispatchSemaphore(value: 0)
    let subscription = manager.callState(internalId: CallSessionManager.getStableIncomingUUID(stableId: 5001)).start(next: { _ in seen.signal() })
    _ = seen.wait(timeout: .now() + 10)
    subscription.dispose()
    switch item {
    case "call_accepted":
        update(.phoneCallAccepted(.init(flags: 0, id: 5001, accessHash: 6001, date: 100, adminId: 21, participantId: 1000, gB: Buffer(data: Data(count: 256)), protocol: proto)))
    case "call_active":
        update(.phoneCall(.init(flags: 0, id: 5001, accessHash: 6001, date: 100, adminId: 21, participantId: 1000, gAOrB: Buffer(data: Data(count: 256)), keyFingerprint: 1, protocol: proto, connections: [], startDate: 100, customParameters: nil)))
    default:
        update(.phoneCallWaiting(.init(flags: 0, id: 5001, accessHash: 6001, date: 100, adminId: 21, participantId: 1000, protocol: proto, receiveDate: 101)))
    }
    let result = x3StateWait()
    withExtendedLifetime(manager) {}
    return result
}

func observeLinkedX3StateTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output = ""
    try host.withAccount { account, engine in
        let item = input["item"] as! String
        switch item {
        case "promo_kind":
            let encoder = PostboxEncoder()
            encoder.encodeInt32(7, forKey: "_kind")
            output = String(describing: PromoChatListItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))).kind)
        case "album_without_outgoing_info":
            let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: x3StateUser, namespace: Namespaces.Message.Local, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            _ = try host.first(applyUpdateGroupMessages(postbox: account.postbox, stateManager: account.stateManager, messages: [message], result: .updates(.init(updates: [], users: [], chats: [], date: 0, seq: 0)), pendingMessageEvents: { _ in }))
            output = "applied"
        case "first_launch_not_modified":
            output = String(describing: fetchedFirstLaunchPage(root: .dialogsNotModified(.init(count: 0)), archive: nil, accountPeerId: account.peerId).chatPeerIds)
        case "clear_secret_history":
            try x3StateTransaction(account, host) { transaction in
                let peer = TelegramSecretChat(id: x3StateSecret, creationDate: 1700, regularPeerId: x3StateUser, accessHash: 99, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
                transaction.operationLogAddEntry(peerId: x3StateSecret, tag: OperationLogTags.CloudChatRemoveMessages, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: CloudChatClearHistoryOperation(peerId: x3StateSecret, topMessageId: MessageId(peerId: x3StateSecret, namespace: Namespaces.Message.Cloud, id: 1), threadId: nil, minTimestamp: nil, maxTimestamp: nil, type: .forLocalPeer))
            }
            let subscription = managedCloudChatRemoveMessagesOperations(postbox: account.postbox, network: account.network, stateManager: account.stateManager, mainApp: false).start()
            output = x3StateWait()
            subscription.dispose()
        case "custom_summary_of_other_peer":
            try x3StateTransaction(account, host) { transaction in
                transaction.invalidateMessageHistoryTagsSummary(peerId: x3StateUser, threadId: nil, namespace: Namespaces.Message.Cloud, tagMask: [], customTag: MemoryBuffer(data: Data([0, 0, 1, 65])))
            }
            let subscription = managedSynchronizeMessageHistoryTagSummaries(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: x3StateUser, threadId: nil).start()
            output = x3StateWait()
            subscription.dispose()
        case "contacts_wrong_record":
            output = try x3StateContacts(account, engine: engine, host: host, unreadableKey: false)
        case "contacts_unreadable_key":
            output = try x3StateContacts(account, engine: engine, host: host, unreadableKey: true)
        case "custom_contents_view":
            let subscription = account.viewTracker.aroundMessageHistoryViewForLocation(.customChatContents, index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil).start()
            output = x3StateWait()
            subscription.dispose()
        default:
            output = try x3StateCall(account, host: host, item: item)
        }
    }
    return output
}
#endif

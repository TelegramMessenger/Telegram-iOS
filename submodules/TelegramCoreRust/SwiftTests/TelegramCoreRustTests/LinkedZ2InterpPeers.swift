#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z2IPData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

private func z2IPParse<T>(_ value: Any?) throws -> T {
    let parsed = Api.parse(TelegramApi.Buffer(data: z2IPData(value as! String)))
    guard let typed = parsed as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return typed
}

private func z2IPTempDir(_ prefix: String) -> URL {
    let root = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return root.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

func observeLinkedZ2InterpPeers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["case"] as! String
    var output: [String: Any] = [:]
    try host.withAccount { account, _ in
        let accountPeerId = account.peerId
        let dir = z2IPTempDir("z2-interp-peers")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }

        switch kind {
        case "ephemeral_precached":
            let apiUpdates: [Api.Update] = try (input["updates"] as! [String]).map(z2IPParse)
            let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                return initialStateWithPeerIds(transaction, peerIds: Set(), activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
            })
            let finalState = try host.first(finalStateWithUpdates(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, updates: apiUpdates, shouldPoll: false, missingUpdates: false, shouldResetChannels: false, updatesDate: nil, asyncResetChannels: nil))
            var added = 0
            var edited = 0
            for op in finalState.state.operations {
                if case let .AddMessages(msgs, _) = op { added += msgs.count }
                if case .EditMessage = op { edited += 1 }
            }
            output["added"] = added
            output["edited"] = edited
            output["preResources"] = finalState.state.preCachedResources.count
            output["preStories"] = finalState.state.preCachedStories.count

        case "service_notif_existing_peer":
            let apiUpdates: [Api.Update] = try (input["updates"] as! [String]).map(z2IPParse)
            let notifUser: Api.User = try z2IPParse(input["notifUser"])
            let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [], users: [notifUser]))
                return initialStateWithPeerIds(transaction, peerIds: Set(), activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
            })
            let finalState = try host.first(finalStateWithUpdates(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, updates: apiUpdates, shouldPoll: false, missingUpdates: false, shouldResetChannels: false, updatesDate: nil, asyncResetChannels: nil))
            let keptFirstName = try host.first(account.postbox.transaction { transaction -> String in
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)
                return (transaction.getPeer(notifUser.peerId) as? TelegramUser)?.firstName ?? ""
            })
            output["keptFirstName"] = keptFirstName

        case "peer_updates_and_bots_and_wallet":
            let apiUpdates: [Api.Update] = try (input["updates"] as! [String]).map(z2IPParse)
            let users: [Api.User] = try (input["users"] as? [String] ?? []).map(z2IPParse)
            let chats: [Api.Chat] = try (input["chats"] as? [String] ?? []).map(z2IPParse)
            let communityId = peerIdFromApiCommunityId(450)
            let userWithCached = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201))
            let userNoCached = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(202))
            let botNoInfo = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(203))
            let groupWithCached = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(301))
            let groupNoCached = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(302))
            let chanWithCached = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(401))
            let chanNoCached = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(402))
            let community = TelegramCommunity(id: communityId, accessHash: .personal(77), title: "Comm", photo: [], creationDate: 100, participationStatus: .member, flags: [], collapsedInDialogs: true, adminRights: nil, defaultBannedRights: nil)
            let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                updatePeersCustom(transaction: transaction, peers: [community], update: { _, updated in updated })
                transaction.updatePeerCachedData(peerIds: Set([userWithCached, botNoInfo, groupWithCached, chanWithCached]), update: { id, _ in
                    if id == userWithCached || id == botNoInfo { return CachedUserData() }
                    if id == groupWithCached { return CachedGroupData() }
                    return CachedChannelData()
                })
                var mutable = initialStateWithPeerIds(transaction, peerIds: Set([userWithCached, userNoCached, botNoInfo, groupWithCached, groupNoCached, chanWithCached, chanNoCached, communityId]), activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
                mutable.addWalletTransferUpdate(.updateConfig)
                return mutable
            })
            let finalState = try host.first(finalStateWithUpdates(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, updates: apiUpdates, shouldPoll: false, missingUpdates: false, shouldResetChannels: false, updatesDate: nil, asyncResetChannels: nil))
            let res = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                let replayed = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)!
                let commBanned = (transaction.getPeer(communityId) as? TelegramCommunity)?.defaultBannedRights?.flags.rawValue ?? -1
                let uBlocked = (transaction.getPeerCachedData(peerId: userWithCached) as? CachedUserData)?.flags.contains(.isBlockedFromStories) ?? false
                let uSettings = (transaction.getPeerCachedData(peerId: userNoCached) as? CachedUserData)?.peerStatusSettings?.flags.rawValue ?? -1
                let gSettings = (transaction.getPeerCachedData(peerId: groupWithCached) as? CachedGroupData)?.peerStatusSettings?.flags.rawValue ?? -1
                let cSettings = (transaction.getPeerCachedData(peerId: chanWithCached) as? CachedChannelData)?.peerStatusSettings?.flags.rawValue ?? -1
                let gPending = (transaction.getPeerCachedData(peerId: groupNoCached) as? CachedGroupData)?.invitedBy == nil ? ((transaction.getPeerCachedData(peerId: groupNoCached) as? CachedGroupData)?.inviteRequestsPending ?? -1) : -2
                let cPending = (transaction.getPeerCachedData(peerId: chanNoCached) as? CachedChannelData)?.inviteRequestsPending ?? -1
                let gPartsVersion = (transaction.getPeerCachedData(peerId: groupWithCached) as? CachedGroupData)?.participants?.version ?? -1
                let botHasInfo = (transaction.getPeerCachedData(peerId: botNoInfo) as? CachedUserData)?.botInfo != nil
                return [
                    "commBanned": commBanned,
                    "uBlocked": uBlocked,
                    "uSettings": uSettings,
                    "gSettings": gSettings,
                    "cSettings": cSettings,
                    "gPending": gPending,
                    "cPending": cPending,
                    "gPartsVersion": gPartsVersion,
                    "botHasInfo": botHasInfo,
                    "walletUpdates": replayed.walletTransferUpdates.count,
                ]
            })
            output = res

        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return output
}
#endif

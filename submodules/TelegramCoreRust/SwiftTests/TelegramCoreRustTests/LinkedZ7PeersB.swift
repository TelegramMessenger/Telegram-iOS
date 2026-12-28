#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func z7bData(_ value: Any?) throws -> Data {
    Data(try XCTUnwrap(value as? [UInt8]))
}

private func z7bWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
}

private func z7bChannel(_ id: Int64, broadcast: Bool = true, linkedCommunityId: PeerId? = nil) -> TelegramChannel {
    TelegramChannel(
        id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: .personal(id + 2000),
        title: "Ch \(id)",
        username: nil,
        photo: [],
        creationDate: 100,
        version: 1,
        participationStatus: .member,
        info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: [],
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil,
        linkedCommunityId: linkedCommunityId
    )
}

private func z7bUser(_ id: Int64, firstName: String, username: String?) -> TelegramUser {
    TelegramUser(
        id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: .personal(id + 1000),
        firstName: firstName,
        lastName: nil,
        username: username,
        phone: nil,
        photo: [],
        botInfo: nil,
        restrictionInfo: nil,
        flags: [],
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    )
}

func observeLinkedZ7PeersB(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    switch kind {
    case "ad_assign_secret_token":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            try host.seedUsers([5, 1000], in: account)
            engine.enqueue("contacts.getSponsoredPeers", [.value(try z7bData(input["adReply"]))])
            engine.enqueue("fragment.assignUsername", [.value(try z7bData(input["assignReply"]))])
            engine.enqueue("contacts.importNoPaidMessagesToken", [.value(try z7bData(input["emptyUser"]))])

            let ads = try host.first(_internal_searchAdPeers(account: account, query: "ad"))
            let assign = try host.first(
                _internal_assignCollectibleUsername(account: account, username: "cool", peerId: nil, previousPeerId: nil)
                |> map { String(describing: $0) }
                |> `catch` { err -> Signal<String, NoError> in .single(String(describing: err)) }
            )
            let tokenErr = try host.first(
                _internal_importNoPaidMessagesToken(account: account, peerId: PeerId(5), token: "tok")
                |> map { _ in "ok" }
                |> `catch` { err -> Signal<String, NoError> in .single(String(describing: err)) }
            )
            out = [
                "adPeers": ads.map { [$0.peer.id.toInt64(), $0.subscribers as Any? ?? NSNull()] as [Any] },
                "assign": assign,
                "tokenErr": tokenErr
            ]
        }
        return out
    case "recommendations":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let ch = z7bChannel(30)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [ch], update: { _, u in u })
                let appsKey = ValueBoxKey(length: 8)
                appsKey.setInt64(0, value: 0)
                if let entry = CodableEntry(CachedRecommendedChannels(peerIds: [PeerId(5)], count: 1, isHidden: false, timestamp: nil)) {
                    tx.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.recommendedApps, key: appsKey), entry: entry)
                }
                let chKey = ValueBoxKey(length: 8)
                chKey.setInt64(0, value: ch.id.toInt64())
                if let entry = CodableEntry(CachedRecommendedChannels(peerIds: [], count: 0, isHidden: false, timestamp: 100)) {
                    tx.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.recommendedChannels, key: chKey), entry: entry)
                }
                return true
            })
            engine.enqueue("channels.getChannelRecommendations", [.value(try z7bData(input["chatsReply"]))])
            engine.enqueue("bots.getPopularAppBots", [.value(try z7bData(input["appsReply"]))])

            let reqChOk = try host.terminal(_internal_requestRecommendedChannels(account: account, peerId: nil, forceUpdate: false))
            let reqAppsOk = try host.terminal(_internal_requestRecommendedApps(account: account, forceUpdate: false))
            let emptyRec = try host.first(_internal_recommendedChannels(account: account, peerId: ch.id))
            out = [
                "reqChOk": reqChOk,
                "reqAppsOk": reqAppsOk,
                "emptyRecNil": emptyRec == nil,
                "chReqs": engine.payloads("channels.getChannelRecommendations").count,
                "appReqs": engine.payloads("bots.getPopularAppBots").count
            ]
        }
        return out
    case "communities":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let comm = TelegramCommunity(
                id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(80)),
                accessHash: .personal(8080),
                title: "Comm",
                photo: [],
                creationDate: 100,
                participationStatus: .member,
                flags: [],
                collapsedInDialogs: nil,
                adminRights: nil,
                defaultBannedRights: nil
            )
            let ch = z7bChannel(81, broadcast: true, linkedCommunityId: comm.id)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [comm, ch], update: { _, u in u })
                return true
            })
            let boolTrue = try z7bData(input["boolTrue"])
            let reqsReply = try z7bData(input["reqsReply"])
            let gate = DispatchGroup()
            gate.enter()
            engine.enqueue("communities.togglePeerLink", [.value(boolTrue)])
            engine.enqueue("communities.getPeerLinkRequests", [.after(gate, delay: .milliseconds(0), reqsReply)])
            engine.enqueue("communities.toggleAllPeerLinkRequestApproval", [.value(boolTrue)])

            let unlinkOk = try host.terminal(_internal_unlinkCommunityPeer(account: account, communityId: comm.id, peerId: ch.id))
            let ctx = CommunityPeerLinkRequestsContext(account: account, communityId: comm.id, initialLimit: 20)
            z7bWait { engine.payloads("communities.getPeerLinkRequests").count == 1 }
            ctx.updateAll(action: .approve)
            z7bWait { engine.payloads("communities.toggleAllPeerLinkRequestApproval").count == 1 }
            gate.leave()
            _ = try host.first(ctx.state |> filter { !$0.isLoadingMore })
            let chLinkedAfter = try host.first(account.postbox.transaction { tx -> Bool in
                (tx.getPeer(ch.id) as? TelegramChannel)?.linkedCommunityId != nil
            })
            out = [
                "unlinkOk": unlinkOk,
                "chLinkedAfter": chLinkedAfter,
                "toggleAllCount": engine.payloads("communities.toggleAllPeerLinkRequestApproval").count
            ]
        }
        return out
    case "search_members_and_peers":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let grp = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(20)), title: "G", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 100, version: 1)
            let u5 = z7bUser(5, firstName: "Bob", username: "_alice")
            let u6 = z7bUser(6, firstName: "Charlie", username: nil)
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [grp, u5, u6], update: { _, u in u })
                tx.updatePeerCachedData(peerIds: Set([grp.id]), update: { _, _ in
                    CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: [.member(id: u5.id, invitedBy: account.peerId, invitedAt: 1, rank: nil)], version: 1))
                })
                return true
            })
            let emissions = Atomic<[[Int64]]>(value: [])
            let sub = _internal_searchGroupMembers(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: grp.id, query: "_").start(next: { peers in
                _ = emissions.modify { $0 + [peers.map { $0.id.toInt64() }] }
            })
            defer { sub.dispose() }
            z7bWait { emissions.with { $0.count >= 1 } }
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.updatePeerCachedData(peerIds: Set([grp.id]), update: { _, _ in
                    CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: [
                        .member(id: u5.id, invitedBy: account.peerId, invitedAt: 1, rank: nil),
                        .member(id: u6.id, invitedBy: account.peerId, invitedAt: 2, rank: nil)
                    ], version: 2))
                })
                return true
            })
            z7bWait { emissions.with { $0.count >= 2 } }
            let u5b = z7bUser(5, firstName: "Bobby", username: "_alice")
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [u5b], update: { _, u in u })
                return true
            })
            z7bWait { emissions.with { $0.count >= 3 } }

            engine.enqueue("contacts.search", [
                .value(try z7bData(input["searchChannels"])),
                .value(try z7bData(input["searchGroups"])),
                .value(try z7bData(input["searchBots"]))
            ])
            let chFound = try host.first(_internal_searchPeers(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, query: "q", scope: .channels))
            let grpFound = try host.first(_internal_searchPeers(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, query: "q", scope: .groups))
            let botFound = try host.first(_internal_searchPeers(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, query: "q", scope: .bots))
            out = [
                "memberEmissions": emissions.with { $0 },
                "chResults": chFound.1.map { $0.peer.id.id._internalGetInt64Value() },
                "grpMy": grpFound.0.map { $0.peer.id.id._internalGetInt64Value() },
                "botMy": botFound.0.map { $0.peer.id.id._internalGetInt64Value() }
            ]
        }
        return out
    case "share_theme_fetch_error":
        let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let directory = tempRoot.appendingPathComponent("z7-st-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = contractLogger
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(p) = result { return .single(p) }
            return .complete()
        })
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let engine = ScriptedEngine()
        let encryptionProvider = SessionContractEncryptionProvider()
        let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: encryptionProvider)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: encryptionProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        let fetchCalled = Atomic<Bool>(value: false)
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in
            Signal { subscriber in
                _ = fetchCalled.swap(true)
                subscriber.putError(.generic)
                return EmptyDisposable
            }
        }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var accountBox: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
        defer {
            accountBox = nil
            host.drainManager(manager)
            _ = try? host.first(postbox.transaction { _ in true })
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        let account = try XCTUnwrap(accountBox)
        setupAccount(account)
        let modelFile = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 700),
            partialReference: nil,
            resource: CloudDocumentMediaResource(datacenterId: 2, fileId: 700, accessHash: 701, size: 10, fileReference: Data(), fileName: "m.tgs"),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "application/x-tgsticker",
            size: 10,
            attributes: [],
            alternativeRepresentations: []
        )
        let gift = StarGift.UniqueGift(
            id: 1, giftId: 2, title: "G", number: 1, slug: "g-1", owner: nil,
            attributes: [.model(name: "M", file: modelFile, rarity: .rare, crafted: false)],
            availability: .init(issued: 1, total: 1), giftAddress: nil, resellAmounts: nil,
            resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil,
            valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil,
            minOfferStars: nil, craftChancePermille: nil
        )
        _ = try host.first(account.postbox.transaction { tx -> Bool in
            tx.updatePeerCachedData(peerIds: Set([account.peerId]), update: { _, _ in
                CachedUserData().withUpdatedShareTheme(.gift(.unique(gift)))
            })
            return true
        })
        let sub = _internal_preloadShareTheme(account: account, peerId: account.peerId).start()
        defer { sub.dispose() }
        z7bWait { fetchCalled.with { $0 } }
        account.postbox.mediaBox.dataQueue.sync {}
        _ = try host.first(account.postbox.transaction { _ in true })
        return fetchCalled.with { $0 }
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

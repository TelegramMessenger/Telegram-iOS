import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let sponsoredRPC = "messages.getSponsoredMessages"
private let updatePinRPC = "messages.updatePinnedMessage"
private let unpinRPC = "messages.unpinAllMessages"
private let pinUpdates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(100, 0)
private let pinsDone = wireWords(0xb45c69d1, 20, 1, 0)

private func adBytes(_ bytes: Data) -> Data {
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func adText(_ value: String) -> Data {
    adBytes(Data(value.utf8))
}

private func adRecord(_ opaque: Data, _ text: String, recommended: Bool) -> Data {
    var data = wireWords(0x7dbf8673, recommended ? 0x91a2 : 0) + adBytes(opaque)
    data.append(adText("https://example.test/ad") + adText("Sponsor") + adText(text))
    if recommended {
        data.append(wireVector([wireWords(0xbd610bc9, 0, 2)]))
    }
    data.append(adText("Open"))
    if recommended {
        data.append(adText("Publisher") + adText("Info") + wireWords(3, 12))
    }
    return data
}

private func adResponse(_ ads: [Data], interval: UInt32 = 5) -> Data {
    let user = wireWords(0xb1b8cc83, 3, 0) + wireLong(75) + wireLong(1075) + adText("Guest")
    return wireWords(0x9aa4ce9f, 7, interval, 11, 19) + wireVector(ads) + wireVector([]) + wireVector([user])
}

private func pinUser(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func pinChannel(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 2000)
}

private func pinId(_ peer: PeerId, _ id: Int32, namespace: Int32 = Namespaces.Message.Cloud) -> MessageId {
    MessageId(peerId: peer, namespace: namespace, id: id)
}

private struct StoredAdPage: Codable {
    var timestamp: Int32
    let interPostInterval: Int32?
    let messages: [SponsoredMessageEntry]
}

private func adCacheKey(_ peer: PeerId) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: peer.toInt64())
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedAdMessageStates, key: key)
}

final class AdAndPinNetworkContracts: OfflineAccountCase {
    private func adCache(_ account: Account, _ peer: PeerId) throws -> StoredAdPage? {
        try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: adCacheKey(peer))?.get(StoredAdPage.self) })
    }

    private func waitForRequests(_ engine: ScriptedEngine, _ method: String, count: Int) -> [Data] {
        let deadline = Date().addingTimeInterval(4)
        while engine.payloads(method).count < count && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return engine.payloads(method)
    }

    @MainActor
    func testManualActivationRendersSponsoredEntriesAndReopensCachedPageWithoutDelays() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let messages = TelegramEngine(account: account).messages
            let firstId = Data([0, 255, 34])
            let secondId = Data([7, 8, 9, 10])
            let response = adResponse([adRecord(firstId, "Hi there", recommended: true), adRecord(secondId, "Next", recommended: false)])
            engine.enqueue(sponsoredRPC, [.value(response)])
            let context = messages.adMessages(peerId: peer, activateManually: true)
            XCTAssertEqual(context.peerId, peer)
            XCTAssertNil(context.messageId)
            let initial = try first(context.state)
            XCTAssertTrue(initial.messages.isEmpty)
            XCTAssertNil(initial.interPostInterval)
            XCTAssertTrue(engine.payloads(sponsoredRPC).isEmpty)
            let before = Int32(Date().timeIntervalSince1970)
            context.activate()
            context.activate()
            let page = try first(context.state |> filter { $0.messages.count == 2 })
            XCTAssertEqual(page.interPostInterval, 5)
            XCTAssertEqual(page.startDelay, 11)
            XCTAssertEqual(page.betweenDelay, 19)
            XCTAssertEqual(page.messages.map { $0.text }, ["Hi there", "Next"])
            let message = try XCTUnwrap(page.messages.first)
            XCTAssertEqual(message.id, pinId(peer, 0, namespace: Namespaces.Message.Local))
            XCTAssertEqual(message.timestamp, Int32.max - 1)
            XCTAssertEqual(message.stableId, 0)
            XCTAssertTrue(message.flags.contains(.Incoming))
            XCTAssertEqual((message.author as? TelegramChannel)?.title, "Sponsor")
            XCTAssertEqual((message.peers[peer] as? TelegramUser)?.firstName, "Fixture 41")
            let ad = try XCTUnwrap(message.adAttribute)
            XCTAssertEqual(ad.messageType, .recommended)
            XCTAssertEqual(ad.opaqueId, firstId)
            XCTAssertEqual(ad.url, "https://example.test/ad")
            XCTAssertEqual(ad.buttonText, "Open")
            XCTAssertEqual(ad.sponsorInfo, "Publisher")
            XCTAssertEqual(ad.additionalInfo, "Info")
            XCTAssertTrue(ad.canReport)
            XCTAssertFalse(ad.hasContentMedia)
            XCTAssertEqual(ad.minDisplayDuration, 3)
            XCTAssertEqual(ad.maxDisplayDuration, 12)
            let entities = try XCTUnwrap(message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first)
            XCTAssertEqual(entities.entities, [MessageTextEntity(range: 0..<2, type: .Bold)])
            let second = try XCTUnwrap(page.messages.last?.adAttribute)
            XCTAssertEqual(second.messageType, .sponsored)
            XCTAssertEqual(second.opaqueId, secondId)
            XCTAssertNil(second.sponsorInfo)
            XCTAssertFalse(second.canReport)
            XCTAssertNil(second.maxDisplayDuration)
            let cached = try XCTUnwrap(try adCache(account, peer))
            XCTAssertGreaterThanOrEqual(cached.timestamp, before)
            XCTAssertLessThanOrEqual(cached.timestamp, Int32(Date().timeIntervalSince1970))
            XCTAssertEqual(cached.interPostInterval, 5)
            XCTAssertEqual(cached.messages.map { $0.opaqueId }, [firstId, secondId])
            let guest = try first(account.postbox.transaction { $0.getPeer(PeerId(75)) as? TelegramUser })
            XCTAssertEqual(guest?.firstName, "Guest")
            XCTAssertNil(try first(account.postbox.transaction { $0.getMessage(message.id) }))
            let reopened = messages.adMessages(peerId: peer, activateManually: true)
            let restored = try first(reopened.state)
            XCTAssertEqual(restored.messages.map { $0.text }, ["Hi there", "Next"])
            XCTAssertEqual(restored.interPostInterval, 5)
            XCTAssertNil(restored.startDelay)
            XCTAssertNil(restored.betweenDelay)
            context.remove(opaqueId: Data([100]))
            context.remove(opaqueId: firstId)
            let remaining = try first(context.state |> filter { $0.messages.count == 1 })
            XCTAssertEqual(remaining.messages.first?.adAttribute?.opaqueId, secondId)
            XCTAssertEqual(remaining.betweenDelay, 19)
            _ = try first(context.state)
            let afterRemoval = try XCTUnwrap(try adCache(account, peer))
            XCTAssertEqual(afterRemoval.messages.map { $0.opaqueId }, [secondId])
            XCTAssertEqual(afterRemoval.timestamp, cached.timestamp)
            let expected: [Data] = [wireWords(0x3d6ce850, 0) + pinUser(41)]
            XCTAssertEqual(engine.payloads(sponsoredRPC), expected)
        }
    }

    @MainActor
    func testMessageTargetBypassesPeerCacheAndExpiredEntriesDoNotRender() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let messages = TelegramEngine(account: account).messages
            let basic = adResponse([adRecord(Data([4]), "Regular", recommended: false)])
            let targeted = adResponse([adRecord(Data([5]), "Targeted", recommended: false)], interval: 10)
            engine.enqueue(sponsoredRPC, [.value(basic), .value(targeted)])
            let regular = messages.adMessages(peerId: peer)
            _ = try first(regular.state |> filter { !$0.messages.isEmpty })
            var cached = try XCTUnwrap(try adCache(account, peer))
            let id = pinId(peer, 98)
            let specific = messages.adMessages(peerId: peer, messageId: id)
            XCTAssertEqual(specific.messageId, id)
            let page = try first(specific.state)
            XCTAssertEqual(page.interPostInterval, 10)
            XCTAssertEqual(page.messages.map { $0.text }, ["Targeted"])
            XCTAssertEqual(try adCache(account, peer)?.messages, cached.messages)
            XCTAssertEqual(try adCache(account, peer)?.interPostInterval, 5)
            cached.timestamp = Int32(Date().timeIntervalSince1970) - 301
            let expired = try XCTUnwrap(CodableEntry(cached))
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: adCacheKey(peer), entry: expired) })
            let stale = messages.adMessages(peerId: peer, activateManually: true)
            let initial = try first(stale.state)
            XCTAssertNil(initial.interPostInterval)
            XCTAssertTrue(initial.messages.isEmpty)
            XCTAssertEqual(try adCache(account, peer)?.timestamp, cached.timestamp)
            let expected: [Data] = [wireWords(0x3d6ce850, 0) + pinUser(41), wireWords(0x3d6ce850, 1) + pinUser(41) + wireWords(98)]
            XCTAssertEqual(engine.payloads(sponsoredRPC), expected)
        }
    }

    @MainActor
    func testEmptyFailedAndMissingSponsoredPeersLeaveCacheEmpty() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42], in: account)
            let messages = TelegramEngine(account: account).messages
            engine.enqueue(sponsoredRPC, [.value(wireWords(0x1839490f)), .error("CHANNEL_PRIVATE")])
            let peers = [PeerId(41), PeerId(42), PeerId(999)]
            let contexts = peers.map { messages.adMessages(peerId: $0, activateManually: true) }
            for (index, context) in contexts.enumerated() {
                XCTAssertTrue(try first(context.state).messages.isEmpty)
                context.activate()
                if index < 2 {
                    XCTAssertEqual(waitForRequests(engine, sponsoredRPC, count: index + 1).count, index + 1)
                }
                context.remove(opaqueId: Data([8]))
                XCTAssertTrue(try first(context.state).messages.isEmpty)
                XCTAssertNil(try adCache(account, peers[index]))
            }
            let expected: [Data] = [41, 42].map { wireWords(0x3d6ce850, 0) + pinUser($0) }
            XCTAssertEqual(engine.payloads(sponsoredRPC), expected)
        }
    }

    @MainActor
    func testAdClickFlagsAndBinaryIdsThroughEngineAndHistoryContext() throws {
        try withAccount { account, engine in
            let messages = TelegramEngine(account: account).messages
            let context = messages.adMessages(peerId: PeerId(41), activateManually: true)
            let view = "messages.viewSponsoredMessage"
            let click = "messages.clickSponsoredMessage"
            let opaque = Data([0, 1, 2, 255, 4])
            let yes = wireWords(0x997275b5)
            engine.enqueue(view, [.value(yes), .error("AD_EXPIRED")])
            engine.enqueue(click, [.value(yes), .error("AD_EXPIRED"), .value(yes), .value(yes)])
            messages.markAdAsSeen(opaqueId: opaque)
            context.markAsSeen(opaqueId: opaque)
            messages.markAdAction(opaqueId: opaque, media: false, fullscreen: false)
            messages.markAdAction(opaqueId: opaque, media: true, fullscreen: false)
            context.markAction(opaqueId: opaque, media: false, fullscreen: true)
            context.markAction(opaqueId: opaque, media: true, fullscreen: true)
            let bytes = Data([5, 0, 1, 2, 255, 4, 0, 0])
            let seenRequests: [Data] = Array(repeating: wireWords(0x269e3643) + bytes, count: 2)
            let clicks: [Data] = [UInt32(0), 1, 2, 3].map { wireWords(0x8235057e, $0) + bytes }
            XCTAssertEqual(waitForRequests(engine, view, count: 2), seenRequests)
            XCTAssertEqual(waitForRequests(engine, click, count: 4), clicks)
            XCTAssertTrue(engine.payloads(sponsoredRPC).isEmpty)
        }
    }

    private func channel(_ raw: Int64, allowed: Bool = true, mono: Bool = false) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(raw)),
            accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: mono ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: mono ? [.isMonoforum] : [],
            restrictionInfo: nil, adminRights: allowed ? TelegramChatAdminRights(rights: [.canPinMessages]) : nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(_ raw: Int64, role: TelegramGroupRole, banned: Bool) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(raw)), title: "Group", photo: [],
            participantCount: 5, role: role, membership: .Member, flags: [],
            defaultBannedRights: TelegramChatBannedRights(flags: banned ? [.banPinMessages] : [], untilDate: Int32.max),
            migrationReference: nil, creationDate: 10, version: 1)
    }

    private func pinRow(_ id: MessageId, thread: Int64? = nil, pinned: Bool = true) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread,
            timestamp: 100 + id.id, flags: [.Incoming], tags: pinned ? [.file, .pinned] : [.file], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: id.peerId, text: "Body", attributes: [ViewCountMessageAttribute(count: 19)], media: [])
    }

    private func seed(_ account: Account, peers: [Peer], rows: [StoreMessage] = []) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, new in new })
            _ = transaction.addMessages(rows, location: .UpperHistoryBlock)
        })
    }

    private func stored(_ account: Account, _ id: MessageId) throws -> Message {
        let row = try XCTUnwrap(try first(account.postbox.transaction { $0.getMessage(id) }))
        XCTAssertEqual(row.text, "Body")
        XCTAssertEqual(row.timestamp, 100 + id.id)
        XCTAssertTrue(row.tags.contains(.file))
        XCTAssertEqual(row.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }, [19])
        return row
    }

    private func assertRejected<T>(_ signal: Signal<T, UpdatePinnedMessageError>) throws {
        let error = Atomic<UpdatePinnedMessageError?>(value: nil)
        XCTAssertFalse(try terminal(signal |> mapError { reason -> UpdatePinnedMessageError in
            _ = error.swap(reason)
            return reason
        }))
        XCTAssertEqual(error.with { $0 }, .generic)
    }

    @MainActor
    func testChannelPinFallbackUpdatesOnlyPinnedTagAndSkipsRepeatedWrite() throws {
        try withAccount { account, engine in
            let peer = channel(63)
            let id = pinId(peer.id, 17)
            try seed(account, peers: [peer], rows: [pinRow(id, thread: 5, pinned: false)])
            let messages = TelegramEngine(account: account).messages
            let update = PinnedMessageUpdate.pin(id: id, silent: true, forThisPeerOnlyIfPossible: true)
            let combined = wireWords(0x725b04c3) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(200, 0, 0)
            engine.enqueue(updatePinRPC, [.value(pinUpdates), .value(pinUpdates), .error("MESSAGE_ID_INVALID"), .value(combined), .value(pinUpdates)])
            XCTAssertTrue(try terminal(messages.requestUpdatePinnedMessage(peerId: peer.id, update: update)))
            let pinned = try stored(account, id)
            XCTAssertEqual(pinned.tags, [.file, .pinned])
            XCTAssertEqual(pinned.threadId, 5)
            XCTAssertTrue(try terminal(messages.requestUpdatePinnedMessage(peerId: peer.id, update: update)))
            XCTAssertEqual(try stored(account, id).stableVersion, pinned.stableVersion)
            try assertRejected(messages.requestUpdatePinnedMessage(peerId: peer.id, update: .clear(id: id)))
            XCTAssertEqual(try stored(account, id).tags, [.file, .pinned])
            XCTAssertTrue(try terminal(messages.requestUpdatePinnedMessage(peerId: peer.id, update: .clear(id: id))))
            XCTAssertEqual(try stored(account, id).tags, [.file, .pinned])
            XCTAssertTrue(try terminal(messages.requestUpdatePinnedMessage(peerId: peer.id, update: .clear(id: id))))
            XCTAssertEqual(try stored(account, id).tags, [.file])
            let expected: [Data] = [UInt32(5), 5, 2, 2, 2].map { wireWords(0xd2aaf7ec, $0) + pinChannel(63) + wireWords(17) }
            XCTAssertEqual(engine.payloads(updatePinRPC), expected)
        }
    }

    @MainActor
    func testDeniedPeerKindsFailBeforeEitherRequest() throws {
        try withAccount { account, engine in
            let user = fixtureUser(41)
            let restricted = group(13, role: .member, banned: true)
            let readOnly = channel(63, allowed: false)
            try seed(account, peers: [user, restricted, readOnly])
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [user.id]) { _, _ in CachedUserData().withUpdatedCanPinMessages(false) }
            })
            let messages = TelegramEngine(account: account).messages
            for peer in [user.id, restricted.id, readOnly.id, PeerId(999)] {
                let update = PinnedMessageUpdate.pin(id: pinId(peer, 7), silent: false, forThisPeerOnlyIfPossible: false)
                try assertRejected(messages.requestUpdatePinnedMessage(peerId: peer, update: update))
                try assertRejected(messages.requestUnpinAllMessages(peerId: peer, threadId: nil))
            }
            XCTAssertTrue(engine.payloads(updatePinRPC).isEmpty)
            XCTAssertTrue(engine.payloads(unpinRPC).isEmpty)
        }
    }

    @MainActor
    func testGroupRoleOverridesAndUserPermissionDoNotSynthesizeChannelPinTags() throws {
        try withAccount { account, engine in
            let user = fixtureUser(41)
            let creator = group(12, role: .creator(rank: nil), banned: true)
            let admin = group(13, role: .admin(TelegramChatAdminRights(rights: [.canPinMessages]), rank: nil), banned: true)
            let member = group(14, role: .member, banned: false)
            let peers: [Peer] = [user, creator, admin, member]
            try seed(account, peers: peers, rows: peers.map { pinRow(pinId($0.id, 7), pinned: false) })
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [user.id]) { _, _ in CachedUserData().withUpdatedCanPinMessages(true) }
            })
            engine.enqueue(updatePinRPC, Array(repeating: .value(pinUpdates), count: 4))
            engine.enqueue(unpinRPC, Array(repeating: .value(pinsDone), count: 4))
            let messages = TelegramEngine(account: account).messages
            let flags: [UInt32] = [4, 1, 0, 5]
            for (index, peer) in peers.enumerated() {
                let id = pinId(peer.id, 7)
                let update = PinnedMessageUpdate.pin(id: id, silent: index == 1 || index == 3, forThisPeerOnlyIfPossible: index == 0 || index == 3)
                XCTAssertTrue(try terminal(messages.requestUpdatePinnedMessage(peerId: peer.id, update: update)))
                XCTAssertEqual(try stored(account, id).tags, [.file])
                XCTAssertTrue(try terminal(messages.requestUnpinAllMessages(peerId: peer.id, threadId: nil)))
            }
            let groups: [Int64] = [12, 13, 14]
            let inputs: [Data] = [pinUser(41)] + groups.map { wireWords(0x35a95cb9) + wireLong($0) }
            let pins: [Data] = inputs.enumerated().map { index, input in wireWords(0xd2aaf7ec, flags[index]) + input + wireWords(7) }
            let clears: [Data] = inputs.map { wireWords(0x062dd747, 0) + $0 }
            XCTAssertEqual(engine.payloads(updatePinRPC), pins)
            XCTAssertEqual(engine.payloads(unpinRPC), clears)
        }
    }

    @MainActor
    func testUnpinAllRepeatsUntilZeroOffsetAndClearsOnlyPeerCloudIndexAfterSuccess() throws {
        try withAccount { account, engine in
            let peer = channel(63)
            let firstId = pinId(peer.id, 7)
            let otherThread = pinId(peer.id, 8)
            let otherPeer = pinId(PeerId(41), 9)
            let scheduled = pinId(peer.id, 10, namespace: Namespaces.Message.ScheduledCloud)
            try seed(account, peers: [peer, fixtureUser(41)], rows: [
                pinRow(firstId, thread: 30), pinRow(otherThread, thread: 31), pinRow(otherPeer), pinRow(scheduled)
            ])
            let more = wireWords(0xb45c69d1, 19, 1, 6)
            engine.enqueue(unpinRPC, [.value(more), .error("CHAT_ADMIN_REQUIRED"), .value(more), .value(more), .value(pinsDone)])
            let messages = TelegramEngine(account: account).messages
            try assertRejected(messages.requestUnpinAllMessages(peerId: peer.id, threadId: 30))
            for id in [firstId, otherThread, otherPeer, scheduled] {
                XCTAssertEqual(try stored(account, id).tags, [.file, .pinned])
            }
            XCTAssertTrue(try terminal(messages.requestUnpinAllMessages(peerId: peer.id, threadId: 30)))
            XCTAssertEqual(try stored(account, firstId).tags, [.file])
            XCTAssertEqual(try stored(account, otherThread).tags, [.file])
            XCTAssertEqual(try stored(account, otherThread).threadId, 31)
            XCTAssertEqual(try stored(account, otherPeer).tags, [.file, .pinned])
            XCTAssertEqual(try stored(account, scheduled).tags, [.file, .pinned])
            let indices = try first(account.postbox.transaction { $0.getMessageIndicesWithTag(peerId: peer.id, threadId: nil, namespace: Namespaces.Message.Cloud, tag: .pinned) })
            XCTAssertTrue(indices.isEmpty)
            let request = wireWords(0x062dd747, 1) + pinChannel(63) + wireWords(30)
            let expected: [Data] = Array(repeating: request, count: 5)
            XCTAssertEqual(engine.payloads(unpinRPC), expected)
        }
    }

    @MainActor
    func testMonoforumUsesSavedPeerAndOrdinaryThreadsClampToInt32() throws {
        try withAccount { account, engine in
            let mono = channel(64, mono: true)
            let ordinary = channel(65)
            try seed(account, peers: [mono, ordinary, fixtureUser(41)])
            let messages = TelegramEngine(account: account).messages
            engine.enqueue(unpinRPC, Array(repeating: .value(pinsDone), count: 4))
            XCTAssertTrue(try terminal(messages.requestUnpinAllMessages(peerId: mono.id, threadId: 41)))
            XCTAssertTrue(try terminal(messages.requestUnpinAllMessages(peerId: mono.id, threadId: 999)))
            XCTAssertTrue(try terminal(messages.requestUnpinAllMessages(peerId: ordinary.id, threadId: Int64.max)))
            XCTAssertTrue(try terminal(messages.requestUnpinAllMessages(peerId: ordinary.id, threadId: Int64.min)))
            let expected: [Data] = [
                wireWords(0x062dd747, 2) + pinChannel(64) + pinUser(41),
                wireWords(0x062dd747, 0) + pinChannel(64),
                wireWords(0x062dd747, 1) + pinChannel(65) + wireWords(0x7fffffff),
                wireWords(0x062dd747, 1) + pinChannel(65) + wireWords(0x80000000)
            ]
            XCTAssertEqual(engine.payloads(unpinRPC), expected)
        }
    }
}

#if RUST_REFERENCE
extension AdAndPinNetworkContracts {
    func observePins(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
        let number = input["peer"] as! Int64
        let allowed = input["allowed"] as! Bool
        let peer: Peer
        switch input["kind"] as! String {
        case "user", "absent": peer = host.fixtureUser(number)
        case "channel": peer = channel(number, allowed: allowed)
        case "group": peer = group(number, role: .member, banned: !allowed)
        case "admin": peer = group(number, role: .admin(TelegramChatAdminRights(rights: [.canPinMessages]), rank: nil), banned: !allowed)
        case "creator": peer = group(number, role: .creator(rank: nil), banned: !allowed)
        default: throw CocoaError(.featureUnsupported)
        }
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let initialPts = input["initialPts"] as? Int32
            let rows = input["rows"] as! [[String: Any]]
            let ids = rows.map { pinId(peer.id, $0["id"] as! Int32, namespace: $0["scheduled"] as? Bool == true ? Namespaces.Message.ScheduledCloud : Namespaces.Message.Cloud) }
            let messages = zip(ids, rows).map { pinRow($0, thread: $1["thread"] as? Int64, pinned: $1["pinned"] as! Bool) }
            if input["kind"] as? String != "absent" {
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [peer], update: { _, new in new })
                    if peer is TelegramUser {
                        tx.updatePeerCachedData(peerIds: [peer.id]) { _, _ in CachedUserData().withUpdatedCanPinMessages(allowed) }
                    }
                    _ = tx.addMessages(messages, location: .UpperHistoryBlock)
                    if let initialPts {
                        tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                            state: AuthorizedAccountState.State(pts: initialPts, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
                    }
                })
            }
            for (method, replies) in input["replies"] as! [String: [Any]] {
                engine.enqueue(method, replies.map { value in
                    if let error = value as? String { return .error(error) }
                    return .value(Data(value as! [UInt8]))
                })
            }
            let telegram = TelegramEngine(account: account)
            let api = telegram.messages
            let view = Atomic<[[Any]]>(value: [])
            let subscription = MetaDisposable()
            defer { subscription.dispose() }
            if initialPts != nil {
                account.stateManager.reset()
                subscription.set(telegram.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(ids))).start(next: { rows in
                    let snapshot = ids.map { id -> Any in
                        guard let row = rows[id] else { return NSNull() }
                        return [row.tags.contains(.pinned), row.tags.contains(.file), row.threadId as Any, row.text, row.timestamp, row.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }] as [Any]
                    }
                    _ = view.modify { $0 + [snapshot] }
                }))
            }
            var trace: [Any] = []
            for action in input["actions"] as! [[String: Any]] {
                let completed: Bool
                switch action["op"] as! String {
                case "all":
                    completed = try host.terminal(api.requestUnpinAllMessages(peerId: peer.id, threadId: action["thread"] as? Int64))
                case "pin":
                    let update = PinnedMessageUpdate.pin(id: pinId(peer.id, action["id"] as! Int32), silent: action["silent"] as! Bool, forThisPeerOnlyIfPossible: action["local"] as! Bool)
                    completed = try host.terminal(api.requestUpdatePinnedMessage(peerId: peer.id, update: update))
                case "clear":
                    completed = try host.terminal(api.requestUpdatePinnedMessage(peerId: peer.id, update: .clear(id: pinId(peer.id, action["id"] as! Int32))))
                default: throw CocoaError(.featureUnsupported)
                }
                if initialPts != nil {
                    _ = try host.first(account.stateManager.pollStateUpdateCompletion())
                }
                let state = try host.first(account.postbox.transaction { tx -> [Any] in
                    ids.map { id -> Any in
                        guard let row = tx.getMessage(id) else { return NSNull() }
                        return [row.tags.contains(.pinned), row.tags.contains(.file), row.threadId as Any, row.text, row.timestamp, row.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }] as [Any]
                    }
                })
                trace.append([completed, state] as [Any])
            }
            result["trace"] = trace
            result["update"] = engine.payloads(updatePinRPC).map { Array($0) }
            result["all"] = engine.payloads(unpinRPC).map { Array($0) }
            if initialPts != nil {
                result["view"] = view.with { $0 }
            }
        }
        return result
    }
}
#endif

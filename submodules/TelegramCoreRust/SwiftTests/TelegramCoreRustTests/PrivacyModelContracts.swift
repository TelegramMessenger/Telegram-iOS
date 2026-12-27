import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func privacyWords(_ words: UInt32...) -> Data {
    Data(words.flatMap { word in
        [UInt8(truncatingIfNeeded: word), UInt8(truncatingIfNeeded: word >> 8), UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 24)]
    })
}

private func privacyLong(_ value: Int64) -> Data {
    let bits = UInt64(bitPattern: value)
    return privacyWords(UInt32(truncatingIfNeeded: bits), UInt32(truncatingIfNeeded: bits >> 32))
}

private func privacyVector(_ records: [Data]) -> Data {
    records.reduce(privacyWords(0x1cb5c415, UInt32(records.count)), +)
}

private func globalPrivacyWire(flags: UInt32, paid: Int64? = nil, gifts: UInt32? = nil) -> Data {
    privacyWords(0xfe41b34f, flags) + (paid.map(privacyLong) ?? Data()) + (gifts.map { privacyWords(0x71f276c4, $0) } ?? Data())
}

private func privacyRulesWire(_ rules: [Data] = [], chats: [Data] = [], users: [Data] = []) -> Data {
    privacyWords(0x50a04e45) + privacyVector(rules) + privacyVector(chats) + privacyVector(users)
}

private func blockedPage(_ peers: [Int64], total: Int32? = nil) -> Data {
    let header = total.map { privacyWords(0xe1664194, UInt32(bitPattern: $0)) } ?? privacyWords(0x0ade1591)
    let entries = peers.map { privacyWords(0xe8fd8014, 0x59511722) + privacyLong($0) + privacyWords(7200) }
    return header + privacyVector(entries) + privacyVector([]) + privacyVector([])
}

private func inputPrivacyPeer(_ id: Int64) -> Data {
    privacyWords(0xdde8a54c) + privacyLong(id) + privacyLong(id + 1000)
}

private final class PrivacyScriptedEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    enum Reply {
        case value(Data)
        case error(String)
    }

    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let queue = DispatchQueue(label: "PrivacyModelContracts.engine")
    private let lock = NSLock()
    private var scripts: [String: [Reply]] = [:]
    private var routes: [String: (Data) -> Reply] = [:]
    private var requests: [String: [Data]] = [:]
    private var pending: [UUID: NetworkEngineRequest] = [:]

    func enqueue(_ method: String, _ replies: [Reply]) {
        lock.lock()
        scripts[method, default: []].append(contentsOf: replies)
        lock.unlock()
    }

    func route(_ method: String, _ route: @escaping (Data) -> Reply) {
        lock.lock()
        routes[method] = route
        lock.unlock()
    }

    func payloads(_ method: String) -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        return requests[method] ?? []
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard let method = request.shortMetadata.functionName else { return EmptyDisposable }
        let id = UUID()
        lock.lock()
        requests[method, default: []].append(request.payload)
        let scripted = scripts[method]?.isEmpty == false ? scripts[method]?.removeFirst() : nil
        let route = routes[method]
        guard let reply = scripted ?? route?(request.payload) else {
            lock.unlock()
            return EmptyDisposable
        }
        pending[id] = request
        lock.unlock()
        queue.async { [weak self] in self?.deliver(id, reply: reply) }
        return ActionDisposable { [weak self] in self?.discard(id) }
    }

    private func discard(_ id: UUID) {
        lock.lock()
        pending.removeValue(forKey: id)
        lock.unlock()
    }

    private func deliver(_ id: UUID, reply: Reply) {
        lock.lock()
        let request = pending.removeValue(forKey: id)
        lock.unlock()
        guard let request else { return }
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        switch reply {
        case let .value(data):
            guard let parsed = request.parse(data) else {
                XCTFail("Fixture could not be parsed by \(request.shortMetadata.description)")
                request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "FIXTURE_PARSE_ERROR"), info: info)))
                return
            }
            request.completed(.success(.init(result: parsed, info: info)))
        case let .error(text):
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: text), info: info)))
        }
    }
}

final class PrivacyModelContracts: XCTestCase {

    func testGlobalPrivacyFetchChoosesPaidPremiumAndEveryoneAndKeepsStoreOnError() throws {
        try withAccount { account, engine in
            engine.enqueue("account.getGlobalPrivacySettings", [
                .value(globalPrivacyWire(flags: 0xff, paid: 25, gifts: 31)),
                .value(globalPrivacyWire(flags: 0x30, paid: 0)),
                .value(globalPrivacyWire(flags: 0x20, paid: -1)),
                .error("FROZEN_METHOD_INVALID")
            ])
            let expected: [GlobalPrivacySettings] = [
                GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: true, keepArchivedFolders: true, hideReadTime: true, nonContactChatsPrivacy: .paidMessages(StarsAmount(value: 25, nanos: 0)), disallowedGifts: [.unlimited, .limited, .unique, .premium, .channel], displayGiftButton: true),
                GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: false, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: false, nonContactChatsPrivacy: .requirePremium, disallowedGifts: [], displayGiftButton: false),
                GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: false, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: false, nonContactChatsPrivacy: .everybody, disallowedGifts: [], displayGiftButton: false)
            ]
            for settings in expected {
                XCTAssertTrue(try terminal(_internal_updateGlobalPrivacySettings(account: account)))
                XCTAssertEqual(try first(account.postbox.transaction { fetchGlobalPrivacySettings(transaction: $0) }), settings)
            }
            XCTAssertTrue(try terminal(_internal_updateGlobalPrivacySettings(account: account)))
            XCTAssertEqual(try first(account.postbox.transaction { fetchGlobalPrivacySettings(transaction: $0) }), expected[2])
            XCTAssertEqual(engine.payloads("account.getGlobalPrivacySettings"), Array(repeating: privacyWords(0xeb2b4cf6), count: 4))
        }
    }

    func testGlobalPrivacySettersPreserveUnrelatedPreferencesAndEncodeWireFlags() throws {
        try withAccount { account, engine in
            engine.route("account.setGlobalPrivacySettings") { _ in .value(globalPrivacyWire(flags: 0)) }
            let paid = GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: true, keepArchivedFolders: true, hideReadTime: true, nonContactChatsPrivacy: .paidMessages(StarsAmount(value: 9007199254740993, nanos: 0)), disallowedGifts: [.unlimited, .limited, .unique, .premium, .channel], displayGiftButton: true)
            XCTAssertTrue(try terminal(_internal_updateGlobalPrivacySettings(account: account, settings: paid)))
            XCTAssertTrue(try terminal(_internal_updateAccountAutoArchiveChats(account: account, value: false)))
            XCTAssertTrue(try terminal(_internal_updateAccountKeepArchivedFolders(account: account, value: false)))
            XCTAssertTrue(try terminal(_internal_updateAccountKeepArchivedUnmuted(account: account, value: false)))
            XCTAssertTrue(try terminal(_internal_updateNonContactChatsPrivacy(account: account, value: .requirePremium)))
            XCTAssertTrue(try terminal(_internal_updateNonContactChatsPrivacy(account: account, value: .everybody)))

            let method = privacyWords(0x1edaaac2)
            XCTAssertEqual(engine.payloads("account.setGlobalPrivacySettings"), [
                method + globalPrivacyWire(flags: 0xef, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xee, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xea, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xe8, paid: 9007199254740993, gifts: 31),
                method + globalPrivacyWire(flags: 0xd8, gifts: 31),
                method + globalPrivacyWire(flags: 0xe8, paid: 0, gifts: 31)
            ])
            let stored = try first(account.postbox.transaction { fetchGlobalPrivacySettings(transaction: $0) })
            XCTAssertEqual(stored, GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: false, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: true, nonContactChatsPrivacy: .everybody, disallowedGifts: [.unlimited, .limited, .unique, .premium, .channel], displayGiftButton: true))
        }
    }

    func testPrivacySnapshotCombinesRulesPeersAndBothTimeouts() throws {
        try withAccount { account, engine in
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(42))
            let customRules: [Data: Data] = [
                privacyWords(0xdadbc950, 0x4f96cb18): privacyRulesWire([privacyWords(0xb8905fb2) + privacyVector([privacyLong(41)]), privacyWords(0x8b73e763)], users: [privacyWords(0xd3bc4b7a) + privacyLong(41)]),
                privacyWords(0xdadbc950, 0xbdfb0426): privacyRulesWire([privacyWords(0x6b134e8e) + privacyVector([privacyLong(42)]), privacyWords(0xfffe1bac)], chats: [privacyWords(0x29562865) + privacyLong(42)]),
                privacyWords(0xdadbc950, 0xd1219bdd): privacyRulesWire([privacyWords(0xfffe1bac), privacyWords(0x65427b82)])
            ]
            engine.route("account.getPrivacy") { .value(customRules[$0] ?? privacyRulesWire([privacyWords(0x65427b82)])) }
            engine.route("account.getAccountTTL") { _ in .value(privacyWords(0xb8d0afdf, 30)) }
            engine.enqueue("account.getGlobalPrivacySettings", [
                .value(globalPrivacyWire(flags: 0xff, paid: 9, gifts: 17)),
                .value(globalPrivacyWire(flags: 0x10)),
                .value(globalPrivacyWire(flags: 0))
            ])
            engine.enqueue("messages.getDefaultHistoryTTL", [.value(privacyWords(0x43b46b20, 0)), .value(privacyWords(0x43b46b20, 3600)), .value(privacyWords(0x43b46b20, 86400))])

            let settings = try first(_internal_requestAccountPrivacySettings(account: account))
            XCTAssertEqual(settings.accountRemovalTimeout, 2_592_000)
            XCTAssertNil(settings.messageAutoremoveTimeout)
            XCTAssertTrue(settings.phoneDiscoveryEnabled)
            guard case let .disableEveryone(presenceGrants, _, _, _) = settings.presence,
                  case let .enableContacts(inviteGrants, _, _, _) = settings.groupInvitations else {
                return XCTFail("Privacy rules were mapped to unexpected audiences")
            }
            XCTAssertEqual(Set(presenceGrants.keys), [PeerId(41)])
            XCTAssertEqual(Set(inviteGrants.keys), [groupId])
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(41))?.id }), PeerId(41))
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(groupId)?.id }), groupId)
            for audience in [settings.voiceCalls, settings.voiceCallsP2P, settings.profilePhoto, settings.forwards, settings.phoneNumber, settings.voiceMessages, settings.bio, settings.birthday, settings.giftsAutoSave, settings.noPaidMessages, settings.savedMusic] {
                XCTAssertEqual(audience, .enableEveryone(disableFor: [:]))
            }
            XCTAssertEqual(settings.globalSettings, GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: true, keepArchivedFolders: true, hideReadTime: true, nonContactChatsPrivacy: .paidMessages(StarsAmount(value: 9, nanos: 0)), disallowedGifts: [.unlimited, .channel], displayGiftButton: true))

            engine.route("account.getPrivacy") { _ in .value(privacyRulesWire([privacyWords(0xfffe1bac)])) }
            let premium = try first(_internal_requestAccountPrivacySettings(account: account))
            XCTAssertFalse(premium.phoneDiscoveryEnabled)
            XCTAssertEqual(premium.messageAutoremoveTimeout, 3600)
            XCTAssertEqual(premium.globalSettings.nonContactChatsPrivacy, .requirePremium)
            let everybody = try first(_internal_requestAccountPrivacySettings(account: account))
            XCTAssertEqual(everybody.messageAutoremoveTimeout, 86400)
            XCTAssertEqual(everybody.globalSettings.nonContactChatsPrivacy, .everybody)
            let stored = try first(account.postbox.transaction { transaction in
                (fetchGlobalPrivacySettings(transaction: transaction), transaction.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self)?.messageAutoremoveTimeout)
            })
            XCTAssertEqual(stored.0, everybody.globalSettings)
            XCTAssertEqual(stored.1, 86400)
            XCTAssertEqual(engine.payloads("account.getPrivacy").count, 42)

            engine.route("account.getAccountTTL") { _ in .error("REJECTED") }
            let emissions = Atomic<Int>(value: 0)
            XCTAssertTrue(try terminal(_internal_requestAccountPrivacySettings(account: account) |> beforeNext { _ in
                _ = emissions.modify { $0 + 1 }
            }))
            XCTAssertEqual(emissions.with { $0 }, 0)
        }
    }

    func testTimeoutAndPhoneDiscoveryRequestsEncodeExactValues() throws {
        try withAccount { account, engine in
            engine.enqueue("account.setAccountTTL", [.value(privacyWords(0x997275b5))])
            engine.enqueue("messages.setDefaultHistoryTTL", [.value(privacyWords(0x997275b5)), .error("REJECTED")])
            engine.route("account.setPrivacy") { _ in .value(privacyRulesWire()) }
            XCTAssertTrue(try terminal(_internal_updateAccountRemovalTimeout(account: account, timeout: 172_899)))
            XCTAssertTrue(try terminal(_internal_updateMessageRemovalTimeout(account: account, timeout: 7200)))
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self)?.messageAutoremoveTimeout }), 7200)
            XCTAssertTrue(try terminal(_internal_updateMessageRemovalTimeout(account: account, timeout: nil)))
            XCTAssertNil(try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self)?.messageAutoremoveTimeout }))
            XCTAssertTrue(try terminal(_internal_updatePhoneNumberDiscovery(account: account, value: true)))
            XCTAssertTrue(try terminal(_internal_updatePhoneNumberDiscovery(account: account, value: false)))
            XCTAssertEqual(engine.payloads("account.setAccountTTL"), [privacyWords(0x2442485e, 0xb8d0afdf, 2)])
            XCTAssertEqual(engine.payloads("messages.setDefaultHistoryTTL"), [privacyWords(0x9eb51445, 7200), privacyWords(0x9eb51445, 0)])
            XCTAssertEqual(engine.payloads("account.setPrivacy"), [
                privacyWords(0xc9f81ce8, 0xd1219bdd) + privacyVector([privacyWords(0x184b35ce)]),
                privacyWords(0xc9f81ce8, 0xd1219bdd) + privacyVector([privacyWords(0x0d09e07b)])
            ])
        }
    }

    func testSelectivePrivacyWritesEveryKeyAndOrdersExceptionsBeforeAudienceRules() throws {
        try withAccount { account, engine in
            engine.route("account.setPrivacy") { _ in .value(privacyRulesWire()) }
            let keys: [(UpdateSelectiveAccountPrivacySettingsType, UInt32)] = [
                (.presence, 0x4f96cb18), (.groupInvitations, 0xbdfb0426), (.voiceCalls, 0xfabadc5f),
                (.voiceCallsP2P, 0xdb9e70d2), (.profilePhoto, 0x5719bacc), (.forwards, 0xa4dd4c08),
                (.phoneNumber, 0x0352dafa), (.voiceMessages, 0xaee69d68), (.bio, 0x3823cc40),
                (.birthday, 0xd65a11cc), (.giftsAutoSave, 0xe1732341), (.noPaidMessages, 0xbdc597b4),
                (.savedMusic, 0x4dbe9226)
            ]
            for (type, _) in keys {
                XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: type, settings: .enableEveryone(disableFor: [:]))))
            }

            let firstUser = privacyFixtureUser(11)
            let secondUser = privacyFixtureUser(12)
            let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(31)), title: "Fixture", photo: [], participantCount: 6, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [firstUser, secondUser, group], update: { _, updated in updated })
            })
            let grants: [PeerId: SelectivePrivacyPeer] = [firstUser.id: SelectivePrivacyPeer(peer: firstUser, participantCount: nil), group.id: SelectivePrivacyPeer(peer: group, participantCount: 6)]
            let denials: [PeerId: SelectivePrivacyPeer] = [secondUser.id: SelectivePrivacyPeer(peer: secondUser, participantCount: nil), group.id: SelectivePrivacyPeer(peer: group, participantCount: 6)]
            XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: .presence, settings: .disableEveryone(enableFor: grants, enableForCloseFriends: true, enableForPremium: true, enableForBots: true))))
            XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: .presence, settings: .enableContacts(enableFor: grants, disableFor: denials, enableForPremium: true, enableForBots: true))))
            XCTAssertTrue(try terminal(_internal_updateSelectiveAccountPrivacySettings(account: account, type: .presence, settings: .enableEveryone(disableFor: denials))))

            let allowUser = privacyWords(0x131cc67f) + privacyVector([privacyWords(0xf21158c6) + privacyLong(11) + privacyLong(1011)])
            let denyUser = privacyWords(0x90110467) + privacyVector([privacyWords(0xf21158c6) + privacyLong(12) + privacyLong(1012)])
            let allowGroup = privacyWords(0x840649cf) + privacyVector([privacyLong(31)])
            let denyGroup = privacyWords(0xe94f0f86) + privacyVector([privacyLong(31)])
            let presence = privacyWords(0xc9f81ce8, 0x4f96cb18)
            XCTAssertEqual(engine.payloads("account.setPrivacy"), keys.map { privacyWords(0xc9f81ce8, $0.1) + privacyVector([privacyWords(0x184b35ce)]) } + [
                presence + privacyVector([allowUser, allowGroup, privacyWords(0xd66b66c9), privacyWords(0x2f453e49), privacyWords(0x77cdc9f1), privacyWords(0x5a4fcce5)]),
                presence + privacyVector([allowUser, allowGroup, denyUser, denyGroup, privacyWords(0x0d09e07b), privacyWords(0x77cdc9f1), privacyWords(0x5a4fcce5)]),
                presence + privacyVector([denyUser, denyGroup, privacyWords(0x184b35ce)])
            ])
        }
    }

    @MainActor
    func testBlockedPaginationAdvancesByRawRowsAndDeduplicatesRenderedPeers() throws {
        try withAccount { account, engine in
            try seedPrivacyUsers([11, 12, 13], in: account)
            engine.enqueue("contacts.getBlocked", [.value(blockedPage([11, 404, 11, 12], total: 5)), .value(blockedPage([12, 13]))])
            let context = BlockedPeersContext(account: account, subject: .blocked)
            let initial = try blockedState(context, peers: [11, 12])
            XCTAssertEqual(initial.totalCount, 5)
            XCTAssertTrue(initial.canLoadMore)

            context.loadMore()
            let final = try blockedState(context, peers: [11, 12, 13])
            XCTAssertEqual(final.totalCount, 6)
            XCTAssertFalse(final.canLoadMore)
            context.loadMore()
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), [privacyWords(0x9a868f80, 0, 0, 200), privacyWords(0x9a868f80, 0, 4, 100)])
        }
    }

    @MainActor
    func testStoryBlockReplacementAddAndRemovePreserveIndependentUserBlockState() throws {
        try withAccount { account, engine in
            try seedPrivacyUsers([11, 12, 13], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [PeerId(11), PeerId(12)]) { peerId, _ in
                    let data = CachedUserData().withUpdatedIsBlocked(true)
                    return peerId == PeerId(11) ? data.withUpdatedFlags([.isBlockedFromStories]) : data
                }
            })
            engine.enqueue("contacts.getBlocked", [[11], [12], [13, 12], [13]].map { .value(blockedPage($0)) })
            engine.enqueue("contacts.setBlocked", [.value(privacyWords(0x997275b5))])
            engine.enqueue("contacts.block", [.value(privacyWords(0x997275b5)), .value(privacyWords(0xbc799737))])
            engine.enqueue("contacts.unblock", [.value(privacyWords(0x997275b5))])
            let context = BlockedPeersContext(account: account, subject: .stories)
            _ = try blockedState(context, peers: [11])

            XCTAssertTrue(try terminal(context.updatePeerIds([PeerId(12), PeerId(12)])))
            XCTAssertEqual(try blockedState(context, peers: [12]).totalCount, 1)
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(13))))
            XCTAssertEqual(try blockedState(context, peers: [13, 12]).totalCount, 2)
            XCTAssertTrue(try terminal(context.remove(peerId: PeerId(12))))
            XCTAssertEqual(try blockedState(context, peers: [13]).totalCount, 1)

            XCTAssertFalse(try terminal(context.add(peerId: PeerId(11))))
            XCTAssertFalse(try terminal(context.add(peerId: PeerId(404))))
            XCTAssertFalse(try terminal(context.remove(peerId: PeerId(404))))
            XCTAssertFalse(try terminal(context.updatePeerIds([PeerId(13), PeerId(404)])))

            let cache = try first(account.postbox.transaction { transaction in
                [11, 12, 13].map { transaction.getPeerCachedData(peerId: PeerId($0)) as? CachedUserData }
            })
            XCTAssertEqual(cache.map { $0?.isBlocked }, [true, true, false])
            XCTAssertEqual(cache.map { $0?.flags.contains(.isBlockedFromStories) }, [false, false, true])
            XCTAssertEqual(engine.payloads("contacts.setBlocked"), [privacyWords(0x94c65c76, 1) + privacyVector([inputPrivacyPeer(12)]) + privacyWords(1)])
            XCTAssertEqual(engine.payloads("contacts.block"), [privacyWords(0x74cf44fe, 1) + inputPrivacyPeer(13), privacyWords(0x74cf44fe, 1) + inputPrivacyPeer(11)])
            XCTAssertEqual(engine.payloads("contacts.unblock"), [privacyWords(0xb550d328, 1) + inputPrivacyPeer(12)])
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), Array(repeating: privacyWords(0x9a868f80, 1, 0, 200), count: 4))
        }
    }

    @MainActor
    func testRegularBlockMutationsKeepStoryFlagsAndFrozenPageStopsPagination() throws {
        try withAccount { account, engine in
            try seedPrivacyUsers([21, 22], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [PeerId(21), PeerId(22)]) { _, _ in
                    CachedUserData().withUpdatedFlags([.isBlockedFromStories])
                }
            })
            engine.enqueue("contacts.getBlocked", [.value(blockedPage([], total: -4)), .value(blockedPage([21])), .value(blockedPage([22])), .error("FROZEN_METHOD_INVALID")])
            engine.enqueue("contacts.block", [.value(privacyWords(0x997275b5))])
            engine.enqueue("contacts.setBlocked", [.value(privacyWords(0x997275b5))])
            engine.enqueue("contacts.unblock", [.value(privacyWords(0x997275b5))])
            let context = BlockedPeersContext(account: account, subject: .blocked)
            let initial = try blockedState(context, peers: [])
            XCTAssertEqual(initial.totalCount, 0)
            XCTAssertFalse(initial.canLoadMore)
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(21))))
            _ = try blockedState(context, peers: [21])
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: PeerId(21)) as? CachedUserData)?.isBlocked }), true)
            XCTAssertTrue(try terminal(context.updatePeerIds([PeerId(22)])))
            _ = try blockedState(context, peers: [22])
            let replaced = try first(account.postbox.transaction { transaction in
                [21, 22].map { (transaction.getPeerCachedData(peerId: PeerId($0)) as? CachedUserData)?.isBlocked }
            })
            XCTAssertEqual(replaced, [false, true])
            XCTAssertTrue(try terminal(context.remove(peerId: PeerId(22))))
            let final = try blockedState(context, peers: [])
            XCTAssertEqual(final.totalCount, 0)
            XCTAssertFalse(final.canLoadMore)
            context.loadMore()
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), Array(repeating: privacyWords(0x9a868f80, 0, 0, 200), count: 4))
            let cache = try first(account.postbox.transaction { transaction in
                [21, 22].map { transaction.getPeerCachedData(peerId: PeerId($0)) as? CachedUserData }
            })
            XCTAssertEqual(cache.map { $0?.isBlocked }, [false, false])
            XCTAssertEqual(cache.map { $0?.flags.contains(.isBlockedFromStories) }, [true, true])
        }
    }

    @MainActor
    func testBlockBeforeFirstPageAndDuplicateBlockKeepTheVisibleCountConsistent() throws {
        try withAccount { account, engine in
            try seedPrivacyUsers([31, 32], in: account)
            let context = BlockedPeersContext(account: account, subject: .blocked)
            let loading = try first(context.state)
            XCTAssertTrue(loading.isLoadingMore)
            XCTAssertNil(loading.totalCount)
            context.loadMore()
            XCTAssertEqual(engine.payloads("contacts.getBlocked").count, 1)

            let snapshots = Atomic<[BlockedPeersContextState]>(value: [])
            let subscription = context.state.start(next: { state in _ = snapshots.modify { $0 + [state] } })
            defer { subscription.dispose() }
            engine.enqueue("contacts.getBlocked", Array(repeating: .value(blockedPage([31])), count: 3))
            engine.enqueue("contacts.block", Array(repeating: .value(privacyWords(0x997275b5)), count: 2))
            engine.enqueue("contacts.unblock", [.value(privacyWords(0x997275b5))])
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(31))))
            _ = try blockedState(context, peers: [31])
            XCTAssertTrue(try terminal(context.add(peerId: PeerId(31))))
            _ = try blockedState(context, peers: [31])
            XCTAssertTrue(try terminal(context.remove(peerId: PeerId(32))))
            _ = try blockedState(context, peers: [31])

            let observed = snapshots.with { $0 }.filter { $0.peers.map(\.peerId) == [PeerId(31)] }
            XCTAssertTrue(observed.contains { $0.totalCount == nil })
            XCTAssertEqual(Set(observed.compactMap(\.totalCount)), [1])
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), Array(repeating: privacyWords(0x9a868f80, 0, 0, 200), count: 4))
        }
    }

    @MainActor
    func testBlockedMutationsRejectFalseOrFailedRPCWithoutReloadingOrWritingCache() throws {
        try withAccount { account, engine in
            try seedPrivacyUsers([41, 42], in: account)
            engine.enqueue("contacts.getBlocked", [.value(blockedPage([41]))])
            engine.enqueue("contacts.block", [.error("REJECTED")])
            engine.enqueue("contacts.unblock", [.value(privacyWords(0xbc799737)), .error("REJECTED")])
            engine.enqueue("contacts.setBlocked", [.value(privacyWords(0xbc799737)), .error("REJECTED")])
            let context = BlockedPeersContext(account: account, subject: .blocked)
            _ = try blockedState(context, peers: [41])
            XCTAssertFalse(try terminal(context.add(peerId: PeerId(42))))
            XCTAssertFalse(try terminal(context.remove(peerId: PeerId(41))))
            XCTAssertFalse(try terminal(context.remove(peerId: PeerId(41))))
            XCTAssertFalse(try terminal(context.updatePeerIds([PeerId(42)])))
            XCTAssertFalse(try terminal(context.updatePeerIds([PeerId(42)])))

            XCTAssertEqual(try blockedState(context, peers: [41]).totalCount, 1)
            XCTAssertEqual(engine.payloads("contacts.getBlocked"), [privacyWords(0x9a868f80, 0, 0, 200)])
            XCTAssertNil(try first(account.postbox.transaction { $0.getPeerCachedData(peerId: PeerId(41)) }))
            XCTAssertNil(try first(account.postbox.transaction { $0.getPeerCachedData(peerId: PeerId(42)) }))
        }
    }

    private func privacyFixtureUser(_ id: Int64) -> TelegramUser {
        TelegramUser(id: PeerId(id), accessHash: .personal(id + 1000), firstName: "Fixture \(id)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func seedPrivacyUsers(_ ids: [Int64], in account: Account) throws {
        let users = ids.map(privacyFixtureUser)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: users, update: { _, updated in updated })
        })
    }

    private func blockedState(_ context: BlockedPeersContext, peers: [Int64]) throws -> BlockedPeersContextState {
        try first(context.state |> filter { state in
            !state.isLoadingMore && state.totalCount != nil && state.peers.map { $0.peerId.toInt64() } == peers
        })
    }

    private func first<T>(_ signal: Signal<T, NoError>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let arrived = expectation(description: "Value arrived")
        let result = Atomic<T?>(value: nil)
        let subscription = (signal |> take(1)).start(next: { value in
            _ = result.swap(value)
            arrived.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: 5)
        return try XCTUnwrap(result.with { $0 }, file: file, line: line)
    }

    private func terminal<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> Bool {
        let ended = expectation(description: "Signal ended")
        let success = Atomic<Bool?>(value: nil)
        let subscription = signal.start(error: { _ in
            _ = success.swap(false)
            ended.fulfill()
        }, completed: {
            _ = success.swap(true)
            ended.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [ended], timeout: 5)
        return try XCTUnwrap(success.with { $0 }, file: file, line: line)
    }

    private func withAccount(_ body: (Account, PrivacyScriptedEngine) throws -> Void) throws {
        _ = contractLogger
        initializeAccountManagement()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("privacy-contracts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let postbox = try first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(postbox) = result { return .single(postbox) }
            return .complete()
        })
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let engine = PrivacyScriptedEngine()
        let encryptionProvider = SessionContractEncryptionProvider()
        let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: encryptionProvider)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: encryptionProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
        defer {
            account = nil
            _ = try? first(postbox.transaction { _ in true })
            _ = try? first(postbox.mediaBox.storageBox.all())
            _ = try? first(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        try body(try XCTUnwrap(account), engine)
    }
}

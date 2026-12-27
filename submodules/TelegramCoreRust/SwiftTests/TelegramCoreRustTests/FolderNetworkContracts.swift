import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func folderText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(repeating: 0, count: (4 - (bytes.count + 1) % 4) % 4)
}

private func folderTitle(_ text: String, boldLength: UInt32? = nil) -> Data {
    let entities = boldLength.map { [wireWords(0xbd610bc9, 0, $0)] } ?? []
    return wireWords(0x751f3146) + folderText(text) + wireVector(entities)
}

private func folderUser(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func folderGroup(_ id: Int64) -> Data {
    wireWords(0x35a95cb9) + wireLong(id)
}

private func folderPeer(_ type: UInt32, _ id: Int64) -> Data {
    wireWords(type) + wireLong(id)
}

private func folderInvite(_ title: String, slug: String, peers: [Data], revoked: Bool = false) -> Data {
    wireWords(0x0c5181ac, revoked ? 1 : 0) + folderText(title) + folderText("https://t.me/addlist/" + slug) + wireVector(peers)
}

private func folderUpdates(_ updates: [Data] = []) -> Data {
    wireWords(0x74ae4240) + wireVector(updates) + wireVector([]) + wireVector([]) + wireWords(0, 0)
}

final class FolderNetworkContracts: OfflineAccountCase {
    func testExportUpdatesLocalAndRemoteFiltersAndPreservesSecretPeers() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            let user = PeerId(51)
            let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(52))
            try seedUsers([51], in: account)
            let local = makeFilter(17, title: "Local", included: [secret, user], pinned: [secret], excluded: [secret])
            _ = try first(peers.updateChatListFiltersInteractively { _ in [.allChats, local] })
            let remote = wireWords(0x96537bd7, 0x14000000, 17) + folderTitle("Server", boldLength: 6)
                + wireVector([]) + wireVector([folderUser(51), wireWords(0x7f3b18ea)])
            let invite = folderInvite("Published", slug: "key-17", peers: [folderPeer(0x59511722, 51)], revoked: true)
            engine.enqueue("chatlists.exportChatlistInvite", [
                .value(wireWords(0x10e6e3a6) + remote + invite),
                .value(wireWords(0x10e6e3a6) + wireWords(0x96537bd7, 0, 18) + folderTitle("New") + wireVector([]) + wireVector([]) + folderInvite("", slug: "key-18", peers: []))
            ])
            let link = try folderValue(peers.exportChatFolder(filterId: 17, title: "Requested", peerIds: [PeerId(999), user, secret]))
            XCTAssertEqual(link, ExportedChatFolderLink(title: "Published", link: "https://t.me/addlist/key-17", peerIds: [user], isRevoked: true))
            let retained = makeFilter(17, title: "Server", entities: [.init(range: 0..<6, type: .Bold)], animated: false,
                                      shared: true, hasLinks: true, included: [secret, user], pinned: [secret], excluded: [secret])
            XCTAssertEqual(try first(peers.currentChatListFilters()), [.allChats, retained])
            XCTAssertEqual(try filterState(account).remoteFilters, [.allChats, retained])

            let newLink = try folderValue(peers.exportChatFolder(filterId: 18, title: "", peerIds: []))
            XCTAssertEqual(newLink.slug, "key-18")
            let expectedFilters: [ChatListFilter] = [.allChats, retained, makeFilter(18, title: "New", shared: true)]
            XCTAssertEqual(try first(peers.currentChatListFilters()), expectedFilters)
            XCTAssertEqual(try filterState(account).remoteFilters, expectedFilters)
            let expected: [Data] = [
                wireWords(0x8472478e, 0xf3e0da33, 17) + folderText("Requested") + wireVector([folderUser(51)]),
                wireWords(0x8472478e, 0xf3e0da33, 18) + folderText("") + wireVector([])
            ]
            XCTAssertEqual(engine.payloads("chatlists.exportChatlistInvite"), expected)
        }
    }

    func testExportEditListAndDeleteUseExactOptionalFieldsAndMapErrors() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            try seedUsers([61], in: account)
            let user = PeerId(61)
            let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(62))
            let row1 = folderInvite("Main", slug: "main", peers: [folderPeer(0x59511722, 61), folderPeer(0x36c6019a, 62)])
            let row2 = folderInvite("", slug: "retired", peers: [], revoked: true)
            let chat = wireWords(0x41cbf256, 0) + wireLong(62) + folderText("Members") + wireWords(0x37c1011c, 12, 100, 1)
            engine.enqueue("chatlists.getExportedInvites", [.value(wireWords(0x10ab6dc7) + wireVector([row1, row2]) + wireVector([chat]) + wireVector([])), .error("BAD_LIST")])
            let original = ExportedChatFolderLink(title: "Main", link: "https://t.me/addlist/main", peerIds: [user, group], isRevoked: false)
            let retired = ExportedChatFolderLink(title: "", link: "https://t.me/addlist/retired", peerIds: [], isRevoked: true)
            XCTAssertEqual(try first(peers.getExportedChatFolderLinks(id: 19)), [original, retired])
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(group) as? TelegramGroup)?.title }), "Members")
            XCTAssertNil(try first(peers.getExportedChatFolderLinks(id: 19)))

            engine.enqueue("chatlists.editExportedInvite", [.value(row2), .value(row1), .error("BAD_SLUG")])
            XCTAssertEqual(try folderValue(peers.editChatFolderLink(filterId: 19, link: original, title: "", peerIds: [PeerId(999), group, user], revoke: true)), retired)
            XCTAssertEqual(try folderValue(peers.editChatFolderLink(filterId: 19, link: retired, title: nil, peerIds: nil, revoke: false)), original)
            XCTAssertFalse(try terminal(peers.editChatFolderLink(filterId: 19, link: original, title: nil, peerIds: [], revoke: false)))

            engine.enqueue("chatlists.deleteExportedInvite", [.value(wireWords(0xbc799737)), .error("BAD_SLUG")])
            XCTAssertTrue(try terminal(peers.deleteChatFolderLink(filterId: 19, link: retired)))
            XCTAssertFalse(try terminal(peers.deleteChatFolderLink(filterId: 19, link: original)))
            let list: [Data] = Array(repeating: wireWords(0xce03da83, 0xf3e0da33, 19), count: 2)
            let edit: [Data] = [
                wireWords(0x653db63d, 7, 0xf3e0da33, 19) + folderText("main") + folderText("") + wireVector([folderGroup(62), folderUser(61)]),
                wireWords(0x653db63d, 0, 0xf3e0da33, 19) + folderText("retired"),
                wireWords(0x653db63d, 4, 0xf3e0da33, 19) + folderText("main") + wireVector([])
            ]
            let delete: [Data] = ["retired", "main"].map { wireWords(0x719c5c5e, 0xf3e0da33, 19) + folderText($0) }
            XCTAssertEqual(engine.payloads("chatlists.getExportedInvites"), list)
            XCTAssertEqual(engine.payloads("chatlists.editExportedInvite"), edit)
            XCTAssertEqual(engine.payloads("chatlists.deleteExportedInvite"), delete)
        }
    }

    func testInvitePreviewsResolveMembershipAndRejectEmptyNewInvites() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            try seedUsers([71, 72], in: account)
            let known = PeerId(71)
            let other = PeerId(72)
            let missing = PeerId(999)
            let group = folderPeer(0x36c6019a, 73)
            let chat = channelPayload(73, title: "Readers", count: 34)
            let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(73))
            let knownWire = folderPeer(0x59511722, 71)
            let otherWire = folderPeer(0x59511722, 72)
            let missingWire = folderPeer(0x59511722, 999)
            let channelWire = folderPeer(0xa2a5371e, 73)
            let preview = wireWords(0xf10ece2f, 3) + folderTitle("Index", boldLength: 5) + folderText("📗")
                + wireVector([channelWire, group, knownWire, missingWire]) + wireVector([chat]) + wireVector([])
            let already = wireWords(0xfa87f659, 20)
                + wireVector([knownWire, channelWire]) + wireVector([knownWire, otherWire, missingWire]) + wireVector([chat]) + wireVector([])
            let unknownLocal = wireWords(0xfa87f659, 98) + wireVector([]) + wireVector([]) + wireVector([]) + wireVector([])
            let empty = wireWords(0xf10ece2f, 0) + folderTitle("Empty") + wireVector([missingWire]) + wireVector([]) + wireVector([])
            engine.enqueue("chatlists.checkChatlistInvite", [.value(preview), .value(already), .value(unknownLocal), .value(empty), .error("BAD_SLUG")])
            let local = makeFilter(20, title: "Local title", animated: false)
            _ = try first(peers.updateChatListFiltersInteractively { _ in [local] })
            _ = try first(account.postbox.transaction { $0.updatePeerChatListInclusion(known, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 10)) })

            let fresh = try folderValue(peers.checkChatFolderLink(slug: "fresh"))
            XCTAssertNil(fresh.localFilterId)
            XCTAssertEqual(fresh.title, ChatFolderTitle(text: "Index", entities: [.init(range: 0..<5, type: .Bold)], enableAnimations: false))
            XCTAssertEqual(fresh.peers.map(\.id), [channel, known])
            XCTAssertEqual(fresh.alreadyMemberPeerIds, [known])
            XCTAssertEqual(fresh.memberCounts, [channel: 34])

            let installed = try folderValue(peers.checkChatFolderLink(slug: "installed"))
            XCTAssertEqual(installed.localFilterId, 20)
            XCTAssertEqual(installed.title, ChatFolderTitle(text: "Local title", entities: [], enableAnimations: false))
            XCTAssertEqual(installed.peers.map(\.id), [known, channel, other])
            XCTAssertEqual(installed.alreadyMemberPeerIds, [known, other, missing])
            XCTAssertEqual(installed.memberCounts, [channel: 34])

            let absent = try folderValue(peers.checkChatFolderLink(slug: "absent"))
            XCTAssertEqual(absent.localFilterId, 98)
            XCTAssertNil(absent.title)
            XCTAssertTrue(absent.peers.isEmpty)
            XCTAssertFalse(try terminal(peers.checkChatFolderLink(slug: "empty")))
            XCTAssertFalse(try terminal(peers.checkChatFolderLink(slug: "invalid")))
            let expected: [Data] = ["fresh", "installed", "absent", "empty", "invalid"].map { wireWords(0x41c10fff) + folderText($0) }
            XCTAssertEqual(engine.payloads("chatlists.checkChatlistInvite"), expected)
        }
    }

    func testPollingFiltersIncludedPeersAndHidingRemovesOnlyOneFolderUpdate() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            try seedUsers([81, 82], in: account)
            let included = PeerId(81)
            let added = PeerId(82)
            let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(83))
            let shared = makeFilter(71, title: "Shared", shared: true, included: [included])
            let privateFolder = makeFilter(72, title: "Private")
            _ = try first(peers.updateChatListFiltersInteractively { _ in [shared, privateFolder] })
            XCTAssertNil(try first(peers.subscribedChatFolderUpdates(folderId: 71)))
            let update = wireWords(0x93bd878d) + wireVector([
                folderPeer(0x59511722, 81), folderPeer(0xa2a5371e, 83), folderPeer(0x59511722, 82), folderPeer(0x59511722, 999)
            ]) + wireVector([channelPayload(83, title: "News", count: 47)]) + wireVector([])
            engine.enqueue("chatlists.getChatlistUpdates", [.value(update), .error("UNAVAILABLE")])
            XCTAssertTrue(try terminal(_internal_pollChatFolderUpdatesOnce(account: account, folderId: 71)))
            let before = try filterState(account)
            XCTAssertEqual(before.updates.map(\.peerIds), [[included, channel, added, PeerId(999)]])
            XCTAssertEqual(before.updates.first?.memberCounts, [.init(id: channel, count: 47)])

            let pending = try XCTUnwrap(first(peers.subscribedChatFolderUpdates(folderId: 71)))
            XCTAssertEqual(pending.availableChatsToJoin, 2)
            let contents = pending.chatFolderLinkContents
            XCTAssertEqual(contents.localFilterId, 71)
            XCTAssertEqual(contents.title?.text, "Shared")
            XCTAssertEqual(contents.peers.map(\.id), [channel, added])
            XCTAssertEqual(contents.memberCounts, [channel: 47])
            XCTAssertTrue(contents.alreadyMemberPeerIds.isEmpty)
            XCTAssertTrue(try terminal(_internal_pollChatFolderUpdatesOnce(account: account, folderId: 71)))
            XCTAssertEqual(try filterState(account).updates, before.updates)

            XCTAssertTrue(try terminal(_internal_pollChatFolderUpdatesOnce(account: account, folderId: 72)))
            XCTAssertNil(try first(peers.subscribedChatFolderUpdates(folderId: 72)))
            XCTAssertEqual(try filterState(account).updates.map(\.peerIds), [[included, channel, added, PeerId(999)], []])

            try setFolderLimits(account, premium: false)
            engine.enqueue("chatlists.joinChatlistUpdates", [.error("DIALOG_FILTERS_TOO_MUCH"), .error("FILTERS_TOO_MUCH"), .error("BAD"), .value(folderUpdates())])
            let selected: [PeerId] = [channel, PeerId(999), added]
            assertJoinError(try folderFailure(peers.joinAvailableChatsInFolder(updates: pending, peerIds: selected)), matches: "folders", limit: 8, premium: 18)
            assertJoinError(try folderFailure(peers.joinAvailableChatsInFolder(updates: pending, peerIds: selected)), matches: "shared", limit: 10, premium: 20)
            assertJoinError(try folderFailure(peers.joinAvailableChatsInFolder(updates: pending, peerIds: selected)), matches: "generic")
            XCTAssertTrue(try terminal(peers.joinAvailableChatsInFolder(updates: pending, peerIds: selected)))

            engine.enqueue("chatlists.hideChatlistUpdates", [.error("BAD"), .value(wireWords(0x997275b5))])
            XCTAssertTrue(try terminal(peers.hideChatFolderUpdates(folderId: 71)))
            XCTAssertNil(try first(peers.subscribedChatFolderUpdates(folderId: 71)))
            XCTAssertEqual(try filterState(account).updates.map(\.folderId), [72])
            XCTAssertTrue(try terminal(peers.hideChatFolderUpdates(folderId: 72)))
            XCTAssertTrue(try filterState(account).updates.isEmpty)

            let poll: [Data] = [wireWords(0x89419521, 0xf3e0da33, 71), wireWords(0x89419521, 0xf3e0da33, 72)]
            let join: [Data] = Array(repeating: wireWords(0xe089f8f5, 0xf3e0da33, 71)
                + wireVector([wireWords(0x27bcbbfc) + wireLong(83) + wireLong(2083), folderUser(82)]), count: 4)
            let hide: [Data] = [wireWords(0x66e486fb, 0xf3e0da33, 71), wireWords(0x66e486fb, 0xf3e0da33, 72)]
            XCTAssertEqual(engine.payloads("chatlists.getChatlistUpdates"), poll)
            XCTAssertEqual(engine.payloads("chatlists.joinChatlistUpdates"), join)
            XCTAssertEqual(engine.payloads("chatlists.hideChatlistUpdates"), hide)
        }
    }

    func testFolderLimitsUseAccountTierAndResolveLeaveSuggestions() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            try seedUsers([91], in: account)
            let errors = ["INVITES_TOO_MUCH", "CHATLISTS_TOO_MUCH", "CHANNELS_TOO_MUCH", "USER_CHANNELS_TOO_MUCH", "BAD"]
            engine.enqueue("chatlists.exportChatlistInvite", (errors + errors).map { .error($0) })
            let joinErrors = ["USER_CHANNELS_TOO_MUCH", "DIALOG_FILTERS_TOO_MUCH", "CHATLISTS_TOO_MUCH", "CHANNELS_TOO_MUCH", "BAD"]
            engine.enqueue("chatlists.joinChatlistInvite", (joinErrors + joinErrors).map { .error($0) } + [.value(folderUpdates())])
            for premium in [false, true] {
                try setFolderLimits(account, premium: premium)
                let export = peers.exportChatFolder
                let join = peers.joinChatFolderLink
                for (index, expected) in [("invites", 11, 21), ("shared", 10, 20), ("channels", 6, 16), ("user", 0, 0), ("generic", 0, 0)].enumerated() {
                    let failure = try folderFailure(export(74, "Limits", [PeerId(91)]))
                    let actual: (String, Int32, Int32)
                    switch failure {
                    case let .limitExceeded(limit, premiumLimit): actual = ("invites", limit, premiumLimit)
                    case let .sharedFolderLimitExceeded(limit, premiumLimit): actual = ("shared", limit, premiumLimit)
                    case let .tooManyChannelsInAccount(limit, premiumLimit): actual = ("channels", limit, premiumLimit)
                    case .someUserTooManyChannels: actual = ("user", 0, 0)
                    case .generic: actual = ("generic", 0, 0)
                    default: return XCTFail("Unexpected export error for \(errors[index])")
                    }
                    XCTAssertEqual(actual.0, expected.0)
                    XCTAssertEqual(actual.1, Int32(premium ? expected.2 : expected.1))
                    XCTAssertEqual(actual.2, Int32(expected.2))
                }
                for expected in [("folderChats", 9, 19), ("folders", 8, 18), ("shared", 10, 20), ("channels", 6, 16), ("generic", 0, 0)] {
                    let failure = try folderFailure(join("limited", [PeerId(91), PeerId(999)]))
                    assertJoinError(failure, matches: expected.0, limit: Int32(premium ? expected.2 : expected.1), premium: Int32(expected.2))
                }
            }
            assertJoinError(try folderFailure(peers.joinChatFolderLink(slug: "limited", peerIds: [PeerId(91), PeerId(999)])), matches: "generic")
            let export: [Data] = Array(repeating: wireWords(0x8472478e, 0xf3e0da33, 74) + folderText("Limits") + wireVector([folderUser(91)]), count: 10)
            let join: [Data] = Array(repeating: wireWords(0xa6b1e39a) + folderText("limited") + wireVector([folderUser(91)]), count: 11)
            XCTAssertEqual(engine.payloads("chatlists.exportChatlistInvite"), export)
            XCTAssertEqual(engine.payloads("chatlists.joinChatlistInvite"), join)

            engine.enqueue("chatlists.getLeaveChatlistSuggestions", [.value(wireVector([folderPeer(0x36c6019a, 91), folderPeer(0x59511722, 91), folderPeer(0xa2a5371e, 91)])), .error("BAD")])
            engine.enqueue("chatlists.leaveChatlist", [.value(folderUpdates()), .error("BAD")])
            let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(91))
            let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(91))
            XCTAssertEqual(try first(peers.requestLeaveChatFolderSuggestions(folderId: 74)), [group, PeerId(91), channel])
            XCTAssertEqual(try first(peers.requestLeaveChatFolderSuggestions(folderId: 74)), [])
            XCTAssertTrue(try terminal(peers.leaveChatFolder(folderId: 74, removePeerIds: [group, PeerId(91)])))
            XCTAssertTrue(try terminal(peers.leaveChatFolder(folderId: 74, removePeerIds: [])))
            let suggestions: [Data] = Array(repeating: wireWords(0xfdbcd714, 0xf3e0da33, 74), count: 2)
            let leave: [Data] = [
                wireWords(0x74fae13a, 0xf3e0da33, 74) + wireVector([folderUser(91)]),
                wireWords(0x74fae13a, 0xf3e0da33, 74) + wireVector([])
            ]
            XCTAssertEqual(engine.payloads("chatlists.getLeaveChatlistSuggestions"), suggestions)
            XCTAssertEqual(engine.payloads("chatlists.leaveChatlist"), leave)
        }
    }

    func testJoinResultUsesReturnedTitleAndCountsOnlyChatsEligibleToJoin() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            try seedUsers([101, 102], in: account)
            let member = PeerId(101)
            let invited = PeerId(102)
            let missing = PeerId(103)
            let existing = makeFilter(76, title: "Cached title", shared: true)
            _ = try first(peers.updateChatListFiltersInteractively { _ in [.allChats, existing] })
            _ = try first(account.postbox.transaction { $0.updatePeerChatListInclusion(member, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 20)) })
            let parsed = wireWords(0x96537bd7, 0x10000000, 76) + folderTitle("Joined", boldLength: 6) + wireVector([]) + wireVector([])
            let update = wireWords(0x26ffde7d, 1, 76) + parsed
            engine.enqueue("chatlists.joinChatlistInvite", [.value(folderUpdates([update]))])
            let result = try folderValue(peers.joinChatFolderLink(slug: "join", peerIds: [member, invited, missing]))
            XCTAssertEqual(result.folderId, 76)
            XCTAssertEqual(result.title, ChatFolderTitle(text: "Joined", entities: [.init(range: 0..<6, type: .Bold)], enableAnimations: false))
            XCTAssertEqual(result.newChatCount, 2)
            let expected: [Data] = [wireWords(0xa6b1e39a) + folderText("join") + wireVector([folderUser(101), folderUser(102)])]
            XCTAssertEqual(engine.payloads("chatlists.joinChatlistInvite"), expected)
        }
    }

    func testUpdateFilterAndOrderSerializeSharedAndRegularVariants() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            try seedUsers([111, 112, 113], in: account)
            let regular = makeFilter(24, title: "Work", entities: [.init(range: 0..<4, type: .Bold)], animated: false,
                                     icon: "📗", categories: [.contacts, .groups, .bots], excludeMuted: true, excludeRead: true,
                                     excludeArchived: true, included: [PeerId(112), PeerId(111), PeerId(999)],
                                     pinned: [PeerId(111)], excluded: [PeerId(113), PeerId(999)], color: .cyan)
            let shared = makeFilter(25, title: "Shared", shared: true, hasLinks: true, categories: [.bots],
                                    excluded: [PeerId(112)], color: .blue)
            engine.enqueue("messages.updateDialogFilter", [
                .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .value(wireWords(0x997275b5)), .error("INVALID")
            ])
            XCTAssertTrue(try terminal(peers.requestUpdateChatListFilter(id: 24, filter: regular)))
            XCTAssertTrue(try terminal(peers.requestUpdateChatListFilter(id: 25, filter: shared)))
            XCTAssertTrue(try terminal(peers.requestUpdateChatListFilter(id: 0, filter: .allChats)))
            XCTAssertFalse(try terminal(peers.requestUpdateChatListFilter(id: 24, filter: nil)))
            XCTAssertTrue(try first(peers.currentChatListFilters()).isEmpty)
            let updates: [Data] = [
                wireWords(0x1ad4a04a, 1, 24, 0xaa472651, 0x1a003815, 24) + folderTitle("Work", boldLength: 4) + folderText("📗")
                    + wireWords(4) + wireVector([folderUser(111)]) + wireVector([folderUser(112)]) + wireVector([folderUser(113)]),
                wireWords(0x1ad4a04a, 1, 25, 0x96537bd7, 0x08000000, 25) + folderTitle("Shared")
                    + wireWords(5) + wireVector([]) + wireVector([]),
                wireWords(0x1ad4a04a, 0, 0), wireWords(0x1ad4a04a, 0, 24)
            ]
            XCTAssertEqual(engine.payloads("messages.updateDialogFilter"), updates)

            engine.enqueue("messages.updateDialogFiltersOrder", [.value(wireWords(0xbc799737)), .error("INVALID")])
            XCTAssertTrue(try terminal(peers.requestUpdateChatListFilterOrder(ids: [25, 0, 24])))
            XCTAssertFalse(try terminal(peers.requestUpdateChatListFilterOrder(ids: [])))
            let order: [Data] = [
                wireWords(0xc563c1e4) + wireVector([wireWords(25), wireWords(0), wireWords(24)]),
                wireWords(0xc563c1e4) + wireVector([])
            ]
            XCTAssertEqual(engine.payloads("messages.updateDialogFiltersOrder"), order)
        }
    }

    func testFeaturedFilterFetchReplacesSuggestionsAndRespectsSeenState() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            XCTAssertTrue(try terminal(peers.markChatListFeaturedFiltersAsSeen()))
            XCTAssertTrue(try terminal(peers.unmarkChatListFeaturedFiltersAsSeen()))
            XCTAssertNil(try featuredState(account))
            let ordinary = wireWords(0xaa472651, 0x10001009, 22) + folderTitle("Review", boldLength: 6)
                + wireVector([]) + wireVector([]) + wireVector([])
            let shared = wireWords(0x96537bd7, 0x04000000, 23) + folderTitle("Shared") + wireVector([]) + wireVector([])
            let ignored = wireWords(0x77744d4a, 0x363293ae) + folderText("System")
            let item = wireWords(0x77744d4a) + ordinary + folderText("Unread contacts and channels")
            let item2 = wireWords(0x77744d4a) + shared + folderText("Shared suggestion")
            engine.enqueue("messages.getSuggestedDialogFilters", [.value(wireVector([ignored, item, item2])), .error("INVALID"), .error("INVALID")])

            XCTAssertTrue(try terminal(peers.updateChatListFeaturedFilters()))
            let initial = try XCTUnwrap(featuredState(account))
            XCTAssertFalse(initial.isSeen)
            XCTAssertEqual(initial.filters.map(\.description), ["Unread contacts and channels", "Shared suggestion"])
            XCTAssertEqual(initial.filters.first?.title, ChatFolderTitle(text: "Review", entities: [.init(range: 0..<6, type: .Bold)], enableAnimations: false))
            XCTAssertEqual(initial.filters.first?.data.categories, [.contacts, .channels])
            XCTAssertEqual(initial.filters.first?.data.excludeRead, true)
            XCTAssertEqual(initial.filters.last?.data.isShared, false)
            XCTAssertEqual(initial.filters.last?.data.hasSharedLinks, false)
            XCTAssertTrue(try terminal(peers.markChatListFeaturedFiltersAsSeen()))
            XCTAssertEqual(try featuredState(account)?.isSeen, true)

            _ = try first(synchronizeSuggestedChatListFiltersOnce(postbox: account.postbox, network: account.network))
            XCTAssertEqual(try featuredState(account)?.filters, initial.filters)
            XCTAssertEqual(try featuredState(account)?.isSeen, true)
            XCTAssertTrue(try terminal(peers.updateChatListFeaturedFilters()))
            XCTAssertEqual(try featuredState(account)?.filters, [])
            XCTAssertEqual(try featuredState(account)?.isSeen, true)
            XCTAssertTrue(try terminal(peers.unmarkChatListFeaturedFiltersAsSeen()))
            XCTAssertEqual(try featuredState(account)?.isSeen, false)
            let expected: [Data] = Array(repeating: wireWords(0xa29cd42c), count: 3)
            XCTAssertEqual(engine.payloads("messages.getSuggestedDialogFilters"), expected)
        }
    }

    func testFilterSyncPullsServerStateThenPushesOnlyChangesAndRetainsFailedEdit() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine.Peers(account: account)
            XCTAssertTrue(try first(peers.chatListFiltersAreSynced()))
            let initialInfo = try first(peers.updatedChatListFiltersInfo())
            XCTAssertEqual(initialInfo.filters, [])
            XCTAssertFalse(initialInfo.synchronized)
            let old = makeFilter(26, title: "Server", color: .red)
            let deleted = makeFilter(27, title: "Delete", color: .red)
            let server = wireWords(0x2ad93719, 0) + wireVector([
                wireWords(0x363293ae), filterPayload(26, title: "Server"), filterPayload(27, title: "Delete")
            ])
            engine.enqueue("messages.getDialogFilters", [.value(server), .value(server)])
            _ = try first(account.postbox.transaction { requestChatListFiltersSync(transaction: $0, isPull: true) })
            XCTAssertFalse(try first(peers.chatListFiltersAreSynced()))
            XCTAssertTrue(try folderOperation(account).isPull)
            try runFolderSync(account)
            let pulled = try first(peers.updatedChatListFiltersInfo())
            XCTAssertEqual(pulled.filters, [.allChats, old, deleted])
            XCTAssertTrue(pulled.synchronized)
            XCTAssertEqual(try filterState(account).remoteFilters, pulled.filters)
            XCTAssertEqual(try filterState(account).remoteDisplayTags, false)

            let changed = makeFilter(26, title: "Edited", color: .red)
            let added = makeFilter(28, title: "Added", color: .red)
            let local: [ChatListFilter] = [.allChats, changed, added]
            XCTAssertEqual(try first(peers.updateChatListFiltersInteractively { _ in local }), local)
            peers.updateChatListFiltersDisplayTags(isEnabled: true)
            _ = try first(_internal_updatedChatListFiltersState(postbox: account.postbox) |> filter { $0.displayTags })
            _ = try first(account.postbox.transaction { requestChatListFiltersSync(transaction: $0, isPull: true) })
            XCTAssertFalse(try folderOperation(account).isPull)
            XCTAssertEqual(try first(_internal_updatedChatListFilters(postbox: account.postbox, hiddenIds: .single([26]))), [.allChats, added])
            engine.enqueue("messages.updateDialogFilter", [.value(wireWords(0x997275b5)), .error("INVALID"), .value(wireWords(0x997275b5))])
            engine.enqueue("messages.updateDialogFiltersOrder", [.value(wireWords(0x997275b5))])
            engine.enqueue("messages.toggleDialogFilterTags", [.value(wireWords(0x997275b5))])
            try runFolderSync(account)
            let final = try filterState(account)
            XCTAssertEqual(final.filters, local)
            XCTAssertEqual(final.remoteFilters, [.allChats, old, added])
            XCTAssertTrue(final.displayTags)
            XCTAssertEqual(final.remoteDisplayTags, true)
            let pulls: [Data] = Array(repeating: wireWords(0xefd48c89), count: 2)
            let writes: [Data] = [
                wireWords(0x1ad4a04a, 0, 27),
                wireWords(0x1ad4a04a, 1, 26) + filterPayload(26, title: "Edited"),
                wireWords(0x1ad4a04a, 1, 28) + filterPayload(28, title: "Added")
            ]
            let order: [Data] = [wireWords(0xc563c1e4) + wireVector([wireWords(0), wireWords(26), wireWords(28)])]
            let tags: [Data] = [wireWords(0xfd2dda49, 0x997275b5)]
            XCTAssertEqual(engine.payloads("messages.getDialogFilters"), pulls)
            XCTAssertEqual(engine.payloads("messages.updateDialogFilter"), writes)
            XCTAssertEqual(engine.payloads("messages.updateDialogFiltersOrder"), order)
            XCTAssertEqual(engine.payloads("messages.toggleDialogFilterTags"), tags)
        }
    }

    private func makeFilter(_ id: Int32, title: String, entities: [MessageTextEntity] = [], animated: Bool = true, icon: String? = nil,
                            shared: Bool = false, hasLinks: Bool = false, categories: ChatListFilterPeerCategories = [],
                            excludeMuted: Bool = false, excludeRead: Bool = false, excludeArchived: Bool = false,
                            included: [PeerId] = [], pinned: [PeerId] = [], excluded: [PeerId] = [], color: PeerNameColor? = nil) -> ChatListFilter {
        let data = ChatListFilterData(isShared: shared, hasSharedLinks: hasLinks, categories: categories,
                                      excludeMuted: excludeMuted, excludeRead: excludeRead, excludeArchived: excludeArchived,
                                      includePeers: .init(peers: included, pinnedPeers: pinned), excludePeers: excluded, color: color)
        return .filter(id: id, title: ChatFolderTitle(text: title, entities: entities, enableAnimations: animated), emoticon: icon, data: data)
    }

    private func channelPayload(_ id: Int64, title: String, count: UInt32) -> Data {
        wireWords(0x7ad15240, 0x00022024, 0) + wireLong(id) + wireLong(id + 2000)
            + folderText(title) + wireWords(0x37c1011c, 100, count)
    }

    private func filterPayload(_ id: UInt32, title: String) -> Data {
        wireWords(0xaa472651, 0x08000000, id) + folderTitle(title) + wireWords(0) + wireVector([]) + wireVector([]) + wireVector([])
    }

    private func filterState(_ account: Account) throws -> ChatListFiltersState {
        try first(account.postbox.transaction { _internal_currentChatListFiltersState(transaction: $0) })
    }

    private func featuredState(_ account: Account) throws -> ChatListFiltersFeaturedState? {
        try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState)?.get(ChatListFiltersFeaturedState.self) })
    }

    private func folderOperation(_ account: Account) throws -> SynchronizeChatListFiltersOperation {
        let entries = try first(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 10)).entries
        XCTAssertEqual(entries.count, 1)
        return try XCTUnwrap(entries.first?.contents as? SynchronizeChatListFiltersOperation)
    }

    private func runFolderSync(_ account: Account) throws {
        let operation = try folderOperation(account)
        let signal = account.postbox.transaction { transaction in
            synchronizeChatListFilters(transaction: transaction, accountPeerId: account.peerId, postbox: account.postbox,
                                       network: account.network, operation: operation, channelStates: .written)
        } |> switchToLatest
        XCTAssertTrue(try terminal(signal))
    }

    private func setFolderLimits(_ account: Account, premium: Bool) throws {
        let flags: UserInfoFlags = premium ? [.isPremium] : []
        let ownPeer = fixtureUser(1000).withUpdatedFlags(flags)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [ownPeer], update: { _, updated in updated })
            let config = AppConfiguration(data: .dictionary([
                "channels_limit_default": .number(6), "channels_limit_premium": .number(16),
                "dialog_filters_limit_default": .number(8), "dialog_filters_limit_premium": .number(18),
                "dialog_filters_chats_limit_default": .number(9), "dialog_filters_chats_limit_premium": .number(19),
                "chatlists_joined_limit_default": .number(10), "chatlists_joined_limit_premium": .number(20),
                "chatlist_invites_limit_default": .number(11), "chatlist_invites_limit_premium": .number(21)
            ]), hash: 1)
            transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(config))
        })
    }

    private func folderValue<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let optional = try first(signal |> map(Optional.init) |> `catch` { _ -> Signal<T?, NoError> in .single(nil) }, file: file, line: line)
        return try XCTUnwrap(optional, file: file, line: line)
    }

    private func folderFailure<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> E {
        let optional = try first(signal |> map { _ -> E? in nil } |> `catch` { error -> Signal<E?, NoError> in .single(error) }, file: file, line: line)
        return try XCTUnwrap(optional, file: file, line: line)
    }

    private func assertJoinError(_ error: JoinChatFolderLinkError, matches kind: String, limit: Int32 = 0, premium: Int32 = 0,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let actual: (String, Int32, Int32)
        switch error {
        case let .dialogFilterLimitExceeded(count, premiumCount): actual = ("folders", count, premiumCount)
        case let .sharedFolderLimitExceeded(count, premiumCount): actual = ("shared", count, premiumCount)
        case let .tooManyChannels(count, premiumCount): actual = ("folderChats", count, premiumCount)
        case let .tooManyChannelsInAccount(count, premiumCount): actual = ("channels", count, premiumCount)
        case .generic: actual = ("generic", 0, 0)
        }
        XCTAssertEqual(actual.0, kind, file: file, line: line)
        XCTAssertEqual(actual.1, limit, file: file, line: line)
        XCTAssertEqual(actual.2, premium, file: file, line: line)
    }
}

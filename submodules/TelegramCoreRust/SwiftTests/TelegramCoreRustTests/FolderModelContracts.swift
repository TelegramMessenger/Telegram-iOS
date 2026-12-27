import Foundation
import Postbox
@testable import TelegramCore
import XCTest

final class FolderModelContracts: XCTestCase {
    private let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(73))
    private let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(73))
    private let title = ChatFolderTitle(text: "News 🗞", entities: [
        MessageTextEntity(range: 0..<4, type: .Bold)
    ], enableAnimations: false)

    private func channel(
        flags: TelegramChannelFlags = [],
        rights: TelegramChatAdminRightsFlags? = nil,
        username: String? = nil,
        aliases: [TelegramPeerUsername] = []
    ) -> EnginePeer {
        .channel(TelegramChannel(
            id: channelId, accessHash: .genericPublic(945), title: "News", username: username, photo: [],
            creationDate: 90, version: 2, participationStatus: .member,
            info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: flags,
            restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) },
            bannedRights: nil, defaultBannedRights: nil, usernames: aliases, storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        ))
    }

    private func group(_ role: TelegramGroupRole) -> EnginePeer {
        .legacyGroup(TelegramGroup(
            id: groupId, title: "Readers", photo: [], participantCount: 22, role: role,
            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil,
            creationDate: 91, version: 3
        ))
    }

    func testPublicChannelSharingHonorsJoinRequestsForBothUsernameSources() {
        let alias = TelegramPeerUsername(flags: [.isActive], username: "newsroom")
        XCTAssertFalse(canShareLinkToPeer(peer: channel()))
        XCTAssertTrue(canShareLinkToPeer(peer: channel(username: "legacy")))
        XCTAssertTrue(canShareLinkToPeer(peer: channel(aliases: [alias])))
        XCTAssertTrue(canShareLinkToPeer(peer: channel(flags: [.joinToSend], aliases: [alias])))
        XCTAssertFalse(canShareLinkToPeer(peer: channel(flags: [.requestToJoin], username: "legacy")))
        XCTAssertFalse(canShareLinkToPeer(peer: channel(flags: [.requestToJoin], aliases: [alias])))
    }

    func testInviteAuthorityOverridesChannelPrivacyAndApprovalRequirements() {
        let cases: [TelegramChannelFlags] = [[], [.requestToJoin]]
        for flags in cases {
            XCTAssertTrue(canShareLinkToPeer(peer: channel(flags: flags.union(.isCreator))))
            XCTAssertTrue(canShareLinkToPeer(peer: channel(flags: flags, rights: [.canInviteUsers])))
            XCTAssertFalse(canShareLinkToPeer(peer: channel(flags: flags, rights: [.canPostMessages, .canPinMessages])))
        }
        XCTAssertFalse(canShareLinkToPeer(peer: channel(flags: [.requestToJoin], rights: [.canBanUsers], username: "news")))
        XCTAssertTrue(canShareLinkToPeer(peer: channel(rights: [.canBanUsers], username: "news")))
    }

    func testLegacyGroupsRequireCreatorOrInviteRightsAndUsersCannotBeShared() {
        let moderator = TelegramChatAdminRights(rights: [.canBanUsers, .canPinMessages])
        let inviter = TelegramChatAdminRights(rights: [.canInviteUsers])
        XCTAssertFalse(canShareLinkToPeer(peer: group(.member)))
        XCTAssertFalse(canShareLinkToPeer(peer: group(.admin(moderator, rank: "Moderator"))))
        XCTAssertTrue(canShareLinkToPeer(peer: group(.admin(inviter, rank: nil))))
        XCTAssertTrue(canShareLinkToPeer(peer: group(.creator(rank: nil))))
        let encoder = PostboxEncoder()
        encoder.encodeInt64(73, forKey: "i")
        let user = TelegramUser(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
        XCTAssertFalse(canShareLinkToPeer(peer: .user(user)))
    }

    func testSlugRemovesOnlyTheExactLeadingFolderPrefixOnce() {
        let prefix = "https://t.me/addlist/"
        for (link, expected) in [
            ("", ""), (prefix, ""), (prefix + "Ab_-12", "Ab_-12"),
            (prefix + "一覧/🔗?a=%2F#b", "一覧/🔗?a=%2F#b"),
            (prefix + prefix + "nested", prefix + "nested"),
            ("https://t.me/addlist", "https://t.me/addlist"),
            ("http://t.me/addlist/key", "http://t.me/addlist/key"),
            ("tg://addlist?slug=key", "tg://addlist?slug=key"),
            (" " + prefix + "key", " " + prefix + "key")
        ] {
            let exported = ExportedChatFolderLink(title: "", link: link, peerIds: [], isRevoked: true)
            XCTAssertEqual(exported.slug, expected, link)
            XCTAssertEqual(exported.link, link)
        }
    }

    func testExportedLinkEqualityIncludesPeerOrderAndRevocationIndependentlyOfSlug() {
        let original = ExportedChatFolderLink(title: "News", link: "https://t.me/addlist/key",
                                              peerIds: [groupId, channelId], isRevoked: false)
        var copy = original
        copy.isRevoked = true
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(copy.slug, "key")
        copy = original
        copy.peerIds.reverse()
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(original.peerIds, [groupId, channelId])
        copy = original
        copy.title = ""
        XCTAssertNotEqual(copy, original)
        copy = original
        copy.link = "key"
        XCTAssertEqual(copy.slug, original.slug)
        XCTAssertNotEqual(copy, original)
        copy.link = original.link
        XCTAssertEqual(copy, original)
    }

    func testFolderPreviewKeepsMembershipAndCountsSeparateAcrossPeerNamespaces() {
        let peers = [channel(username: "news"), group(.member)]
        let preview = ChatFolderLinkContents(localFilterId: 17, title: title, peers: peers,
                                             alreadyMemberPeerIds: [groupId], memberCounts: [channelId: 0, groupId: 22])
        XCTAssertEqual(preview.localFilterId, 17)
        XCTAssertEqual(preview.title, title)
        XCTAssertEqual(preview.peers.map(\.id), [channelId, groupId])
        XCTAssertEqual(preview.alreadyMemberPeerIds, [groupId])
        XCTAssertEqual(preview.memberCounts, [channelId: 0, groupId: 22])
        let joined = JoinChatFolderResult(folderId: 17, title: title, newChatCount: 1)
        XCTAssertEqual(joined.folderId, 17)
        XCTAssertEqual(joined.title, title)
        XCTAssertEqual(joined.newChatCount, 1)
    }

    func testPreviewCanLackLocalMetadataAndJoiningCanAddNoChats() {
        let preview = ChatFolderLinkContents(localFilterId: nil, title: nil, peers: [],
                                             alreadyMemberPeerIds: [], memberCounts: [:])
        XCTAssertNil(preview.localFilterId)
        XCTAssertNil(preview.title)
        XCTAssertTrue(preview.peers.isEmpty)
        XCTAssertTrue(preview.alreadyMemberPeerIds.isEmpty)
        XCTAssertTrue(preview.memberCounts.isEmpty)
        XCTAssertEqual(JoinChatFolderResult(folderId: 2, title: title, newChatCount: 0).newChatCount, 0)
    }

    private var shared: ChatListFilter {
        let data = ChatListFilterData(
            isShared: true, hasSharedLinks: true, categories: [.groups, .channels],
            excludeMuted: true, excludeRead: false, excludeArchived: true,
            includePeers: ChatListFilterIncludePeers(peers: [channelId, groupId], pinnedPeers: [groupId]),
            excludePeers: [PeerId(19)], color: .cyan
        )
        return .filter(id: 17, title: title, emoticon: "📚", data: data)
    }

    func testFolderCategoryConversionIgnoresUnrelatedDialogFlags() {
        for mask in Int32(0)...31 {
            let categories = ChatListFilterPeerCategories(apiFlags: mask | (1 << 11) | (1 << 28))
            XCTAssertEqual(categories.rawValue, mask)
            XCTAssertEqual(categories.apiFlags, mask)
        }
        XCTAssertEqual(ChatListFilterPeerCategories.all.apiFlags, 31)
        XCTAssertEqual(ChatListFilterPeerCategories(rawValue: 0x45).apiFlags, 5)
    }

    func testSharedFilterEncodesTypedTitleAndDecodesItBeforeLegacyText() throws {
        let encoded = try JSONEncoder().encode(shared)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["t"] as? Int, 1)
        XCTAssertEqual(object["categories"] as? Int, 12)
        XCTAssertEqual(object["excludeMuted"] as? Int, 1)
        XCTAssertEqual(object["excludeRead"] as? Int, 0)
        XCTAssertEqual(object["excludeArchived"] as? Int, 1)
        XCTAssertNil(object["title"])
        let rich = try XCTUnwrap(object["titleWithEntities"] as? [String: Any])
        XCTAssertEqual(rich["enableAnimations"] as? Bool, false)
        object["title"] = "Obsolete"
        let decoded = try JSONDecoder().decode(ChatListFilter.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded, shared)
    }

    func testFolderTitleDefaultsOnlyMissingOrNullAnimationPreferences() throws {
        let decoder = JSONDecoder()
        for json in [
            #"{"text":"Local","entities":[]}"#,
            #"{"text":"Local","entities":[],"enableAnimations":null}"#
        ] {
            let value = try decoder.decode(ChatFolderTitle.self, from: Data(json.utf8))
            XCTAssertEqual(value, ChatFolderTitle(text: "Local", entities: [], enableAnimations: true))
        }
        for json in [
            #"{"text":"Local"}"#,
            #"{"entities":[]}"#,
            #"{"text":"Local","entities":[],"enableAnimations":1}"#
        ] {
            XCTAssertThrowsError(try decoder.decode(ChatFolderTitle.self, from: Data(json.utf8)))
        }
    }

    func testLegacyFilterDefaultsToAnimatedUnsharedTitleAndRequiresPeerLists() throws {
        let json = """
        {"id":9,"title":"Old","categories":16,"excludeMuted":0,"excludeRead":-1,"excludeArchived":0,
         "includePeers":[42,43],"pinnedPeers":[43],"excludePeers":[44]}
        """
        let decoded = try JSONDecoder().decode(ChatListFilter.self, from: Data(json.utf8))
        guard case let .filter(id, name, icon, data) = decoded else { return XCTFail("Expected custom filter") }
        XCTAssertEqual(id, 9)
        XCTAssertEqual(name, ChatFolderTitle(text: "Old", entities: [], enableAnimations: true))
        XCTAssertNil(icon)
        XCTAssertFalse(data.isShared)
        XCTAssertFalse(data.hasSharedLinks)
        XCTAssertNil(data.color)
        XCTAssertEqual(data.categories, .bots)
        XCTAssertTrue(data.excludeRead)
        XCTAssertEqual(data.includePeers.peers, [PeerId(42), PeerId(43)])
        XCTAssertEqual(data.includePeers.pinnedPeers, [PeerId(43)])
        XCTAssertEqual(data.excludePeers, [PeerId(44)])
        let incomplete = json.replacingOccurrences(of: "[44]", with: "null")
        XCTAssertThrowsError(try JSONDecoder().decode(ChatListFilter.self, from: Data(incomplete.utf8)))
    }

    func testUpdateNormalizationFollowsLocalFiltersAndPreservesValidCounts() throws {
        typealias Update = ChatListFiltersState.ChatListFilterUpdates
        var state = try JSONDecoder().decode(ChatListFiltersState.self, from: Data(#"{"filters":[]}"#.utf8))
        XCTAssertEqual(state, .default)
        state.normalize()
        state.filters = [.allChats, shared]
        state.remoteFilters = [.allChats]
        state.displayTags = true
        state.remoteDisplayTags = false
        let current = Update(folderId: 17, timestamp: 500, peerIds: [channelId, groupId],
                             memberCounts: [.init(id: groupId, count: 22), .init(id: channelId, count: 0)])
        let obsolete = Update(folderId: 18, timestamp: 501, peerIds: [groupId], memberCounts: [])
        state.updates = [obsolete, current]
        var restored = try JSONDecoder().decode(ChatListFiltersState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored, state)
        restored.normalize()
        XCTAssertEqual(restored.updates, [current])
        restored.remoteFilters = restored.filters
        restored.filters = [.allChats]
        restored.normalize()
        XCTAssertTrue(restored.updates.isEmpty)
        XCTAssertEqual(restored.remoteFilters, [.allChats, shared])
    }

    func testFeaturedFoldersMigrateLegacyTitlesAndNormalizeSeenFlag() throws {
        let json = """
        {"isSeen":2,"filters":[{"title":"Old","description":"Unread","categories":3,
        "excludeMuted":0,"excludeRead":1,"excludeArchived":1,"includePeers":[8],"pinnedPeers":[8],
        "excludePeers":[9],"isShared":true,"hasSharedLinks":true,"color":4}]}
        """
        var state = try JSONDecoder().decode(ChatListFiltersFeaturedState.self, from: Data(json.utf8))
        XCTAssertTrue(state.isSeen)
        let first = try XCTUnwrap(state.filters.first)
        XCTAssertEqual(first.description, "Unread")
        XCTAssertEqual(first.title, ChatFolderTitle(text: "Old", entities: [], enableAnimations: true))
        XCTAssertEqual(first.data.categories, [.contacts, .nonContacts])
        XCTAssertFalse(first.data.isShared)
        XCTAssertFalse(first.data.hasSharedLinks)
        XCTAssertNil(first.data.color)
        state.filters[0].title = title
        state.isSeen = false
        let encoded = try JSONEncoder().encode(state)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["isSeen"] as? Int, 0)
        XCTAssertEqual(try JSONDecoder().decode(ChatListFiltersFeaturedState.self, from: encoded), state)
    }
}

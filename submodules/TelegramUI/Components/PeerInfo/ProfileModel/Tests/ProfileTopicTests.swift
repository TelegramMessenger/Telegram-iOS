import XCTest
@testable import ProfileModel

/// A forum topic's profile (slice 5d, M §7): its link and the private-share comment only (`PeerInfoProfileItems.swift:
/// 642-686`), no group sections.
final class ProfileTopicTests: XCTestCase {
    private func snapshot(group: ProfileGroupSnapshot) -> ProfileSnapshot {
        var s = ProfileSnapshot(
            title: "Wrefqq",
            statusText: "",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [.mute(isMuted: false), .search],
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: false,
            isScam: false,
            isBlocked: false,
            phone: nil,
            usernames: nil,
            birthday: nil,
            about: nil,
            note: nil,
            headerHasMore: false,
            canReport: false,
            hasEncryptionKey: false
        )
        s.group = group
        return s
    }

    private func topic(isPublic: Bool) -> ProfileTopic {
        return ProfileTopic(threadId: 5, title: "Wrefqq", icon: .letter("W", color: 0x6FB9F0), link: profileTopicLink(username: isPublic ? "myforum" : nil, channelId: 123, threadId: 5), isPublic: isPublic, canEdit: true)
    }

    /// Today's link: the username's, else the private `c/<id>` form, then the thread.
    func test_topicLink_publicAndPrivate() {
        XCTAssertEqual(profileTopicLink(username: "myforum", channelId: 123, threadId: 5), "https://t.me/myforum/5")
        XCTAssertEqual(profileTopicLink(username: nil, channelId: 123, threadId: 5), "https://t.me/c/123/5")
    }

    func test_topicContent_publicLinkOnly() {
        var group = ProfileGroupSnapshot(isForum: true, description: "About")
        group.topic = self.topic(isPublic: true)
        let c = profileContent(self.snapshot(group: group))
        XCTAssertEqual(c.infoRows, [.topicLink("https://t.me/myforum/5")])
        XCTAssertNil(c.infoFooter)
    }

    func test_topicContent_privateLinkWithComment() {
        var group = ProfileGroupSnapshot(isForum: true)
        group.topic = self.topic(isPublic: false)
        let c = profileContent(self.snapshot(group: group))
        XCTAssertEqual(c.infoRows, [.topicLink("https://t.me/c/123/5")])
        XCTAssertEqual(c.infoFooter, .privateShareLinkInfo)
    }

    /// No community card, Balance, Group Settings, Add Members or short list on a topic.
    func test_topicContent_noGroupSections() {
        var group = ProfileGroupSnapshot(isForum: true, showsCommunityCard: true, isAdminOrOwner: true, showsBalance: true, canAddMembers: true, members: .short([1, 2]))
        group.topic = self.topic(isPublic: true)
        let c = profileContent(self.snapshot(group: group))
        XCTAssertEqual(c.sections, [])
        XCTAssertEqual(c.leadingCards, [])
    }

    /// Today's link row: the tap shares the link, the long press copies it, the icon shows the topic's QR.
    func test_topicLinkRow_interaction() {
        let interaction = profileRowInteraction(.topicLink("https://t.me/myforum/5"), context: ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: false, canTranslateBio: false))
        XCTAssertEqual(interaction.tap, .perform(.shareTopicLink))
        XCTAssertEqual(interaction.menu, [.item(ProfileMenuItem(kind: .copyGroupLink, action: .copyTopicLink))])
        XCTAssertEqual(interaction.iconAction, .showQrCode)
    }

    /// The topic's icon takes the tap only as a custom emoji (today's `emojiTapped`: the pack's toast); General's and a
    /// letter do nothing (slice 5d review I1).
    func test_topicAvatarTap_emojiOpensPack() {
        XCTAssertEqual(profileTopicAvatarTap(.emoji(fileId: 7)), .openTopicIconPack)
        XCTAssertNil(profileTopicAvatarTap(.general))
        XCTAssertNil(profileTopicAvatarTap(.letter("W", color: 0)))
    }
}

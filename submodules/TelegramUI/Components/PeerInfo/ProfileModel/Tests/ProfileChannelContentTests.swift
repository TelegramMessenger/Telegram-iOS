import XCTest
@testable import ProfileModel

/// A broadcast channel's rows at rest (slice 6a, N §3; `PeerInfoProfileItems.swift:630-884`): the community card, the
/// link, the description or a fake or scam warning, the verification comment; Administrators, Subscribers, Member
/// Requests, Balance and Channel Settings for those allowed; the Direct Messages card for `manageDirect`.
final class ProfileChannelContentTests: XCTestCase {
    private func snapshot(isFake: Bool = false, isScam: Bool = false, hasVerification: Bool = false, channel: ProfileChannelSnapshot) -> ProfileSnapshot {
        var s = ProfileSnapshot(
            title: "Channel",
            statusText: "1 200 subscribers",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [.mute(isMuted: false), .search, .leave, .more],
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: isFake,
            isScam: isScam,
            isBlocked: false,
            phone: nil,
            usernames: nil,
            birthday: nil,
            about: nil,
            note: nil,
            headerHasMore: true,
            canReport: false,
            hasEncryptionKey: false
        )
        s.hasVerification = hasVerification
        s.channel = channel
        return s
    }

    private var publicLink: ProfileUsernames {
        return ProfileUsernames(main: "news", additional: [])
    }

    /// A subscriber: the link and the description; no admin rows.
    func test_channelContent_subscriber() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(link: self.publicLink, description: "About")))
        XCTAssertEqual(c.infoRows, [.groupLink(main: "news", additional: []), .channelDescription("About")])
        XCTAssertEqual(c.sections, [])
    }

    /// An admin who may ban users (or the owner): Administrators, Subscribers, Member Requests (with requests), then
    /// Channel Settings (any admin).
    func test_channelContent_adminBanUsers() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(link: self.publicLink, canViewMembers: true, adminCount: 3, memberCount: 1200, requestCount: 2, showsSettings: true)))
        XCTAssertEqual(c.sections, [ProfileSection(id: .channelMembers, header: nil, rows: [.channelAdmins(count: 3), .channelSubscribers(count: 1200), .memberRequests(count: 2), .channelSettings], footer: nil)])
    }

    /// Any admin with revenue: Balance before Channel Settings; no member rows without `banUsers`.
    func test_channelContent_adminWithRevenue() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(showsBalance: true, showsSettings: true)))
        XCTAssertEqual(c.sections.first?.rows, [.peerBalance, .channelSettings])
    }

    /// `manageDirect` on a channel with direct messages: the card in its own section, last.
    func test_channelContent_manageDirect_dmCard() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(showsSettings: true, showsDirectMessagesCard: true)))
        XCTAssertEqual(c.sections.last, ProfileSection(id: .directMessages, header: nil, rows: [.directMessagesCard], footer: nil))
    }

    /// The card waits for the cached data, as today's (inside `if let cachedData`, PIT:869-882).
    func test_channelContent_dmCardWaitsForCachedData() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(hasCachedData: false, showsDirectMessagesCard: true)))
        XCTAssertEqual(c.sections, [])
    }

    /// A private channel has no link row (its invite link is never shown at rest).
    func test_channelContent_private_noLink() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(link: nil, description: "About")))
        XCTAssertEqual(c.infoRows, [.channelDescription("About")])
    }

    /// A fake (or scam) channel shows today's channel warning in the description's place; nothing without the cached data.
    func test_channelContent_fakeWarning() {
        XCTAssertEqual(profileContent(self.snapshot(isFake: true, channel: ProfileChannelSnapshot(description: "About"))).infoRows, [.fakeChannelWarning(canCopy: true)])
        XCTAssertEqual(profileContent(self.snapshot(isScam: true, channel: ProfileChannelSnapshot(description: "About"))).infoRows, [.scamChannelWarning(canCopy: true)])
        XCTAssertEqual(profileContent(self.snapshot(isFake: true, channel: ProfileChannelSnapshot(description: ""))).infoRows, [.fakeChannelWarning(canCopy: false)])
        XCTAssertEqual(profileContent(self.snapshot(channel: ProfileChannelSnapshot(hasCachedData: false, description: "About"))).infoRows, [])
    }

    /// Today's order: the community card first, the verification comment under the info card.
    func test_channelContent_order() {
        let c = profileContent(self.snapshot(hasVerification: true, channel: ProfileChannelSnapshot(link: self.publicLink, description: "About", showsCommunityCard: true)))
        XCTAssertEqual(c.leadingCards, [.community])
        XCTAssertEqual(c.infoFooter, .verification)
    }

    /// The rows' taps: today's screens (the group's actions, reused), Settings into edit mode, the card into the direct
    /// messages' chat; the description and the warnings copy the description.
    func test_channelRows_interactions() {
        XCTAssertEqual(profileSectionRowInteraction(.channelAdmins(count: 1))?.tap, .perform(.openGroupAdmins))
        XCTAssertEqual(profileSectionRowInteraction(.channelSubscribers(count: 1))?.tap, .perform(.openGroupMembersList))
        XCTAssertEqual(profileSectionRowInteraction(.memberRequests(count: 1))?.tap, .perform(.openGroupMemberRequests))
        XCTAssertEqual(profileSectionRowInteraction(.channelSettings)?.tap, .perform(.editProfile))
        // The card opens its chat as today's `openChat(peerId)` (keepStack .always), not the Message button's (6d review I1).
        XCTAssertEqual(profileSectionRowInteraction(.directMessagesCard)?.tap, .perform(.openPersonalChannel))
        let context = ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: false, canTranslateBio: false)
        XCTAssertEqual(profileRowInteraction(.channelDescription("About"), context: context).menu, [.item(ProfileMenuItem(kind: .copyDescription, action: .copyBio))])
        XCTAssertEqual(profileRowInteraction(.fakeChannelWarning(canCopy: true), context: context).menu, [.item(ProfileMenuItem(kind: .copyDescription, action: .copyBio))])
    }

    /// A warning over an empty description has no menu (today's bio menu guards on an empty bio; 6a review M3).
    func test_channelRows_warningWithoutDescription_noMenu() {
        let context = ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: false, canTranslateBio: false)
        XCTAssertEqual(profileRowInteraction(.fakeChannelWarning(canCopy: false), context: context).menu, [])
        XCTAssertEqual(profileRowInteraction(.scamChannelWarning(canCopy: false), context: context).menu, [])
    }

    /// Administrators, Subscribers, Balance and Settings wait for the cached data, as today's (all inside `if let
    /// cachedData`, PIT:783-866; 6a review M1).
    func test_channelContent_memberRowsWaitForCachedData() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(hasCachedData: false, canViewMembers: true, showsBalance: true, showsSettings: true)))
        XCTAssertEqual(c.sections, [])
    }

    /// A zero (or unknown) count shows nothing, as today's `count == 0 ? ""` (PIT:787-797; 6a review M2).
    func test_channelContent_zeroCountsShowNothing() {
        let c = profileContent(self.snapshot(channel: ProfileChannelSnapshot(canViewMembers: true, adminCount: 0, memberCount: 0)))
        XCTAssertEqual(c.sections.first?.rows, [.channelAdmins(count: nil), .channelSubscribers(count: nil)])
    }
}

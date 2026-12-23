import XCTest
@testable import ProfileModel

/// A broadcast channel's More menu (slice 6b, N §4a; `PeerInfoScreenPerformButtonAction.swift:452-482`, `:921-1111`).
final class ProfileChannelMenuTests: XCTestCase {
    private func kinds(_ entries: [ProfileMenuEntry]) -> [String] {
        return entries.map { entry in
            switch entry {
            case .separator:
                return "-"
            case let .item(item):
                return "\(item.kind)\(item.isDestructive ? "!" : "")"
            }
        }
    }

    private func channel(isOwner: Bool = false, isAdmin: Bool = false, isMember: Bool = true, hasCachedData: Bool = true, canEditStories: Bool = false, canViewStats: Bool = false, translationHidden: Bool = false, canSetAutoDelete: Bool = false, canClearForEveryone: Bool = false, leaveInHeader: Bool = true, canDeleteHistory: Bool = false, starGiftsAvailable: Bool = false, searchInMore: Bool = false, showsViewDiscussion: Bool = false) -> ProfileGroupMenuInput {
        var input = ProfileGroupMenuInput(isLegacy: false, isOwner: isOwner, isAdmin: isAdmin, isMember: isMember, hasCachedData: hasCachedData, canEditStories: canEditStories, canViewStats: canViewStats, translationHidden: translationHidden, canSetAutoDelete: canSetAutoDelete, autoDeleteSeconds: nil, canClearForMe: false, canClearForEveryone: canClearForEveryone, leaveInHeader: leaveInHeader, canDeleteHistory: canDeleteHistory)
        input.isBroadcast = true
        input.starGiftsAvailable = starGiftsAvailable
        input.searchInMore = searchInMore
        input.showsViewDiscussion = showsViewDiscussion
        return input
    }

    /// A subscriber: Send a Gift (gifts available), Boost Channel, Translate, Report; Leave sits in the header.
    func test_channelMore_subscriber() {
        XCTAssertEqual(self.kinds(profileGroupMoreMenu(self.channel(translationHidden: true, starGiftsAvailable: true))), ["sendGift", "boostChannel", "translate", "report"])
    }

    /// A subscriber whose header folds Search and Leave (Live Stream and Discuss take the row): Search first, then the
    /// subscriber's items, then a destructive Leave Channel after a separator (6b review minor 2).
    func test_channelMore_subscriberLeaveFolded() {
        let menu = profileGroupMoreMenu(self.channel(leaveInHeader: false, starGiftsAvailable: true, searchInMore: true))
        XCTAssertEqual(self.kinds(menu), ["searchInChat", "sendGift", "boostChannel", "report", "-", "leaveChannel!"])
    }

    /// A non-member (or banned): Boost and Report only, no Leave, no Clear.
    func test_channelMore_nonMember() {
        XCTAssertEqual(self.kinds(profileGroupMoreMenu(self.channel(isMember: false, leaveInHeader: false))), ["boostChannel", "report"])
    }

    /// An admin: Archived Stories, Statistics, Auto-Delete (with changeInfo), Clear (when the server allows), then a
    /// destructive Leave Channel after a separator; no Report.
    func test_channelMore_admin() {
        let menu = profileGroupMoreMenu(self.channel(isAdmin: true, canEditStories: true, canViewStats: true, canSetAutoDelete: true, canClearForEveryone: true, leaveInHeader: false))
        XCTAssertEqual(self.kinds(menu), ["boostChannel", "archivedStories", "statistics", "autoDelete(current: nil)", "clearMessages", "-", "leaveChannel!"])
    }

    /// The owner: never Delete Channel in More (only the edit row), unlike a supergroup's Delete Group.
    func test_channelMore_owner_noDeleteChannel() {
        let menu = profileGroupMoreMenu(self.channel(isOwner: true, leaveInHeader: false, canDeleteHistory: true))
        XCTAssertFalse(self.kinds(menu).contains("deleteGroup!"))
        XCTAssertEqual(self.kinds(menu).last, "leaveChannel!")
    }

    /// The header's folded Search, then View Discussion when the row has no Discuss, before the channel's items.
    func test_channelMore_foldedSearchAndViewDiscussion() {
        let menu = profileGroupMoreMenu(self.channel(searchInMore: true, showsViewDiscussion: true))
        XCTAssertEqual(Array(self.kinds(menu).prefix(2)), ["searchInChat", "viewDiscussion"])
        guard case let .item(search) = menu[0], case let .item(discussion) = menu[1] else {
            return XCTFail("no items")
        }
        XCTAssertEqual(search.action, .searchInChat)
        XCTAssertEqual(discussion.action, .openDiscussion)
    }

    /// A broadcast's Clear Messages: Delete for Everyone only (never "for me").
    func test_channelMore_clearForEveryoneOnly() {
        let menu = profileGroupMoreMenu(self.channel(isAdmin: true, canClearForEveryone: true))
        guard case let .item(clear)? = menu.first(where: { if case let .item(item) = $0 { return item.kind == .clearMessages } else { return false } }) else {
            return XCTFail("no Clear")
        }
        XCTAssertEqual(self.kinds(clear.submenu ?? []), ["back", "-", "clearGroupConfirmationTitle", "deleteMessagesForEveryone!"])
    }

    /// The auto-delete submenu's info is the channel's (`PeerInfo_ChannelAutoDeleteInfo`).
    func test_channelMore_autoDeleteInfoIsTheChannels() {
        let menu = profileGroupMoreMenu(self.channel(isAdmin: true, canSetAutoDelete: true))
        guard case let .item(autoDelete)? = menu.first(where: { if case let .item(item) = $0, case .autoDelete = item.kind { return true } else { return false } }) else {
            return XCTFail("no Auto-Delete")
        }
        XCTAssertTrue(self.kinds(autoDelete.submenu ?? []).contains("channelAutoDeleteInfo"))
    }

    /// A similar channel's preview (N §4e, PIS:1402-1436): Open, then Join, offered even when subscribed (today's); a
    /// Groups in Common chat: Open only. A similar bot: Open only (ruled: today's Join there joins a user as a channel).
    func test_chatPreviewMenu_similarChannelOffersJoin() {
        let similarChannel = profileChatPreviewMenu(peerId: 7, isRecommended: true, isChannel: true)
        XCTAssertEqual(self.kinds(similarChannel), ["openPreviewedChat", "joinSimilarChannel"])
        guard case let .item(open) = similarChannel[0], case let .item(join) = similarChannel[1] else {
            return XCTFail("no items")
        }
        XCTAssertEqual(open.action, .openPreviewedChat(peerId: 7))
        XCTAssertEqual(join.action, .joinSimilarChannel(peerId: 7))
        XCTAssertEqual(self.kinds(profileChatPreviewMenu(peerId: 7, isRecommended: false, isChannel: true)), ["openPreviewedChat"])
        XCTAssertEqual(self.kinds(profileChatPreviewMenu(peerId: 7, isRecommended: true, isChannel: false)), ["openPreviewedChat"])
    }
}

import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// Added's sources' channel counts (layer 237): a folder's rules for a broadcast channel, and the archive's count.
final class FeedChannelCountsTests: XCTestCase {
    private func channel(_ id: Int64, archived: Bool = false, muted: Bool = false, inNews: Bool = false) -> FeedStoredChannel {
        return FeedStoredChannel(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), isArchived: archived, isMuted: muted, isInNews: inNews)
    }

    private func folder(categories: ChatListFilterPeerCategories = [], excludeMuted: Bool = false, excludeRead: Bool = false, excludeArchived: Bool = false, include: [FeedStoredChannel] = [], pinned: [FeedStoredChannel] = [], exclude: [FeedStoredChannel] = []) -> ChatListFilterData {
        return ChatListFilterData(isShared: false, hasSharedLinks: false, categories: categories, excludeMuted: excludeMuted, excludeRead: excludeRead, excludeArchived: excludeArchived, includePeers: ChatListFilterIncludePeers(peers: (include + pinned).map(\.peerId), pinnedPeers: pinned.map(\.peerId)), excludePeers: exclude.map(\.peerId), color: nil)
    }

    // The channels category takes every channel; another category none.
    func testTheChannelsCategory() {
        let channel = self.channel(1)
        XCTAssertTrue(feedFolderIncludesChannel(self.folder(categories: .channels), channel: channel))
        XCTAssertFalse(feedFolderIncludesChannel(self.folder(categories: [.groups, .contacts, .nonContacts, .bots]), channel: channel))
    }

    // An included channel is in the folder without the category; an excluded one is out with it.
    func testIncludedAndExcludedChannels() {
        let channel = self.channel(1)
        XCTAssertTrue(feedFolderIncludesChannel(self.folder(include: [channel]), channel: channel))
        XCTAssertFalse(feedFolderIncludesChannel(self.folder(categories: .channels, exclude: [channel]), channel: channel))
    }

    // The archive's channels count only while the folder takes the archive, an included one too (the folder's view
    // never reads the archive otherwise); a pinned one always.
    func testTheArchiveCountsOnlyWhileTheFolderTakesIt() {
        let archived = self.channel(1, archived: true)
        XCTAssertTrue(feedFolderIncludesChannel(self.folder(categories: .channels), channel: archived))
        XCTAssertFalse(feedFolderIncludesChannel(self.folder(categories: .channels, excludeArchived: true), channel: archived))
        XCTAssertFalse(feedFolderIncludesChannel(self.folder(excludeArchived: true, include: [archived]), channel: archived))
        XCTAssertTrue(feedFolderIncludesChannel(self.folder(excludeArchived: true, pinned: [archived]), channel: archived))
    }

    // "Exclude muted" leaves out a muted channel the category brought, not one included by name.
    func testExcludeMutedSparesIncludedChannels() {
        let muted = self.channel(1, muted: true)
        XCTAssertFalse(feedFolderIncludesChannel(self.folder(categories: .channels, excludeMuted: true), channel: muted))
        XCTAssertTrue(feedFolderIncludesChannel(self.folder(excludeMuted: true, include: [muted]), channel: muted))
        XCTAssertTrue(feedFolderIncludesChannel(self.folder(categories: .channels, excludeMuted: true), channel: self.channel(2)))
    }

    // "Exclude read" changes with every read: the count ignores it.
    func testExcludeReadIsIgnored() {
        XCTAssertTrue(feedFolderIncludesChannel(self.folder(categories: .channels, excludeRead: true), channel: self.channel(1)))
    }

    // The archive's count leaves out channels added to News; folders keep their order, All Chats aside.
    func testCounts() {
        let a = self.channel(1)
        let b = self.channel(2, archived: true)
        let c = self.channel(3, archived: true, inNews: true)
        let title = ChatFolderTitle(text: "News", entities: [], enableAnimations: true)
        let filters: [ChatListFilter] = [
            .allChats,
            .filter(id: 4, title: title, emoticon: nil, data: self.folder(categories: .channels, excludeArchived: true)),
            .filter(id: 2, title: title, emoticon: nil, data: self.folder(categories: .channels)),
            .filter(id: 3, title: title, emoticon: nil, data: self.folder(categories: .groups))
        ]
        let counts = feedChannelCounts(channels: [a, b, c], filters: filters)
        XCTAssertEqual(counts.archivedChannelCount, 1)
        XCTAssertEqual(counts.folders.map(\.id), [4, 2, 3])
        XCTAssertEqual(counts.folders.map(\.channelCount), [1, 3, 0])
        XCTAssertEqual(counts.folders.map(\.showsUnreadOnly), [false, false, false])
    }

    // A folder of unread chats says so: News does not offer it as a source.
    func testAnUnreadOnlyFolderIsMarked() {
        let title = ChatFolderTitle(text: "Unread", entities: [], enableAnimations: true)
        let filters: [ChatListFilter] = [
            .filter(id: 2, title: title, emoticon: nil, data: self.folder(categories: .channels, excludeRead: true)),
            .filter(id: 3, title: title, emoticon: nil, data: self.folder(categories: .channels, excludeMuted: true, excludeArchived: true))
        ]
        let counts = feedChannelCounts(channels: [self.channel(1)], filters: filters)
        XCTAssertEqual(counts.folders.map(\.showsUnreadOnly), [true, false])
    }
}

import XCTest
import Postbox
import TelegramCore
import ChatMessageItemCommon

/// The media viewer's ⋯ menu offers Edit when the chat's own Edit would edit the message once the viewer opens it in
/// its chat: the chat's rule, for a message of the chat's history (not a scheduled or quick reply) whose chat the
/// message can still be edited in (not a group that moved to a supergroup), shown with media of its own (not a link
/// preview's).
final class ChatMessageGalleryEditingTests: XCTestCase {
    private let limits = EngineConfiguration.Limits(LimitsConfiguration.defaultValue)

    private var recentTimestamp: Int32 {
        return Int32(Date().timeIntervalSince1970) - 60
    }

    private var expiredTimestamp: Int32 {
        return Int32(Date().timeIntervalSince1970) - self.limits.maxMessageEditingInterval - 60
    }

    private let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

    private func canEdit(_ message: Message) -> Bool {
        return canEditMessageFromMediaGallery(accountPeerId: accountPeerIdForTests, limitsConfiguration: self.limits, message: message)
    }

    private func makeLegacyGroup(migrated: Bool) -> TelegramGroup {
        return TelegramGroup(
            id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(700)),
            title: "Group",
            photo: [],
            participantCount: 2,
            role: .member,
            membership: .Member,
            flags: [],
            defaultBannedRights: nil,
            migrationReference: migrated ? TelegramGroupToChannelMigrationReference(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(701)), accessHash: 0) : nil,
            creationDate: 0,
            version: 0
        )
    }

    func testOwnRecentPhotoIsEditable() {
        let message = makeMessage(peer: makeUser(id: 2), author: makeUser(id: 1), timestamp: self.recentTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertTrue(self.canEdit(message))
    }

    func testOwnPhotoPastTheEditTimeLimitIsNotEditable() {
        let message = makeMessage(peer: makeUser(id: 2), author: makeUser(id: 1), timestamp: self.expiredTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertFalse(self.canEdit(message))
    }

    /// Saved Messages lift the time limit in the chat too.
    func testOwnOldPhotoInSavedMessagesIsEditable() {
        let me = makeUser(id: 1)
        let message = makeMessage(peer: me, author: me, timestamp: self.expiredTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertTrue(self.canEdit(message))
    }

    func testSomebodyElsesPhotoIsNotEditable() {
        let message = makeMessage(peer: makeUser(id: 2), author: makeUser(id: 2), timestamp: self.recentTimestamp, isOutgoing: false, media: [self.photo])
        XCTAssertFalse(self.canEdit(message))
    }

    func testForwardedPhotoIsNotEditable() {
        let message = makeMessage(peer: makeUser(id: 2), author: makeUser(id: 1), timestamp: self.recentTimestamp, isOutgoing: true, media: [self.photo], forwardInfo: makeForwardInfo(author: makeUser(id: 3), authorSignature: nil, date: self.recentTimestamp, isImported: false))
        XCTAssertFalse(self.canEdit(message))
    }

    func testPhotoInASecretChatIsNotEditable() {
        let message = makeMessage(peer: makeSecretChat(id: 9, with: 2), author: makeUser(id: 1), timestamp: self.recentTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertFalse(self.canEdit(message))
    }

    /// The chat edits a scheduled message in the scheduled messages' chat, which the viewer does not open.
    func testScheduledPhotoIsNotEditableFromTheViewer() {
        let peer = makeUser(id: 2)
        let message = makeMessage(namespace: Namespaces.Message.ScheduledCloud, peer: peer, author: makeUser(id: 1), timestamp: self.recentTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertTrue(canEditMessage(accountPeerId: accountPeerIdForTests, limitsConfiguration: self.limits, message: message))
        XCTAssertFalse(self.canEdit(message))
    }

    /// A quick reply is edited in the business quick replies' chat, which the viewer does not open either.
    func testQuickReplyPhotoIsNotEditableFromTheViewer() {
        let me = makeUser(id: 1)
        let message = makeMessage(namespace: Namespaces.Message.QuickReplyCloud, peer: me, author: me, timestamp: self.recentTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertTrue(canEditMessage(accountPeerId: accountPeerIdForTests, limitsConfiguration: self.limits, message: message))
        XCTAssertFalse(self.canEdit(message))
    }

    /// A text message's link preview photo opens in the viewer as well, but it is not the message's own: the chat's
    /// Edit edits the text.
    func testOwnTextMessagesLinkPreviewPhotoIsNotEditableFromTheViewer() {
        let content = TelegramMediaWebpageLoadedContent(
            url: "https://telegram.org/", displayUrl: "telegram.org", hash: 0, type: "photo", websiteName: nil,
            title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
            isMediaLargeByDefault: nil, imageIsVideoCover: false, image: self.photo, file: nil, story: nil,
            attributes: [], instantPage: nil
        )
        let webpageId = MediaId(namespace: Namespaces.Media.CloudWebpage, id: 1)
        let webpage = TelegramMediaWebpage(webpageId: webpageId, content: .Loaded(content))
        let message = makeMessage(
            peer: makeUser(id: 2), author: makeUser(id: 1), timestamp: self.recentTimestamp, isOutgoing: true,
            media: [webpage]
        )
        XCTAssertTrue(canEditMessage(
            accountPeerId: accountPeerIdForTests, limitsConfiguration: self.limits, message: message
        ))
        XCTAssertFalse(self.canEdit(message))
    }

    /// The chat offers no Edit for a group's history from before it became a supergroup.
    func testPhotoInAGroupThatMovedToASupergroupIsNotEditable() {
        let message = makeMessage(peer: self.makeLegacyGroup(migrated: true), author: makeUser(id: 1), timestamp: self.recentTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertFalse(self.canEdit(message))
    }

    func testPhotoInABasicGroupIsEditable() {
        let message = makeMessage(peer: self.makeLegacyGroup(migrated: false), author: makeUser(id: 1), timestamp: self.recentTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertTrue(self.canEdit(message))
    }

    /// A channel's own post: the channel's edit right lifts the time limit, as in the chat.
    func testOldChannelPostIsEditableWithTheEditRight() {
        let channel = makeChannel(id: 800, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [.isCreator])
        let message = makeMessage(peer: channel, author: channel, timestamp: self.expiredTimestamp, isOutgoing: true, media: [self.photo])
        XCTAssertTrue(self.canEdit(message))
    }
}

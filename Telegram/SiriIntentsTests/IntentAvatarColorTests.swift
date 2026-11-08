import Foundation
import UIKit
import XCTest
import Postbox
import TelegramCore
import AvatarPlaceholderColors
import AvatarPlaceholderColorsTestSupport
@testable import IntentsExtensionLib

/// The placeholder avatars the Siri intents extension gives the widget's chat picker have the app's colour
/// (`AvatarPlaceholderColors`, which `AvatarNode` uses), and are cached per colour (issue #196).
final class IntentAvatarColorTests: XCTestCase {
    private let noColorOptions = EngineAvailableColorOptions(hash: 0, options: [])

    private func channel(_ id: Int64, isGroup: Bool, nameColor: PeerNameColor?) -> TelegramChannel {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, title: "Alpha Beta", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: isGroup ? .group(TelegramChannelGroupInfo(flags: [])) : .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(_ id: Int64) -> TelegramGroup {
        return TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id)), title: "Alpha Beta", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func user(_ id: Int64, nameColor: PeerColor?) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, firstName: "Alice", lastName: "Bob", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private var peers: [Peer] {
        return [
            self.group(4001),
            self.group(12),
            self.channel(10, isGroup: true, nameColor: PeerNameColor(rawValue: 4)),
            self.channel(1_987_654_321, isGroup: true, nameColor: PeerNameColor(rawValue: 0)),
            self.channel(1_234_567_895, isGroup: false, nameColor: PeerNameColor(rawValue: 9)),
            self.channel(1_234_567_896, isGroup: true, nameColor: nil),
            self.user(17, nameColor: .preset(PeerNameColor(rawValue: 6))),
            self.user(17, nameColor: .collectible(PeerCollectibleColor(collectibleId: 1, giftEmojiFileId: 2, backgroundEmojiId: 3, accentColor: 0x40a920, colors: [0x40a920], darkAccentColor: nil, darkColors: nil)))
        ]
    }

    func testThePlaceholderHasTheAppsColor() {
        for peer in self.peers {
            let expected = avatarPlaceholderGradientIndex(peer: EnginePeer(peer), availableReplyColors: self.noColorOptions)
            XCTAssertEqual(intentsAvatarGradientIndex(peer: peer, availableReplyColors: self.noColorOptions), expected, "\(peer.id)")
            let image = avatarViewLettersImage(size: CGSize(width: 50.0, height: 50.0), peer: peer, availableReplyColors: self.noColorOptions)!
            XCTAssertEqual(renderedAvatarPlaceholderGradientIndex(image), expected, "\(peer.id)")
        }
    }

    func testCachedPlaceholderIsPerColor() {
        let first = self.channel(10, isGroup: true, nameColor: PeerNameColor(rawValue: 0))
        let second = self.channel(10, isGroup: true, nameColor: PeerNameColor(rawValue: 4))
        XCTAssertEqual(first.displayLetters, second.displayLetters)
        XCTAssertNotEqual(
            intentsLettersAvatarCacheKey(letters: first.displayLetters, gradientIndex: intentsAvatarGradientIndex(peer: first, availableReplyColors: self.noColorOptions)),
            intentsLettersAvatarCacheKey(letters: second.displayLetters, gradientIndex: intentsAvatarGradientIndex(peer: second, availableReplyColors: self.noColorOptions))
        )
    }
}

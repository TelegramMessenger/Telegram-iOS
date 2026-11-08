import Foundation
import UIKit
import XCTest
import Postbox
import TelegramCore
import AccountContext
import AvatarNode
import AvatarPlaceholderColors
@testable import NotificationServiceExtensionLib

/// A peer without a photo has the same placeholder colour in its notifications as in the app (`AvatarNode`), groups
/// with a name colour of their own included (issue #196).
final class NotificationAvatarColorTests: XCTestCase {
    private let noColorOptions = EngineAvailableColorOptions(hash: 0, options: [])

    private func colorOptions(_ colors: [Int32: UInt32]) -> EngineAvailableColorOptions {
        return EngineAvailableColorOptions(hash: 1, options: colors.sorted(by: { $0.key < $1.key }).map { key, color in
            let pack = EngineAvailableColorOptions.MultiColorPack(colors: [color])
            return EngineAvailableColorOptions.Option(key: key, value: EngineAvailableColorOptions.ColorOptionPack(
                light: EngineAvailableColorOptions.ColorOption(palette: pack, background: pack, stories: nil),
                dark: nil,
                isHidden: false,
                requiredChannelMinBoostLevel: nil,
                requiredGroupMinBoostLevel: nil
            ))
        })
    }

    private func user(_ id: Int64, nameColor: PeerColor? = nil) -> TelegramUser {
        return TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)),
            accessHash: nil,
            firstName: "Alice",
            lastName: "Bob",
            username: nil,
            phone: nil,
            photo: [],
            botInfo: nil,
            restrictionInfo: nil,
            flags: [],
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nameColor,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: nil
        )
    }

    private func group(_ id: Int64) -> TelegramGroup {
        return TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id)), title: "Alpha Beta", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func channel(_ id: Int64, isGroup: Bool, nameColor: PeerNameColor? = nil) -> TelegramChannel {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, title: "Alpha Beta", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: isGroup ? .group(TelegramChannelGroupInfo(flags: [])) : .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func collectible(accentColor: UInt32) -> PeerColor {
        return .collectible(PeerCollectibleColor(collectibleId: 1, giftEmojiFileId: 2, backgroundEmojiId: 3, accentColor: accentColor, colors: [accentColor], darkAccentColor: nil, darkColors: nil))
    }

    /// What `AvatarNode` draws for `peer` without a photo. Without a context, as `setPeer(accountPeerId:postbox:…)` calls
    /// it; the context only changes presets above 13, which `testPresetsBeyondThePaletteFollowTheAccountsColorOptions`
    /// checks against `PeerNameColors`, as `setPeer(context:…)` reads them.
    private func appColors(_ peer: Peer) -> [UIColor] {
        return calculateAvatarColors(context: nil, explicitColorIndex: nil, peerId: peer.id, nameColor: EnginePeer(peer).nameColor, icon: .none, theme: nil)
    }

    private func extensionColors(_ peer: Peer, availableReplyColors: EngineAvailableColorOptions) -> [UIColor]? {
        return notificationAvatarGradientIndex(peer: peer, availableReplyColors: availableReplyColors).flatMap { avatarPlaceholderGradientColors[$0] }
    }

    private func assertSameColors(_ peers: [Peer], file: StaticString = #filePath, line: UInt = #line) {
        for peer in peers {
            XCTAssertEqual(self.extensionColors(peer, availableReplyColors: self.noColorOptions), self.appColors(peer), "\(peer.id)", file: file, line: line)
        }
    }

    func testPeersWithoutANameColorOfTheirOwn() {
        let ids: [Int64] = Array(1 ... 14) + [777000, 1_234_567_890, 5_000_000_013, 9_999_999_999]
        self.assertSameColors(ids.map { self.user($0) })
        self.assertSameColors(ids.map { self.group($0) })
        self.assertSameColors(ids.map { self.channel($0, isGroup: true) })
        self.assertSameColors(ids.map { self.channel($0, isGroup: false) })
    }

    func testGroupsAndChannelsWithANameColor() {
        for rawValue in Int32(0) ... 13 {
            // Ids whose own gradient differs from the colour's.
            let id = Int64(rawValue + 1) * 7 + 3
            self.assertSameColors([
                self.channel(id, isGroup: true, nameColor: PeerNameColor(rawValue: rawValue)),
                self.channel(id, isGroup: false, nameColor: PeerNameColor(rawValue: rawValue))
            ])
        }
    }

    func testUsersWithANameColor() {
        for rawValue in Int32(0) ... 13 {
            self.assertSameColors([self.user(Int64(rawValue + 1) * 7 + 3, nameColor: .preset(PeerNameColor(rawValue: rawValue)))])
        }
        for accentColor: UInt32 in [0xcc5049, 0xd67722, 0x955cdb, 0x40a920, 0x309eba, 0x368ad1, 0xc7508b] {
            self.assertSameColors([self.user(3, nameColor: self.collectible(accentColor: accentColor))])
        }
    }

    /// A preset above 13 takes its gradient from its colour in the account's options, as `AvatarNode` does through
    /// `AccountContext.peerNameColors`.
    func testPresetsBeyondThePaletteFollowTheAccountsColorOptions() {
        let options = self.colorOptions([0: 0xcc5049, 14: 0xcc5049, 15: 0x40a920, 16: 0x955cdb])
        let peerNameColors = PeerNameColors.with(availableReplyColors: options, availableProfileColors: self.noColorOptions)
        for rawValue: Int32 in [14, 15, 16, 17] {
            let color = PeerNameColor(rawValue: rawValue)
            let expected = avatarPlaceholderGradientIndex(color: peerNameColors.get(color).main)
            XCTAssertEqual(notificationAvatarGradientIndex(peer: self.channel(3, isGroup: true, nameColor: color), availableReplyColors: options), expected, "\(rawValue)")
            XCTAssertEqual(notificationAvatarGradientIndex(peer: self.user(3, nameColor: .preset(color)), availableReplyColors: options), expected, "\(rawValue)")
        }
        XCTAssertEqual(notificationAvatarGradientIndex(peer: self.user(3, nameColor: .preset(PeerNameColor(rawValue: 14))), availableReplyColors: options), 0)
        XCTAssertEqual(notificationAvatarGradientIndex(peer: self.user(3, nameColor: .preset(PeerNameColor(rawValue: 15))), availableReplyColors: options), 3)
        XCTAssertEqual(notificationAvatarGradientIndex(peer: self.user(3, nameColor: .preset(PeerNameColor(rawValue: 16))), availableReplyColors: options), 2)
        // Not in the options: `PeerNameColors`' fallback blue.
        XCTAssertEqual(notificationAvatarGradientIndex(peer: self.user(3, nameColor: .preset(PeerNameColor(rawValue: 17))), availableReplyColors: options), 5)
        XCTAssertEqual(notificationAvatarGradientIndex(peer: self.user(3, nameColor: .preset(PeerNameColor(rawValue: 17))), availableReplyColors: self.noColorOptions), 5)
    }

    func testPresetMainColorMatchesPeerNameColors() {
        let options = self.colorOptions([14: 0xcc5049, 15: 0x40a920])
        for availableReplyColors in [options, self.noColorOptions] {
            let peerNameColors = PeerNameColors.with(availableReplyColors: availableReplyColors, availableProfileColors: self.noColorOptions)
            for rawValue: Int32 in [14, 15, 16] {
                let color = PeerNameColor(rawValue: rawValue)
                XCTAssertEqual(avatarPlaceholderPresetMainColor(color, availableReplyColors: availableReplyColors), peerNameColors.get(color).main, "\(rawValue)")
            }
        }
    }

    /// A peer of the `.max` namespace has no gradient, as in `AvatarNode`, and its own cache key; a raw value out of
    /// range still gives a gradient of the palette.
    func testPeersWithoutAGradient() {
        let peer = TelegramUser(id: PeerId(namespace: .max, id: PeerId.Id._internalFromInt64Value(5)), accessHash: nil, firstName: "Alice", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        XCTAssertNil(notificationAvatarGradientIndex(peer: peer, availableReplyColors: self.noColorOptions))
        XCTAssertEqual(avatarPlaceholderGrayscaleColors, calculateAvatarColors(context: nil, explicitColorIndex: nil, peerId: peer.id, nameColor: nil, icon: .none, theme: nil))
        XCTAssertNotEqual(notificationLettersAvatarCacheKey(letters: ["A"], gradientIndex: nil, isStory: false), notificationLettersAvatarCacheKey(letters: ["A"], gradientIndex: 0, isStory: false))
        XCTAssertEqual(notificationAvatarGradientIndex(peer: self.channel(3, isGroup: true, nameColor: PeerNameColor(rawValue: -3)), availableReplyColors: self.noColorOptions), 4)
    }

    /// The extension caches a placeholder by its letters: two peers with the same initials and different colours must
    /// not share one.
    func testCachedPlaceholderIsPerColor() {
        let first = self.channel(3, isGroup: true, nameColor: PeerNameColor(rawValue: 0))
        let second = self.channel(3, isGroup: true, nameColor: PeerNameColor(rawValue: 4))
        XCTAssertEqual(first.displayLetters, second.displayLetters)
        let firstKey = notificationLettersAvatarCacheKey(letters: first.displayLetters, gradientIndex: notificationAvatarGradientIndex(peer: first, availableReplyColors: self.noColorOptions), isStory: false)
        let secondKey = notificationLettersAvatarCacheKey(letters: second.displayLetters, gradientIndex: notificationAvatarGradientIndex(peer: second, availableReplyColors: self.noColorOptions), isStory: false)
        XCTAssertNotEqual(firstKey, secondKey)
    }
}

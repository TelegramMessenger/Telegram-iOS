import Foundation
import UIKit
import XCTest
import TelegramCore
import WidgetItems
import AvatarPlaceholderColors
import AvatarPlaceholderColorsTestSupport
@testable import WidgetExtensionLib

/// The chat widgets draw a peer's placeholder avatar in the app's colour (`AvatarPlaceholderColors`, which `AvatarNode`
/// uses), which the widget computes when it reads the peer (issue #196).
final class WidgetAvatarColorTests: XCTestCase {
    private let noColorOptions = EngineAvailableColorOptions(hash: 0, options: [])

    private func channel(_ id: Int64, isGroup: Bool, nameColor: PeerNameColor?) -> TelegramChannel {
        return TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(id)), accessHash: nil, title: "Alpha Beta", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: isGroup ? .group(TelegramChannelGroupInfo(flags: [])) : .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(_ id: Int64) -> TelegramGroup {
        return TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(id)), title: "Alpha Beta", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    /// What the widget's timeline provider stores for `peer`.
    private func widgetPeer(_ peer: EnginePeer) -> WidgetDataPeer {
        return WidgetDataPeer(id: peer.id.toInt64(), name: "Alpha", lastName: "Beta", letters: ["A", "B"], avatarPath: nil, badge: nil, message: nil, isForum: false, placeholderGradientIndex: avatarPlaceholderGradientIndex(peer: peer, availableReplyColors: self.noColorOptions))
    }

    func testThePlaceholderHasTheAppsColor() {
        let peers: [EnginePeer] = [
            EnginePeer(self.group(4001)),
            EnginePeer(self.group(12)),
            EnginePeer(self.channel(10, isGroup: true, nameColor: PeerNameColor(rawValue: 4))),
            EnginePeer(self.channel(1_987_654_321, isGroup: true, nameColor: PeerNameColor(rawValue: 0))),
            EnginePeer(self.channel(1_234_567_895, isGroup: false, nameColor: PeerNameColor(rawValue: 9))),
            EnginePeer(self.channel(1_234_567_896, isGroup: true, nameColor: nil)),
        ]
        for peer in peers {
            let expected = avatarPlaceholderGradientIndex(peer: peer, availableReplyColors: self.noColorOptions)
            let image = avatarImage(accountPeerId: 1, peer: self.widgetPeer(peer), size: CGSize(width: 50.0, height: 50.0), style: .round)
            XCTAssertEqual(renderedAvatarPlaceholderGradientIndex(image), expected, "\(peer.id)")
        }
    }

    /// A peer stored without a gradient (by an older version) takes the one of its id, as the app does for a peer
    /// without a name colour.
    func testAPeerWithoutAStoredGradientTakesItsIdsGradient() {
        let peer = EnginePeer(self.group(4001))
        var widgetPeer = self.widgetPeer(peer)
        widgetPeer.placeholderGradientIndex = nil
        let image = avatarImage(accountPeerId: 1, peer: widgetPeer, size: CGSize(width: 50.0, height: 50.0), style: .round)
        XCTAssertEqual(renderedAvatarPlaceholderGradientIndex(image), avatarPlaceholderGradientIndex(peerId: peer.id, nameColor: nil, presetMainColor: nil))
    }
}

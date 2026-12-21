import Foundation
import UIKit
import Display
import ComponentFlow
import AccountContext
import TelegramCore
import CoreList
import CoreListComponentHost
import NewsFeedSupport
import NewsFeedComponents

/// A sponsored post in For you or Added (the design of 2026-11-27, layer 236's `feed.getSponsoredMessages`): a message
/// carrying an `AdMessageAttribute`, whose author is the sponsor (its title and photo). Each feed's ads come from its
/// `FeedSponsoredMessagesContext` and are placed by `NewsFeedAdsModel`.
struct NewsFeedAd {
    let message: EngineMessage
    /// The debug fixture's: its opaque id is no server's, so nothing about it is reported.
    let isDebugFixture: Bool

    /// The debug fixture's opaque id (`newsDebugAd`).
    static let debugFixtureOpaqueId = "news-debug-ad".data(using: .utf8)!

    var attribute: AdMessageAttribute? {
        return self.message.adAttribute
    }
}

/// A sponsored post's row identity: its opaque id, never a post's.
struct NewsAdIdentity: Hashable {
    let opaqueId: Data
}

/// What a sponsored post's row does: a tap opens its link; a long press (the row lifted) or a tap on its "Ad ⋮" (the
/// badge as the menu's source) shows its menu.
struct NewsFeedAdActions {
    enum MenuSource {
        case row(NewsFeedPostComponent.View, ContextGesture)
        case badge(UIView)
    }

    let open: (NewsFeedAd) -> Void
    let menu: (MenuSource, NewsFeedAd) -> Void
}

/// A sponsored post's row: the post row with "Ad ⋮", no swipe, and its own floating avatar in the expanded layout.
func newsAdItem(ad: NewsFeedAd, environment: NewsFeedItemEnvironment, separatorFromEdge: Bool = false) -> CoreListComponentItem? {
    guard let attribute = ad.attribute, let peer = ad.message.author else {
        return nil
    }
    let presentationData = environment.presentationData
    let identity = AnyHashable(NewsAdIdentity(opaqueId: attribute.opaqueId))
    let displayMode = environment.displayMode
    var attachedItems: [AnyHashable: CoreListAttachedItem] = [:]
    if displayMode == .expanded {
        // Keyed by the ad, not the sponsor: an ad never joins a channel's run of posts.
        attachedItems[identity] = NewsFloatingAvatarAttachedItem(context: environment.context, theme: presentationData.theme, peer: peer, loading: environment.rowLoading)
    }
    let actions = environment.adActions
    return CoreListComponentItem(identity: identity, attachedItems: attachedItems, component: AnyComponent(NewsFeedPostComponent(
        context: environment.context,
        theme: presentationData.theme,
        strings: presentationData.strings,
        dateTimeFormat: presentationData.dateTimeFormat,
        nameDisplayOrder: presentationData.nameDisplayOrder,
        peer: peer,
        messages: [ad.message],
        timestamp: ad.message.timestamp,
        loading: environment.rowLoading,
        reduceMotion: presentationData.reduceMotion,
        displayMode: displayMode,
        expanded: displayMode == .expanded ? environment.expandedContent?(ad.message, identity) : nil,
        spoilerReveals: environment.spoilerReveals,
        contextMenu: actions.map { actions in
            return { row, gesture in
                actions.menu(.row(row, gesture), ad)
            }
        },
        separatorFromEdge: separatorFromEdge,
        adBadgeAction: actions.map { actions in
            return { view in
                actions.menu(.badge(view), ad)
            }
        },
        typography: NewsFeedTypography(lists: presentationData),
        action: {
            actions?.open(ad)
        }
    )))
}

#if DEBUG
/// `TG_NEWS_DEBUG_ADS=1` (a launch variable, debug builds; `SIMCTL_CHILD_TG_NEWS_DEBUG_ADS=1` for `simctl launch`): a
/// feed the server gives no ads shows the design's sponsored post after its second post (`newsDebugAdSlots`), built
/// from the first post with a photo (its photo, its channel's picture as the sponsor's), on screen only. Nothing about
/// it is sent.
let newsDebugAds = ProcessInfo.processInfo.environment["TG_NEWS_DEBUG_ADS"] == "1"

/// The debug fixture's place: after the second post.
let newsDebugAdSlots = NewsAdSlots(firstAfterPosts: 2, postsBetween: nil)

func newsDebugAd(source: EngineMessage) -> NewsFeedAd? {
    guard let image = source.media.first(where: { $0 is TelegramMediaImage }) else {
        return nil
    }
    let sourcePeer = source.enginePeers[source.id.peerId] ?? source.author
    var photo: [TelegramMediaImageRepresentation] = []
    if case let .channel(channel)? = sourcePeer {
        photo = channel.photo
    }
    let sponsorId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1))
    let sponsor = TelegramChannel(
        id: sponsorId,
        accessHash: nil,
        title: "Durger King",
        username: nil,
        photo: photo,
        creationDate: 0,
        version: 0,
        participationStatus: .left,
        info: .broadcast(TelegramChannelBroadcastInfo(flags: [])),
        flags: [],
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: .red,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil
    )
    let attribute = AdMessageAttribute(
        opaqueId: NewsFeedAd.debugFixtureOpaqueId,
        messageType: .sponsored,
        url: "https://telegram.org/ads",
        buttonText: "Order",
        sponsorInfo: "Durger King Ltd.",
        additionalInfo: "Ad delivered on behalf of Durger King Ltd.",
        canReport: true,
        hasContentMedia: true,
        minDisplayDuration: nil,
        maxDisplayDuration: nil
    )
    let message = source._asMessage()
        .withUpdatedText("Flame-grilled Classic Durger, golden fries and a berry shake, delivered in 20 minutes.")
        .withUpdatedAttributes([attribute])
        .withUpdatedMedia([image])
        .withUpdatedForwardInfo(nil)
        .withUpdatedAuthor(sponsor)
    return NewsFeedAd(message: EngineMessage(message), isDebugFixture: true)
}
#endif

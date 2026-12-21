import Foundation
import Display
import SwiftSignalKit
import ComponentFlow
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import CoreList
import CoreListComponentHost
import NewsFeedSupport
import NewsFeedComponents

/// The feed's messages by id. Re-subscribes only when the set of ids changes: a state push that only moves
/// the read mark or a loading flag (every newly read post pushes one) reuses the subscription.
/// The messages of a feed's entries, with the ids they were loaded for: an emission can still be for the
/// previous ids (see `newsWindowIsResolved`).
struct NewsFeedMessages {
    var ids: [EngineMessage.Id]
    var messages: [EngineMessage.Id: EngineMessage]
}

func newsFeedMessages(engine: TelegramEngine, ids: Signal<[EngineMessage.Id], NoError>) -> Signal<NewsFeedMessages, NoError> {
    return ids
    |> distinctUntilChanged
    |> mapToSignal { ids -> Signal<NewsFeedMessages, NoError> in
        // One view for all the feed's messages, not one per message: the feed's own queue is the main queue, and a
        // key per message made each load-more's subscribe grow with the feed's length.
        return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(ids)))
        |> map { messages -> NewsFeedMessages in
            return NewsFeedMessages(ids: ids, messages: messages)
        }
    }
}

struct NewsFeedItemEnvironment {
    let context: AccountContext
    let presentationData: PresentationData
    /// Measured from a post row at the list's width; the load-more placeholder is drawn from it.
    let skeletonRowLayout: NewsSkeletonModelRow
    /// The list the rows are for: whether they load synchronously as they are built.
    let rowLoading: NewsFeedRowLoading
    /// A post's tap: its channel at the post, in the post's translation as the row shows it (`NewsShownPost.chatTranslation`).
    let openPost: (EnginePeer, EngineMessage.Id, NewsChatTranslation?) -> Void
    /// A post row's swipe actions: For you's rows swipe both ways (Interesting from the left, Not Interested from the
    /// right); Added's rows and search results do not swipe (nil). The last argument is the post's identity
    /// (`newsPostIdentity`).
    let postSwipe: ((EnginePeer, EngineMessage.Id, AnyHashable) -> NewsPostSwipe)?
    /// The tab's "Post hidden" flow; nil for Added and search results.
    let feedback: NewsFeedItemFeedback?
    /// A post row's context menu (a long press): the row, its channel, its messages as stored, as shown, and its identity.
    let postContextMenu: ((NewsFeedPostComponent.View, ContextGesture, EnginePeer, [EngineMessage], NewsShownPost, AnyHashable) -> Void)?
    /// Compact rows, or the expanded posts.
    let displayMode: NewsFeedDisplayMode
    /// The content an expanded row needs, per post (its first message and its identity).
    let expandedContent: ((EngineMessage, AnyHashable) -> NewsFeedPostExpandedContent?)?
    /// The spoiler photos and videos revealed on this screen (one object for For you, Added and the search).
    let spoilerReveals: NewsSpoilerReveals
    /// What a sponsored post's row does (For you's only).
    let adActions: NewsFeedAdActions?
    /// For you's translation (`NewsForYouTranslation`): a post's messages as its row shows them, by its identity; nil
    /// when shown as stored. Unset for Added and search results, which are never translated.
    let translatePost: ((AnyHashable, [EngineMessage]) -> NewsShownPost?)?
}

/// A post as its row shows it: For you's translation swaps its messages' text and entities for the stored translation
/// and badges the name line. The stored messages stay the post's for everything else (sharing, events, the chat).
struct NewsShownPost {
    let messages: [EngineMessage]
    let translationBadge: NewsPostTranslationBadge?
    /// The target the post's translation is on its way into: its text shimmers meanwhile
    /// (`NewsFeedPostComponent.pendingTranslation`).
    let pendingTranslation: String?
    /// The translation its channel opens in, as the row shows it or fetches it (`newsChatTranslation`).
    let chatTranslation: NewsChatTranslation?
}

/// What a tab's rows read from its "Post hidden" flow (spec §3).
struct NewsFeedItemFeedback {
    let state: NewsPostFeedbackState
    let postAppearTimes: [AnyHashable: Double]
    let panelAppearTimes: [AnyHashable: Double]
    let undo: (AnyHashable, EnginePeer.Id) -> Void
    let choose: (AnyHashable, EnginePeer.Id, NewsPostFeedbackChoice) -> Void

    /// Hidden entries leave the feed before its rows (and their fresh segments) are built.
    func isShown(_ entry: EngineFeedEntry) -> Bool {
        return self.state.isShown(post: newsPostIdentity(entry), channel: entry.peerId)
    }

    /// A panel stands where the entry's post was: it is no part of a fresh run.
    func hasPanel(_ entry: EngineFeedEntry) -> Bool {
        return self.state.hasPanel(newsPostIdentity(entry))
    }
}

/// A panel row's identity: never equal to a post row's, so the panel replaces the post rather than updating it.
private struct NewsPostFeedbackPanelIdentity: Hashable {
    let post: AnyHashable
}

/// The post a row shows: its own identity for a post's row, the post a feedback panel stands in for, and the row's own
/// identity for any other row (which names no post).
func newsFeedRowPostIdentity(_ identity: AnyHashable) -> AnyHashable {
    if let panel = identity.base as? NewsPostFeedbackPanelIdentity {
        return panel.post
    }
    return identity
}

/// The channel a post's row shows.
private func newsPostPeer(_ message: EngineMessage) -> EnginePeer? {
    return message.enginePeers[message.id.peerId] ?? message.author
}

#if DEBUG
/// `TG_NEWS_DEBUG_SPOILERS=1` (a launch variable, debug builds): every post shows spoilers, to check their reveal with no
/// spoiler post at hand. Its second to fourth words are a text spoiler and its photos and videos are marked as spoilers,
/// on screen only: nothing is stored or sent.
private let newsDebugSpoilers = ProcessInfo.processInfo.environment["TG_NEWS_DEBUG_SPOILERS"] == "1"

private func newsDebugSpoilered(_ message: EngineMessage) -> EngineMessage {
    var attributes = message.attributes
    let text = message.text as NSString
    var words: [NSRange] = []
    text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byWords) { _, range, _, stop in
        words.append(range)
        if words.count >= 4 {
            stop.pointee = true
        }
    }
    if words.count >= 2 {
        let spoiler = MessageTextEntity(range: words[1].location ..< NSMaxRange(words[min(3, words.count - 1)]), type: .Spoiler)
        if let index = attributes.firstIndex(where: { $0 is TextEntitiesMessageAttribute }), let entities = (attributes[index] as? TextEntitiesMessageAttribute)?.entities {
            attributes[index] = TextEntitiesMessageAttribute(entities: entities + [spoiler])
        } else {
            attributes.append(TextEntitiesMessageAttribute(entities: [spoiler]))
        }
    }
    let hasPicture = message.media.contains(where: { $0 is TelegramMediaImage || (($0 as? TelegramMediaFile)?.isVideo ?? false) })
    if hasPicture && !attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) {
        attributes.append(MediaSpoilerMessageAttribute())
    }
    return EngineMessage(message._asMessage().withUpdatedAttributes(attributes))
}
#endif

/// `searchQuery`: the query a search's result answers, highlighted in the row (the search list only).
func newsPostItem(entry: EngineFeedEntry, messages: [EngineMessage.Id: EngineMessage], environment: NewsFeedItemEnvironment, fresh: NewsFreshSegment? = nil, separatorFromEdge: Bool = false, searchQuery: String? = nil) -> CoreListComponentItem? {
    var resolved = entry.messageIds.compactMap { messages[$0] }
    #if DEBUG
    if newsDebugSpoilers {
        resolved = resolved.map(newsDebugSpoilered)
    }
    #endif
    guard let first = resolved.first, let peer = newsPostPeer(first) else {
        return nil
    }
    var newest = first
    for message in resolved where message.timestamp > newest.timestamp {
        newest = message
    }
    let presentationData = environment.presentationData
    let openPost = environment.openPost
    let messageId = first.id
    let identity = newsPostIdentity(entry)
    let shown = environment.translatePost?(identity, resolved) ?? NewsShownPost(messages: resolved, translationBadge: nil, pendingTranslation: nil, chatTranslation: nil)
    var fading = false
    // On its way out (fading for its panel, or a hidden channel's post until its fade): no swipe, no tap.
    let isLeaving = environment.feedback?.state.isLeaving(identity) ?? false
    if let feedback = environment.feedback {
        switch feedback.state.row(post: identity, channel: entry.peerId) {
        case .hidden:
            return nil
        case let .panel(phase, panelFading):
            let channel = entry.peerId
            return CoreListComponentItem(identity: AnyHashable(NewsPostFeedbackPanelIdentity(post: identity)), component: AnyComponent(NewsPostFeedbackPanelComponent(
                context: environment.context,
                theme: presentationData.theme,
                strings: presentationData.strings,
                peer: peer,
                phase: phase,
                fading: panelFading,
                appearTime: feedback.panelAppearTimes[identity],
                reduceMotion: presentationData.reduceMotion,
                typography: NewsFeedTypography(lists: presentationData),
                undo: {
                    feedback.undo(identity, channel)
                },
                choose: { choice in
                    feedback.choose(identity, channel, choice)
                }
            )))
        case let .post(postFading):
            fading = postFading
        }
    }
    // An expanded row's avatar floats over a run of adjacent posts from the same channel, as a group chat's
    // gutter avatar does: the list draws it as a run attachment, keyed by the channel.
    var attachedItems: [AnyHashable: CoreListAttachedItem] = [:]
    let displayMode = environment.displayMode
    if displayMode == .expanded {
        attachedItems[AnyHashable(peer.id)] = NewsFloatingAvatarAttachedItem(context: environment.context, theme: presentationData.theme, peer: peer, loading: environment.rowLoading)
    }
    return CoreListComponentItem(identity: identity, attachedItems: attachedItems, component: AnyComponent(NewsFeedPostComponent(
        context: environment.context,
        theme: presentationData.theme,
        strings: presentationData.strings,
        dateTimeFormat: presentationData.dateTimeFormat,
        nameDisplayOrder: presentationData.nameDisplayOrder,
        peer: peer,
        messages: shown.messages,
        timestamp: newest.timestamp,
        loading: environment.rowLoading,
        fresh: fresh,
        reduceMotion: presentationData.reduceMotion,
        fading: fading,
        appearTime: environment.feedback?.postAppearTimes[identity],
        swipe: isLeaving ? nil : environment.postSwipe?(peer, messageId, identity),
        displayMode: displayMode,
        expanded: displayMode == .expanded ? environment.expandedContent?(first, identity) : nil,
        spoilerReveals: environment.spoilerReveals,
        contextMenu: isLeaving ? nil : environment.postContextMenu.map { menu in
            return { row, gesture in
                menu(row, gesture, peer, resolved, shown, identity)
            }
        },
        separatorFromEdge: separatorFromEdge,
        searchQuery: searchQuery,
        translationBadge: shown.translationBadge,
        pendingTranslation: shown.pendingTranslation,
        typography: NewsFeedTypography(lists: presentationData),
        action: {
            if !isLeaving {
                openPost(peer, messageId, shown.chatTranslation)
            }
        }
    )))
}

func newsPlaceholderItems(count: Int, theme: PresentationTheme, rowLayout: NewsSkeletonModelRow, identityPrefix: String) -> [CoreListComponentItem] {
    return (0 ..< count).map { index in
        CoreListComponentItem(identity: AnyHashable("\(identityPrefix)-placeholder-\(index)"), component: AnyComponent(NewsPlaceholderRowComponent(theme: theme, rowLayout: rowLayout)))
    }
}

func newsStatusItem(presentationData: PresentationData, text: String, actionTitle: String?, action: (() -> Void)?) -> CoreListComponentItem {
    return CoreListComponentItem(identity: AnyHashable("status"), component: AnyComponent(NewsStatusRowComponent(theme: presentationData.theme, typography: NewsFeedTypography(lists: presentationData), text: text, actionTitle: actionTitle, action: action)))
}

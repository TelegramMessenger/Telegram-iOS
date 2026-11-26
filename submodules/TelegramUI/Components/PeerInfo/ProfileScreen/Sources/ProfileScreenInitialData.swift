import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PeerInfoData
import PeerInfoPaneNode
import ProfileModel

/// The entry's data arguments (today's `makePeerInfoController`): the group a `.group` open came from, a monoforum
/// thread's shared media, the gifts tab forced for a gifts open, the message the user was opened from and Recent Calls'
/// entries.
struct ProfileEntryArguments {
    var hintGroupInCommon: EnginePeer.Id?
    var sharedMediaFromForumTopic: (EnginePeer.Id, Int64)?
    var forceHasGifts = false
    /// Today's flag for `.upgradableGifts` (slice 6a), passed to the data as today's; its channel branch applies no filter.
    var switchToUpgradableGifts = false
    var sourceMessageId: EngineMessage.Id?
    var callEntries: [ProfileCallEntry] = []
    /// Saved Messages from the chat side list's header: no Chats tab (today's `hidesSavedMessagesChats`, slice 7a).
    var hidesSavedMessagesChats = false

    init(entry: ProfileEntry, peerId: EnginePeer.Id) {
        switch entry {
        case .chatSideList:
            self.hidesSavedMessagesChats = true
        case let .group(messageId):
            self.hintGroupInCommon = messageId.peerId
            self.sourceMessageId = messageId
        case let .reaction(messageId):
            self.sourceMessageId = messageId
        case let .monoforum(channelId):
            self.sharedMediaFromForumTopic = (channelId, peerId.toInt64())
        case .gifts, .giftCollection, .myProfileGifts:
            self.forceHasGifts = true
        case .upgradableGifts:
            self.forceHasGifts = true
            self.switchToUpgradableGifts = true
        case let .calls(messages):
            self.callEntries = profileCallEntries(messages)
        default:
            break
        }
    }
}

/// What a v2 profile opens with (the async opening, 2026-11-12): its running sources and their first values, so the
/// first frame has what the device already has: the tabs (all or nothing), the story ring and the chat theme. Every first
/// value is local (the user's decision: "We should never wait for any networking here. We only wait for cached data"),
/// and what arrives later updates the page.
final class ProfileScreenInitialData {
    let entryArguments: ProfileEntryArguments
    let chatLocation: ChatLocation
    let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>
    /// The running profile data, subscribed once: the screen reads it on, not a second subscription.
    let screenData: Promise<PeerInfoScreenData>
    /// The account's privacy settings (slice 7b, today's `privacySettings`): nil, then the server's, for the account's own
    /// profiles; nil for any other. The data reads it, the privacy screens take it.
    let privacySettings: Promise<AccountPrivacySettings?>
    /// The presentation data the page and the tabs follow: the peer's chat theme applied, unless the caller gave its own.
    let sharedPresentationData: Promise<PresentationData>
    /// The peer's active stories, for users and channels (the ring, the avatar's tap, the expanded photo's indicator).
    let storyListContext: PeerExpiringStoryListContext?
    /// The first profile data.
    let firstData: PeerInfoScreenData
    /// The story list's first state, from the database; nil for a peer without a story list (`storyListContext`).
    let firstStoryState: PeerExpiringStoryListContext.State?
    /// The first presentation data: the chat theme applied when the theme list is cached.
    let presentationData: PresentationData
    /// The name's custom-emoji marks (the emoji status, the verifier's icon) as the database has them, by file id: the
    /// header draws them in its first layout (`ProfileHeaderView.markFiles`). Resolved by id there, they came a lookup and
    /// a first frame late, after the chat's own marks had faded out of the chat → profile expansion (the user's report of
    /// 2026-11-26: the emoji status appeared with a delay).
    let markFiles: [Int64: TelegramMediaFile]

    private init(sources: Sources, firstData: PeerInfoScreenData, firstStoryState: PeerExpiringStoryListContext.State?, presentationData: PresentationData, markFiles: [Int64: TelegramMediaFile]) {
        self.entryArguments = sources.entryArguments
        self.chatLocation = sources.chatLocation
        self.chatLocationContextHolder = sources.chatLocationContextHolder
        self.screenData = sources.screenData
        self.privacySettings = sources.privacySettings
        self.sharedPresentationData = sources.sharedPresentationData
        self.storyListContext = sources.storyListContext
        self.firstData = firstData
        self.firstStoryState = firstStoryState
        self.presentationData = presentationData
        self.markFiles = markFiles
    }

    /// The file ids of `peer`'s custom-emoji marks: its emoji status and its verifier's icon.
    static func markFileIds(peer: EnginePeer?) -> [Int64] {
        guard let peer else {
            return []
        }
        var fileIds: [Int64] = []
        if let emojiStatus = peer.emojiStatus {
            switch emojiStatus.content {
            case let .emoji(fileId):
                fileIds.append(fileId)
            case let .starGift(_, fileId, _, _, _, _, _, _, _):
                fileIds.append(fileId)
            }
        }
        if let fileId = peer.verificationIconFileId {
            fileIds.append(fileId)
        }
        return fileIds
    }

    /// The sources' first values, awaited together: the profile data (local first, its tabs all or nothing), the story
    /// list's first state and the chat-themed presentation data (`getChatThemes` emits its cached list first). No timer
    /// and no cap: none of them waits for a request.
    @MainActor
    static func load(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peerId: EnginePeer.Id, entry: ProfileEntry, requestsContext: PeerInvitationImportersContext?) async -> ProfileScreenInitialData {
        let sources = Sources(context: context, updatedPresentationData: updatedPresentationData, peerId: peerId, entry: entry, requestsContext: requestsContext)

        let storyState: Signal<PeerExpiringStoryListContext.State?, NoError>
        if let storyListContext = sources.storyListContext {
            storyState = storyListContext.state
            |> map { state -> PeerExpiringStoryListContext.State? in
                return state
            }
        } else {
            storyState = .single(nil)
        }
        // A caller's presentation data is taken as given: its signal need not emit at once.
        let presentationData: Signal<PresentationData, NoError>
        if sources.followsChatTheme {
            presentationData = sources.sharedPresentationData.get()
        } else {
            presentationData = .single(sources.initialPresentationData)
        }

        let (firstData, firstStoryState, firstPresentationData) = await profileFirstValue(combineLatest(sources.screenData.get(), storyState, presentationData))
        // One database read, never the network: a mark not stored yet is resolved by the header as before.
        let markFiles = await profileFirstValue(context.engine.stickers.resolveInlineStickersLocal(fileIds: ProfileScreenInitialData.markFileIds(peer: firstData.peer)))
        return ProfileScreenInitialData(sources: sources, firstData: firstData, firstStoryState: firstStoryState, presentationData: firstPresentationData, markFiles: markFiles)
    }

    private struct Sources {
        let entryArguments: ProfileEntryArguments
        let chatLocation: ChatLocation
        let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>
        let screenData: Promise<PeerInfoScreenData>
        let privacySettings: Promise<AccountPrivacySettings?>
        let sharedPresentationData: Promise<PresentationData>
        let storyListContext: PeerExpiringStoryListContext?
        /// The caller's presentation data, or the app's now (no chat theme yet).
        let initialPresentationData: PresentationData
        /// No caller's presentation data: the page follows the peer's chat theme.
        let followsChatTheme: Bool

        init(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peerId: EnginePeer.Id, entry: ProfileEntry, requestsContext: PeerInvitationImportersContext?) {
            let initialPresentationData = updatedPresentationData?.initial ?? context.sharedContext.currentPresentationData.with { $0 }
            let entryArguments = ProfileEntryArguments(entry: entry, peerId: peerId)
            // A forum topic's profile reads the thread (today's `PeerInfoScreen.swift:6742-6746`).
            let chatLocation: ChatLocation
            if case let .forumTopic(thread) = entry {
                chatLocation = .replyThread(message: thread)
            } else {
                chatLocation = .peer(id: peerId)
            }
            let chatLocationContextHolder = Atomic<ChatLocationContextHolder?>(value: nil)
            // The account's privacy settings (today's for any of its profiles, PIS:2342-2346): nil, then the server's.
            let privacySettings = Promise<AccountPrivacySettings?>()
            if peerId == context.account.peerId {
                privacySettings.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
            } else {
                privacySettings.set(.single(nil))
            }

            let screenData = Promise<PeerInfoScreenData>()
            screenData.set(peerInfoScreenData(
                context: context,
                peerId: peerId,
                strings: initialPresentationData.strings,
                dateTimeFormat: initialPresentationData.dateTimeFormat,
                isSettings: false,
                // My Profile (slice 7b): an entry of its own on the account (`profileEntryIsMyProfile`).
                isMyProfile: peerId == context.account.peerId && profileEntryIsMyProfile(entry),
                hintGroupInCommon: entryArguments.hintGroupInCommon,
                existingRequestsContext: requestsContext,
                existingProfileGiftsContext: nil,
                existingProfileGiftsCollectionsContext: nil,
                chatLocation: chatLocation,
                chatLocationContextHolder: chatLocationContextHolder,
                sharedMediaFromForumTopic: entryArguments.sharedMediaFromForumTopic,
                // The account's privacy (today's for any of its profiles, PIS:2342-2346): My Profile's edit rows read it.
                privacySettings: privacySettings.get(),
                forceHasGifts: entryArguments.forceHasGifts,
                switchToUpgradableGifts: entryArguments.switchToUpgradableGifts,
                hidesSavedMessagesChats: entryArguments.hidesSavedMessagesChats,
                // An uncached story list doesn't hold the tabs back (the user's decision of 2026-11-12): Posts is
                // inserted when the stories arrive.
                waitsForUncachedStories: false
            ))

            // The peer's chat theme, as today's screen applies it (`PeerInfoScreenImpl.init`): read from the screen data's
            // cached data, which for a secret chat is its user's. Today's skips it on the account's own profile (below).
            let presentationDataSignal: Signal<PresentationData, NoError>
            if let updatedPresentationData {
                presentationDataSignal = updatedPresentationData.signal
            } else if peerId == context.account.peerId {
                // The account's own profile takes the app's theme (today's skips the chat theme, PIS:6962).
                presentationDataSignal = context.sharedContext.presentationData
            } else {
                let chatTheme: Signal<ChatTheme?, NoError> = screenData.get()
                |> map { data -> ChatTheme? in
                    if let cachedData = data.cachedData as? CachedUserData {
                        return cachedData.chatTheme
                    } else if let cachedData = data.cachedData as? CachedGroupData {
                        return cachedData.chatTheme
                    } else if let cachedData = data.cachedData as? CachedChannelData {
                        return cachedData.chatTheme
                    } else {
                        return nil
                    }
                }
                |> distinctUntilChanged

                presentationDataSignal = combineLatest(
                    queue: Queue.mainQueue(),
                    context.sharedContext.presentationData,
                    context.engine.themes.getChatThemes(accountManager: context.sharedContext.accountManager, onlyCached: false),
                    chatTheme
                )
                |> map { presentationData, chatThemes, chatTheme -> PresentationData in
                    var presentationData = presentationData
                    if let chatTheme {
                        switch chatTheme {
                        case let .emoticon(emoticon):
                            if let theme = chatThemes.first(where: { $0.emoticon == emoticon }) {
                                if let theme = makePresentationTheme(cloudTheme: theme, dark: presentationData.theme.overallDarkAppearance) {
                                    presentationData = presentationData.withUpdated(theme: theme)
                                    presentationData = presentationData.withUpdated(chatWallpaper: theme.chat.defaultWallpaper)
                                }
                            }
                        case .gift:
                            break
                        }
                    }
                    return presentationData
                }
            }
            let sharedPresentationData = Promise<PresentationData>()
            sharedPresentationData.set(presentationDataSignal)

            // The peers today's screen shows stories for (`subscribeToStoriesIfNeeded`).
            let storyListContext: PeerExpiringStoryListContext?
            if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudChannel {
                storyListContext = PeerExpiringStoryListContext(account: context.account, peerId: peerId)
            } else {
                storyListContext = nil
            }

            self.entryArguments = entryArguments
            self.chatLocation = chatLocation
            self.chatLocationContextHolder = chatLocationContextHolder
            self.screenData = screenData
            self.privacySettings = privacySettings
            self.sharedPresentationData = sharedPresentationData
            self.storyListContext = storyListContext
            self.initialPresentationData = initialPresentationData
            self.followsChatTheme = updatedPresentationData == nil
        }
    }
}

/// A local source's first value, awaited on the main actor. It runs to its value even when the awaiting task is cancelled
/// (`Signal.get()` would drop its continuation and leave the task suspended): the read is local, and a newer open drops
/// this one's result instead.
@MainActor
private func profileFirstValue<T>(_ signal: Signal<T, NoError>) async -> T {
    return await withCheckedContinuation { continuation in
        let _ = (signal |> take(1)).startStandalone(next: { value in
            continuation.resume(returning: value)
        })
    }
}

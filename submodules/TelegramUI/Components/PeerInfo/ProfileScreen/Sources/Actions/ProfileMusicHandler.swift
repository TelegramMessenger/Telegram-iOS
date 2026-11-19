import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import UniversalMediaPlayer
import PeerMessagesMediaPlaylist
import PeerInfoData
import PeerInfoPaneNode
import PeerInfoCommon
import ProfileModel
import ContextUI
import AppBundle
import TelegramPresentationData

/// The music island's player (slice 8b, spec §2.8, P §2.3-§2.5): the profile's track and saved-music list from the data,
/// the app's global music player as this page sees it, and the commands the island sends it. The island plays inline:
/// nothing here pushes the overlay player but "Show Playlist".
final class ProfileMusicHandler {
    private let context: AccountContext
    weak var controller: ViewController?
    /// The island's look changed (this peer's session started or ended, play or pause, another track): the page relayouts.
    /// A position's tick alone goes to `onStatus` (8b review I2).
    var onUpdate: (() -> Void)?
    /// This peer's player status moved (a tick, a seek): the island's fill only.
    var onStatus: (() -> Void)?

    private var savedMusicContext: ProfileSavedMusicContext?
    private var listState: ProfileSavedMusicContext.State?
    private var fullUserMusic: TelegramMediaFile?
    private(set) var session: ProfileMusicSession?
    /// The player's last status for this peer, for the island's fill (its time base).
    private(set) var status: MediaPlayerStatus?
    private var sessionDisposable: Disposable?
    private let openDisposable = MetaDisposable()
    private let startDisposable = MetaDisposable()
    private var previousPlaylistOpen: Double?

    init(context: AccountContext) {
        self.context = context
        self.sessionDisposable = (context.sharedContext.mediaManager.musicMediaPlayerState
        |> deliverOnMainQueue).startStrict(next: { [weak self] accountStateAndType in
            self?.updateSession(accountStateAndType)
        })
    }

    deinit {
        self.sessionDisposable?.dispose()
        self.openDisposable.dispose()
        self.startDisposable.dispose()
    }

    /// The music's peer: the saved-music context's (a secret chat's user, P §5 #1).
    private var musicPeerId: EnginePeer.Id? {
        return self.savedMusicContext?.peerId
    }

    /// The data's music: the saved-music context and its state, the full user's track.
    func update(data: PeerInfoScreenData?) {
        let context = data?.savedMusicContext
        let listState = data?.savedMusicState
        let fullUserMusic = (data?.cachedData as? CachedUserData)?.savedMusic
        let contextChanged = context !== self.savedMusicContext
        self.savedMusicContext = context
        self.listState = listState
        self.fullUserMusic = fullUserMusic
        if contextChanged {
            // The session's match depends on the music's peer; the page lays out with the data that brought it.
            self.updateSession(nil, reread: true, notify: false)
        }
    }

    /// The island's track (`peerInfoProfileMusic`, today's): the list's first, the full user's while it loads, none once
    /// it answered empty.
    var track: TelegramMediaFile? {
        guard self.savedMusicContext != nil else {
            return nil
        }
        let list = self.listState.map { state -> (files: [TelegramMediaFile], isLoading: Bool) in
            return (state.files, state.dataState == .loading)
        }
        return peerInfoProfileMusic(list: list, fullUserMusic: self.fullUserMusic)
    }

    /// What the island shows: the track this peer's session plays (a pick from the menu, the overlay's next), else the
    /// profile's track (the prototype's island takes the picked title, `MusicMenu.swift:14-18`).
    var displayTrack: TelegramMediaFile? {
        if let playing = self.tracks.first(where: { self.isPlaying($0) }) {
            return playing
        }
        return self.track
    }

    /// The tracks the menu offers: the list as loaded.
    var tracks: [TelegramMediaFile] {
        return self.listState?.files ?? []
    }

    private var lastAccountState: (Account, SharedMediaPlayerItemPlaybackStateOrLoading, MediaManagerPlayerType)?
    /// This peer's playing item (nil: not this peer's music): the club's analysis asks the player for its frames (slice 8c).
    private(set) var playingItem: (playlistId: SharedMediaPlaylistId, itemId: SharedMediaPlaylistItemId)?
    /// When this peer's session went `.loading` (a track switch), and that state, for the hold's end.
    private var loadingSince: Double?
    private var lastLoadingState: (Account, SharedMediaPlayerItemPlaybackStateOrLoading, MediaManagerPlayerType)?

    private func updateSession(_ accountStateAndType: (Account, SharedMediaPlayerItemPlaybackStateOrLoading, MediaManagerPlayerType)?, reread: Bool = false, notify: Bool = true) {
        if !reread {
            // A track switch passes through `.loading` (`setPlaylist` replaces the player): this peer's session holds
            // through it, so the island neither flickers to the first track nor takes a tap as a start (8b review minor).
            if let (account, stateOrLoading, _) = accountStateAndType, account.id == self.context.account.id, case .loading = stateOrLoading, self.session?.isThisPeer == true {
                // At most 2 s: a playlist that never finds its track stays `.loading`, and the island then resets.
                let now = CACurrentMediaTime()
                if let since = self.loadingSince {
                    if now - since < 2.0 {
                        return
                    }
                } else {
                    self.loadingSince = now
                    Queue.mainQueue().after(2.0) { [weak self] in
                        guard let self, self.loadingSince != nil, let state = self.lastLoadingState else {
                            return
                        }
                        self.updateSession(state)
                    }
                    self.lastLoadingState = accountStateAndType
                    // The island holds its look, but the club no longer follows the old track: its frames stopped at the
                    // switch, and its analysis sampled at a position running on would dance to it for the hold (8c M4).
                    if self.playingItem != nil {
                        self.playingItem = nil
                        if notify {
                            self.onStatus?()
                        }
                    }
                    return
                }
            }
            self.loadingSince = nil
            self.lastLoadingState = nil
            self.lastAccountState = accountStateAndType
        }
        var session: ProfileMusicSession?
        var status: MediaPlayerStatus?
        var playingItem: (playlistId: SharedMediaPlaylistId, itemId: SharedMediaPlaylistItemId)?
        if let (account, stateOrLoading, _) = self.lastAccountState, account.id == self.context.account.id, case let .state(state) = stateOrLoading {
            var isThisPeer = false
            if let musicPeerId = self.musicPeerId, let location = state.playlistLocation as? PeerMessagesPlaylistLocation, case let .savedMusic(savedMusicContext, _, _) = location, savedMusicContext.peerId == musicPeerId {
                isThisPeer = true
            }
            var isPlaying = false
            switch state.status.status {
            case .playing:
                isPlaying = true
            case let .buffering(_, whilePlaying, _, _):
                isPlaying = whilePlaying
            case .paused:
                isPlaying = false
            }
            var playingId: Int64?
            if let itemId = state.item.id as? PeerMessagesMediaPlaylistItemId {
                playingId = Int64(itemId.messageId.id)
            }
            // Another peer's music (or a voice note) is no session of this page's: the island shows none.
            if isThisPeer {
                session = ProfileMusicSession(isThisPeer: true, isPlaying: isPlaying, position: state.status.timestamp, duration: state.status.duration, playingId: playingId)
                status = state.status
                // The item whose frames the club's analysis asks the player for (slice 8c).
                playingItem = (state.playlistId, state.item.id)
            }
        }
        // Held through a track switch, the club follows no track until it lands: a reread meanwhile would bring the old one
        // back.
        if self.loadingSince != nil {
            playingItem = nil
        }
        let needsRelayout = profileMusicNeedsRelayout(from: self.session, to: session)
        let statusChanged = status != self.status
        let itemChanged = !ProfileMusicHandler.isSameItem(playingItem, self.playingItem)
        self.session = session
        self.status = status
        self.playingItem = playingItem
        guard notify else {
            return
        }
        if needsRelayout {
            self.onUpdate?()
        } else if statusChanged || itemChanged {
            // The item alone changing (the end of a switch's hold) still reaches the club's pulse.
            self.onStatus?()
        }
    }

    private static func isSameItem(_ lhs: (playlistId: SharedMediaPlaylistId, itemId: SharedMediaPlaylistItemId)?, _ rhs: (playlistId: SharedMediaPlaylistId, itemId: SharedMediaPlaylistItemId)?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            return lhs.playlistId.isEqual(to: rhs.playlistId) && lhs.itemId.isEqual(to: rhs.itemId)
        default:
            return false
        }
    }

    /// A track's id in the saved-music playlist (`PeerInfoScreen.swift:3205-3209`): its file id, folded into Int32.
    static func playlistId(_ file: TelegramMediaFile) -> Int32 {
        return Int32(clamping: file.fileId.id % Int64(Int32.max))
    }

    func isPlaying(_ file: TelegramMediaFile) -> Bool {
        guard let session = self.session, session.isThisPeer, let playingId = session.playingId else {
            return false
        }
        return playingId == Int64(ProfileMusicHandler.playlistId(file))
    }

    private func location(at id: Int32) -> PeerMessagesPlaylistLocation? {
        guard let savedMusicContext = self.savedMusicContext else {
            return nil
        }
        return .savedMusic(context: savedMusicContext, at: id, canReorder: savedMusicContext.peerId == self.context.account.peerId)
    }

    /// The island's tap (ruling 4).
    func tap(justScrubbed: Bool) {
        switch profileMusicTapAction(session: self.session, justScrubbed: justScrubbed) {
        case .toggle:
            self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
        case .start:
            self.startWhenAnswered()
        case .none:
            break
        }
    }

    /// Starts this peer's music once its list has answered (today's `displaySavedMusic`, PIS:3192-3200): until then the
    /// island may show the full user's track, which the playlist cannot find, and `setPlaylist` would stop whatever plays
    /// for nothing (8b review I1).
    private func startWhenAnswered() {
        guard let savedMusicContext = self.savedMusicContext else {
            return
        }
        let answeredList = savedMusicContext.state
        |> filter { state in
            return !state.files.isEmpty || state.dataState != .loading
        }
        |> take(1)
        self.startDisposable.set((answeredList
        |> deliverOnMainQueue).startStrict(next: { [weak self] listState in
            guard let self, let first = listState.files.first else {
                return
            }
            self.play(file: first)
        }))
    }

    /// A seek on this peer's session (ruling 5).
    func seek(to seconds: Double) {
        guard let session = self.session, session.isThisPeer else {
            return
        }
        self.context.sharedContext.mediaManager.playlistControl(.seek(seconds), type: .music)
    }

    /// Plays a track of the list from its start (today's overlay re-seeds the playlist at the row,
    /// `OverlayAudioPlayerControllerNode.swift:516-535`).
    func play(file: TelegramMediaFile) {
        guard let location = self.location(at: ProfileMusicHandler.playlistId(file)) else {
            return
        }
        self.context.sharedContext.mediaManager.setPlaylist((self.context, PeerMessagesMediaPlaylist(context: self.context, location: location, chatLocationContextHolder: nil)), type: .music, control: .playback(.play))
    }

    /// The island's track menu (ruling 6, F §5.2): the list's tracks as loaded (at most 10), the playing one checked, a pick
    /// playing it from its start; then "Show Playlist", today's overlay. It grows out of the island.
    func openMenu(sourceView: UIView, presentationData: PresentationData) {
        guard let controller = self.controller else {
            return
        }
        let strings = presentationData.strings
        var items: [ContextMenuItem] = []
        for file in self.tracks.prefix(10) {
            let content = ProfileScreenComponent.View.musicContent(file, strings: strings)
            let isPlaying = self.isPlaying(file)
            items.append(.action(ContextMenuActionItem(text: content.title, textLayout: .secondLineWithValue(content.artist), icon: { theme in
                guard isPlaying else {
                    return nil
                }
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                HapticFeedback().impact(.light, intensity: 0.4)
                self?.play(file: file)
            })))
        }
        if !items.isEmpty {
            items.append(.separator)
        }
        items.append(.action(ContextMenuActionItem(text: strings.Profile_Music_ShowPlaylist, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/List"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] _, f in
            f(.default)
            self?.openPlaylist()
        })))
        let source: ContextContentSource = .reference(HeaderContextReferenceContentSource(controller: controller, sourceView: sourceView))
        let contextController = makeContextController(presentationData: presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), gesture: nil)
        controller.presentInGlobalOverlay(contextController)
    }

    /// "Show Playlist" (ruling 6): today's overlay player over the profile, keeping a session already this peer's and
    /// starting it otherwise (`displaySavedMusic`, `PeerInfoScreen.swift:3181-3238`).
    func openPlaylist() {
        guard let savedMusicContext = self.savedMusicContext, let controller = self.controller else {
            return
        }
        let now = CACurrentMediaTime()
        if let previous = self.previousPlaylistOpen, now < previous + 1.0 {
            return
        }
        self.previousPlaylistOpen = now
        let context = self.context
        let peerId = savedMusicContext.peerId
        let answeredList = savedMusicContext.state
        |> filter { state in
            return !state.files.isEmpty || state.dataState != .loading
        }
        |> take(1)
        self.openDisposable.set((combineLatest(answeredList, context.sharedContext.mediaManager.musicMediaPlayerState |> take(1))
        |> deliverOnMainQueue).startStrict(next: { [weak controller] listState, accountStateAndType in
            guard let controller else {
                return
            }
            var initialId: Int32 = listState.files.first.map { ProfileMusicHandler.playlistId($0) } ?? 0
            let canReorder = peerId == context.account.peerId
            var playlistLocation: PeerMessagesPlaylistLocation = .savedMusic(context: savedMusicContext, at: initialId, canReorder: canReorder)
            if let (account, stateOrLoading, _) = accountStateAndType, context.account.id == account.id, case let .state(state) = stateOrLoading, let location = state.playlistLocation as? PeerMessagesPlaylistLocation, case let .savedMusic(playingContext, _, _) = location, playingContext.peerId == peerId {
                if let itemId = state.item.id as? PeerMessagesMediaPlaylistItemId {
                    initialId = itemId.messageId.id
                }
                playlistLocation = .savedMusic(context: playingContext, at: initialId, canReorder: canReorder)
            } else if !listState.files.isEmpty {
                context.sharedContext.mediaManager.setPlaylist((context, PeerMessagesMediaPlaylist(context: context, location: playlistLocation, chatLocationContextHolder: nil)), type: .music, control: .playback(.play))
            } else {
                // An answered-empty list has nothing to play or show (P §5 #3).
                return
            }
            Queue.mainQueue().after(0.1) {
                let musicController = context.sharedContext.makeOverlayAudioPlayerController(
                    context: context,
                    chatLocation: .peer(id: peerId),
                    type: .music,
                    initialMessageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Local, id: initialId),
                    initialOrder: .regular,
                    playlistLocation: playlistLocation,
                    parentNavigationController: controller.navigationController as? NavigationController
                )
                musicController.navigationPresentation = .flatModal
                controller.push(musicController)
            }
        }))
    }
}

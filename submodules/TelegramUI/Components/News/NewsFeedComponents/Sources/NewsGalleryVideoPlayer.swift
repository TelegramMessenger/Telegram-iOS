import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import Display
import AccountContext
import TelegramCore
import TelegramUIPreferences
import UniversalMediaPlayer
import TelegramUniversalVideoContent
import NewsFeedSupport

/// What decides whether an expanded post's videos play in place: the user's auto-download settings (their autoplay
/// switches included, `energyUsageSettings`) and the network now, as a chat reads them for a channel's messages.
public struct NewsMediaAutoplaySettings: Equatable {
    public let downloadSettings: MediaAutoDownloadSettings
    public let networkType: MediaAutoDownloadNetworkType

    public init(downloadSettings: MediaAutoDownloadSettings, networkType: MediaAutoDownloadNetworkType) {
        self.downloadSettings = downloadSettings
        self.networkType = networkType
    }
}

#if DEBUG
/// `TG_NEWS_DEBUG_LOOP_SECONDS=8` (a launch variable, debug builds): a streamed video loops its first 8 seconds instead of
/// two minutes, so the loop shows in a short recording.
private let newsDebugStreamedLoopDuration: Double? = ProcessInfo.processInfo.environment["TG_NEWS_DEBUG_LOOP_SECONDS"].flatMap(Double.init)
#endif

/// An expanded post's gallery video or GIF playing in place, muted, as the chat's media bubble plays it
/// (`ChatMessageInteractiveMediaNode`), but every one the autoplay switches allow (`newsInlineVideoPlayback`). It plays
/// only while on screen (`isOnScreen`); a GIF loops, a video loops without sound; one that streams (past the
/// auto-download size limit) loops its first two minutes; while on screen a file auto-downloaded in full is fetched, as
/// in the chat; the media viewer takes the playing video over (one content id, `.message(stableId, fileId)`, and
/// `OpenChatMessageParams.mode` `.automaticPlayback`).
final class NewsGalleryVideoPlayer {
    /// Over the poster, under a spoiler's dust and "▶ 0:12"; the video is clipped to the gallery's corners.
    let view = UIView()
    private var videoNode: UniversalVideoNode?
    private var videoKey: VideoKey?
    private var fetchKey: EngineMedia.Id?
    private var fetchSignal: Signal<Void, NoError>?
    private let fetchDisposable = MetaDisposable()
    private var isFetching = false
    private var statusDisposable: Disposable?
    private var status: MediaPlayerStatus?
    private var countdownTimer: SwiftSignalKit.Timer?
    private var reportedRemaining: Int?
    /// A streamed video starts over here (`NewsInlineVideoPlayback.loopsFirst`); nil: it loops whole.
    private var loopLimit: Double?
    /// When it last started over: the next status may still read past the limit.
    private var lastLoopSeek: Double = 0.0

    /// The whole seconds left while a video (not a GIF) plays, for "▶ 0:12" (the chat's badge counts down too); nil when
    /// it does not play.
    var remainingTimeUpdated: ((Int?) -> Void)?

    /// Some of the item is on screen: in a window, in the list's viewport and in the strip's bounds.
    var isOnScreen = false {
        didSet {
            if self.isOnScreen != oldValue {
                self.applyOnScreen()
            }
        }
    }

    /// The whole seconds left while a video plays, as last reported.
    var remaining: Int? {
        return self.reportedRemaining
    }

    /// The player plays in place now: a tap hands it to the media viewer.
    var playsInPlace: Bool {
        return self.videoNode != nil
    }

    private struct VideoKey: Equatable {
        let stableId: UInt32
        let fileId: EngineMedia.Id
        let captureProtected: Bool
    }

    init() {
        self.view.isUserInteractionEnabled = false
        self.view.clipsToBounds = true
        self.view.layer.cornerCurve = .continuous
    }

    deinit {
        self.fetchDisposable.dispose()
        self.statusDisposable?.dispose()
        self.countdownTimer?.invalidate()
        self.videoNode?.canAttachContent = false
    }

    /// The item shows `file` of `message` (nil: a photo): plays it in place as `newsInlineVideoPlayback` says (`settings`
    /// nil, or a concealed spoiler: never), at `size` with `cornerRadius`.
    func update(context: AccountContext, message: EngineMessage, file: TelegramMediaFile?, settings: NewsMediaAutoplaySettings?, isConcealed: Bool, size: CGSize, cornerRadius: CGFloat) {
        self.view.layer.cornerRadius = cornerRadius
        self.view.frame = CGRect(origin: CGPoint(), size: size)
        guard let file else {
            self.stopFetching()
            self.fetchKey = nil
            self.fetchSignal = nil
            self.removeVideoNode()
            return
        }

        var autoDownload: NewsMediaAutoDownload = .none
        var playback: NewsInlineVideoPlayback?
        if let settings {
            let media: EngineMedia = .file(file)
            if shouldDownloadMediaAutomatically(settings: settings.downloadSettings, peerType: .channel, networkType: settings.networkType, authorPeerId: message.author?.id, contactsPeerIds: Set(), media: media) {
                autoDownload = .full
            } else if shouldPredownloadMedia(settings: settings.downloadSettings, peerType: .channel, networkType: settings.networkType, media: media) {
                autoDownload = .prefetch
            }
            if !isConcealed {
                let energy = context.sharedContext.energyUsageSettings
                let isHLS = NativeVideoContent.isHLSVideo(file: file)
                let isComplete = (autoDownload != .full || isHLS) && context.engine.resources.completedResourcePath(id: EngineMediaResource.Id(file.resource.id)) != nil
                let facts = NewsInlineVideoFacts(isGif: file.isAnimated, isHLS: isHLS, isStreamable: isMediaStreamable(message: message, media: file), isSecret: message.containsSecretMedia, isComplete: isComplete, autoDownload: autoDownload)
                playback = newsInlineVideoPlayback(facts, autoplayGifs: energy.autoplayGif, autoplayVideos: energy.autoplayVideo)
            }
        }

        // As the chat: a file auto-downloaded in full is fetched while on screen, whether or not it plays. An adaptive
        // video streams instead.
        if autoDownload == .full, !NativeVideoContent.isHLSVideo(file: file) {
            if self.fetchKey != file.fileId {
                self.stopFetching()
                self.fetchKey = file.fileId
                self.fetchSignal = messageMediaFileInteractiveFetched(context: context, message: message._asMessage(), file: file, userInitiated: false)
            }
        } else {
            self.stopFetching()
            self.fetchKey = nil
            self.fetchSignal = nil
        }

        if let playback {
            let key = VideoKey(stableId: message.stableId, fileId: file.fileId, captureProtected: message._asMessage().isCopyProtected())
            if self.videoKey != key {
                self.removeVideoNode()
                self.makeVideoNode(context: context, message: message, file: file, key: key)
            }
            // A video downloaded meanwhile plays on whole, from where it is.
            switch playback {
            case .whole:
                self.loopLimit = nil
            case let .loopsFirst(duration):
                #if DEBUG
                self.loopLimit = newsDebugStreamedLoopDuration ?? duration
                #else
                self.loopLimit = duration
                #endif
            }
        } else {
            self.removeVideoNode()
            self.loopLimit = nil
        }

        if let videoNode = self.videoNode {
            videoNode.frame = CGRect(origin: CGPoint(), size: size)
            videoNode.updateLayout(size: size, transition: .immediate)
        }
        self.applyOnScreen()
    }

    private func makeVideoNode(context: AccountContext, message: EngineMessage, file: TelegramMediaFile, key: VideoKey) {
        let id: NativeVideoContentId = .message(message.stableId, file.fileId)
        let userLocation: MediaResourceUserLocation = .peer(message.id.peerId)
        let fileReference: FileMediaReference = .message(message: MessageReference(message._asMessage()), media: file)
        // A video keeps playing without sound when another app takes the audio session; a GIF has none.
        let isVideo = !file.isAnimated
        var useInlineHLS = true
        if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["ios_inline_hls_v2"] as? Double {
            useInlineHLS = value != 0.0
        }
        let content: UniversalVideoContent
        if NativeVideoContent.isHLSVideo(file: file), useInlineHLS {
            content = HLSVideoContent(id: id, userLocation: userLocation, fileReference: fileReference, loopVideo: file.isAnimated, enableSound: false, fetchAutomatically: false, autoFetchFullSizeThumbnail: true, captureProtected: key.captureProtected, codecConfiguration: HLSCodecConfiguration(context: context), continuePlayingWithoutSoundOnLostAudioSession: isVideo, placeholderColor: .clear)
        } else {
            var playedReference = fileReference
            if NativeVideoContent.isHLSVideo(file: file), let minimized = HLSVideoContent.minimizedHLSQuality(file: fileReference, codecConfiguration: HLSCodecConfiguration(context: context)) {
                // Inline HLS off: the smallest quality's file, as the chat plays it then.
                playedReference = minimized.file
            }
            content = NativeVideoContent(id: id, userLocation: userLocation, fileReference: playedReference, streamVideo: isMediaStreamable(message: message, media: playedReference.media) ? .conservative : .none, loopVideo: file.isAnimated, enableSound: false, fetchAutomatically: false, autoFetchFullSizeThumbnail: true, continuePlayingWithoutSoundOnLostAudioSession: isVideo, placeholderColor: .clear, captureProtected: key.captureProtected, storeAfterDownload: nil)
        }
        let decoration = ChatBubbleVideoDecoration(corners: ImageCorners(), nativeSize: file.dimensions?.cgSize ?? CGSize(width: 1.0, height: 1.0), contentMode: .aspectFill, backgroundColor: .clear)
        let videoNode = UniversalVideoNode(context: context, decoration: decoration, content: content, priority: .embedded)
        videoNode.isUserInteractionEnabled = false
        videoNode.ownsContentNodeUpdated = { [weak videoNode] owns in
            guard let videoNode else {
                return
            }
            // The media viewer holds the video while it shows it: the poster stands in here meanwhile.
            videoNode.isHidden = !owns
            if owns {
                videoNode.setBaseRate(1.0)
                videoNode.continuePlayingWithoutSound()
            }
        }
        self.view.addSubview(videoNode.view)
        self.videoNode = videoNode
        self.videoKey = key
        // The countdown, and a streamed video's two-minute loop.
        self.statusDisposable = (videoNode.status
        |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.statusUpdated(status)
        })
    }

    private func removeVideoNode() {
        guard let videoNode = self.videoNode else {
            return
        }
        videoNode.canAttachContent = false
        videoNode.view.removeFromSuperview()
        self.videoNode = nil
        self.videoKey = nil
        self.statusDisposable?.dispose()
        self.statusDisposable = nil
        self.statusUpdated(nil)
    }

    private func applyOnScreen() {
        if let videoNode = self.videoNode {
            if self.isOnScreen {
                if !videoNode.canAttachContent {
                    videoNode.canAttachContent = true
                    if videoNode.hasAttachedContext {
                        videoNode.play()
                    }
                }
            } else {
                videoNode.canAttachContent = false
            }
        }
        if self.isOnScreen, let fetchSignal = self.fetchSignal {
            if !self.isFetching {
                self.isFetching = true
                self.fetchDisposable.set(fetchSignal.start())
            }
        } else {
            self.stopFetching()
        }
    }

    private func stopFetching() {
        if self.isFetching {
            self.isFetching = false
            self.fetchDisposable.set(nil)
        }
    }

    // MARK: The countdown (the chat's badge: the time left, ticking while the video plays) and the streamed loop

    private func statusUpdated(_ status: MediaPlayerStatus?) {
        self.status = status
        if let status, case .playing = status.status {
            if self.countdownTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
                    self?.reportRemaining()
                    self?.loopIfPastLimit()
                }, queue: Queue.mainQueue())
                self.countdownTimer = timer
                timer.start()
            }
        } else {
            self.countdownTimer?.invalidate()
            self.countdownTimer = nil
        }
        self.reportRemaining()
    }

    /// Where playback is now: the last status, run on while it plays.
    private func currentPosition(_ status: MediaPlayerStatus) -> Double {
        var position = status.timestamp
        if !status.generationTimestamp.isZero, case .playing = status.status {
            position += CACurrentMediaTime() - status.generationTimestamp
        }
        return position
    }

    /// A streamed video past its first two minutes starts over (to within a tick, half a second): it never streams
    /// further.
    private func loopIfPastLimit() {
        guard let limit = self.loopLimit, let status = self.status, let videoNode = self.videoNode, status.duration > limit else {
            return
        }
        let now = CACurrentMediaTime()
        // The status after a seek may lag: one seek a second at most.
        if self.currentPosition(status) >= limit && now - self.lastLoopSeek > 1.0 {
            self.lastLoopSeek = now
            videoNode.seek(0.0)
        }
    }

    private func reportRemaining() {
        var remaining: Int?
        if let status = self.status, status.duration > 0.0 {
            remaining = max(0, Int(status.duration) - Int(self.currentPosition(status)))
        }
        if remaining != self.reportedRemaining {
            self.reportedRemaining = remaining
            self.remainingTimeUpdated?(remaining)
        }
    }
}

import Foundation

/// How much of a post's video the feed fetches by itself: the user's auto-download settings for channels
/// (`shouldDownloadMediaAutomatically`, `shouldPredownloadMedia`), as the chat decides for a message's video.
public enum NewsMediaAutoDownload: Equatable {
    case none
    case prefetch
    case full
}

/// An expanded post's gallery video or GIF, as the feed sees it when it decides to play it in place.
public struct NewsInlineVideoFacts: Equatable {
    /// A GIF (an animated, soundless file).
    public var isGif: Bool
    /// An adaptive (HLS) video: it always streams.
    public var isHLS: Bool
    /// The file can play while it downloads (`isMediaStreamable`: it says so and is not tiny).
    public var isStreamable: Bool
    public var isSecret: Bool
    /// The whole file is on disk already.
    public var isComplete: Bool
    public var autoDownload: NewsMediaAutoDownload

    public init(isGif: Bool, isHLS: Bool, isStreamable: Bool, isSecret: Bool, isComplete: Bool, autoDownload: NewsMediaAutoDownload) {
        self.isGif = isGif
        self.isHLS = isHLS
        self.isStreamable = isStreamable
        self.isSecret = isSecret
        self.isComplete = isComplete
        self.autoDownload = autoDownload
    }
}

/// How a gallery video plays in place.
public enum NewsInlineVideoPlayback: Equatable {
    /// The whole video loops: it is on disk, or downloaded in full as auto-download fetches it.
    case whole
    /// It streams, fetching only what it plays, and loops its first `duration` seconds.
    case loopsFirst(duration: Double)
}

/// How long a streamed video plays in place before it starts over.
public let newsInlineVideoStreamedLoopDuration: Double = 120.0

/// Whether and how a gallery video or GIF plays by itself, muted, while it is on screen (the user, 2026-12-03: every
/// video, unlike the chat, which plays only what auto-download fetches in full). Only the autoplay switches stop it, and
/// secret media never plays. A file on disk or auto-downloaded in full (an adaptive video aside: it streams) loops whole;
/// anything else streams and loops its first two minutes (`newsInlineVideoStreamedLoopDuration`), so a long video never
/// streams past them. A file that cannot stream and is not auto-downloaded would have to download whole first: it stays
/// still. A concealed spoiler is the gallery's own gate.
public func newsInlineVideoPlayback(_ facts: NewsInlineVideoFacts, autoplayGifs: Bool, autoplayVideos: Bool) -> NewsInlineVideoPlayback? {
    if facts.isSecret {
        return nil
    }
    guard facts.isGif ? autoplayGifs : autoplayVideos else {
        return nil
    }
    if facts.isComplete || (facts.autoDownload == .full && !facts.isHLS) {
        return .whole
    }
    if facts.isHLS || facts.isStreamable {
        return .loopsFirst(duration: newsInlineVideoStreamedLoopDuration)
    }
    return nil
}

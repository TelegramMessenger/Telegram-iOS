import XCTest
@testable import NewsFeedSupport

/// An expanded post's gallery videos and GIFs play in place, every one the autoplay switches allow; a streamed one loops
/// its first two minutes (the user, 2026-12-03).
final class NewsInlineVideoPolicyTests: XCTestCase {
    private let streamed: NewsInlineVideoPlayback = .loopsFirst(duration: newsInlineVideoStreamedLoopDuration)

    private func playback(gif: Bool = false, hls: Bool = false, streamable: Bool = true, secret: Bool = false, complete: Bool = false, _ autoDownload: NewsMediaAutoDownload, gifs: Bool = true, videos: Bool = true) -> NewsInlineVideoPlayback? {
        return newsInlineVideoPlayback(NewsInlineVideoFacts(isGif: gif, isHLS: hls, isStreamable: streamable, isSecret: secret, isComplete: complete, autoDownload: autoDownload), autoplayGifs: gifs, autoplayVideos: videos)
    }

    func testStreamedLoopIsTwoMinutes() {
        XCTAssertEqual(newsInlineVideoStreamedLoopDuration, 120.0)
    }

    // On disk or downloaded in full by auto-download: no data beyond the file, the whole video loops.
    func testDownloadedVideoLoopsWhole() {
        XCTAssertEqual(self.playback(.full), .whole)
        XCTAssertEqual(self.playback(complete: true, .none), .whole)
        XCTAssertEqual(self.playback(streamable: false, .full), .whole)
        XCTAssertEqual(self.playback(gif: true, streamable: false, .full), .whole)
    }

    // Past the auto-download size limit (or with auto-download off) a video still plays: it streams its first minutes.
    func testLargerVideoStreamsItsFirstTwoMinutes() {
        XCTAssertEqual(self.playback(.prefetch), self.streamed)
        XCTAssertEqual(self.playback(.none), self.streamed)
        XCTAssertEqual(self.playback(gif: true, .none), self.streamed)
    }

    // An adaptive video always streams, even within the size limit; on disk it is whole.
    func testAdaptiveVideoStreams() {
        XCTAssertEqual(self.playback(hls: true, streamable: true, .full), self.streamed)
        XCTAssertEqual(self.playback(hls: true, streamable: false, .none), self.streamed)
        XCTAssertEqual(self.playback(hls: true, complete: true, .none), .whole)
    }

    // A file that cannot stream would have to download whole before it plays.
    func testUnstreamableFileNotDownloadedStaysStill() {
        XCTAssertNil(self.playback(streamable: false, .prefetch))
        XCTAssertNil(self.playback(gif: true, streamable: false, .none))
    }

    func testAutoplaySwitchesAndSecretMediaStopIt() {
        XCTAssertNil(self.playback(.full, videos: false))
        XCTAssertEqual(self.playback(.full, gifs: false), .whole)
        XCTAssertNil(self.playback(gif: true, .full, gifs: false))
        XCTAssertEqual(self.playback(gif: true, .full, videos: false), .whole)
        XCTAssertNil(self.playback(secret: true, complete: true, .full))
    }
}

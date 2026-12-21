import AVFoundation
import CoreMedia
import CoreVideo
import QuartzCore
import XCTest
import Postbox
import SwiftSignalKit
import TelegramAudio
import TelegramCore
@testable import UniversalMediaPlayer

// The frame output: the player's video end for an owner that draws the frames itself (the dual round video's layers).
final class MediaPlayerFrameOutputTests: XCTestCase {
    private static let initializeTempBox: Void = {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "MediaPlayerFrameOutputTests-TempBox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
    }()

    /// The output logs (a transferred stream, a failed session); a test process has no shared logger otherwise.
    private static let loggerInstalled: Bool = {
        let path = NSTemporaryDirectory() + "MediaPlayerFrameOutputTests-logs"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        return true
    }()

    private var createdFiles: [URL] = []

    override func setUp() {
        super.setUp()
        let _ = Self.loggerInstalled
    }

    override func tearDown() {
        for url in self.createdFiles {
            try? FileManager.default.removeItem(at: url)
        }
        self.createdFiles = []
        super.tearDown()
    }

    // MARK: Decoding

    func testDecodesCompressedH264() throws {
        try self.checkDecodesEveryFrame(codec: .h264)
    }

    func testDecodesCompressedHEVC() throws {
        try self.checkDecodesEveryFrame(codec: .hevc)
    }

    private func checkDecodesEveryFrame(codec: AVVideoCodecType) throws {
        let samples = try Self.compressedSamples(of: self.fixture(codec: codec))
        XCTAssertEqual(samples.count, Self.frameCount)
        XCTAssertNil(CMSampleBufferGetImageBuffer(samples[0]), "the fixture's samples are compressed")
        let output = MediaPlayerFrameOutput()
        for sample in samples {
            output.enqueue(sample)
        }
        let times = Self.presentationTimes(of: samples)
        XCTAssertEqual(times.count, Self.frameCount)
        for time in times {
            let frame = try XCTUnwrap(output.frame(atOrBefore: time), "the frame at \(time)")
            XCTAssertEqual(frame.presentationTime, time, accuracy: 0.0001)
            XCTAssertEqual(CVPixelBufferGetWidth(frame.pixelBuffer), Self.side)
            XCTAssertEqual(CVPixelBufferGetHeight(frame.pixelBuffer), Self.side)
            XCTAssertNotNil(CVPixelBufferGetIOSurface(frame.pixelBuffer), "layers show only IOSurface-backed buffers")
        }
    }

    func testKeepsDecodedFramesAsTheyAre() throws {
        let samples = try Self.decodedSamples(of: self.fixture(codec: .h264))
        let sample = try XCTUnwrap(samples.first)
        let imageBuffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        XCTAssertNotNil(CVPixelBufferGetIOSurface(imageBuffer))
        let output = MediaPlayerFrameOutput()
        output.enqueue(sample)
        let frame = try XCTUnwrap(output.frame(atOrBefore: Self.outputTime(of: sample)))
        XCTAssertTrue(frame.pixelBuffer === imageBuffer)
    }

    func testNonIOSurfaceDecodedFrameIsTransferred() throws {
        var created: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, kCVPixelFormatType_32BGRA, nil, &created), kCVReturnSuccess)
        let buffer = try XCTUnwrap(created)
        XCTAssertNil(CVPixelBufferGetIOSurface(buffer))
        let output = MediaPlayerFrameOutput()
        output.enqueue(try Self.sample(imageBuffer: buffer, time: 0.5))
        let frame = try XCTUnwrap(output.frame(atOrBefore: 0.5))
        XCTAssertNotNil(CVPixelBufferGetIOSurface(frame.pixelBuffer))
        XCTAssertEqual(CVPixelBufferGetWidth(frame.pixelBuffer), 64)
        XCTAssertEqual(CVPixelBufferGetHeight(frame.pixelBuffer), 48)
        XCTAssertEqual(frame.presentationTime, 0.5, accuracy: 0.0001)
    }

    // MARK: Attachments and flushing

    func testDoNotDisplayFramesAreNotKept() throws {
        let samples = try Self.compressedSamples(of: self.fixture(codec: .h264))
        let times = Self.presentationTimes(of: samples)
        let hidden = Set(times.prefix(5))
        for sample in samples where hidden.contains(Self.outputTime(of: sample)) {
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)! as NSArray
            (attachments[0] as! NSMutableDictionary).setValue(kCFBooleanTrue, forKey: kCMSampleAttachmentKey_DoNotDisplay as String)
        }
        let output = MediaPlayerFrameOutput()
        for sample in samples {
            output.enqueue(sample)
        }
        XCTAssertNil(output.frame(atOrBefore: times[4]), "a frame marked not to be displayed is decoded, not kept")
        XCTAssertEqual(try XCTUnwrap(output.frame(atOrBefore: times[5])).presentationTime, times[5], accuracy: 0.0001)
    }

    func testFlushDropsQueue() throws {
        let output = MediaPlayerFrameOutput()
        for index in 0 ..< 4 {
            output.enqueue(try Self.surfaceSample(time: Double(index) / 30.0))
        }
        output.flush()
        XCTAssertNil(output.frame(atOrBefore: 10.0))
    }

    func testFrameAtOrBeforeIsFloorAndReleases() throws {
        let output = MediaPlayerFrameOutput()
        for index in 0 ..< 3 {
            output.enqueue(try Self.surfaceSample(time: Double(index) / 30.0))
        }
        XCTAssertEqual(try XCTUnwrap(output.frame(atOrBefore: 0.05)).presentationTime, 1.0 / 30.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(output.frame(atOrBefore: 0.05)).presentationTime, 1.0 / 30.0, accuracy: 0.0001, "the frame shown stays")
        XCTAssertNil(output.frame(atOrBefore: 0.0), "the frames before the one shown are released")
    }

    func testAStandingClockBeforeEveryFrameGetsTheFirst() throws {
        let output = MediaPlayerFrameOutput()
        let timebase = output.timebase
        CMTimebaseSetTime(timebase, time: CMTime(seconds: 0.51, preferredTimescale: 600))
        for index in 16 ..< 19 {
            output.enqueue(try Self.surfaceSample(time: Double(index) / 30.0))
        }
        XCTAssertNil(output.frame(atOrBefore: 0.51))
        XCTAssertEqual(try XCTUnwrap(output.frame(forStandingClockAt: 0.51)).presentationTime, 16.0 / 30.0, accuracy: 0.0001, "the first frame after the clock")
        XCTAssertEqual(try XCTUnwrap(output.frame(forStandingClockAt: 0.55)).presentationTime, 16.0 / 30.0, accuracy: 0.0001, "one at or before the clock, as `frame(atOrBefore:)`")
    }

    func testOnlyASeekAfterFramesNeedsAFrameForAStandingClock() throws {
        let output = MediaPlayerFrameOutput()
        XCTAssertFalse(output.needsFrameForStandingClock, "before its first frame (a paused message keeps its preview)")
        output.enqueue(try Self.surfaceSample(time: 0.0))
        Self.spin(for: 0.05)
        XCTAssertFalse(output.needsFrameForStandingClock, "it has a frame")
        output.flush()
        XCTAssertTrue(output.needsFrameForStandingClock, "a seek emptied it")
        output.enqueue(try Self.surfaceSample(time: 0.5))
        XCTAssertFalse(output.needsFrameForStandingClock)
    }

    func testReadinessFollowsQueue() throws {
        let output = MediaPlayerFrameOutput()
        for index in 1 ... 5 {
            output.enqueue(try Self.surfaceSample(time: Double(index) / 30.0))
        }
        XCTAssertTrue(output.isReadyForMoreMediaData, "5 frames ahead of the clock")
        output.enqueue(try Self.surfaceSample(time: 6.0 / 30.0))
        XCTAssertFalse(output.isReadyForMoreMediaData, "\(MediaPlayerFrameOutput.maxQueuedFrames) frames ahead of the clock")
        var requests = 0
        output.requestMediaDataWhenReady(on: DispatchQueue.main, using: {
            requests += 1
        })
        Self.spin(for: 0.1)
        XCTAssertEqual(requests, 0, "not ready: the request waits")
        let _ = output.frame(atOrBefore: 3.0 / 30.0)
        Self.spin(timeout: 1.0, until: { requests > 0 })
        XCTAssertEqual(requests, 1, "consuming frames runs the pending request")
        output.stopRequestingMediaData()
    }

    // MARK: The clock

    /// An owner that draws only while the clock runs learns when it starts and stops: a paused player that resumes
    /// enqueues nothing until frames are taken, so nothing else would wake it.
    func testClockChangesReachTheOwner() {
        let output = MediaPlayerFrameOutput()
        var changes = 0
        output.onClockChanged = {
            XCTAssertTrue(Thread.isMainThread)
            changes += 1
        }
        var created: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &created)
        let timebase = created!
        output.setTimebase(timebase)
        Self.spin(timeout: 1.0, until: { changes >= 1 })
        XCTAssertEqual(changes, 1, "a new clock is a change")

        CMTimebaseSetRate(timebase, rate: 1.0)
        Self.spin(timeout: 1.0, until: { changes >= 2 })
        XCTAssertEqual(changes, 2, "the player's clock starts")
        CMTimebaseSetRate(timebase, rate: 0.0)
        Self.spin(timeout: 1.0, until: { changes >= 3 })
        XCTAssertEqual(changes, 3, "the player's clock stops")

        // The clock it no longer follows is not watched.
        var replacement: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &replacement)
        output.setTimebase(replacement!)
        Self.spin(timeout: 1.0, until: { changes >= 4 })
        CMTimebaseSetRate(timebase, rate: 1.0)
        Self.spin(for: 0.2)
        XCTAssertEqual(changes, 4, "only the clock it follows")
    }

    // MARK: The decoder session

    func testRecreatesSessionAfterInvalidation() throws {
        let samples = try Self.compressedSamples(of: self.fixture(codec: .h264))
        let output = MediaPlayerFrameOutput()
        for sample in samples.prefix(10) {
            output.enqueue(sample)
        }
        output.invalidateDecoderForTesting()
        output.flush()
        for sample in samples {
            output.enqueue(sample)
        }
        for time in Self.presentationTimes(of: samples) {
            XCTAssertEqual(try XCTUnwrap(output.frame(atOrBefore: time), "the frame at \(time)").presentationTime, time, accuracy: 0.0001)
        }
    }

    func testRecreatesSessionOnlyAfterInvalidSessionOrDecoderMalfunction() {
        XCTAssertFalse(MediaPlayerFrameOutput.recreatesSession(after: noErr))
        XCTAssertTrue(MediaPlayerFrameOutput.recreatesSession(after: kVTInvalidSessionErr))
        XCTAssertEqual(kVTInvalidSessionErr, -12903)
        XCTAssertTrue(MediaPlayerFrameOutput.recreatesSession(after: kVTVideoDecoderMalfunctionErr))
        XCTAssertEqual(kVTVideoDecoderMalfunctionErr, -12911)
        XCTAssertFalse(MediaPlayerFrameOutput.recreatesSession(after: kVTVideoDecoderBadDataErr))
    }

    func testDecodeFailureIsLoggedOncePerFormatAndFlush() {
        var log = MediaPlayerFrameOutput.DecodeFailureLog()
        XCTAssertTrue(log.failed())
        // A persistent malfunction: each sample fails, the session is recreated, the retry fails again.
        for _ in 0 ..< 5 {
            log.sessionRecreatedAfterFailure()
            XCTAssertFalse(log.failed())
        }
        log.sessionMadeForNewFormat()
        XCTAssertTrue(log.failed())
        XCTAssertFalse(log.failed())
        log.flushed()
        XCTAssertTrue(log.failed())
    }

    func testRebuildsSessionOnFormatChange() throws {
        let h264 = try Self.compressedSamples(of: self.fixture(codec: .h264))
        let hevc = try Self.compressedSamples(of: self.fixture(codec: .hevc))
        let output = MediaPlayerFrameOutput()
        for sample in h264 {
            output.enqueue(sample)
        }
        let lastH264 = try XCTUnwrap(Self.presentationTimes(of: h264).last)
        XCTAssertEqual(try XCTUnwrap(output.frame(atOrBefore: lastH264)).presentationTime, lastH264, accuracy: 0.0001)
        output.flush()
        for sample in hevc {
            output.enqueue(sample)
        }
        for time in Self.presentationTimes(of: hevc) {
            XCTAssertEqual(try XCTUnwrap(output.frame(atOrBefore: time), "the HEVC frame at \(time)").presentationTime, time, accuracy: 0.0001)
        }
    }

    // MARK: The players

    func testChunkPlayerFeedsFrameOutput() throws {
        let _ = Self.initializeTempBox
        let file = TempBox.shared.tempFile(fileName: "part.mp4")
        try FileManager.default.copyItem(at: self.fixture(codec: .h264), to: URL(fileURLWithPath: file.path))
        let output = MediaPlayerFrameOutput()
        let playerNode = MediaPlayerNode(frameOutput: output)
        let part = ChunkMediaPlayerPart(startTime: 0.0, endTime: 1.0, content: ChunkMediaPlayerPart.TempFile(file: file), codecName: nil, offsetTime: 0.0)
        let player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            audioSessionManager: ManagedAudioSessionImpl(),
            source: .externalParts(.single(ChunkMediaPlayerPartsState(duration: 1.0, content: .parts([part])))),
            video: true,
            enableSound: false,
            playerNode: playerNode
        )
        try self.checkPlays(output: output, play: { player.play() })
        withExtendedLifetime(player) {
        }
    }

    /// A paused player seeked (a scrub on the round video's ring): the owner, drawing the standing clock, gets the
    /// frame that shows the seek's time. Between two frames (0.51 s: the 0.5 s frame comes before the seek, so the
    /// player does not display it), that is the first frame after it.
    func testPausedChunkPlayerSeekDecodesTheFrameAtTheSeek() throws {
        let _ = Self.initializeTempBox
        let file = TempBox.shared.tempFile(fileName: "part.mp4")
        try FileManager.default.copyItem(at: self.fixture(codec: .h264), to: URL(fileURLWithPath: file.path))
        let output = MediaPlayerFrameOutput()
        let playerNode = MediaPlayerNode(frameOutput: output)
        let part = ChunkMediaPlayerPart(startTime: 0.0, endTime: 1.0, content: ChunkMediaPlayerPart.TempFile(file: file), codecName: nil, offsetTime: 0.0)
        let player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            audioSessionManager: ManagedAudioSessionImpl(),
            source: .externalParts(.single(ChunkMediaPlayerPartsState(duration: 1.0, content: .parts([part])))),
            video: true,
            enableSound: false,
            playerNode: playerNode
        )
        var decoded = 0
        var clockChanges = 0
        output.onFrame = {
            decoded += 1
        }
        output.onClockChanged = {
            clockChanges += 1
        }
        player.play()
        Self.spin(timeout: 3.0, until: {
            _ = output.frame(atOrBefore: output.time(atHostTime: CACurrentMediaTime()))
            return CMTimebaseGetRate(output.timebase) > 0.0 && CMTimebaseGetTime(output.timebase).seconds > 0.1
        })
        player.pause()
        Self.spin(timeout: 1.0, until: { CMTimebaseGetRate(output.timebase) == 0.0 })
        XCTAssertEqual(CMTimebaseGetRate(output.timebase), 0.0, "paused")
        Self.spin(for: 0.2)
        let decodedBeforeSeek = decoded
        let clockChangesBeforeSeek = clockChanges

        player.seek(timestamp: 0.51, play: nil)
        Self.spin(for: 0.5)

        let clock = CMTimebaseGetTime(output.timebase).seconds
        XCTAssertNil(output.frame(atOrBefore: clock), "nothing from before the seek is displayed")
        let shown = output.frame(forStandingClockAt: clock)
        print("[PausedSeek] clock \(clock) rate \(CMTimebaseGetRate(output.timebase)) decoded after seek \(decoded - decodedBeforeSeek) clock changes after seek \(clockChanges - clockChangesBeforeSeek) standing \(shown.map { String($0.presentationTime) } ?? "nil")")
        XCTAssertEqual(clock, 0.51, accuracy: 0.001, "the clock stands at the seek")
        XCTAssertGreaterThan(decoded, decodedBeforeSeek, "frames decoded after the paused seek")
        let drawn = try XCTUnwrap(shown, "a frame for the standing clock")
        XCTAssertEqual(drawn.presentationTime, 16.0 / 30.0, accuracy: 0.001, "the first frame after the seek")
        withExtendedLifetime(player) {
        }
    }

    /// A paused player that never played decodes nothing at a seek (its message keeps its preview, as before).
    func testNeverPlayedChunkPlayerDecodesNothingAtAPausedSeek() throws {
        let _ = Self.initializeTempBox
        let file = TempBox.shared.tempFile(fileName: "part.mp4")
        try FileManager.default.copyItem(at: self.fixture(codec: .h264), to: URL(fileURLWithPath: file.path))
        let output = MediaPlayerFrameOutput()
        let playerNode = MediaPlayerNode(frameOutput: output)
        let part = ChunkMediaPlayerPart(startTime: 0.0, endTime: 1.0, content: ChunkMediaPlayerPart.TempFile(file: file), codecName: nil, offsetTime: 0.0)
        let player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            audioSessionManager: ManagedAudioSessionImpl(),
            source: .externalParts(.single(ChunkMediaPlayerPartsState(duration: 1.0, content: .parts([part])))),
            video: true,
            enableSound: false,
            playerNode: playerNode
        )
        var decoded = 0
        output.onFrame = {
            decoded += 1
        }
        Self.spin(for: 0.3)
        player.seek(timestamp: 0.51, play: nil)
        Self.spin(for: 0.5)
        XCTAssertEqual(decoded, 0)
        withExtendedLifetime(player) {
        }
    }

    /// A paused scrub: a seek every refresh across the file while frames decode. The main thread's longest gap.
    func testPausedChunkPlayerScrubKeepsTheMainThreadFree() throws {
        let _ = Self.initializeTempBox
        let file = TempBox.shared.tempFile(fileName: "part.mp4")
        try FileManager.default.copyItem(at: self.fixture(codec: .h264), to: URL(fileURLWithPath: file.path))
        let output = MediaPlayerFrameOutput()
        let playerNode = MediaPlayerNode(frameOutput: output)
        let part = ChunkMediaPlayerPart(startTime: 0.0, endTime: 1.0, content: ChunkMediaPlayerPart.TempFile(file: file), codecName: nil, offsetTime: 0.0)
        let player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            audioSessionManager: ManagedAudioSessionImpl(),
            source: .externalParts(.single(ChunkMediaPlayerPartsState(duration: 1.0, content: .parts([part])))),
            video: true,
            enableSound: false,
            playerNode: playerNode
        )
        var decoded = 0
        output.onFrame = {
            decoded += 1
        }
        player.play()
        Self.spin(timeout: 3.0, until: {
            _ = output.frame(atOrBefore: output.time(atHostTime: CACurrentMediaTime()))
            return CMTimebaseGetRate(output.timebase) > 0.0 && CMTimebaseGetTime(output.timebase).seconds > 0.1
        })
        player.pause()
        Self.spin(timeout: 1.0, until: { CMTimebaseGetRate(output.timebase) == 0.0 })
        Self.spin(for: 0.2)
        let decodedBeforeScrub = decoded
        var shown: [Double] = []
        var longestGap = 0.0
        var last = CACurrentMediaTime()
        // Forward then back, as a finger goes round and returns.
        var positions: [Double] = []
        for step in 0 ..< 60 {
            positions.append(Double(step) / 60.0 * 0.95)
        }
        for step in 0 ..< 60 {
            positions.append(0.95 - Double(step) / 60.0 * 0.95)
        }
        for position in positions {
            player.seek(timestamp: position, play: nil)
            let stepEnd = CACurrentMediaTime() + 1.0 / 60.0
            while CACurrentMediaTime() < stepEnd {
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                let now = CACurrentMediaTime()
                longestGap = max(longestGap, now - last)
                last = now
                if let frame = output.frame(forStandingClockAt: CMTimebaseGetTime(output.timebase).seconds), shown.last != frame.presentationTime {
                    shown.append(frame.presentationTime)
                }
            }
        }
        print("[PausedScrub] decoded \(decoded - decodedBeforeScrub) frames, \(shown.count) shown, longest main-thread gap \(String(format: "%.1f", longestGap * 1000.0)) ms")
        XCTAssertGreaterThan(shown.count, 10, "the frames follow the scrub: \(shown)")
        XCTAssertLessThan(longestGap, 0.1, "the main thread stalled \(longestGap) s")
        withExtendedLifetime(player) {
        }
    }

    func testLegacyPlayerFeedsFrameOutput() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MediaPlayerFrameOutputTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.createdFiles.append(directory)
        let postbox = try Self.makePostbox(at: directory)
        let fixture = try self.fixture(codec: .h264)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: fixture.path)[.size] as? Int64)
        let resource = LocalFileMediaResource(fileId: Int64.random(in: 1 ... Int64.max), size: size)
        let player = MediaPlayer(audioSessionManager: ManagedAudioSessionImpl(), postbox: postbox, userLocation: .other, userContentType: .video, resourceReference: .standalone(resource: resource), tempFilePath: fixture.path, streamable: .none, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: false)
        let output = MediaPlayerFrameOutput()
        let playerNode = MediaPlayerNode(frameOutput: output)
        playerNode.setCanPlaybackWithoutHierarchy(true)
        player.attachPlayerNode(playerNode)
        try self.checkPlays(output: output, play: { player.play() })
        withExtendedLifetime((player, postbox)) {
        }
    }

    /// Plays, consuming frames as a display link would: frames arrive, and the output's clock runs.
    private func checkPlays(output: MediaPlayerFrameOutput, play: () -> Void) throws {
        var decoded = 0
        output.onFrame = {
            decoded += 1
        }
        var shown: [Double] = []
        let consume = {
            if let frame = output.frame(atOrBefore: output.time(atHostTime: CACurrentMediaTime())), shown.last != frame.presentationTime {
                shown.append(frame.presentationTime)
            }
        }
        play()
        Self.spin(timeout: 3.0, until: {
            consume()
            return CMTimebaseGetRate(output.timebase) > 0.0
        })
        XCTAssertGreaterThan(CMTimebaseGetRate(output.timebase), 0.0, "the player's clock reaches the output")
        let start = CMTimebaseGetTime(output.timebase).seconds
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline {
            consume()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let advanced = CMTimebaseGetTime(output.timebase).seconds - start
        XCTAssertGreaterThanOrEqual(advanced, 0.4, "the clock advanced \(advanced) s in 0.5 s of playing")
        XCTAssertGreaterThan(decoded, 0, "frames arrive")
        XCTAssertGreaterThan(shown.count, 3, "frames shown: \(shown)")
    }

    func testNodeWithoutOutputKeepsDisplayLayer() throws {
        let plain = MediaPlayerNode()
        Self.spin(timeout: 2.0, until: { plain.videoLayer != nil })
        XCTAssertNotNil(plain.videoLayer)
        XCTAssertNil(plain.frameOutput)
        let output = MediaPlayerFrameOutput()
        let withOutput = MediaPlayerNode(frameOutput: output)
        Self.spin(for: 0.3)
        XCTAssertNil(withOutput.videoLayer)
        XCTAssertTrue(withOutput.frameOutput === output)
    }

    // MARK: Helpers

    static let side = 848
    static let frameCount = 30

    private func fixture(codec: AVVideoCodecType) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frame-output-\(codec.rawValue)-\(UUID().uuidString).mp4")
        self.createdFiles.append(url)
        try Self.writeFixture(codec: codec, to: url)
        return url
    }

    /// 848×848, 1 s at 30 fps, each frame a flat gray of its own; H.264 High with frame reordering (presentation order
    /// differs from decode order), or HEVC.
    static func writeFixture(codec: AVVideoCodecType, to url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        var compression: [String: Any] = [AVVideoAverageBitRateKey: 1_000_000]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            compression[AVVideoAllowFrameReorderingKey] = true
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Self.side,
            AVVideoHeightKey: Self.side,
            AVVideoCompressionPropertiesKey: compression,
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw XCTSkip("this simulator cannot encode \(codec.rawValue)")
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< Self.frameCount {
            let deadline = Date().addingTimeInterval(5.0)
            while !input.isReadyForMoreMediaData && Date() < deadline {
                usleep(1000)
            }
            let buffer = try Self.grayFrame(UInt8(30 + index * 6), width: Self.side, height: Self.side)
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30)), "\(String(describing: writer.error))")
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finished.signal()
        }
        finished.wait()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    /// The video track's samples as a demuxer gives them: compressed, in decode order.
    static func compressedSamples(of url: URL) throws -> [CMSampleBuffer] {
        return try Self.samples(of: url, outputSettings: nil)
    }

    /// The video track decoded by AVFoundation into IOSurface-backed BGRA buffers.
    static func decodedSamples(of url: URL) throws -> [CMSampleBuffer] {
        return try Self.samples(of: url, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
    }

    private static func samples(of url: URL, outputSettings: [String: Any]?) throws -> [CMSampleBuffer] {
        let asset = AVURLAsset(url: url)
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var result: [CMSampleBuffer] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 {
                result.append(sample)
            }
        }
        return result
    }

    /// A sample's time on the movie's timeline (the edit list applied: an H.264 track with reordering starts its media
    /// time a frame late), the time a display layer shows it at.
    static func outputTime(of sample: CMSampleBuffer) -> Double {
        return CMSampleBufferGetOutputPresentationTimeStamp(sample).seconds
    }

    static func presentationTimes(of samples: [CMSampleBuffer]) -> [Double] {
        return samples.map { Self.outputTime(of: $0) }.sorted()
    }

    static func grayFrame(_ gray: UInt8, width: Int, height: Int) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &created), kCVReturnSuccess)
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(gray), CVPixelBufferGetBytesPerRow(buffer) * height)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    /// A decoded 64×64 IOSurface-backed frame at `time`.
    static func surfaceSample(time: Double) throws -> CMSampleBuffer {
        return try Self.sample(imageBuffer: Self.grayFrame(128, width: 64, height: 64), time: time)
    }

    static func sample(imageBuffer: CVPixelBuffer, time: Double) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 600_000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    static func makePostbox(at directory: URL) throws -> Postbox {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        var opened: Postbox?
        let disposable = (openPostbox(basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970), isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
        |> deliverOnMainQueue).start(next: { result in
            if case let .postbox(postbox) = result {
                opened = postbox
            }
        })
        Self.spin(timeout: 10.0, until: { opened != nil })
        disposable.dispose()
        return try XCTUnwrap(opened)
    }

    static func spin(for interval: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    static func spin(timeout: TimeInterval, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
}

import AVFoundation
import CoreMedia
import CoreVideo
import XCTest

import DualRoundVideoFile
import DualRoundVideoModel

final class DualRoundVideoFileTests: XCTestCase {
    private var createdFiles: [URL] = []

    override func tearDown() {
        for url in self.createdFiles {
            try? FileManager.default.removeItem(at: url)
        }
        self.createdFiles = []
        super.tearDown()
    }

    // MARK: The container

    /// Whether an `.mp4` carries the side track: a timed metadata track written by `AVAssetWriter`, kept by a
    /// pass-through export. Written straight against AVFoundation: it answers the container question before any
    /// production code exists. (A movie-level `mdta` item, measured beside it on 2026-12-10, never survives in an
    /// `.mp4`: the layout stays in the message's derived data.)
    func testMp4CarriesTimedMetadata() async throws {
        let url = self.temporaryURL()
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = Self.makeVideoInput()
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        let formatHint = try XCTUnwrap(Self.sideFormatDescription())
        let side = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: formatHint)
        side.expectsMediaDataInRealTime = false
        let groups = AVAssetWriterInputMetadataAdaptor(assetWriterInput: side)
        XCTAssertTrue(writer.canAdd(video))
        writer.add(video)
        XCTAssertTrue(writer.canAdd(side), "the .mp4 writer refuses a timed metadata input")
        writer.add(side)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)

        let values = ["front", "back"]
        for index in 0 ..< 30 {
            if index % 15 == 0 {
                try Self.waitUntilReady(side)
                let item = AVMutableMetadataItem()
                item.identifier = AVMetadataIdentifier(rawValue: DualRoundVideoFileFormat.sideTrackIdentifier)
                item.dataType = kCMMetadataBaseDataType_UTF8 as String
                item.value = values[index / 15] as NSString
                let range = CMTimeRange(start: CMTime(value: CMTimeValue(index), timescale: 30), duration: CMTime(value: 15, timescale: 30))
                XCTAssertTrue(groups.append(AVTimedMetadataGroup(items: [item], timeRange: range)), "\(String(describing: writer.error))")
            }
            try Self.waitUntilReady(video)
            let buffer = try XCTUnwrap(Self.makeFrame(gray: UInt8(index * 8)))
            XCTAssertTrue(pixels.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30)), "\(String(describing: writer.error))")
        }
        video.markAsFinished()
        side.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        let written = try await Self.metadataValues(of: AVURLAsset(url: url))
        XCTAssertEqual(written, values, "the written file lost its timed metadata")

        let exported = self.temporaryURL()
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetPassthrough))
        session.shouldOptimizeForNetworkUse = true
        try await Self.export(session, to: exported)

        let result = AVURLAsset(url: exported)
        let exportedTracks = try await result.loadTracks(withMediaType: .metadata)
        XCTAssertEqual(exportedTracks.count, 1, "the export dropped the side track")
        let exportedValues = try await Self.metadataValues(of: result)
        XCTAssertEqual(exportedValues, values, "the export changed the side track's samples")
    }

    // MARK: The side track

    /// The left camera of the fixture's frame `index`: front, back from frame 20, front from frame 45.
    private static func fixtureLeft(_ index: Int) -> DualCameraPosition {
        return (20 ..< 45).contains(index) ? .back : .front
    }

    func testSideTrackReadsBackAtFrameTimes() async throws {
        let url = self.temporaryURL()
        try await Self.writeCameraLikeFile(to: url, left: Self.fixtureLeft)
        let frameTimes = await DualRoundVideoFileReader.frameTimes(of: url)
        XCTAssertEqual(frameTimes.count, Self.fixtureFrameCount)
        let readSides = await DualRoundVideoFileReader.sides(of: url)
        let sides = try XCTUnwrap(readSides)
        XCTAssertEqual(sides.samples.map(\.left), [.front, .back, .front])
        for (sample, frame) in zip(sides.samples, [0, 20, 45]) {
            XCTAssertEqual(sample.time, frameTimes[frame], accuracy: DualRoundVideoSideTimeline.timeTolerance, "the sample of frame \(frame)")
        }
        for (index, time) in frameTimes.enumerated() {
            XCTAssertEqual(sides.left(at: time), Self.fixtureLeft(index), "frame \(index) at \(time)")
        }
    }

    /// A 12 s take that trades sides twice, seconds apart, as a recording does: each side sample is appended long after
    /// its start, and the file must still finish, with every frame's side.
    func testLongTakeWithSparseTradesFinishes() async throws {
        let url = self.temporaryURL()
        let left: (Int) -> DualCameraPosition = { index in
            return (39 ..< 219).contains(index) ? .back : .front
        }
        try await Self.writeCameraLikeFile(to: url, frameCount: 360, realTime: true, left: left)
        let frameTimes = await DualRoundVideoFileReader.frameTimes(of: url)
        XCTAssertEqual(frameTimes.count, 360)
        let readSides = await DualRoundVideoFileReader.sides(of: url)
        let sides = try XCTUnwrap(readSides)
        XCTAssertEqual(sides.samples.map(\.left), [.front, .back, .front])
        for (index, time) in frameTimes.enumerated() {
            XCTAssertEqual(sides.left(at: time), left(index), "frame \(index) at \(time)")
        }
    }

    /// The camera stalls 4 s mid-take (no frame in between): the side sample that spans the gap must not break the file.
    func testFrameGapFinishes() async throws {
        let url = self.temporaryURL()
        let left: (Int) -> DualCameraPosition = { index in
            return index >= 60 ? .back : .front
        }
        try await Self.writeCameraLikeFile(to: url, frameCount: 90, realTime: true, pause: (afterFrame: 44, seconds: 4.0), left: left)
        let frameTimes = await DualRoundVideoFileReader.frameTimes(of: url)
        XCTAssertEqual(frameTimes.count, 90)
        let readSides = await DualRoundVideoFileReader.sides(of: url)
        let sides = try XCTUnwrap(readSides)
        XCTAssertEqual(sides.samples.map(\.left), [.front, .back])
        for (index, time) in frameTimes.enumerated() {
            XCTAssertEqual(sides.left(at: time), left(index), "frame \(index) at \(time)")
        }
    }

    func testFinishKeepsTracks() async throws {
        let source = self.temporaryURL()
        try await Self.writeCameraLikeFile(to: source, left: Self.fixtureLeft)
        let finished = self.temporaryURL()
        try await DualRoundVideoFileFinisher.finish(AVURLAsset(url: source), timeRange: nil, to: finished)

        let sourceSides = await DualRoundVideoFileReader.sides(of: source)
        let finishedSides = await DualRoundVideoFileReader.sides(of: finished)
        XCTAssertNotNil(finishedSides)
        XCTAssertEqual(finishedSides?.samples.map(\.left), sourceSides?.samples.map(\.left))
        for (lhs, rhs) in zip(finishedSides?.samples ?? [], sourceSides?.samples ?? []) {
            XCTAssertEqual(lhs.time, rhs.time, accuracy: DualRoundVideoSideTimeline.timeTolerance)
        }
        let asset = AVURLAsset(url: finished)
        let video = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(video.count, 1)
        if let track = video.first {
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: Self.width, height: Self.height))
        }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1, "the audio track is kept")
        let sourceFrames = await DualRoundVideoFileReader.frameTimes(of: source)
        let finishedFrames = await DualRoundVideoFileReader.frameTimes(of: finished)
        XCTAssertEqual(finishedFrames.count, sourceFrames.count)
        let raw = try Data(contentsOf: finished)
        let moov = try XCTUnwrap(raw.range(of: Data("moov".utf8))?.lowerBound)
        let mdat = try XCTUnwrap(raw.range(of: Data("mdat".utf8))?.lowerBound)
        XCTAssertLessThan(moov, mdat, "fast start: the index precedes the media data")
    }

    // MARK: Trim and join

    /// The second part of the join: back for its first 10 frames, then front.
    private static func secondPartLeft(_ index: Int) -> DualCameraPosition {
        return index < 10 ? .back : .front
    }

    func testTrimKeepsSidesInTrimTime() async throws {
        let source = self.temporaryURL()
        try await Self.writeCameraLikeFile(to: source, left: Self.fixtureLeft)
        let trimmed = self.temporaryURL()
        let cut = 0.8
        let range = CMTimeRange(start: CMTime(seconds: cut, preferredTimescale: 600), end: CMTime(seconds: 1.8, preferredTimescale: 600))
        try await DualRoundVideoFileFinisher.finish(AVURLAsset(url: source), timeRange: range, to: trimmed)

        let sourceFrames = try await Self.shownFrames(of: source)
        let frames = try await Self.shownFrames(of: trimmed)
        let readSides = await DualRoundVideoFileReader.sides(of: trimmed)
        let sides = try XCTUnwrap(readSides)
        XCTAssertGreaterThanOrEqual(frames.count, 29)
        for frame in frames {
            let index = Self.sourceIndex(of: frame.gray, in: sourceFrames)
            XCTAssertEqual(sides.left(at: frame.time), Self.fixtureLeft(index), "trimmed frame at \(frame.time) (source frame \(index))")
            // A frame that started before the cut is moved to the start; every other keeps its distance to the cut.
            if sourceFrames[index].time >= cut {
                XCTAssertEqual(frame.time, sourceFrames[index].time - cut, accuracy: 0.002, "source frame \(index)")
            }
        }
    }

    func testJoinKeepsSidesInJoinedTime() async throws {
        let first = self.temporaryURL()
        try await Self.writeCameraLikeFile(to: first, left: Self.fixtureLeft)
        let second = self.temporaryURL()
        try await Self.writeCameraLikeFile(to: second, left: Self.secondPartLeft)
        let (composition, offsets) = try await DualRoundVideoFileFinisher.joined([first, second])
        XCTAssertEqual(offsets.count, 2)
        XCTAssertEqual(offsets.first ?? -1.0, 0.0, accuracy: 1e-6)
        let offset = offsets.last ?? 0.0
        XCTAssertEqual(offset, 2.0, accuracy: 0.01, "the second part starts where the first one's pictures end")
        let joined = self.temporaryURL()
        try await DualRoundVideoFileFinisher.finish(composition, timeRange: nil, to: joined)

        let readSecondSides = await DualRoundVideoFileReader.sides(of: second)
        let secondSides = try XCTUnwrap(readSecondSides)
        let readSides = await DualRoundVideoFileReader.sides(of: joined)
        let sides = try XCTUnwrap(readSides)
        let moved = sides.samples.filter { $0.time >= offset - DualRoundVideoSideTimeline.timeTolerance }
        XCTAssertEqual(moved.map(\.left), secondSides.samples.map(\.left))
        for (sample, original) in zip(moved, secondSides.samples) {
            XCTAssertEqual(sample.time, original.time + offset, accuracy: DualRoundVideoSideTimeline.timeTolerance)
        }

        let sourceFrames = try await Self.shownFrames(of: first)
        let frames = try await Self.shownFrames(of: joined)
        XCTAssertEqual(frames.count, 2 * Self.fixtureFrameCount)
        for frame in frames {
            let index = Self.sourceIndex(of: frame.gray, in: sourceFrames)
            let expected = frame.time >= offset - DualRoundVideoSideTimeline.timeTolerance ? Self.secondPartLeft(index) : Self.fixtureLeft(index)
            XCTAssertEqual(sides.left(at: frame.time), expected, "joined frame at \(frame.time) (part frame \(index))")
        }
    }

    // MARK: The head

    /// A finished file (as sent: fast start) tells its video's timescale from its first bytes, the same AVFoundation
    /// reads from the whole file; cut inside its index, it tells nothing.
    func testAFinishedFilesHeadHasItsVideoTimescale() async throws {
        let source = self.temporaryURL()
        try await Self.writeCameraLikeFile(to: source, left: Self.fixtureLeft)
        let finished = self.temporaryURL()
        try await DualRoundVideoFileFinisher.finish(AVURLAsset(url: source), timeRange: nil, to: finished)
        let raw = try Data(contentsOf: finished)
        let wholeFileTimescale = await DualRoundVideoFileReader.videoTimescale(of: finished)
        let expected = try XCTUnwrap(wholeFileTimescale)

        let head = raw.prefix(Int(DualRoundVideoFileHead.readLength))
        XCTAssertEqual(DualRoundVideoFileHead.videoTimescale(in: Data(head)), expected)

        let moov = try XCTUnwrap(raw.range(of: Data("moov".utf8))?.lowerBound) - 4
        let moovSize = raw[moov ..< moov + 4].reduce(0) { $0 << 8 | Int($1) }
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: Data(raw.prefix(moov + moovSize - 1))), "an index cut short")
        XCTAssertEqual(DualRoundVideoFileHead.videoTimescale(in: Data(raw.prefix(moov + moovSize))), expected, "the index just whole")
    }

    /// A file that keeps its index after its media data (an unfinished one, as AVAssetWriter writes it) tells nothing
    /// from its head.
    func testAnIndexAfterTheMediaIsNotInTheHead() async throws {
        let url = self.temporaryURL()
        try await Self.writeCameraLikeFile(to: url, left: Self.fixtureLeft)
        let raw = try Data(contentsOf: url)
        let moov = try XCTUnwrap(raw.range(of: Data("moov".utf8))?.lowerBound)
        let mdat = try XCTUnwrap(raw.range(of: Data("mdat".utf8))?.lowerBound)
        XCTAssertGreaterThan(moov, mdat, "the fixture keeps its index at the end")
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: Data(raw.prefix(moov - 4))))
        XCTAssertNotNil(DualRoundVideoFileHead.videoTimescale(in: raw), "the whole file holds it")
    }

    /// The video track is found by its handler wherever it sits among the tracks, with either media header version;
    /// broken boxes tell nothing and do not trap.
    func testTheHeadsVideoTrackIsFoundByItsHandler() {
        let meta = Self.box("trak", Self.box("mdia", Self.mediaHeader(version: 1, timescale: 1_000_000_000) + Self.handler("meta")))
        let video = Self.box("trak", Self.box("mdia", Self.mediaHeader(version: 1, timescale: 90_000) + Self.handler("vide")))
        let ftyp = Self.box("ftyp", Data("isom".utf8) + Data(count: 4))
        XCTAssertEqual(DualRoundVideoFileHead.videoTimescale(in: ftyp + Self.box("moov", meta + video)), 90_000)
        let videoV0 = Self.box("trak", Self.box("mdia", Self.handler("vide") + Self.mediaHeader(version: 0, timescale: 600)))
        XCTAssertEqual(DualRoundVideoFileHead.videoTimescale(in: ftyp + Self.box("moov", videoV0)), 600)

        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: ftyp + Self.box("moov", meta)), "no video track")
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: Data([0, 1, 2, 3])))
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: Data()))
        var tooShort = Self.box("moov", videoV0)
        tooShort.replaceSubrange(0 ..< 4, with: [0, 0, 0, 4])
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: ftyp + tooShort), "a box shorter than its header")
        var tooLong = Self.box("moov", videoV0)
        tooLong.replaceSubrange(0 ..< 4, with: [0x7f, 0xff, 0xff, 0xff])
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: ftyp + tooLong), "a box past the head")
        let zeroTimescale = Self.box("trak", Self.box("mdia", Self.mediaHeader(version: 0, timescale: 0) + Self.handler("vide")))
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: ftyp + Self.box("moov", zeroTimescale)), "no ticks")
        let truncatedHeader = Self.box("trak", Self.box("mdia", Self.box("mdhd", Data(count: 6)) + Self.handler("vide")))
        XCTAssertNil(DualRoundVideoFileHead.videoTimescale(in: ftyp + Self.box("moov", truncatedHeader)), "a media header too short for its timescale")
    }

    static func box(_ type: String, _ payload: Data) -> Data {
        let size = UInt32(8 + payload.count)
        return Data([UInt8(size >> 24), UInt8(size >> 16 & 0xff), UInt8(size >> 8 & 0xff), UInt8(size & 0xff)]) + Data(type.utf8) + payload
    }

    static func mediaHeader(version: UInt8, timescale: UInt32) -> Data {
        let times = Data(count: version == 1 ? 16 : 8)
        let scale = Data([UInt8(timescale >> 24), UInt8(timescale >> 16 & 0xff), UInt8(timescale >> 8 & 0xff), UInt8(timescale & 0xff)])
        return Self.box("mdhd", Data([version, 0, 0, 0]) + times + scale + Data(count: version == 1 ? 12 : 8))
    }

    static func handler(_ type: String) -> Data {
        return Self.box("hdlr", Data(count: 8) + Data(type.utf8) + Data(count: 13))
    }

    func testUnreadableFileHasNoSides() async throws {
        let url = self.temporaryURL()
        try Data([0, 1, 2, 3]).write(to: url)
        let sides = await DualRoundVideoFileReader.sides(of: url)
        XCTAssertNil(sides)
        let frameTimes = await DualRoundVideoFileReader.frameTimes(of: url)
        XCTAssertEqual(frameTimes, [])
    }

    // MARK: Helpers

    static let fixtureFrameCount = 60

    /// Each frame as the file shows it: its movie time (the edit list applied) and the gray at its centre, drawn by
    /// `AVAssetImageGenerator` just after the frame's own time.
    static func shownFrames(of url: URL) async throws -> [(time: Double, gray: UInt8)] {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var result: [(time: Double, gray: UInt8)] = []
        for time in await DualRoundVideoFileReader.frameTimes(of: url) {
            let image = try await generator.image(at: CMTime(seconds: time + 0.001, preferredTimescale: 1_000_000_000)).image
            var pixel = [UInt8](repeating: 0, count: 4)
            let drawn = pixel.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                    return false
                }
                context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2.0, y: -CGFloat(image.height) / 2.0, width: CGFloat(image.width), height: CGFloat(image.height)))
                return true
            }
            XCTAssertTrue(drawn)
            result.append((time, pixel[1]))
        }
        return result
    }

    /// The fixture frame showing `gray`: the nearest of the source's own shown grays (a pass-through copy keeps the
    /// compressed frames, so a copy decodes to the very same grays).
    static func sourceIndex(of gray: UInt8, in sourceFrames: [(time: Double, gray: UInt8)]) -> Int {
        var best = 0
        for (index, frame) in sourceFrames.enumerated() where abs(Int(frame.gray) - Int(gray)) < abs(Int(sourceFrames[best].gray) - Int(gray)) {
            best = index
        }
        return best
    }

    /// A 2 s 848×848 H.264 High file (frame reordering on: the edit-list case) with AAC silence and the side track.
    /// Frame times are a camera's: 30 fps with ±3 ms jitter, in a 1 000 000 000 timescale, from an arbitrary host time
    /// where the session starts. Each frame is a flat gray that encodes its index.
    static func writeCameraLikeFile(to url: URL, frameCount: Int = DualRoundVideoFileTests.fixtureFrameCount, realTime: Bool = false, pause: (afterFrame: Int, seconds: Double)? = nil, left: (Int) -> DualCameraPosition) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = Self.makeVideoInput()
        video.expectsMediaDataInRealTime = realTime
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        audio.expectsMediaDataInRealTime = realTime
        let side = DualRoundVideoSideTrackWriter()
        writer.add(video)
        writer.add(audio)
        writer.add(side.input)
        guard writer.startWriting() else {
            throw ExportFailed(underlying: writer.error)
        }
        let timescale: CMTimeScale = 1_000_000_000
        let base = 123_456.789
        var times: [CMTime] = []
        for index in 0 ..< frameCount {
            let jitter = 0.003 * sin(Double(index) * 2.39996)
            let paused = pause.map { index > $0.afterFrame ? $0.seconds : 0.0 } ?? 0.0
            times.append(CMTime(seconds: base + Double(index) / 30.0 + jitter + paused, preferredTimescale: timescale))
        }
        writer.startSession(atSourceTime: times[0])

        let audioChunk = 1024
        var audioTime = CMTimeConvertScale(times[0], timescale: 48_000, method: .roundAwayFromZero)
        for (index, time) in times.enumerated() {
            while audioTime <= time {
                try Self.waitUntilReady(audio)
                guard let buffer = Self.silence(at: audioTime, frames: audioChunk), audio.append(buffer) else {
                    throw ExportFailed(underlying: writer.error, stage: "audio at \(audioTime.seconds)")
                }
                audioTime = audioTime + CMTime(value: CMTimeValue(audioChunk), timescale: 48_000)
            }
            side.setLeft(left(index), at: time)
            try Self.waitUntilReady(video)
            guard let buffer = Self.makeFrame(gray: UInt8(truncatingIfNeeded: 40 + index * 3)), pixels.append(buffer, withPresentationTime: time) else {
                throw ExportFailed(underlying: writer.error, stage: "frame \(index)")
            }
        }
        let end = times[times.count - 1] + CMTime(value: 1, timescale: 30)
        side.finish(at: end)
        video.markAsFinished()
        audio.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        if writer.status != .completed {
            throw ExportFailed(underlying: writer.error, stage: "finish")
        }
    }

    /// `frames` of 16-bit mono 48 kHz silence at `time`.
    static func silence(at time: CMTime, frames: Int) -> CMSampleBuffer? {
        var description = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr, let format else {
            return nil
        }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: frames * 2, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: frames * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == kCMBlockBufferNoErr, let block else {
            return nil
        }
        guard CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: frames * 2) == kCMBlockBufferNoErr else {
            return nil
        }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: frames, presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample) == noErr else {
            return nil
        }
        return sample
    }

    private func temporaryURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dual-round-video-file-test-\(UUID().uuidString).mp4")
        self.createdFiles.append(url)
        return url
    }

    static let width = 848
    static let height = 848

    static func makeVideoInput() -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Self.width,
            AVVideoHeightKey: Self.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAverageBitRateKey: 1_470_000,
                AVVideoAllowFrameReorderingKey: true,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        return input
    }

    static func sideFormatDescription() -> CMFormatDescription? {
        let specification: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: DualRoundVideoFileFormat.sideTrackIdentifier,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_UTF8 as String,
        ]
        var description: CMFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [specification] as CFArray, formatDescriptionOut: &description)
        return status == noErr ? description : nil
    }

    /// A 848×848 BGRA frame of one flat gray.
    static func makeFrame(gray: UInt8) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        guard CVPixelBufferCreate(kCFAllocatorDefault, Self.width, Self.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else {
            return nil
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, Int32(gray), CVPixelBufferGetBytesPerRow(buffer) * Self.height)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    struct NotReady: Error {}

    static func waitUntilReady(_ input: AVAssetWriterInput) throws {
        let deadline = Date().addingTimeInterval(10.0)
        while !input.isReadyForMoreMediaData {
            if Date() > deadline {
                throw NotReady()
            }
            usleep(1000)
        }
    }

    struct ExportFailed: LocalizedError {
        let underlying: Error?
        /// Where the writing stopped.
        var stage: String = ""

        var errorDescription: String? {
            var text = "\(self.stage): "
            guard let error = self.underlying as NSError? else {
                return text + "no error"
            }
            text += "\(error.domain) \(error.code) \(error.localizedDescription)"
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                text += " ← \(underlying.domain) \(underlying.code) \(underlying.localizedDescription)"
            }
            return text
        }
    }

    static func export(_ session: AVAssetExportSession, to url: URL) async throws {
        if #available(macOS 15.0, iOS 18.0, *) {
            try await session.export(to: url, as: .mp4)
        } else {
            session.outputURL = url
            session.outputFileType = .mp4
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously {
                    continuation.resume()
                }
            }
            if session.status != .completed {
                throw ExportFailed(underlying: session.error)
            }
        }
    }

    /// The string values of the asset's metadata track, in sample order, read with `AVAssetReader`.
    static func metadataValues(of asset: AVAsset) async throws -> [String] {
        guard let track = try await asset.loadTracks(withMediaType: .metadata).first else {
            return []
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: output)
        guard reader.startReading() else {
            throw ExportFailed(underlying: reader.error)
        }
        var values: [String] = []
        while let group = adaptor.nextTimedMetadataGroup() {
            for item in group.items {
                if let value = try await item.load(.stringValue) {
                    values.append(value)
                }
            }
        }
        return values
    }
}

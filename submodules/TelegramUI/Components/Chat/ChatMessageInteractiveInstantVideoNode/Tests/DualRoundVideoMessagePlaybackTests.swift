import XCTest
import AVFoundation
import SwiftSignalKit
import TelegramCore
import TelegramUniversalVideoContent
import UIKitRuntimeUtils
import DualRoundVideoModel
import DualRoundVideoMessageData
@testable import DualRoundVideoPlayback
@testable import ChatMessageInteractiveInstantVideoNode

// Video message v2, Task 7: which messages the chat and the floating player draw through the layer renderer, and how
// such a message falls back when its file cannot be read as a dual one.
final class DualRoundVideoMessagePlaybackTests: XCTestCase {
    private var temporaryFiles: [URL] = []

    override func tearDown() {
        for url in self.temporaryFiles {
            try? FileManager.default.removeItem(at: url)
        }
        self.temporaryFiles = []
        super.tearDown()
    }

    private let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setShape(.heart, animated: true))], reactions: [], flips: [])

    /// The overlays find a message's presentation by its peer and stable id (`DualRoundVideoShownLayoutTime`), in one
    /// registry for the process: each test of them uses stable ids of its own.
    private func message(derivedData: [String: Data]?, media: [EngineMedia] = [], stableId: UInt32 = 1, peer: Int64 = 1, id: EngineMessage.Id.Id = 1, namespace: EngineMessage.Id.Namespace = Namespaces.Message.Cloud) -> EngineMessage {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(peer))
        var attributes: [EngineMessage.Attribute] = []
        if let derivedData {
            attributes.append(DerivedDataMessageAttribute(data: derivedData.mapValues { EngineCodableEntry(data: $0) }))
        }
        return EngineMessage(stableId: stableId, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: media, peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    /// The current metadata with `outputSide` in place of its frame geometry, as revision 1 recorded it.
    private func revisionOneData() throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: self.metadata.encodedData()) as? [String: Any])
        object["frame"] = nil
        object["outputSide"] = 576
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func factory(for message: EngineMessage, filePath: Signal<String?, NoError> = .never(), captureProtected: Bool = false) -> (() -> NativeVideoContentCustomPresentation)? {
        return dualRoundVideoPresentationFactory(message: message, previewImage: { _ in .single(nil) }, filePath: filePath, headTimescale: .single(nil), captureProtected: captureProtected, isPlaybackEnabled: true)
    }

    func testFactoryOnlyForValidMetadata() throws {
        let key = DualRoundVideoMetadata.derivedDataKey
        XCTAssertNotNil(self.factory(for: self.message(derivedData: [key: self.metadata.encodedData()])))

        XCTAssertNil(self.factory(for: self.message(derivedData: nil)), "a plain round video")
        XCTAssertNil(self.factory(for: self.message(derivedData: ["widgetStorage": self.metadata.encodedData()])), "another derived data entry")
        XCTAssertNil(self.factory(for: self.message(derivedData: [key: Data("garbage".utf8)])), "garbage")
        XCTAssertNil(self.factory(for: self.message(derivedData: [key: try self.revisionOneData()])), "revision 1")

        var newer = self.metadata
        newer.version = DualRoundVideoMetadata.currentVersion + 1
        XCTAssertNil(self.factory(for: self.message(derivedData: [key: newer.encodedData()])), "a newer version")
    }

    func testRevisionOneMessagePlaysPlain() throws {
        let key = DualRoundVideoMetadata.derivedDataKey
        XCTAssertFalse(isDualRoundVideoMessage(self.message(derivedData: [key: try self.revisionOneData()])))
        XCTAssertTrue(isDualRoundVideoMessage(self.message(derivedData: [key: self.metadata.encodedData()])))
    }

    func testUnreadableSideTrackPlaysPlain() throws {
        let url = try self.writePlainVideo()
        // The path comes twice (a lease re-delivered): the track is read, and fails, once.
        let filePath: Signal<String?, NoError> = .single(url.path) |> then(.single(url.path))
        let presentation = DualRoundVideoPlaybackPresentation(layout: .recorded(self.metadata), previewImage: .single(nil), filePath: filePath, headTimescale: .single(nil), captureProtected: false)
        XCTAssertEqual(self.failures(of: presentation), 1)
        XCTAssertTrue(presentation.isPlain)

        // No frame yet: the playback view keeps the preview (a paused message is not an empty gap), the plain layer
        // shows nothing.
        XCTAssertFalse(presentation.playbackView.isHidden)
        XCTAssertTrue(presentation.plainLayer.isHidden)
        XCTAssertNil(presentation.plainLayer.contents)

        // The first frame: the main side in the circle replaces the preview; the dual layers draw nothing.
        presentation.frameOutput.enqueue(try Self.sample(time: 0.0))
        presentation.render(hostTime: CACurrentMediaTime())
        XCTAssertFalse(presentation.plainLayer.isHidden)
        XCTAssertNotNil(presentation.plainLayer.contents)
        XCTAssertTrue(presentation.playbackView.isHidden)
    }

    /// A seek while paused (a scrub on the ring) stands the clock between two frames, and the player displays none from
    /// before the seek: the frame drawn is the first one after the clock, not the last one before the seek.
    func testAStandingClockDrawsTheFirstFrameAfterIt() throws {
        let presentation = DualRoundVideoPlaybackPresentation(layout: .recorded(self.metadata), previewImage: .single(nil), filePath: .single(nil), headTimescale: .single(nil), captureProtected: false)
        XCTAssertEqual(self.failures(of: presentation), 1)
        CMTimebaseSetTime(presentation.frameOutput.timebase, time: CMTime(seconds: 0.51, preferredTimescale: 600))
        presentation.frameOutput.enqueue(try Self.sample(time: 16.0 / 30.0))
        presentation.render(hostTime: CACurrentMediaTime())
        XCTAssertNotNil(presentation.plainLayer.contents, "the frame after the standing clock is drawn")
        XCTAssertTrue(presentation.playbackView.isHidden)
    }

    /// The overlays over a dual message (the bubble's and the floating player's, which share its one presentation) draw
    /// the shape the video was last drawn in: after a seek the video keeps the shape of the frame it shows until the
    /// seek's frame is decoded, so an overlay at the seek's time would cut its dim and ring to another shape.
    func testTheOverlaysFollowTheShapeTheVideoIsDrawnIn() throws {
        let message = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()], stableId: 101)
        let bubble = try XCTUnwrap(dualRoundVideoStatusOutline(message: message, contentOutset: 1.5, isPlaybackEnabled: true))
        var changes = 0
        bubble.shownTimeChanged = {
            changes += 1
        }
        XCTAssertNil(bubble.shownTime, "no video drawn yet")
        var presentation: DualRoundVideoPlaybackPresentation? = try XCTUnwrap(self.factory(for: message)?() as? DualRoundVideoPlaybackPresentation)
        XCTAssertEqual(bubble.shownTime, 0.0, "the preview, at the start")
        XCTAssertEqual(changes, 1)
        // The floating player's overlay, made while the presentation draws.
        let floating = try XCTUnwrap(dualRoundVideoStatusOutline(message: message, contentOutset: 0.0, isPlaybackEnabled: true))
        XCTAssertEqual(floating.shownTime, 0.0)
        presentation?.sidesRead(DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)]))
        XCTAssertEqual(changes, 1, "nothing new drawn")

        // A scrub to the heart (1.5) while paused, before its frame is decoded: the frame shown is 0.4's, in 0.4's circle.
        let timebase = try XCTUnwrap(presentation?.frameOutput.timebase)
        CMTimebaseSetTime(timebase, time: CMTime(seconds: 1.5, preferredTimescale: 600))
        presentation?.frameOutput.enqueue(try Self.sample(time: 0.4))
        presentation?.render(hostTime: CACurrentMediaTime())
        XCTAssertEqual(bubble.shownTime, 0.4)
        XCTAssertEqual(floating.shownTime, 0.4)
        XCTAssertEqual(changes, 2)

        // The scrub's frame: the heart.
        presentation?.frameOutput.enqueue(try Self.sample(time: 1.5))
        presentation?.render(hostTime: CACurrentMediaTime())
        XCTAssertEqual(bubble.shownTime, 1.5)
        XCTAssertEqual(floating.shownTime, 1.5)
        XCTAssertEqual(changes, 3)

        // No video drawn any more: the overlays draw at their own time again.
        presentation = nil
        XCTAssertNil(bubble.shownTime)
        XCTAssertNil(floating.shownTime)
        XCTAssertEqual(changes, 4)

        // The message drawn again, while other messages' overlays are up: only this message's overlays hear of it.
        let data = [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()]
        let others = [
            self.message(derivedData: data, stableId: 102, id: 1),
            // The same stable id in another chat (another account's message).
            self.message(derivedData: data, stableId: 101, peer: 2, id: 1)
        ]
        let otherOutlines = try others.map { try XCTUnwrap(dualRoundVideoStatusOutline(message: $0, contentOutset: 1.5, isPlaybackEnabled: true)) }
        let again = try XCTUnwrap(self.factory(for: message)?() as? DualRoundVideoPlaybackPresentation)
        XCTAssertEqual(bubble.shownTime, 0.0)
        for outline in otherOutlines {
            XCTAssertNil(outline.shownTime)
        }
        withExtendedLifetime(again) {
        }
    }

    /// A message keeps its stable id when it is sent and its id goes from a local to a cloud one; the bubble's overlay,
    /// made before, and a presentation made after (or the other way round) still find each other.
    func testASentMessagesOverlayFollowsItsVideo() throws {
        let data = [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()]
        let local = self.message(derivedData: data, stableId: 103, id: 7, namespace: Namespaces.Message.Local)
        let sent = self.message(derivedData: data, stableId: 103, id: 9001)
        let bubble = try XCTUnwrap(dualRoundVideoStatusOutline(message: local, contentOutset: 1.5, isPlaybackEnabled: true))
        let floating = try XCTUnwrap(dualRoundVideoStatusOutline(message: sent, contentOutset: 0.0, isPlaybackEnabled: true))
        var presentation: DualRoundVideoPlaybackPresentation? = try XCTUnwrap(self.factory(for: sent)?() as? DualRoundVideoPlaybackPresentation)
        XCTAssertEqual(bubble.shownTime, 0.0)
        XCTAssertEqual(floating.shownTime, 0.0)
        presentation = nil

        // A factory made while the message was local (the bubble keeps its video node when the media stays).
        presentation = try XCTUnwrap(self.factory(for: local)?() as? DualRoundVideoPlaybackPresentation)
        XCTAssertEqual(floating.shownTime, 0.0)
        withExtendedLifetime(presentation) {
        }
    }

    /// Two presentations of one message at once (the bubble fades out the old video when the media changes): the overlays
    /// follow the one made last; the old one's reports and its end change nothing.
    func testTheOverlaysFollowTheNewestPresentation() throws {
        let message = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()], stableId: 104)
        let bubble = try XCTUnwrap(dualRoundVideoStatusOutline(message: message, contentOutset: 1.5, isPlaybackEnabled: true))
        var old: DualRoundVideoPlaybackPresentation? = try XCTUnwrap(self.factory(for: message)?() as? DualRoundVideoPlaybackPresentation)
        let oldTimebase = try XCTUnwrap(old?.frameOutput.timebase)
        CMTimebaseSetTime(oldTimebase, time: CMTime(seconds: 0.4, preferredTimescale: 600))
        old?.frameOutput.enqueue(try Self.sample(time: 0.4))
        old?.render(hostTime: CACurrentMediaTime())
        XCTAssertEqual(bubble.shownTime, 0.4)

        var new: DualRoundVideoPlaybackPresentation? = try XCTUnwrap(self.factory(for: message)?() as? DualRoundVideoPlaybackPresentation)
        XCTAssertEqual(bubble.shownTime, 0.0, "the new one's preview")

        CMTimebaseSetTime(oldTimebase, time: CMTime(seconds: 1.5, preferredTimescale: 600))
        old?.frameOutput.enqueue(try Self.sample(time: 1.5))
        old?.render(hostTime: CACurrentMediaTime())
        XCTAssertEqual(bubble.shownTime, 0.0, "the old one no longer counts")
        old = nil
        XCTAssertEqual(bubble.shownTime, 0.0, "nor does its end")

        let newTimebase = try XCTUnwrap(new?.frameOutput.timebase)
        CMTimebaseSetTime(newTimebase, time: CMTime(seconds: 1.5, preferredTimescale: 600))
        new?.frameOutput.enqueue(try Self.sample(time: 1.5))
        new?.render(hostTime: CACurrentMediaTime())
        XCTAssertEqual(bubble.shownTime, 1.5)
        new = nil
        XCTAssertNil(bubble.shownTime)
    }

    /// The complete file has no readable plaintext (the lease failed): the message plays plain, as with no side track.
    func testNoPlaintextFilePlaysPlain() {
        let presentation = DualRoundVideoPlaybackPresentation(layout: .recorded(self.metadata), previewImage: .single(nil), filePath: .single(nil), headTimescale: .single(nil), captureProtected: false)
        XCTAssertEqual(self.failures(of: presentation), 1)
        XCTAssertTrue(presentation.isPlain)
    }

    /// How many times `presentation` fails: waits for the first `onFailed`, then lets main settle (a second read
    /// would land before the count is taken).
    private func failures(of presentation: DualRoundVideoPlaybackPresentation) -> Int {
        var failures = 0
        let failed = self.expectation(description: "onFailed")
        presentation.onFailed = {
            XCTAssertTrue(Thread.isMainThread)
            failures += 1
            if failures == 1 {
                failed.fulfill()
            }
        }
        self.wait(for: [failed], timeout: 10.0)
        let settled = self.expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            settled.fulfill()
        }
        self.wait(for: [settled], timeout: 2.0)
        return failures
    }

    /// A 64×64 IOSurface-backed frame at `time`, as the decoder hands the output one.
    private static func sample(time: Double) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &buffer), kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 600), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    // The server's killswitch for dual playback (decided by the user on 2026-12-10, apart from the recording's).

    func testPlaybackKillswitchKey() {
        XCTAssertEqual(DualRoundVideoPlaybackSwitch.killswitchKey, "ios_killswitch_disable_dual_video_playback")
        XCTAssertNotEqual(DualRoundVideoPlaybackSwitch.killswitchKey, "ios_killswitch_disable_dual_video_messages", "apart from the recording's")
    }

    func testAnyKillswitchValueTurnsPlaybackOff() {
        XCTAssertTrue(DualRoundVideoPlaybackSwitch.isPlaybackEnabled(killswitchValue: nil))
        XCTAssertFalse(DualRoundVideoPlaybackSwitch.isPlaybackEnabled(killswitchValue: false))
        XCTAssertFalse(DualRoundVideoPlaybackSwitch.isPlaybackEnabled(killswitchValue: 0))
        XCTAssertFalse(DualRoundVideoPlaybackSwitch.isPlaybackEnabled(killswitchValue: "x"))
    }

    func testTheLaunchDecisionHolds() {
        // Decided once, from the configuration the app starts with: a message never changes how it plays while the app
        // runs.
        let off = DualRoundVideoPlaybackSwitch.Latch()
        XCTAssertTrue(off.isPlaybackEnabled, "on until decided")
        XCTAssertFalse(off.decide(killswitchValue: true))
        XCTAssertFalse(off.decide(killswitchValue: nil), "a later configuration waits for the next launch")
        XCTAssertFalse(off.isPlaybackEnabled)

        let on = DualRoundVideoPlaybackSwitch.Latch()
        XCTAssertTrue(on.decide(killswitchValue: nil))
        XCTAssertTrue(on.decide(killswitchValue: true))
        XCTAssertTrue(on.isPlaybackEnabled)
    }

    /// A configuration as the server sends it: `values` under `data`.
    private func appConfiguration(_ values: [String: JSON]?) throws -> AppConfiguration {
        var object: [String: Any] = ["storedHash": 0]
        if let values {
            let encoded = try JSONEncoder().encode(JSON.dictionary(values))
            object["data"] = try JSONSerialization.jsonObject(with: encoded)
        }
        return try JSONDecoder().decode(AppConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testTheLatchReadsTheKillswitchFromTheConfiguration() throws {
        let key = DualRoundVideoPlaybackSwitch.killswitchKey

        let withKey = DualRoundVideoPlaybackSwitch.Latch()
        DualRoundVideoPlaybackSwitch.latch(appConfiguration: try self.appConfiguration([key: .bool(false)]), into: withKey, log: { _ in })
        XCTAssertFalse(withKey.isPlaybackEnabled, "any value turns playback off, false too")

        let withNumber = DualRoundVideoPlaybackSwitch.Latch()
        DualRoundVideoPlaybackSwitch.latch(appConfiguration: try self.appConfiguration([key: .number(1)]), into: withNumber, log: { _ in })
        XCTAssertFalse(withNumber.isPlaybackEnabled)

        let withoutKey = DualRoundVideoPlaybackSwitch.Latch()
        DualRoundVideoPlaybackSwitch.latch(appConfiguration: try self.appConfiguration(["ios_killswitch_disable_dual_video_messages": .bool(true)]), into: withoutKey, log: { _ in })
        XCTAssertTrue(withoutKey.isPlaybackEnabled, "the recording's killswitch is another key")

        let noData = DualRoundVideoPlaybackSwitch.Latch()
        DualRoundVideoPlaybackSwitch.latch(appConfiguration: try self.appConfiguration(nil), into: noData, log: { _ in })
        XCTAssertTrue(noData.isPlaybackEnabled, "no server configuration yet: on")
    }

    func testTheLatchKeepsItsFirstDecisionAcrossConfigurations() throws {
        let key = DualRoundVideoPlaybackSwitch.killswitchKey
        let latch = DualRoundVideoPlaybackSwitch.Latch()
        DualRoundVideoPlaybackSwitch.latch(appConfiguration: try self.appConfiguration([key: .bool(true)]), into: latch, log: { _ in })
        DualRoundVideoPlaybackSwitch.latch(appConfiguration: try self.appConfiguration([:]), into: latch, log: { _ in })
        XCTAssertFalse(latch.isPlaybackEnabled)
    }

    func testKillswitchPlaysTheMessagePlain() throws {
        // The message keeps its canvas and plays its main camera's side in the circle (the presentation's fallback), and
        // nothing of the layer renderer runs: the side track is not read, no frame goes through the driver.
        var subscribed = false
        let filePath = Signal<String?, NoError> { subscriber in
            subscribed = true
            subscriber.putNext(nil)
            return EmptyDisposable
        }
        let message = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()])
        XCTAssertTrue(isDualRoundVideoMessage(message))
        let factory = dualRoundVideoPresentationFactory(message: message, previewImage: { _ in .single(nil) }, filePath: filePath, headTimescale: .single(nil), captureProtected: false, isPlaybackEnabled: false)
        let presentation = try XCTUnwrap(factory?() as? DualRoundVideoPlaybackPresentation)
        var failed = false
        presentation.onFailed = {
            failed = true
        }
        XCTAssertTrue(presentation.isPlain)
        XCTAssertFalse(subscribed, "the side track was read")

        let settled = self.expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            settled.fulfill()
        }
        self.wait(for: [settled], timeout: 2.0)
        XCTAssertFalse(failed, "the killswitch is no failure")
        XCTAssertFalse(subscribed)

        // Laid out before a frame: the preview shows, cut to the message's outline at the view's size.
        presentation.updateLayout(size: CGSize(width: 288.0, height: 288.0))
        XCTAssertFalse(presentation.playbackView.isHidden)
        XCTAssertFalse(presentation.playbackView.previewLayer.isHidden)
        XCTAssertNotNil((presentation.playbackView.previewLayer.mask as? CAShapeLayer)?.path, "the preview was not laid out")
        XCTAssertTrue(presentation.plainLayer.isHidden)

        // A frame plays on the plain layer, the playback view hidden.
        presentation.frameOutput.enqueue(try Self.sample(time: 0.0))
        presentation.render(hostTime: CACurrentMediaTime())
        XCTAssertFalse(presentation.plainLayer.isHidden)
        XCTAssertNotNil(presentation.plainLayer.contents)
        XCTAssertTrue(presentation.playbackView.isHidden)
    }

    func testKillswitchBuildsNoWarp() throws {
        // The killswitch is there for when the dual renderer fails: under it the message's view carries none of its
        // private displacement filters (the plain playback never shows them).
        let message = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()])
        let dual = try XCTUnwrap(self.factory(for: message)?() as? DualRoundVideoPlaybackPresentation)
        let factory = dualRoundVideoPresentationFactory(message: message, previewImage: { _ in .single(nil) }, filePath: .single(nil), headTimescale: .single(nil), captureProtected: false, isPlaybackEnabled: false)
        let plain = try XCTUnwrap(factory?() as? DualRoundVideoPlaybackPresentation)
        // (On every system: the driver is built with or without the warp.)
        XCTAssertNil(plain.driver, "the killswitch built the driver (and its replay)")
        XCTAssertNotNil(dual.driver)
        guard dual.playbackView.warpLayer(of: .front).sublayers?.contains(where: { $0.name == DualRoundVideoDisplacementMap.mapLayerName }) == true else {
            throw XCTSkip("no displacement filter here")
        }
        for camera in DualCameraPosition.allCases {
            let warp = plain.playbackView.warpLayer(of: camera)
            XCTAssertFalse(warp.sublayers?.contains(where: { $0.name == DualRoundVideoDisplacementMap.mapLayerName }) == true, "\(camera): a displacement map under the killswitch")
            XCTAssertTrue((warp.filters ?? []).isEmpty, "\(camera): filters under the killswitch")
        }
    }

    /// Dual turned on and a shape picked before the recording began: inputs before the file's start (negative times),
    /// which the state the recording screen opened in does not have.
    private var metadataWithInputsBeforeItsStart: DualRoundVideoMetadata {
        return DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [
            DualRoundVideoTimedInput(time: -1.0, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: false, flipDirection: nil)),
            DualRoundVideoTimedInput(time: -0.5, input: .setShape(.heart, animated: false))
        ], reactions: [], flips: [])
    }

    func testPlainPreviewIsCutToTheMessageStart() {
        // Until its first frame a message whose side track can't be read shows the preview in the layout it starts
        // with (its inputs up to its start, replayed: the dual renderer is built for it anyway).
        let metadata = self.metadataWithInputsBeforeItsStart
        let start = metadata.makeReplay().layout(at: 0.0)
        XCTAssertNotEqual(start, DualRoundVideoLayout.target(for: metadata.initialState))
        let presentation = DualRoundVideoPlaybackPresentation(layout: .recorded(metadata), previewImage: .single(nil), filePath: .never(), headTimescale: .single(nil), captureProtected: false, playsPlain: false)
        XCTAssertEqual(presentation.plainPreviewLayout, start)
    }

    func testKillswitchPreviewReplaysNothing() {
        // The killswitch runs nothing of the dual renderer, the replay of the message's inputs included (it may be what
        // the switch was pulled for): until the first frame its preview is cut to the state the recording opened in.
        let metadata = self.metadataWithInputsBeforeItsStart
        let presentation = DualRoundVideoPlaybackPresentation(layout: .recorded(metadata), previewImage: .single(nil), filePath: .never(), headTimescale: .single(nil), captureProtected: false, playsPlain: true)
        XCTAssertEqual(presentation.plainPreviewLayout, DualRoundVideoLayout.target(for: metadata.initialState), "the killswitch replayed the message's inputs")
    }

    func testCaptureProtectionCarriesToLayer() {
        let message = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()])
        let protected = self.factory(for: message, captureProtected: true)?()
        let open = self.factory(for: message, captureProtected: false)?()
        XCTAssertNotNil(protected)
        XCTAssertNotNil(open)
        if let protected {
            XCTAssertTrue(getLayerDisableScreenshots(protected.view.layer))
        }
        if let open {
            XCTAssertFalse(getLayerDisableScreenshots(open.view.layer))
        }
    }

    /// A short H.264 `.mp4` with no side track: what a dual message's file reads as when its metadata track is lost.
    /// `timescale`: its video track's (the display metadata's ticks).
    private func writePlainVideo(timescale: CMTimeScale? = nil) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dual-plain-\(UUID().uuidString).mp4")
        self.temporaryFiles.append(url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64
        ])
        input.expectsMediaDataInRealTime = false
        if let timescale {
            input.mediaTimeScale = timescale
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 64
        ])
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< 10 {
            let deadline = Date().addingTimeInterval(5.0)
            while !input.isReadyForMoreMediaData && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
            let pool = try XCTUnwrap(adaptor.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            memset(CVPixelBufferGetBaseAddress(pixelBuffer), Int32(index * 20), CVPixelBufferGetDataSize(pixelBuffer))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30)))
        }
        input.markAsFinished()
        let finished = self.expectation(description: "finished")
        writer.finishWriting {
            finished.fulfill()
        }
        self.wait(for: [finished], timeout: 10.0)
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }
}

// MARK: - Display metadata (layer 239): which layout a message plays

extension DualRoundVideoMessagePlaybackTests {
    /// A failed check is logged: a test process has no logger of its own.
    private static let loggerInstalled: Bool = {
        let path = NSTemporaryDirectory() + "DualRoundVideoMessagePlaybackTests-logs"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        return true
    }()

    /// A recording as sent: the front camera big and the back one small, the heart picked before the start, a swap at
    /// 1.0 (the file trades its sides at 1.1), the hexagon at 1.5.
    private static var sentMetadata: DualRoundVideoMetadata {
        let inputs = [
            DualRoundVideoTimedInput(time: -3.0, input: .setShape(.heart, animated: true)),
            DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 1.5, input: .setShape(.hexagon, animated: true))
        ]
        return DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 3.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: inputs, reactions: [], flips: [])
    }

    private static func displayMetadata(of metadata: DualRoundVideoMetadata) -> TelegramMediaVideoDisplayMetadata? {
        let sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front), DualRoundVideoSideTimeline.Sample(time: 1.1, left: .back)])
        return DualRoundVideoDisplayEncoding.events(of: metadata, sides: sides, timescale: 600).map(TelegramMediaVideoDisplayMetadata.init)
    }

    private func video(displayMetadata: TelegramMediaVideoDisplayMetadata?, side: Int32 = 848, round: Bool = true) -> TelegramMediaFile {
        let attribute: TelegramMediaFileAttribute = .Video(duration: 3.0, size: PixelDimensions(width: side, height: side), flags: round ? [.instantRoundVideo] : [], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: displayMetadata)
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [attribute], alternativeRepresentations: [])
    }

    func testAttributeWinsOverDerivedData() throws {
        let key = DualRoundVideoMetadata.derivedDataKey
        let sent = try XCTUnwrap(Self.displayMetadata(of: Self.sentMetadata))
        let message = self.message(derivedData: [key: self.metadata.encodedData()], media: [.file(self.video(displayMetadata: sent))])
        guard case let .events(events)? = dualRoundVideoMessageLayout(of: message) else {
            return XCTFail("\(String(describing: dualRoundVideoMessageLayout(of: message)))")
        }
        XCTAssertEqual(TelegramMediaVideoDisplayMetadata(events.events), sent)
        XCTAssertEqual(events.frameWidth, 848)
        XCTAssertEqual(events.frameHeight, 848)
        XCTAssertEqual(events.duration, 3.0)
        XCTAssertTrue(isDualRoundVideoMessage(message))

        // Only a round video's attribute counts: the same events on a plain video leave the entry to play.
        let plainVideo = self.message(derivedData: [key: self.metadata.encodedData()], media: [.file(self.video(displayMetadata: sent, round: false))])
        XCTAssertEqual(dualRoundVideoMessageLayout(of: plainVideo), .recorded(self.metadata))
    }

    /// Review Focus 4: display metadata that cannot play dual leaves a plain round video.
    func testEmptyEventsIsPlainRound() throws {
        let _ = Self.loggerInstalled
        let empty = self.message(derivedData: nil, media: [.file(self.video(displayMetadata: TelegramMediaVideoDisplayMetadata(events: [])))])
        XCTAssertNil(dualRoundVideoMessageLayout(of: empty))
        XCTAssertFalse(isDualRoundVideoMessage(empty))
        XCTAssertNil(self.factory(for: empty))

        // The server's own 640 px example: its rect is the whole frame, with no room for a shape around it.
        let tight = TelegramMediaVideoDisplayMetadata(events: [
            TelegramMediaVideoDisplayMetadata.Event(pts: 0, isInstant: true, data: .trackMap(primary: TelegramMediaVideoDisplayMetadata.Rect(x: 0, y: 0, w: 6400, h: 6400), secondary: nil))
        ])
        let failing = self.message(derivedData: nil, media: [.file(self.video(displayMetadata: tight, side: 640))])
        XCTAssertNil(dualRoundVideoMessageLayout(of: failing))
        XCTAssertFalse(isDualRoundVideoMessage(failing))
        XCTAssertNil(self.factory(for: failing))
        let room = dualRoundVideoRoom(message: failing, diameter: 200.0, isPlaybackEnabled: true)
        XCTAssertEqual(room.top, 0.0)
        XCTAssertEqual(room.bottom, 0.0)
    }

    /// The design's "Check": display metadata that fails it plays as a plain round video of the first TrackMap's
    /// primary rect, never as the whole side-by-side frame (both cameras in one circle).
    func testAFailedCheckPlaysItsFirstPrimaryRect() throws {
        let _ = Self.loggerInstalled
        let sent = try XCTUnwrap(Self.displayMetadata(of: Self.sentMetadata))
        let last = sent.events.last?.pts ?? 0
        let broken = TelegramMediaVideoDisplayMetadata(events: sent.events + [
            TelegramMediaVideoDisplayMetadata.Event(pts: last + 1, isInstant: false, data: .pipMove(x: 20000, y: 0))
        ])
        let message = self.message(derivedData: nil, media: [.file(self.video(displayMetadata: broken))])
        guard case let .failed(events)? = dualRoundVideoMessageLayout(of: message) else {
            return XCTFail("\(String(describing: dualRoundVideoMessageLayout(of: message)))")
        }
        XCTAssertEqual(TelegramMediaVideoDisplayMetadata(events.events), broken)
        XCTAssertTrue(isDualRoundVideoMessage(message))
        let room = dualRoundVideoRoom(message: message, diameter: 200.0, isPlaybackEnabled: true)
        XCTAssertEqual(room.top, 0.0)
        XCTAssertEqual(room.bottom, 0.0)

        let factory = try XCTUnwrap(self.factory(for: message))
        let presentation = try XCTUnwrap(factory() as? DualRoundVideoPlaybackPresentation)
        XCTAssertTrue(presentation.isPlain)
        XCTAssertNil(presentation.driver)
        XCTAssertNil(presentation.metadata)
        let rect = presentation.plainLayer.contentsRect
        XCTAssertEqual(rect.minX, 48.0 / 848.0, accuracy: 1e-9)
        XCTAssertEqual(rect.minY, 48.0 / 848.0, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 480.0 / 848.0, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 480.0 / 848.0, accuracy: 1e-9)
        // Its preview is a round video's: the primary camera (named `.back`) alone in the circle.
        XCTAssertEqual(presentation.plainPreviewLayout, DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .back, isDualEnabled: false)))
        XCTAssertEqual(presentation.plainPreviewLayout.shape, .circle)
    }

    /// A small picture of a round video (a reply header's) is drawn from its message's layout. A file shown without the
    /// message it was sent in, in a quote or a poll, has the display metadata it carries.
    func testALayoutOfAFileShownInAnotherMessage() throws {
        let _ = Self.loggerInstalled
        let sent = try XCTUnwrap(Self.displayMetadata(of: Self.sentMetadata))
        let file = self.video(displayMetadata: sent)
        let message = self.message(derivedData: nil, media: [.file(file)])
        let layout = try XCTUnwrap(dualRoundVideoMessageLayout(of: message))
        XCTAssertEqual(dualRoundVideoMessageLayout(of: file, in: message), layout)
        XCTAssertEqual(dualRoundVideoMessageLayout(of: file, in: nil), layout)
        XCTAssertEqual(dualRoundVideoMessageLayout(of: file, in: self.message(derivedData: nil)), layout, "the message of the quote or the poll")

        // An older message's entry is on the message.
        let older = self.video(displayMetadata: nil)
        let olderMessage = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.metadata.encodedData()], media: [.file(older)])
        XCTAssertEqual(dualRoundVideoMessageLayout(of: older, in: olderMessage), .recorded(self.metadata))
        XCTAssertNil(dualRoundVideoMessageLayout(of: older, in: nil), "a plain round video")

        let broken = TelegramMediaVideoDisplayMetadata(events: sent.events + [
            TelegramMediaVideoDisplayMetadata.Event(pts: (sent.events.last?.pts ?? 0) + 1, isInstant: false, data: .pipMove(x: 20000, y: 0))
        ])
        XCTAssertEqual(dualRoundVideoMessageLayout(of: self.video(displayMetadata: broken), in: nil)?.playsPlain, true)
        XCTAssertNil(dualRoundVideoMessageLayout(of: self.video(displayMetadata: sent, round: false), in: olderMessage), "not a round video")
    }

    func testRecordedEntryLosesSigns() throws {
        var signed = self.metadata
        signed.reactions = [DualRoundVideoReaction(kind: .like, time: 0.5, position: CGPoint(x: 0.5, y: 0.5))]
        let message = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: signed.encodedData()])
        guard case let .recorded(metadata)? = dualRoundVideoMessageLayout(of: message) else {
            return XCTFail("\(String(describing: dualRoundVideoMessageLayout(of: message)))")
        }
        XCTAssertTrue(metadata.reactions.isEmpty)
        var unsigned = signed
        unsigned.reactions = []
        XCTAssertEqual(metadata, unsigned)
    }

    /// A received message's overlay draws its start until its presentation has read the file's timescale, then follows
    /// it: the factory publishes the timed layout with the shown time.
    func testAnEventsMessagesOverlayFollowsOnceTheFileIsRead() throws {
        let url = try self.writePlainVideo(timescale: 600)
        let message = self.message(derivedData: nil, media: [.file(self.video(displayMetadata: try XCTUnwrap(Self.displayMetadata(of: Self.sentMetadata))))], stableId: 105)
        let outline = try XCTUnwrap(dualRoundVideoStatusOutline(message: message, contentOutset: 1.5, isPlaybackEnabled: true) as? DualRoundVideoStatusOutline)
        XCTAssertEqual(try XCTUnwrap(outline.layout(at: 2.5)).shape, DualRoundVideoShape.heart.profile, "the start, before the file is read")

        let followed = self.expectation(description: "the overlay follows the timed layout")
        followed.assertForOverFulfill = false
        outline.shownTimeChanged = { [weak outline] in
            if outline?.layout(at: 2.5)?.shape == DualRoundVideoShape.hexagon.profile {
                followed.fulfill()
            }
        }
        let presentation = try XCTUnwrap(self.factory(for: message, filePath: .single(url.path)))()
        self.wait(for: [followed], timeout: 10.0)
        withExtendedLifetime(presentation) {
        }
    }

    /// The factory hands the presentation the file's head: a received message's overlay follows its timed layout while
    /// the rest of its file is still on its way.
    func testAnEventsMessagesOverlayFollowsFromTheFilesHead() throws {
        let message = self.message(derivedData: nil, media: [.file(self.video(displayMetadata: try XCTUnwrap(Self.displayMetadata(of: Self.sentMetadata))))], stableId: 106)
        let outline = try XCTUnwrap(dualRoundVideoStatusOutline(message: message, contentOutset: 1.5, isPlaybackEnabled: true) as? DualRoundVideoStatusOutline)
        let followed = self.expectation(description: "the overlay follows the timed layout")
        followed.assertForOverFulfill = false
        outline.shownTimeChanged = { [weak outline] in
            if outline?.layout(at: 2.5)?.shape == DualRoundVideoShape.hexagon.profile {
                followed.fulfill()
            }
        }
        let factory = dualRoundVideoPresentationFactory(message: message, previewImage: { _ in .single(nil) }, filePath: .never(), headTimescale: .single(600), captureProtected: false, isPlaybackEnabled: true)
        let presentation = try XCTUnwrap(factory)()
        self.wait(for: [followed], timeout: 5.0)
        withExtendedLifetime(presentation) {
        }
    }

    /// What the chat needs before the file is here (the room for the shapes, the outline the message starts in) comes
    /// from the events alone, and equals the recording's own.
    func testTimeFreeFactsWithoutTimescale() throws {
        let original = Self.sentMetadata
        let message = self.message(derivedData: nil, media: [.file(self.video(displayMetadata: try XCTUnwrap(Self.displayMetadata(of: original))))])
        let layout = try XCTUnwrap(dualRoundVideoMessageLayout(of: message))
        guard case .events = layout else {
            return XCTFail("\(layout)")
        }
        XCTAssertNil(layout.metadata(timescale: nil))
        XCTAssertNotNil(layout.metadata(timescale: 600))
        XCTAssertEqual(layout.frame, .standard)

        let recorded = DualRoundVideoMessageLayout.recorded(original)
        XCTAssertGreaterThan(recorded.overhang.top + recorded.overhang.bottom, 0.0)
        XCTAssertEqual(layout.overhang.top, recorded.overhang.top, accuracy: 1e-9)
        XCTAssertEqual(layout.overhang.bottom, recorded.overhang.bottom, accuracy: 1e-9)

        let canvas = CGRect(x: 0.0, y: 0.0, width: 120.0, height: 120.0)
        let outline = try XCTUnwrap(layout.startOutline(inCanvas: canvas)).boundingBox
        let recordedOutline = try XCTUnwrap(recorded.startOutline(inCanvas: canvas)).boundingBox
        XCTAssertEqual(outline.minX, recordedOutline.minX, accuracy: 0.05)
        XCTAssertEqual(outline.minY, recordedOutline.minY, accuracy: 0.05)
        XCTAssertEqual(outline.maxX, recordedOutline.maxX, accuracy: 0.05)
        XCTAssertEqual(outline.maxY, recordedOutline.maxY, accuracy: 0.05)

        // The camera big at the start is named `.back` in a received message.
        let start = layout.startLayout
        let recordedStart = recorded.startLayout
        XCTAssertEqual(start.back.center.x, recordedStart.front.center.x, accuracy: 0.002)
        XCTAssertEqual(start.back.center.y, recordedStart.front.center.y, accuracy: 0.002)
        XCTAssertEqual(start.back.scale, recordedStart.front.scale, accuracy: 0.002)
        XCTAssertEqual(start.front.center.x, recordedStart.back.center.x, accuracy: 0.002)
        XCTAssertEqual(start.front.center.y, recordedStart.back.center.y, accuracy: 0.002)
        XCTAssertEqual(start.front.scale, recordedStart.back.scale, accuracy: 0.002)
        XCTAssertEqual(start.shape, DualRoundVideoShape.heart.profile)
    }
}

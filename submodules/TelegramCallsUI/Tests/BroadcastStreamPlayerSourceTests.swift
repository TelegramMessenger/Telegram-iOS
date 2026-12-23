import Foundation
import XCTest
import SwiftSignalKit
import TelegramCore
import UniversalMediaPlayer
@testable import TelegramCallsUI

// An RTMP stream through ChunkMediaPlayerV2 (broadcast Plan 6): the controller's segments become live parts (a 0.2 s
// threshold, no end), placed on the stream's audio, freed when discarded or played; a stall is buffering on display.
final class BroadcastStreamPlayerSourceTests: XCTestCase {
    private static let initializeTempBox: Void = {
        EngineTempBox.initializeShared(basePath: NSTemporaryDirectory() + "BroadcastStreamPlayerSourceTests-TempBox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
    }()

    override func setUp() {
        super.setUp()
        let _ = BroadcastStreamPlayerSourceTests.initializeTempBox
    }

    private func spin(for interval: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func file(bytes: Int = 16) -> EngineTempBoxFile {
        let file = EngineTempBox.shared.tempFile(fileName: "part.mp4")
        let _ = try? Data(count: bytes).write(to: URL(fileURLWithPath: file.path))
        return file
    }

    private func lastState(_ source: BroadcastStreamPlayerSource) -> ChunkMediaPlayerPartsState? {
        var state: ChunkMediaPlayerPartsState?
        let disposable = source.partsState.start(next: { value in
            state = value
        })
        disposable.dispose()
        return state
    }

    private func parts(_ state: ChunkMediaPlayerPartsState?) -> [ChunkMediaPlayerPart] {
        guard let state, case let .parts(parts) = state.content else {
            return []
        }
        return parts
    }

    func testDeliveredSegmentsBecomeLiveParts() throws {
        let source = BroadcastStreamPlayerSource()
        source.add(segmentTimestampMs: 1_700_000_000_000, sliceFile: self.file(), audioDurationSeconds: 1.02)
        source.add(segmentTimestampMs: 1_700_000_001_000, sliceFile: self.file(), audioDurationSeconds: 1.0)
        let state = try XCTUnwrap(self.lastState(source))
        let parts = self.parts(state)
        XCTAssertEqual(parts.map(\.startTime), [1_700_000_000.0, 1_700_000_001.0])
        XCTAssertEqual(parts.map(\.endTime), [1_700_000_001.0, 1_700_000_002.0])
        XCTAssertEqual(parts[0].offsetTime, 1_700_000_000.0, accuracy: 1e-9)
        XCTAssertEqual(parts[1].offsetTime, 1_700_000_001.02, accuracy: 1e-9)
        XCTAssertEqual(state.minimumPlayableDuration, 0.2)
        XCTAssertGreaterThan(state.duration ?? 0.0, 1_700_000_002.0 + 1_000_000.0)
    }

    func testDiscardRemovesAndDisposesTheFile() throws {
        let source = BroadcastStreamPlayerSource()
        let first = self.file()
        source.add(segmentTimestampMs: 1_700_000_000_000, sliceFile: first, audioDurationSeconds: 1.0)
        source.add(segmentTimestampMs: 1_700_000_001_000, sliceFile: self.file(), audioDurationSeconds: 1.0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        source.remove(timestampsMs: [1_700_000_000_000])
        XCTAssertEqual(self.parts(self.lastState(source)).map(\.startTime), [1_700_000_001.0])
        // TempBox removes files on a background queue.
        let deadline = Date().addingTimeInterval(3.0)
        while FileManager.default.fileExists(atPath: first.path) && Date() < deadline {
            self.spin(for: 0.02)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
    }

    func testPlayedPartsBehindThePositionAreFreed() {
        let source = BroadcastStreamPlayerSource()
        source.add(segmentTimestampMs: 1_700_000_000_000, sliceFile: self.file(), audioDurationSeconds: 1.0)
        source.add(segmentTimestampMs: 1_700_000_001_000, sliceFile: self.file(), audioDurationSeconds: 1.0)
        source.add(segmentTimestampMs: 1_700_000_002_000, sliceFile: self.file(), audioDurationSeconds: 1.0)
        // Position 1 700 000 002 500: the first part ended 1.5 s before it, the second 0.5 s before.
        source.removePlayed(before: 1_700_000_002_500)
        XCTAssertEqual(self.parts(self.lastState(source)).map(\.startTime), [1_700_000_001.0, 1_700_000_002.0])
    }

    func testStallIsBufferingOnDisplay() {
        func status(_ playback: MediaPlayerPlaybackStatus) -> MediaPlayerStatus {
            return MediaPlayerStatus(generationTimestamp: 0.0, duration: 0.0, dimensions: CGSize(), timestamp: 0.0, baseRate: 1.0, seekId: 0, status: playback, soundEnabled: true)
        }
        XCTAssertTrue(GroupCallStreamPlayer.isStalled(status(.buffering(initial: false, whilePlaying: true, progress: 0.0, display: true))))
        XCTAssertFalse(GroupCallStreamPlayer.isStalled(status(.buffering(initial: false, whilePlaying: true, progress: 0.0, display: false))))
        XCTAssertFalse(GroupCallStreamPlayer.isStalled(status(.playing)))
        XCTAssertFalse(GroupCallStreamPlayer.isStalled(status(.paused)))
    }

    // A part FFmpeg cannot read leaves a hole the player stops at: once stalled just before it (or in it), the player
    // skips to the next part, as the engine skipped a bad part and played on.
    func testAStalledPlayheadAtAnUnreadablePartSkipsToTheNextOne() {
        let holes: Set<Int64> = [1_700_000_002_000]
        let parts: [Int64] = [1_700_000_001_000, 1_700_000_003_000]
        XCTAssertEqual(GroupCallStreamPlayer.holeSkipTarget(positionMs: 1_700_000_001_800, isPlaying: false, holes: holes, partTimestampsMs: parts), 1_700_000_003_000)
        XCTAssertEqual(GroupCallStreamPlayer.holeSkipTarget(positionMs: 1_700_000_002_100, isPlaying: false, holes: holes, partTimestampsMs: parts), 1_700_000_003_000)
        // Moving, or far from the hole: nothing.
        XCTAssertNil(GroupCallStreamPlayer.holeSkipTarget(positionMs: 1_700_000_001_800, isPlaying: true, holes: holes, partTimestampsMs: parts))
        XCTAssertNil(GroupCallStreamPlayer.holeSkipTarget(positionMs: 1_700_000_000_500, isPlaying: false, holes: holes, partTimestampsMs: parts))
        // No part after the hole yet: wait for it.
        XCTAssertNil(GroupCallStreamPlayer.holeSkipTarget(positionMs: 1_700_000_001_800, isPlaying: false, holes: holes, partTimestampsMs: [1_700_000_001_000]))
    }

    // The backdrop's frames follow the player's clock: what is due at `now` is the latest frame at or before it, and frames
    // behind it are dropped; nothing is due during a stall (the clock does not move).
    func testTheDueFrameIsTheLatestReachedOne() {
        var pending: [(pts: Double, value: Int)] = [(10.0, 1), (10.04, 2), (10.08, 3)]
        XCTAssertNil(GroupCallStreamPlayer.takeDueFrame(pending: &pending, now: 9.9))
        XCTAssertEqual(pending.count, 3)
        XCTAssertEqual(GroupCallStreamPlayer.takeDueFrame(pending: &pending, now: 10.05), 2)
        XCTAssertEqual(pending.map { $0.value }, [3])
        XCTAssertNil(GroupCallStreamPlayer.takeDueFrame(pending: &pending, now: 10.05))
        XCTAssertEqual(GroupCallStreamPlayer.takeDueFrame(pending: &pending, now: 11.0), 3)
        XCTAssertTrue(pending.isEmpty)
    }

    func testAUnifiedPartBecomesASliceFileWithItsAudioDuration() throws {
        let path = try XCTUnwrap(Bundle(for: BroadcastStreamPlayerSourceTests.self).path(forResource: "fragment", ofType: "mp4"))
        let fragment = try Data(contentsOf: URL(fileURLWithPath: path))
        let part = BroadcastStreamPlayerSourceTests.header(endpointId: "unified") + fragment
        let made = try XCTUnwrap(GroupCallStreamPlayer.makePart(from: part))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: made.file.path)), fragment)
        XCTAssertEqual(made.audioDurationSeconds ?? 0.0, 3.08, accuracy: 0.01)
        XCTAssertEqual(made.codecName, "h264")
        XCTAssertNil(GroupCallStreamPlayer.makePart(from: Data(count: 16)))
    }

    // The part header (the spec's "Wire formats"): int32 0xa12e810d, the container as a TL string, int32 active mask,
    // int32 event count, then the event: int32 offset, the endpoint as a TL string, int32 rotation, int32 extra.
    private static func header(endpointId: String) -> Data {
        var data = Data()
        func int32(_ value: Int32) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }
        func string(_ value: String) {
            let bytes = Array(value.utf8)
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
            data.append(contentsOf: [UInt8](repeating: 0, count: (4 - (bytes.count + 1) % 4) % 4))
        }
        int32(Int32(bitPattern: 0xa12e810d))
        string("mp4")
        int32(1)
        int32(1)
        int32(0)
        string(endpointId)
        int32(0)
        int32(0)
        return data
    }
}

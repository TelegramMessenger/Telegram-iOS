import XCTest
import Postbox
import QuartzCore
import CoreMedia
import SwiftSignalKit
import TelegramAudio
import UniversalMediaPlayer

// A live source (a group call's RTMP stream, fed by the broadcast controller): it plays down to its own threshold, not
// the 1 s every other source keeps ahead, and a lost audio session reaches whoever owns the player, since a stream
// leaves when its session is taken (broadcast Plan 6).
final class ChunkMediaPlayerV2LiveSourceTests: XCTestCase {
    private static let initializeTempBox: Void = {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "ChunkMediaPlayerV2LiveSourceTests-TempBox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
    }()

    private final class RecordingSource: ChunkMediaPlayerSourceImpl {
        let partsState: Signal<ChunkMediaPlayerPartsState, NoError>
        private(set) var playbackStates: [(position: Double, isPlaying: Bool)] = []

        init(partsState: Signal<ChunkMediaPlayerPartsState, NoError>) {
            self.partsState = partsState
        }

        func seek(id: Int, position: Double) {
        }

        func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool) {
            self.playbackStates.append((position, isPlaying))
        }
    }

    // Keeps every client's params, so a test can take the session away. It does not activate the session: an
    // activated player builds its sample-buffer audio renderer, which crashes the unit-test process (no app host); a
    // deactivation reaches the player either way.
    private final class RecordingAudioSession: ManagedAudioSession {
        private(set) var pushed: [ManagedAudioSessionClientParams] = []
        var activates = false

        func getIsHeadsetPluggedIn() -> Bool {
            return false
        }

        func getIsRecordingActive() -> Bool {
            return false
        }

        func headsetConnected() -> Signal<Bool, NoError> {
            return .single(false)
        }

        func isActive() -> Signal<Bool, NoError> {
            return .single(true)
        }

        func isPlaybackActive() -> Signal<Bool, NoError> {
            return .single(true)
        }

        func isOtherAudioPlaying() -> Bool {
            return false
        }

        func didActivateWithZeroVolume() -> Signal<Void, NoError> {
            return .never()
        }

        func push(params: ManagedAudioSessionClientParams) -> Disposable {
            self.pushed.append(params)
            let control = ManagedAudioSessionControl(setup: { _ in
            }, activate: { completion in
                completion(AudioSessionActivationState(isHeadsetConnected: false))
            }, setOutputMode: { _ in
            }, setupAndActivate: { _, completion in
                completion(AudioSessionActivationState(isHeadsetConnected: false))
            }, setType: { _, completion in
                completion()
            })
            if self.activates {
                params.manualActivate(control)
            }
            return EmptyDisposable
        }

        func dropAll() {
        }

        func applyVoiceChatOutputModeInCurrentAudioSession(outputMode: AudioSessionOutputMode) {
        }

        func callKitActivatedAudioSession() {
        }

        func callKitDeactivatedAudioSession() {
        }
    }

    private func spin(for interval: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func spin(timeout: TimeInterval, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func makeNode() throws -> MediaPlayerNode {
        let playerNode = MediaPlayerNode()
        self.spin(timeout: 2.0, until: { playerNode.videoLayer != nil })
        let _ = try XCTUnwrap(playerNode.videoLayer)
        return playerNode
    }

    // Parts on the server's clock (seconds since 1970), with half a second playable ahead of the playhead.
    private func liveState(minimumPlayableDuration: Double?) -> ChunkMediaPlayerPartsState {
        let start = 1_700_000_000.0
        let part = ChunkMediaPlayerPart(
            startTime: start,
            endTime: start + 1.0,
            content: ChunkMediaPlayerPart.TempFile(file: TempBox.shared.tempFile(fileName: "part.mp4")),
            codecName: nil,
            offsetTime: start
        )
        if let minimumPlayableDuration {
            return ChunkMediaPlayerPartsState(duration: start + 1_000_000.0, content: .parts([part]), minimumPlayableDuration: minimumPlayableDuration)
        } else {
            return ChunkMediaPlayerPartsState(duration: start + 1_000_000.0, content: .parts([part]))
        }
    }

    private func position(after seconds: Double, minimumPlayableDuration: Double?) throws -> Double {
        let playerNode = try self.makeNode()
        let source = RecordingSource(partsState: .single(self.liveState(minimumPlayableDuration: minimumPlayableDuration)))
        let player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            audioSessionManager: ManagedAudioSessionImpl(),
            source: .custom(source),
            video: true,
            enableSound: false,
            playerNode: playerNode
        )
        player.seek(timestamp: 1_700_000_000.5, play: true)
        self.spin(for: seconds)
        let position = source.playbackStates.last?.position ?? 0.0
        withExtendedLifetime(player) {
        }
        return position
    }

    func testALiveSourcePlaysDownToItsThreshold() throws {
        let _ = ChunkMediaPlayerV2LiveSourceTests.initializeTempBox
        // 0.5 s playable ahead: a live source at 0.2 plays until 0.2 is left.
        let live = try self.position(after: 0.6, minimumPlayableDuration: 0.2)
        XCTAssertGreaterThan(live, 1_700_000_000.6, "the clock never moved with 0.5 s ahead and a 0.2 s threshold")
        XCTAssertLessThan(live, 1_700_000_000.85)
        // Every other source keeps 1 s ahead: the clock stays.
        let other = try self.position(after: 0.6, minimumPlayableDuration: nil)
        XCTAssertEqual(other, 1_700_000_000.5, accuracy: 0.02)
    }

    // The video tap sees each frame the player hands its display layer, decoded when the part names its codec (a stream
    // sheet's blurred backdrop is drawn from these frames).
    func testTheVideoTapSeesDecodedFrames() throws {
        let _ = ChunkMediaPlayerV2LiveSourceTests.initializeTempBox
        let playerNode = try self.makeNode()
        let fixture = try XCTUnwrap(Bundle(for: ChunkMediaPlayerV2LiveSourceTests.self).path(forResource: "fragment", ofType: "mp4"))
        let file = TempBox.shared.tempFile(fileName: "part.mp4")
        let _ = try? FileManager.default.removeItem(atPath: file.path)
        try FileManager.default.copyItem(atPath: fixture, toPath: file.path)
        let part = ChunkMediaPlayerPart(startTime: 0.0, endTime: 3.0, content: ChunkMediaPlayerPart.TempFile(file: file), codecName: "h264", offsetTime: 0.0)
        let source = RecordingSource(partsState: .single(ChunkMediaPlayerPartsState(duration: 3.0, content: .parts([part]))))
        let frames = Atomic<[Bool]>(value: [])
        let player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            audioSessionManager: ManagedAudioSessionImpl(),
            source: .custom(source),
            video: true,
            enableSound: false,
            onVideoSampleBuffer: { sampleBuffer in
                let _ = frames.modify { $0 + [CMSampleBufferGetImageBuffer(sampleBuffer) != nil] }
            },
            playerNode: playerNode
        )
        player.play()
        self.spin(timeout: 3.0, until: { frames.with { $0.count } >= 3 })
        let seen = frames.with { $0 }
        XCTAssertGreaterThanOrEqual(seen.count, 3)
        XCTAssertTrue(seen.allSatisfy { $0 }, "every tapped frame carries a decoded image")
        XCTAssertGreaterThanOrEqual(player.currentTime, 0.0)
        withExtendedLifetime(player) {
        }
    }

    func testLosingTheAudioSessionCallsTheHook() throws {
        let _ = ChunkMediaPlayerV2LiveSourceTests.initializeTempBox
        let playerNode = try self.makeNode()
        let fixture = try XCTUnwrap(Bundle(for: ChunkMediaPlayerV2LiveSourceTests.self).path(forResource: "fragment", ofType: "mp4"))
        let file = TempBox.shared.tempFile(fileName: "part.mp4")
        let _ = try? FileManager.default.removeItem(atPath: file.path)
        try FileManager.default.copyItem(atPath: fixture, toPath: file.path)
        let part = ChunkMediaPlayerPart(startTime: 0.0, endTime: 3.0, content: ChunkMediaPlayerPart.TempFile(file: file), codecName: nil, offsetTime: 0.0)
        let source = RecordingSource(partsState: .single(ChunkMediaPlayerPartsState(duration: 3.0, content: .parts([part]))))
        let audioSession = RecordingAudioSession()
        var lost = 0
        let player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            audioSessionManager: audioSession,
            source: .custom(source),
            video: true,
            enableSound: true,
            onAudioSessionDeactivated: {
                lost += 1
            },
            playerNode: playerNode
        )
        player.play()
        self.spin(timeout: 3.0, until: { !audioSession.pushed.isEmpty })
        let params = try XCTUnwrap(audioSession.pushed.first, "the player never asked for a session")
        XCTAssertEqual(lost, 0)
        let _ = params.deactivate(false).start()
        self.spin(timeout: 1.0, until: { lost > 0 })
        XCTAssertEqual(lost, 1)
        withExtendedLifetime(player) {
        }
    }
}

import Foundation
import BroadcastPlayback
import BroadcastAudioCoreC
import BroadcastMediaC
import BroadcastRunnerHarness

// `broadcast_runner --self-check`: every piece the runner links answers on this host.
public enum RunnerSelfCheck {
    private final class Token: BroadcastCancellable {
        func cancel() {
        }
    }

    private final class StubEnvironment: BroadcastPlaybackEnvironment {
        var now: Double {
            return 0.0
        }

        func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
            return Token()
        }

        func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
            return Token()
        }

        func loadPart(_ request: BroadcastPartRequest, progress: @escaping (Int64) -> Void, completion: @escaping (BroadcastPartOutcome) -> Void) -> BroadcastCancellable {
            return Token()
        }

        func deliver(_ segment: BroadcastSegment) {
        }

        func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
        }

        func setUnifiedPosition(_ positionMs: Int64) {
        }

        func discard(_ requests: [BroadcastPartRequest]) {
        }

        func requestRejoin() {
        }
    }

    public static func run() -> Bool {
        let controller = BroadcastPlaybackController(format: .listener, environment: StubEnvironment())
        controller.stop()

        let core = BroadcastAudioCoreCreate()
        BroadcastAudioCoreRelease(core)

        let garbage = [UInt8](repeating: 0x13, count: 16)
        var header = BroadcastPartHeaderInfo()
        let parsed = garbage.withUnsafeBufferPointer { buffer in
            return BroadcastPartHeaderParse(buffer.baseAddress!, buffer.count, &header)
        }
        if parsed {
            return false
        }
        return BroadcastRunnerHarnessSelfCheck() == 0
    }
}

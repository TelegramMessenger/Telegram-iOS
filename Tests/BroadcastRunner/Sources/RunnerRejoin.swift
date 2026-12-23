import Foundation
import BroadcastPlayback

// A join-missing answer: the call rejoins (getCurrentGroupCall, then the join) and tells the controller, which the CLI
// models as two profile round trips (tools/cli/broadcast_client.cpp, runBroadcastRejoin, at tgcalls 66a4591).
public final class RunnerRejoin {
    private let delay: Double
    private let schedule: (Double, @escaping () -> Void) -> Void
    private let rejoined: () -> Void
    public private(set) var count = 0

    public init(delayMs: Int32, schedule: @escaping (Double, @escaping () -> Void) -> Void, rejoined: @escaping () -> Void) {
        self.delay = Double(delayMs) / 1000.0
        self.schedule = schedule
        self.rejoined = rejoined
    }

    // The listener's rejoin, as the app performs it on the session: the call's requestCall sets `none` without keep,
    // and the broadcast join sets `broadcast` again.
    public static func session(delayMs: Int32, schedule: @escaping (Double, @escaping () -> Void) -> Void, setMode: @escaping (BroadcastHandoffCoordinator.Mode, Bool) -> Void) -> RunnerRejoin {
        return RunnerRejoin(delayMs: delayMs, schedule: schedule, rejoined: {
            setMode(.none, false)
            setMode(.broadcast, false)
        })
    }

    public func requested() {
        self.count += 1
        let rejoined = self.rejoined
        self.schedule(self.delay, {
            rejoined()
        })
    }
}

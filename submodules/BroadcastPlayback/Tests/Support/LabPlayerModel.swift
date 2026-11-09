import Foundation
@testable import BroadcastPlayback
import BroadcastPlaybackTestSupport

// The stream player's model lives in BroadcastPlaybackTestSupport (the testbench runner uses it too).
typealias LabPlayerModel = BroadcastStreamPlayerModel

extension BroadcastStreamPlayerModel: LabPlayback {
}

// A listener run's playback, read from the controller's clock.
final class ControllerPlayback: LabPlayback {
    private let controller: BroadcastPlaybackController

    init(_ controller: BroadcastPlaybackController) {
        self.controller = controller
    }

    var isPlaying: Bool {
        return self.controller.state == .playing
    }

    var positionMs: Int64? {
        return self.controller.positionMs
    }
}

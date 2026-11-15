import Foundation

/// Watches a round-video recording from the press until its recorder writes the first frame.
///
/// Both recorders (CameraNeo's and CameraLegacy's) start writing only once the microphone has delivered its first
/// sample, which gives them the audio track's format. A microphone that delivers nothing (the app's audio session failed
/// to activate, or another holder took it) leaves the camera previewing while the timer stays at 0:00 for good (#256).
/// The recorder is created only once the camera's preview runs, so the watchdog counts from the press, which also
/// covers a preview that never starts. It first asks for the audio session again, then gives the recording up.
struct VideoMessageRecordingStartWatchdog {
    enum Action: Equatable {
        case none
        case reacquireAudioSession
        case giveUp
    }

    /// From the press, a cold camera normally records its first frame within about a second.
    static let reacquireAudioSessionTimeout: Double = 2.0
    static let giveUpTimeout: Double = 5.0
    /// What the reacquired audio session gets at least, however late the watchdog was first checked.
    static let reacquiredAudioSessionGrace: Double = 2.5

    private let startTimestamp: Double
    private var reacquireTimestamp: Double?
    private(set) var isFinished = false

    init(startTimestamp: Double) {
        self.startTimestamp = startTimestamp
    }

    /// `duration` is what the recorder reports for the current segment: above zero once it has written a frame.
    mutating func update(timestamp: Double, duration: Double) -> Action {
        if self.isFinished {
            return .none
        }
        if duration > 0.0 {
            self.isFinished = true
            return .none
        }
        guard let reacquireTimestamp = self.reacquireTimestamp else {
            if timestamp - self.startTimestamp >= Self.reacquireAudioSessionTimeout {
                self.reacquireTimestamp = timestamp
                return .reacquireAudioSession
            }
            return .none
        }
        if timestamp >= max(self.startTimestamp + Self.giveUpTimeout, reacquireTimestamp + Self.reacquiredAudioSessionGrace) {
            self.isFinished = true
            return .giveUp
        }
        return .none
    }
}

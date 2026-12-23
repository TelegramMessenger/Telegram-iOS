import Foundation

/// Watches a round-video recording from the press until its recorder writes the first frame.
///
/// Both recorders (CameraNeo's and CameraLegacy's) start writing only once the microphone has delivered its first
/// sample, which gives them the audio track's format. A microphone that delivers nothing (the app's audio session failed
/// to activate, or another holder took it) leaves the camera previewing while the timer stays at 0:00 for good (#256).
///
/// The recorder is requested once the camera's preview runs. From that request the watchdog first asks for the audio
/// session again, then gives the recording up; the camera's start-up does not count against the microphone. A camera
/// that never gets as far as the request is given up later, counted from the press. A resumed segment is not given up,
/// which would close the screen and discard the segments recorded before the pause: it ends, back to those.
struct VideoMessageRecordingStartWatchdog {
    enum Action: Equatable {
        case none
        case reacquireAudioSession
        case giveUp
        /// A resumed segment's deadline passed: the segment ends without a result, back to the earlier ones.
        case stopWatching
    }

    /// From the request, a recorder normally writes its first frame within a few hundred milliseconds.
    static let reacquireAudioSessionTimeout: Double = 2.0
    static let giveUpTimeout: Double = 5.0
    /// What the reacquired audio session gets at least, however late the watchdog was first checked.
    static let reacquiredAudioSessionGrace: Double = 2.5
    /// From the press to the recorder's request: the camera's start-up and its preview.
    static let recorderRequestTimeout: Double = 8.0

    let startTimestamp: Double
    private let isResumedSegment: Bool
    private(set) var recorderRequestTimestamp: Double?
    private var reacquireTimestamp: Double?
    private(set) var isFinished = false

    init(startTimestamp: Double, isResumedSegment: Bool) {
        self.startTimestamp = startTimestamp
        self.isResumedSegment = isResumedSegment
    }

    mutating func recorderRequested(timestamp: Double) {
        if self.recorderRequestTimestamp == nil {
            self.recorderRequestTimestamp = timestamp
        }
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
        guard let recorderRequestTimestamp = self.recorderRequestTimestamp else {
            if timestamp - self.startTimestamp >= Self.recorderRequestTimeout {
                return self.finish()
            }
            return .none
        }
        guard let reacquireTimestamp = self.reacquireTimestamp else {
            if timestamp - recorderRequestTimestamp >= Self.reacquireAudioSessionTimeout {
                self.reacquireTimestamp = timestamp
                return .reacquireAudioSession
            }
            return .none
        }
        if timestamp >= max(recorderRequestTimestamp + Self.giveUpTimeout, reacquireTimestamp + Self.reacquiredAudioSessionGrace) {
            return self.finish()
        }
        return .none
    }

    private mutating func finish() -> Action {
        self.isFinished = true
        return self.isResumedSegment ? .stopWatching : .giveUp
    }
}

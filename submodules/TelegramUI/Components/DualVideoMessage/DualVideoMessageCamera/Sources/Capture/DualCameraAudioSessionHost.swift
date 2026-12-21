import Foundation

/// The app's audio session, as the camera needs it: the capture session records the microphone only while this is
/// active, and never touches `AVAudioSession` itself when it has a host. In Telegram the host is the shared
/// `ManagedAudioSession` (play and record, video recording; other apps' music mixed in or paused; haptics kept while
/// recording).
public protocol DualCameraAudioSessionHost: AnyObject {
    /// Makes the session active for recording; `allowsOtherAudio`: music from another app goes on (mixed in) or is
    /// paused. `completion` on any queue, once the microphone can be started.
    func activate(allowsOtherAudio: Bool, completion: @escaping () -> Void)
    /// Hands the sound back (music that was paused goes on).
    func deactivate()
}

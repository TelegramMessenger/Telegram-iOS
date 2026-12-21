import Foundation
import AVFoundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramAudio

/// The dual camera's audio session through the app's `ManagedAudioSession`, as `VideoMessageCameraScreen`'s
/// `requestAudioSession` does: play and record, with other apps' music mixed in or paused.
final class ManagedDualCameraAudioSessionHost: DualCameraAudioSessionHost {
    private let context: AccountContext
    private let lock = NSLock()
    private var disposable: Disposable?

    /// What the first activation asks for: the user's "pause music while recording" setting.
    let initiallyAllowsOtherAudio: Bool

    init(context: AccountContext) {
        self.context = context
        self.initiallyAllowsOtherAudio = !context.sharedContext.currentMediaInputSettings.with({ $0 }).pauseMusicOnRecording
    }

    deinit {
        self.disposable?.dispose()
    }

    func activate(allowsOtherAudio: Bool, completion: @escaping () -> Void) {
        let audioSessionType: ManagedAudioSessionType = .record(speaker: false, video: false, withOthers: allowsOtherAudio)
        // The new holder goes in before the old one goes, so the session is never left with none.
        let disposable = self.context.sharedContext.mediaManager.audioSession.push(audioSessionType: audioSessionType, activate: { _ in
            Logger.shared.log("DualVideoMessageCamera", "audio session activated, withOthers: \(allowsOtherAudio)")
            // While the microphone records, iOS mutes the app's haptics unless it asks for them, as CameraScreen does:
            // without this every click of the camera — flip, Dual, shapes, the dial's detents, the lock — is silent.
            try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
            completion()
        }, deactivate: { temporary in
            Logger.shared.log("DualVideoMessageCamera", "audio session deactivated, temporary: \(temporary)")
            return .single(Void())
        })
        self.lock.lock()
        let previous = self.disposable
        self.disposable = disposable
        self.lock.unlock()
        previous?.dispose()
    }

    func deactivate() {
        self.lock.lock()
        let previous = self.disposable
        self.disposable = nil
        self.lock.unlock()
        if let previous {
            previous.dispose()
            // As CameraScreen does when it goes.
            try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(false)
        }
    }
}

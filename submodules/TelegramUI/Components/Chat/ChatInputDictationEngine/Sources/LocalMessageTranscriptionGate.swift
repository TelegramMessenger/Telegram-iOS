import Foundation

/// Whether Transcribe on a voice or video message takes the on-device path
/// (`docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md`, flow step 1). Values only.
public enum LocalMessageTranscriptionGate {
    /// Longer messages go to the server (seconds): a long one decodes to too many floats at once.
    public static let maximumDuration: Double = 300.0

    /// All of: the speech settings' switch (`SpeechRecognitionSettings.transcribesLocally`, on by default without
    /// Premium); the models; a device that can run tinyasr; no killswitch (the dictation's,
    /// `ios_killswitch_disable_dictation`: both libraries abort the app on a bug).
    public static func isEnabled(setting: Bool, killswitchValue: Any?, modelsAvailable: Bool, deviceSupported: Bool) -> Bool {
        return setting && killswitchValue == nil && modelsAvailable && deviceSupported
    }
}

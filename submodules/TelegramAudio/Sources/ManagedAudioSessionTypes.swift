import Foundation

// Value types shared by the `ManagedAudioSession` implementations. Kept free of UIKit and
// AVFoundation so the session policy (`AudioSessionConcurrencyPolicy.swift`) builds and is tested on
// the host.

public enum ManagedAudioSessionType: Equatable {
    case ambient
    case play(mixWithOthers: Bool)
    case playWithPossiblePortOverride
    case record(speaker: Bool, video: Bool, withOthers: Bool)
    case voiceCall
    case videoCall

    var isPlay: Bool {
        switch self {
        case .play, .ambient, .playWithPossiblePortOverride:
            return true
        default:
            return false
        }
    }

    var isRecord: Bool {
        switch self {
        case .record:
            return true
        default:
            return false
        }
    }

    /// The session a voice-message recording asks for.
    ///
    /// `pauseMusicOnRecording` is the Data & Storage "Pause Music While Recording" toggle. When it is
    /// off the session mixes with other apps' audio instead of interrupting it, the same mapping the
    /// round-video recorder (`VideoMessageCameraScreen`) and the legacy camera bridge
    /// (`TelegramInitializeLegacyComponents`) apply; the story camera and media editor always mix
    /// (bugs.telegram.org/c/24902).
    public static func voiceMessageRecording(beginWithTone: Bool, pauseMusicOnRecording: Bool) -> ManagedAudioSessionType {
        return .record(speaker: beginWithTone, video: false, withOthers: !pauseMusicOnRecording)
    }
}

public enum AudioSessionPortType {
    case generic
    case bluetooth
    case wired
}

public struct AudioSessionPort: Equatable {
    let uid: String
    public let name: String
    public let type: AudioSessionPortType
}

public enum AudioSessionOutput: Equatable {
    case builtin
    case speaker
    case headphones
    case port(AudioSessionPort)
}

public enum AudioSessionOutputMode: Equatable {
    case system
    case speakerIfNoHeadphones
    case custom(AudioSessionOutput)

    public static func ==(lhs: AudioSessionOutputMode, rhs: AudioSessionOutputMode) -> Bool {
        switch lhs {
            case .system:
                if case .system = rhs {
                    return true
                } else {
                    return false
                }
            case .speakerIfNoHeadphones:
                if case .speakerIfNoHeadphones = rhs {
                    return true
                } else {
                    return false
                }
            case let .custom(output):
                if case .custom(output) = rhs {
                    return true
                } else {
                    return false
                }
        }
    }
}

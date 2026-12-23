import Foundation
import TelegramAudio

/// What a 1:1 call does to its audio output while video is on, local or remote: the receiver gives way to the
/// loudspeaker (nobody holds a phone to the ear to watch it), and every other route stays.
///
/// Only the receiver (`.builtin`) is moved. A headset, a Bluetooth device, CarPlay or any other external port is never
/// overridden, whatever its `AudioSessionPortType`: that type is `.wired` only for ports whose UID is literally
/// "Wired Microphone" or "Wired Headphones", and EarPods name theirs by the USB audio engine, so they read `.generic`.
/// Taking `.generic` for "no headset" moved the sound of a call with wired EarPods to the loudspeaker when the other
/// side turned on her camera, and since the check repeats every second, choosing "EarPods Microphone" in the audio menu
/// was undone within a second (#302).
enum CallVideoAudioOutputDecision: Equatable, CustomStringConvertible {
    /// No video: the route is left alone.
    case noVideo
    /// The session has not reported the route under the call's category yet (no outputs to offer): its `.builtin` is a
    /// placeholder, read whatever is connected, wired headphones included.
    case routeUnknown
    /// Already on the loudspeaker.
    case alreadySpeaker
    /// Headphones, a Bluetooth device or another external port carries the sound: it stays there.
    case externalRoute
    /// The receiver: video moves the sound to the loudspeaker.
    case switchToSpeaker

    init(hasVideo: Bool, currentOutput: AudioSessionOutput, availableOutputs: [AudioSessionOutput]) {
        guard hasVideo else {
            self = .noVideo
            return
        }
        switch currentOutput {
        case .builtin:
            self = availableOutputs.isEmpty ? .routeUnknown : .switchToSpeaker
        case .speaker:
            self = .alreadySpeaker
        case .headphones, .port:
            self = .externalRoute
        }
    }

    /// The output to switch to, nil to leave the route as it is.
    var output: AudioSessionOutput? {
        if case .switchToSpeaker = self {
            return .speaker
        }
        return nil
    }

    var description: String {
        switch self {
        case .noVideo:
            return "no video"
        case .routeUnknown:
            return "route not reported yet, keeping it"
        case .alreadySpeaker:
            return "already on the speaker"
        case .externalRoute:
            return "external route, keeping it"
        case .switchToSpeaker:
            return "receiver, switching to the speaker"
        }
    }
}

extension AudioSessionOutput {
    /// For log lines: the kind of output, and a port's name and type.
    var callLogDescription: String {
        switch self {
        case .builtin:
            return "builtin"
        case .speaker:
            return "speaker"
        case .headphones:
            return "headphones"
        case let .port(port):
            return "port(\(port.name), \(port.type))"
        }
    }
}

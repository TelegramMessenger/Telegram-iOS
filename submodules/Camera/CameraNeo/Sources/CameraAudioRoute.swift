import Foundation
import AVFoundation

/// The app's audio route, which the capture session's microphone follows (`usesApplicationAudioSession`), for the log
/// lines about the microphone's writer format (#288): a microphone that cannot be used, or a fallback format taken. USB-C EarPods are named a wired headset microphone
/// (`MicrophoneWired`) in the route, not a USB port, and a USB DAC moves the whole route (its sample rate included) with
/// the built-in microphone still the input, so both sides are logged.
struct CameraAudioRoute {
    let description: String

    static var current: CameraAudioRoute {
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        let describe: (AVAudioSessionPortDescription) -> String = { port in
            // The type only: a port's name can carry the owner's ("Alice's AirPods").
            return port.portType.rawValue
        }
        let inputs = route.inputs.map(describe).joined(separator: ", ")
        let outputs = route.outputs.map(describe).joined(separator: ", ")
        return CameraAudioRoute(
            description: "route inputs=[\(inputs)] outputs=[\(outputs)], session \(Int(session.sampleRate)) Hz, \(session.inputNumberOfChannels) input ch"
        )
    }
}

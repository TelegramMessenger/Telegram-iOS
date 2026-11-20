import Foundation
import AVFoundation

/// The app's audio route, which the capture session's microphone follows (`usesApplicationAudioSession`).
struct CameraAudioRoute {
    /// A USB or wired headset audio device is in the route: the routes where a microphone that cannot be used no longer
    /// stops the recording, which then goes on without audio (#288). USB-C EarPods are named a wired headset microphone
    /// (`MicrophoneWired`) in the route, not a USB port, so both input types count. A USB output counts too, since a USB
    /// DAC moves the whole route (its sample rate included) with the built-in microphone still the input. The built-in
    /// and Bluetooth routes keep failing as before.
    let hasWiredAudio: Bool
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
        let hasWiredAudio = route.inputs.contains(where: { $0.portType == .usbAudio || $0.portType == .headsetMic }) || route.outputs.contains(where: { $0.portType == .usbAudio })
        return CameraAudioRoute(
            hasWiredAudio: hasWiredAudio,
            description: "route inputs=[\(inputs)] outputs=[\(outputs)], session \(Int(session.sampleRate)) Hz, \(session.inputNumberOfChannels) input ch"
        )
    }
}

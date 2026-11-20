import Foundation
import AVFoundation

/// The app's audio route, which the capture session's microphone follows (`usesApplicationAudioSession`).
struct CameraAudioRoute {
    /// A USB audio device is an input or an output: the routes where a microphone that cannot be used no longer stops
    /// the recording, which then goes on without audio (#288). An output counts too, since the report names only "a
    /// USB-C device" and a USB DAC moves the whole route (its sample rate included) with the built-in microphone still
    /// the input. The built-in and Bluetooth routes keep failing as before.
    let hasUSBAudio: Bool
    let description: String

    static var current: CameraAudioRoute {
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        let describe: (AVAudioSessionPortDescription) -> String = { port in
            return "\(port.portName) [\(port.portType.rawValue)]"
        }
        let inputs = route.inputs.map(describe).joined(separator: ", ")
        let outputs = route.outputs.map(describe).joined(separator: ", ")
        let hasUSBAudio = route.inputs.contains(where: { $0.portType == .usbAudio }) || route.outputs.contains(where: { $0.portType == .usbAudio })
        return CameraAudioRoute(
            hasUSBAudio: hasUSBAudio,
            description: "route inputs=[\(inputs)] outputs=[\(outputs)], session \(Int(session.sampleRate)) Hz, \(session.inputNumberOfChannels) input ch"
        )
    }
}

import Foundation
import DualRoundVideoModel
import AVFoundation
import CoreMedia
import QuartzCore

public protocol DualCameraSourceDelegate: AnyObject {
    /// Video frame from one of the cameras, as the sensor delivers it: `DualCameraSource.orientation(of:)` turns
    /// it upright (front frames mirrored, like a selfie). Called on `DualCameraSource.queue`.
    func cameraSource(_ source: DualCameraSource, didOutputVideo sampleBuffer: CMSampleBuffer, camera: DualCameraPosition)
    /// Called on `DualCameraSource.queue`.
    func cameraSource(_ source: DualCameraSource, didOutputAudio sampleBuffer: CMSampleBuffer)
    /// A frame the capture dropped instead of delivering, and why (`FrameWasLate`: the queue was still busy;
    /// `OutOfBuffers`: too many were held; `Discontinuity`). Called on `DualCameraSource.queue`.
    func cameraSource(_ source: DualCameraSource, didDropVideoOf camera: DualCameraPosition, reason: String)
    /// The source's own capture session was interrupted or failed (a call, Siri, the media services' reset), and why, for
    /// the log. On any thread.
    func cameraSourceWasInterrupted(_ source: DualCameraSource, description: String)
}

public extension DualCameraSourceDelegate {
    func cameraSource(_ source: DualCameraSource, didDropVideoOf camera: DualCameraPosition, reason: String) {}
}

/// Abstraction over the capture pipeline. In Telegram this role is played by `Camera`
/// (`Camera.Configuration(isDualEnabled:isRoundVideo:)` + `setMainVideoOutput` / `setAdditionalVideoOutput`).
public protocol DualCameraSource: AnyObject {
    var delegate: DualCameraSourceDelegate? { get set }
    /// Serial queue on which the delegate's video and audio callbacks are delivered; `cameraSourceWasInterrupted`
    /// arrives on any thread, synchronously.
    var queue: DispatchQueue { get }
    /// Both cameras stream simultaneously (multi-cam). When `false` only `activeCamera` streams.
    var isDualSupported: Bool { get }
    /// For single-camera fallback: the camera that streams. Ignored when `isDualSupported`.
    func setActiveCamera(_ camera: DualCameraPosition)
    /// How a camera's frames must be turned to be upright in portrait (and mirrored for the front camera).
    func orientation(of camera: DualCameraPosition) -> CGImagePropertyOrientation
    /// How far the screen's interface is turned from portrait, in degrees as the back camera's angle goes (landscape
    /// with the home side on the right −90, on the left 90, upside down 180): the frames come upright for it — an iPad,
    /// or a foldable's inner screen, held sideways. Always 0 on a phone, which stays upright.
    func setInterfaceRotation(_ degrees: CGFloat)

    func startRunning()
    func stopRunning()
    /// Music from another app goes on while recording (out of the speaker, into the recording) — or is paused,
    /// and resumes when allowed again or when capture stops.
    func setAllowsOtherAudio(_ allow: Bool)
    /// The back camera's zoom, once the camera is set up.
    var backZoom: DualCameraZoom { get }
    /// Zooms the back camera to `factor` (as the camera app shows it: 1 is the main camera), at once.
    func setBackZoom(_ factor: CGFloat)
    /// The back camera has a light (its torch).
    var hasTorch: Bool { get }
    /// The back camera's light: 0 off, up to 1 full (as far as the phone lets it now — not while it is too hot). Kept
    /// while capture stops and starts again, and through a single camera's switches. Telegram: `setTorchActive`.
    func setTorch(_ level: Float)
    /// The cameras in use and how hard the capture is on the phone, for the log. Any thread.
    var loadDescription: String { get }
}

public extension DualCameraSource {
    var loadDescription: String {
        return ""
    }
    func setAllowsOtherAudio(_ allow: Bool) {}
    func setInterfaceRotation(_ degrees: CGFloat) {}
    var backZoom: DualCameraZoom {
        return .none
    }
    func setBackZoom(_ factor: CGFloat) {}
    var hasTorch: Bool {
        return false
    }
    func setTorch(_ level: Float) {}
}

/// The back camera's zoom as the camera app shows it: 1 is the main camera, 0.5 the ultra wide.
public struct DualCameraZoom: Equatable {
    /// The buttons: the lenses and their full-resolution crops — .5, 1, 2, 4, 8 on an iPhone 17 Pro.
    public var presets: [CGFloat]
    /// How far a pinch or the dial goes.
    public var range: ClosedRange<CGFloat>

    public static let none = DualCameraZoom(presets: [1.0], range: 1.0 ... 1.0)

    public var isZoomable: Bool {
        return self.range.upperBound > self.range.lowerBound
    }
}

public enum DualCameraSourceFactory {
    /// The simulator has no cameras: it draws its frames. A device always captures (front only without a back
    /// camera), so it never sends drawn frames.
    @available(iOS 17.0, *)
    public static func makeDefault(audio: Bool = true, audioSessionHost: DualCameraAudioSessionHost) -> DualCameraSource {
        #if targetEnvironment(simulator)
        return SyntheticDualCameraSource()
        #else
        return AVDualCameraSource(audio: audio, audioSessionHost: audioSessionHost)
        #endif
    }

    /// What a source would find out about the cameras as it starts, found out ahead (off the main thread).
    @available(iOS 17.0, *)
    static func prepare() {
        #if !targetEnvironment(simulator)
        AVDualCameraSource.prepare()
        #endif
    }

    /// Whether `source` draws its frames (the simulator's).
    public static func isSynthetic(_ source: DualCameraSource) -> Bool {
        #if targetEnvironment(simulator)
        return source is SyntheticDualCameraSource
        #else
        return false
        #endif
    }
}

#if DEBUG
/// Device checks (`-DVMDebugScript 1`): the recording screen's `[DVM]` log lines on stdout. Silent otherwise.
enum DebugLog {
    static let isEnabled = UserDefaults.standard.bool(forKey: "DVMDebugScript")

    static func print(_ message: @autoclosure () -> String) {
        if self.isEnabled {
            Swift.print(String(format: "[DVM] %.3f ", CACurrentMediaTime()) + message())
            // (Block-buffered when it isn't a terminal that reads it, as `devicectl`'s console.)
            fflush(stdout)
        }
    }
}
#endif

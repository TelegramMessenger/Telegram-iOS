import Foundation

/// The call screens' upscaler button (Debug Settings ▸ "Call video debug controls"), in 1:1 and group calls: shared by
/// the screens and the video layers, since there is one upscaler per process. Main thread only, not persisted.
public final class CallVideoSuperResolutionDebug {
    public static let shared = CallVideoSuperResolutionDebug()

    /// Frames skip the upscaler while its session stays alive, so switching back takes one frame. A bypassed session
    /// keeps its memory: compare memory and heat with Debug Settings' "Calls: video sharpening" instead.
    public var isBypassed = false
    /// The main video's upscaler state as its layer last drew it ("SR 2× 640×360", "SR off (notEnlarged)"); nil until a
    /// main video is drawn.
    public var status: String?

    public init() {
    }

    public enum TapAction: Equatable {
        /// The upscaler cannot run with these settings (Sharpen, its key at 0, Fixed): Debug Settings' Super-resolution
        /// preset (the upscaler unsharpened), not bypassed.
        case turnOn
        case bypass
        case resume
    }

    public static func tapAction(settings: CallVideoFilterSettings, isBypassed: Bool) -> TapAction {
        if !settings.mayUseSuperResolution {
            return .turnOn
        }
        return isBypassed ? .resume : .bypass
    }

    /// The button's text: what the main video gets, and what a tap does.
    public static func title(settings: CallVideoFilterSettings, isBypassed: Bool, status: String?) -> String {
        let state: String
        if !settings.mayUseSuperResolution {
            let reason: CallVideoSuperResolutionRule.Reason = settings.sharpening == .fixed ? .fixedKernel : .disabled
            state = "SR off (\(reason.rawValue))"
        } else {
            state = status ?? "SR waiting for video"
        }
        let tap: String
        switch self.tapAction(settings: settings, isBypassed: isBypassed) {
        case .turnOn:
            tap = "turn on"
        case .bypass:
            tap = "bypass"
        case .resume:
            tap = "resume"
        }
        return "\(state) · tap: \(tap)"
    }
}

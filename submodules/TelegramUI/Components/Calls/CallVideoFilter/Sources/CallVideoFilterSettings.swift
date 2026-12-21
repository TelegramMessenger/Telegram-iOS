import Foundation

/// How call video is filtered: read when a call screen opens and followed live, since Debug Settings can change it
/// during a call.
public struct CallVideoFilterSettings: Equatable {
    public var sharpening: CallVideoSharpening.Mode
    /// Debug Settings' multiplier on adaptive sharpening's amount.
    public var strengthMultiplier: Float
    /// Apple's low-latency upscaler for the main video, where the device has it (Off and Adaptive; not Fixed).
    public var superResolution: Bool
    /// The app's energy saving (no full translucency): the upscaler stays off.
    public var isEnergySaving: Bool

    public init(sharpening: CallVideoSharpening.Mode, strengthMultiplier: Float, superResolution: Bool, isEnergySaving: Bool) {
        self.sharpening = sharpening
        self.strengthMultiplier = strengthMultiplier
        self.superResolution = superResolution
        self.isEnergySaving = isEnergySaving
    }

    public static let off = CallVideoFilterSettings(sharpening: .off, strengthMultiplier: 1.0, superResolution: false, isEnergySaving: false)

    /// Whether a frame may go through the upscaler at all: Off (the upscaler alone, unsharpened) or Adaptive (sharpened
    /// after it), with the upscaler on. When not, the video layer asks VideoToolbox nothing, so the server's keys keep it
    /// out of every call. Fixed draws at the video's own size, where an upscaled frame would be drawn back down.
    public var mayUseSuperResolution: Bool {
        switch self.sharpening {
        case .off, .adaptive:
            return self.superResolution
        case .fixed:
            return false
        }
    }

    /// Whether a video is drawn at its on-screen resolution (by the adaptive filter's pass) rather than at the size it
    /// always had. Adaptive draws every video there. Off draws there only a video the upscaler may enlarge (the main
    /// video, not a screen share, on a device that has the upscaler, without energy saving), unsharpened, so that the
    /// upscaled frame is not drawn back down to the video's size; every other video, and every device without the
    /// upscaler, keeps the path it had before any filter. A main video drawn there stays there while the upscaler is
    /// off for a passing reason (not enlarged enough, low power, heat, Picture in Picture), bilinear as before.
    public func drawsAtScreenResolution(isMainVideo: Bool, isScreenShare: Bool, isSuperResolutionAvailable: Bool) -> Bool {
        switch self.sharpening {
        case .adaptive:
            return true
        case .fixed:
            return false
        case .off:
            return self.mayUseSuperResolution && isMainVideo && !isScreenShare && isSuperResolutionAvailable && !self.isEnergySaving
        }
    }

    /// - Parameters:
    ///   - serverSharpening: `ios_call_video_sharpening`; non-zero means adaptive, absent or 0 off (absent meant
    ///     adaptive until 2026-12-08, and non-zero the fixed kernel before that).
    ///   - serverSuperResolution: `ios_call_video_super_resolution`; absent or non-zero means the upscaler on, 0 off
    ///     (absent meant off before).
    ///   - sharpeningOverride: Debug Settings' mode (0 off, 1 fixed, 2 adaptive); nil or another value: the server's.
    ///   - superResolutionOverride: Debug Settings' upscaler switch; nil: the server's.
    public static func resolve(
        serverSharpening: Double?,
        serverSuperResolution: Double?,
        sharpeningOverride: Int32?,
        superResolutionOverride: Bool?,
        strengthMultiplier: Float,
        isEnergySaving: Bool
    ) -> CallVideoFilterSettings {
        let sharpening: CallVideoSharpening.Mode
        if let sharpeningOverride, let mode = CallVideoSharpening.Mode(rawValue: sharpeningOverride) {
            sharpening = mode
        } else if let serverSharpening, serverSharpening != 0.0 {
            sharpening = .adaptive
        } else {
            sharpening = .off
        }

        let superResolution: Bool
        if let superResolutionOverride {
            superResolution = superResolutionOverride
        } else if let serverSuperResolution, serverSuperResolution == 0.0 {
            superResolution = false
        } else {
            superResolution = true
        }

        return CallVideoFilterSettings(
            sharpening: sharpening,
            strengthMultiplier: strengthMultiplier,
            superResolution: superResolution,
            isEnergySaving: isEnergySaving
        )
    }
}

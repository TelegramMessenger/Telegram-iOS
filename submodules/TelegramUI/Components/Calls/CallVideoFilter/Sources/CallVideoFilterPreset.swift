import Foundation

/// Debug Settings' one switch for call video, over its two overrides (`ExperimentalUISettings`'
/// `callVideoSharpeningOverride` and `callVideoSuperResolutionOverride`): the server's keys, adaptive sharpening alone,
/// Apple's upscaler alone (unsharpened, the default without the server's keys), or adaptive sharpening after it.
public enum CallVideoFilterPreset: CaseIterable, Equatable {
    case server
    case sharpen
    case superResolution
    case superResolutionSharpened

    /// The sharpening override this preset writes.
    public var sharpeningOverride: Int32? {
        switch self {
        case .server:
            return nil
        case .superResolution:
            return CallVideoSharpening.Mode.off.rawValue
        case .sharpen, .superResolutionSharpened:
            return CallVideoSharpening.Mode.adaptive.rawValue
        }
    }

    /// The upscaler override this preset writes.
    public var superResolutionOverride: Bool? {
        switch self {
        case .server:
            return nil
        case .sharpen:
            return false
        case .superResolution, .superResolutionSharpened:
            return true
        }
    }

    /// The preset the overrides hold, or nil when the detailed Debug Settings rows set something else.
    public init?(sharpeningOverride: Int32?, superResolutionOverride: Bool?) {
        guard let preset = CallVideoFilterPreset.allCases.first(where: { $0.sharpeningOverride == sharpeningOverride && $0.superResolutionOverride == superResolutionOverride }) else {
            return nil
        }
        self = preset
    }
}

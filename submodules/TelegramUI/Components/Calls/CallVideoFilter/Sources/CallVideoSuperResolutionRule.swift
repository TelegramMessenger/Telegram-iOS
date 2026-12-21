import Foundation
import CoreGraphics

/// When the main call video goes through Apple's low-latency upscaler (VTLowLatencySuperResolutionScaler) before the
/// filter's pass at screen resolution (unsharpened in Off, sharpened in Adaptive), and by how much. The reasons are
/// checked in the order they are declared, so the first that applies is the one logged and shown.
public enum CallVideoSuperResolutionRule {
    public enum Reason: String, Equatable {
        /// The sharpening mode is Fixed, which draws at the video's own size.
        case fixedKernel
        /// Not this OS or device (iOS 26, not the simulator, `isSupported`).
        case unavailable
        /// The server's key or Debug Settings has it off.
        case disabled
        /// A group call's screen share.
        case screenShare
        /// A tile, a thumbnail, the minimized video, this phone's camera.
        case notMainVideo
        /// The call screen is closed to its Picture in Picture window in the app: the app stays active, and the
        /// screen's video is hidden.
        case pictureInPicture
        /// The app is not active (in the background, or Picture in Picture from the background).
        case inactive
        case lowPower
        /// The device's thermal state is serious or critical.
        case thermal
        /// The app's energy saving.
        case energySaving
        /// Drawn at less than `minimumEnlargement` times its size.
        case notEnlarged
        /// No factor the device has for this size fits the enlargement.
        case noSupportedFactor
    }

    public enum Decision: Equatable {
        case off(Reason)
        case upscale(factor: Float)
    }

    public struct Input: Equatable {
        public var sharpening: CallVideoSharpening.Mode
        public var isAvailable: Bool
        public var isEnabled: Bool
        public var isScreenShare: Bool
        public var isMainVideo: Bool
        public var isPictureInPicture: Bool
        public var isAppActive: Bool
        public var isLowPowerMode: Bool
        public var isThermalSerious: Bool
        public var isEnergySaving: Bool
        /// The transmitted video against the pixels it is drawn at (`CallVideoSharpening.enlargement`).
        public var enlargement: Float
        /// What the device supports for this frame size.
        public var supportedFactors: [Float]

        public init(
            sharpening: CallVideoSharpening.Mode,
            isAvailable: Bool,
            isEnabled: Bool,
            isScreenShare: Bool,
            isMainVideo: Bool,
            isPictureInPicture: Bool,
            isAppActive: Bool,
            isLowPowerMode: Bool,
            isThermalSerious: Bool,
            isEnergySaving: Bool,
            enlargement: Float,
            supportedFactors: [Float]
        ) {
            self.sharpening = sharpening
            self.isAvailable = isAvailable
            self.isEnabled = isEnabled
            self.isScreenShare = isScreenShare
            self.isMainVideo = isMainVideo
            self.isPictureInPicture = isPictureInPicture
            self.isAppActive = isAppActive
            self.isLowPowerMode = isLowPowerMode
            self.isThermalSerious = isThermalSerious
            self.isEnergySaving = isEnergySaving
            self.enlargement = enlargement
            self.supportedFactors = supportedFactors
        }
    }

    /// Below this the adaptive filter alone is enough.
    public static let minimumEnlargement: Float = 1.4
    /// A factor may exceed the enlargement by this much: the filter then shrinks the upscaled image a little, which
    /// costs nothing in sharpness.
    public static let factorSlack: Float = 1.15

    public static func decide(_ input: Input) -> Decision {
        if input.sharpening == .fixed {
            return .off(.fixedKernel)
        }
        if !input.isAvailable {
            return .off(.unavailable)
        }
        if !input.isEnabled {
            return .off(.disabled)
        }
        if input.isScreenShare {
            return .off(.screenShare)
        }
        if !input.isMainVideo {
            return .off(.notMainVideo)
        }
        if input.isPictureInPicture {
            return .off(.pictureInPicture)
        }
        if !input.isAppActive {
            return .off(.inactive)
        }
        if input.isLowPowerMode {
            return .off(.lowPower)
        }
        if input.isThermalSerious {
            return .off(.thermal)
        }
        if input.isEnergySaving {
            return .off(.energySaving)
        }
        if input.enlargement < self.minimumEnlargement {
            return .off(.notEnlarged)
        }
        let limit = input.enlargement * self.factorSlack + 0.0001
        guard let factor = input.supportedFactors.filter({ $0 > 1.0 && $0 <= limit }).max() else {
            return .off(.noSupportedFactor)
        }
        return .upscale(factor: factor)
    }

    /// `decide`, asking `supportedFactors` (a VideoToolbox query) only once every other reason has passed. The input's
    /// own `supportedFactors` is not read.
    public static func decide(_ input: Input, supportedFactors: () -> [Float]) -> Decision {
        var input = input
        input.supportedFactors = []
        let decision = self.decide(input)
        if decision != .off(.noSupportedFactor) {
            return decision
        }
        input.supportedFactors = supportedFactors()
        return self.decide(input)
    }
}

/// A video's size once it has held for `interval`: the stream changes resolution in steps (simulcast layers, a sender
/// rotating), and an upscaler session is started for one size, so it waits for the size to settle.
public struct CallVideoStableSize {
    public static let interval: Double = 0.5

    private var size: CGSize?
    private var since: Double = 0.0

    public init() {
    }

    /// The size, once it has been the same since at least `interval` before `time`; nil while it is new.
    public mutating func observe(_ size: CGSize, at time: Double) -> CGSize? {
        if self.size != size {
            self.size = size
            self.since = time
        }
        if time - self.since >= CallVideoStableSize.interval {
            return size
        }
        return nil
    }
}

/// One upscaler session in the process: the last video to claim it gets it, and the one it had before is told to
/// stop. Main thread only.
public final class CallVideoSuperResolutionClaims {
    public static let shared = CallVideoSuperResolutionClaims()

    private weak var owner: AnyObject?
    private var revoked: (() -> Void)?

    public init() {
    }

    public func claim(_ owner: AnyObject, revoked: @escaping () -> Void) {
        if let current = self.owner, current === owner {
            self.revoked = revoked
            return
        }
        let previousRevoked = self.owner != nil ? self.revoked : nil
        self.owner = owner
        self.revoked = revoked
        previousRevoked?()
    }

    public func release(_ owner: AnyObject) {
        if let current = self.owner, current === owner {
            self.owner = nil
            self.revoked = nil
        }
    }

    public func isHeld(by owner: AnyObject) -> Bool {
        if let current = self.owner {
            return current === owner
        }
        return false
    }
}

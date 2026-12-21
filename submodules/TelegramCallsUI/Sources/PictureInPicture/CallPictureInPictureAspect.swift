import Foundation
import CoreGraphics

/// The size a call's Picture in Picture window asks for (spec "Rendering").
enum CallPictureInPictureAspect {
    /// How far the aspect ratio must move, relative to the current one, before the window is resized: a new subject
    /// with nearly the same aspect does not make the window jump.
    static let tolerance: CGFloat = 0.15

    /// Whether a resolved rotation angle is a quarter or three-quarter turn, which swaps the video's sides.
    static func isQuarterTurn(_ angle: Float) -> Bool {
        let quarterTurns = Int((angle / (Float.pi * 0.5)).rounded())
        return quarterTurns % 2 != 0
    }

    /// The video's resolution as it is shown: turned by its resolved rotation.
    static func preferredContentSize(resolution: CGSize, resolvedRotationAngle: Float) -> CGSize {
        if CallPictureInPictureAspect.isQuarterTurn(resolvedRotationAngle) {
            return CGSize(width: resolution.height, height: resolution.width)
        } else {
            return resolution
        }
    }

    static func shouldUpdate(current: CGSize?, proposed: CGSize) -> Bool {
        if proposed.width <= 0.0 || proposed.height <= 0.0 {
            return false
        }
        guard let current, current.width > 0.0, current.height > 0.0 else {
            return true
        }
        let currentAspect = current.width / current.height
        let proposedAspect = proposed.width / proposed.height
        return abs(proposedAspect - currentAspect) / currentAspect > CallPictureInPictureAspect.tolerance
    }
}

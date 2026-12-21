import Foundation
import CoreGraphics

/// Where playback takes a camera's picture from: which frame (the one shown now, or the one held for a flip's
/// outgoing face) and which side of the side-by-side frame.
public struct DualRoundVideoPictureSource: Equatable {
    public enum Frame: Equatable {
        case current
        case held
    }

    public var frame: Frame
    public var side: DualRoundVideoFrameSide

    public init(frame: Frame, side: DualRoundVideoFrameSide) {
        self.frame = frame
        self.side = side
    }
}

extension DualRoundVideoLayout {
    /// The camera on the file's left (main) side: during a flip the flip's new face, otherwise the camera with the
    /// larger `alpha × scale`, the front one on a tie. The recorder writes by it, and the side track logs it.
    public var leftCamera: DualCameraPosition {
        if let flip = self.stickerFlip {
            return flip.newFace
        }
        let front = self.front.alpha * self.front.scale
        let back = self.back.alpha * self.back.scale
        return front >= back ? .front : .back
    }

    /// How far a camera's picture reaches from its item's centre, in the item's radius: what the compositor fills of
    /// the item's canvas. A flip's faces are drawn over the whole shape; any other item wears the outline its scale
    /// gives it (`itemShape(scale:shape:)`).
    public func pictureReach(of camera: DualCameraPosition) -> CGSize {
        if let flip = self.stickerFlip, flip.oldFace == camera || flip.newFace == camera {
            return self.shape.extent
        }
        return DualRoundVideoLayout.itemShape(scale: self[camera].scale, shape: self.shape).extent
    }

    /// Whether the layout draws `camera`'s picture: a flip's two faces, otherwise an item past the silhouette's
    /// thresholds. The recorder writes a camera's picture into the file only then (`renderSides`): a camera the person
    /// did not put on screen is never recorded, and its side is white.
    public func drawsPicture(of camera: DualCameraPosition) -> Bool {
        if let flip = self.stickerFlip {
            return flip.oldFace == camera || flip.newFace == camera
        }
        return self[camera].alpha > 0.005 && self[camera].scale > 0.005
    }

    /// Where each camera's picture comes from when the frame shown has `frameLeft` on its main side. The side comes
    /// from the frame, never from the layout: the layout may already have traded sides on a moment the frame shown
    /// has not reached. During a flip the outgoing face shows the frame held from before the flip (`heldFrameLeft`: the
    /// camera on its main side; nil when none is held) when its main side holds that face — not when it is from before
    /// an earlier flip (one steered, or right after another), whose main side is the other camera.
    ///
    /// `frameHasSecondary` is false for a frame recorded while the other camera was off screen, whose secondary side is
    /// white: a camera drawn from it now (the second camera coming, a flip's new face, both drawn at a time the frame
    /// shown has not reached) takes the main side's picture until a frame holds its own, as the compositor draws a
    /// camera that has no picture yet with the other's.
    public func pictureSources(frameLeft: DualCameraPosition, heldFrameLeft: DualCameraPosition?, frameHasSecondary: Bool) -> [DualCameraPosition: DualRoundVideoPictureSource] {
        let side = { (camera: DualCameraPosition) -> DualRoundVideoFrameSide in
            return camera == frameLeft || !frameHasSecondary ? .main : .secondary
        }
        guard let flip = self.stickerFlip else {
            return [
                frameLeft: DualRoundVideoPictureSource(frame: .current, side: .main),
                frameLeft.other: DualRoundVideoPictureSource(frame: .current, side: side(frameLeft.other))
            ]
        }
        return [
            flip.newFace: DualRoundVideoPictureSource(frame: .current, side: side(flip.newFace)),
            flip.oldFace: heldFrameLeft == flip.oldFace ? DualRoundVideoPictureSource(frame: .held, side: .main) : DualRoundVideoPictureSource(frame: .current, side: side(flip.oldFace))
        ]
    }
}

/// The frame the outgoing face of a flip is drawn from: the last frame shown before the flip's start. The file holds
/// only the new face on its main side from the flip's first frame on, so the old face keeps the picture it had.
public struct DualRoundVideoHeldFrame<Frame> {
    /// A jump of the clock or of the frame's time by more than this forwards (or any backwards) is a seek or a loop:
    /// what was held is stale.
    private static var maximumStep: Double {
        return 0.5
    }

    private var held: Frame?
    private var heldTime: Double?
    private var lastClock: Double?
    private var lastFrameTime: Double?

    public init() {
    }

    /// Called on every render with the player's clock, the time drawn (the layout's: the clock's, or a late frame's
    /// own, `DualRoundVideoShownFrame`) and the frame shown; returns the frame to hold, if a flip runs. A seek or a loop
    /// is read from the clock and from the frame's time, never from the time drawn: a late frame's time steps back from
    /// the refresh before without one. Both, because each moves on its own: the clock jumps at once, while the frame
    /// from before the seek is still shown (and held again) until the seek's first frame, whose time jumps then.
    public mutating func update(clock: Double, time: Double, frameTime: Double?, frame: Frame?, flips: [ClosedRange<Double>]) -> Frame? {
        if let lastClock = self.lastClock, Self.isJump(from: lastClock, to: clock) {
            self.held = nil
            self.heldTime = nil
        }
        self.lastClock = clock
        if let frameTime {
            if let lastFrameTime = self.lastFrameTime, Self.isJump(from: lastFrameTime, to: frameTime) {
                self.held = nil
                self.heldTime = nil
            }
            self.lastFrameTime = frameTime
        }

        // The flip running now or the next one.
        var next: ClosedRange<Double>?
        for flip in flips where flip.upperBound >= time {
            if let current = next, current.lowerBound <= flip.lowerBound {
                continue
            }
            next = flip
        }
        guard let next else {
            self.held = nil
            self.heldTime = nil
            return nil
        }
        if let frame, let frameTime, frameTime < next.lowerBound, frameTime >= (self.heldTime ?? -Double.infinity) {
            self.held = frame
            self.heldTime = frameTime
        }
        return next.contains(time) ? self.held : nil
    }

    private static func isJump(from previous: Double, to value: Double) -> Bool {
        return value < previous || value - previous > Self.maximumStep
    }
}

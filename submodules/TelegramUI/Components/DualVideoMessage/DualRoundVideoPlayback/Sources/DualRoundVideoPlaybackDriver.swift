import Foundation
import UIKit
import CoreVideo
import DualRoundVideoModel

/// Time → layout, frame, sides and held frame → the view. Shared by the chat and the recording screen.
///
/// The pictures are the latest frame at or before the time drawn — or, when the output has none (a seek, a scrub or
/// the loop's wrap flushed it), the last one shown, until the next is decoded (`DualRoundVideoShownFrame`: the preview
/// never comes back once a frame was drawn). Each camera is on the side the side track gives that frame (at the frame's
/// own time, so a stalled frame keeps its sides while the layout moves on). The layout is the replay's at the time
/// drawn, or at the frame's own time when the frame is another time's. A flip's outgoing face keeps the last frame
/// from before the flip when that frame's side track has the face on its main side. A frame recorded while the other
/// camera was off screen has a white secondary side: a camera drawn from it takes the main side's picture instead.
///
/// A refresh that would give the view what it was last given draws nothing: the display link runs at the screen's rate
/// (120 Hz on ProMotion) and the file at 30 fps, and at rest the layout does not move, so most refreshes change nothing.
public final class DualRoundVideoPlaybackDriver {
    /// What the view was last given (frames by identity: the same time a loop later is another buffer).
    private struct Drawn: Equatable {
        let layout: DualRoundVideoLayout
        let frame: CVPixelBuffer
        let frameLeft: DualCameraPosition
        let heldFrame: CVPixelBuffer?
        let heldFrameLeft: DualCameraPosition?
        let frameHasSecondary: Bool
        let size: CGSize

        static func ==(lhs: Drawn, rhs: Drawn) -> Bool {
            return lhs.frame === rhs.frame && lhs.heldFrame === rhs.heldFrame && lhs.frameLeft == rhs.frameLeft && lhs.heldFrameLeft == rhs.heldFrameLeft && lhs.frameHasSecondary == rhs.frameHasSecondary && lhs.size == rhs.size && lhs.layout == rhs.layout
        }
    }

    /// How far before a frame's time its secondary side is also asked about (`frameHasSecondary`): more than half a tick
    /// of any timescale a video track has.
    static let roundingMargin: Double = 0.005

    private let metadata: DualRoundVideoMetadata
    private let replay: DualRoundVideoLayoutReplay
    /// The layouts at the frames' own times, of a replay of its own: asked a moment behind the time drawn, the one that
    /// draws would be wound back at every refresh.
    private let frameReplay: DualRoundVideoLayoutReplay
    /// The last frame asked about by `frameHasSecondary`, and the answer.
    private var frameSecondary: (time: Double, left: DualCameraPosition, holds: Bool)?
    private let view: DualRoundVideoPlaybackView
    private var heldFrame = DualRoundVideoHeldFrame<DualRoundVideoPlaybackFrame>()
    private var shownFrame = DualRoundVideoShownFrame<DualRoundVideoPlaybackFrame>()
    /// Nil while the view shows the preview (which every refresh updates).
    private var drawn: Drawn?

    /// The file's side track; nil until read: the view shows the preview.
    public var sides: DualRoundVideoSideTimeline?

    /// The time whose layout the view was last given: the time drawn, or the frame's own when the frame shown is another
    /// time's (`DualRoundVideoShownFrame`: a seek's or a scrub's until its frame is decoded). Nil until the first render.
    /// The overlay over a message draws its outline at this time. Not the given layout's time when `render` is given one
    /// (the recording screen, which does not read this).
    public private(set) var layoutTime: Double?

    public init(metadata: DualRoundVideoMetadata, view: DualRoundVideoPlaybackView) {
        self.metadata = metadata
        self.replay = metadata.makeReplay()
        self.frameReplay = metadata.makeReplay()
        self.view = view
    }

    /// How many times the flips' outlines were read from a replay (tests).
    private(set) var flipOutlineReads = 0
    /// Each flip's outline and direction, read once: they depend on the message alone.
    private var flipOutlines: [(shape: DualRoundVideoShapeProfile, direction: CGPoint)]?

    /// Computes the message's flips at the view's size off the main thread, before they play (the view's
    /// `prepareFlips`): each flip's outline and direction are the replay's in its middle. Again after a size change.
    public func prepareFlips(completion: (() -> Void)? = nil) {
        let flips: [(shape: DualRoundVideoShapeProfile, direction: CGPoint)]
        if let flipOutlines = self.flipOutlines {
            flips = flipOutlines
        } else {
            // From a replay of their own: the one that draws the message would be wound back to the flips.
            self.flipOutlineReads += 1
            let replay = self.metadata.makeReplay()
            flips = self.metadata.flips.compactMap { range -> (shape: DualRoundVideoShapeProfile, direction: CGPoint)? in
                let layout = replay.layout(at: (range.lowerBound + range.upperBound) / 2.0)
                guard let flip = layout.stickerFlip else {
                    return nil
                }
                return (layout.shape, flip.direction)
            }
            self.flipOutlines = flips
        }
        self.view.prepareFlips(flips, completion: completion)
    }

    /// Draws the message at `time` (the player's clock): `layout` overrides the replay's (the recording screen's own).
    public func render(at time: Double, source: DualRoundVideoFrameSource, layout: DualRoundVideoLayout? = nil) {
        let fresh = source.frame(atOrBefore: time).map { (frame: $0, time: $0.time) }
        guard let shown = self.shownFrame.resolve(clock: time, fresh: fresh) else {
            _ = self.heldFrame.update(clock: time, time: time, frameTime: nil, frame: nil, flips: self.metadata.flips)
            self.layoutTime = time
            self.drawn = nil
            self.view.update(layout: layout ?? self.replay.layout(at: time), frame: nil, frameLeft: nil, heldFrame: nil, heldFrameLeft: nil)
            return
        }
        let layout = layout ?? self.replay.layout(at: shown.layoutTime)
        self.layoutTime = shown.layoutTime
        let held = self.heldFrame.update(clock: time, time: shown.layoutTime, frameTime: shown.time, frame: shown.frame, flips: self.metadata.flips)
        guard let sides = self.sides, let frameLeft = sides.left(at: shown.time) else {
            self.drawn = nil
            self.view.update(layout: layout, frame: nil, frameLeft: nil, heldFrame: nil, heldFrameLeft: nil)
            return
        }
        let heldFrameLeft = held.flatMap { sides.left(at: $0.time) }
        let frameHasSecondary = self.frameHasSecondary(at: shown.time, left: frameLeft)
        let drawn = Drawn(layout: layout, frame: shown.frame.pixelBuffer, frameLeft: frameLeft, heldFrame: held?.pixelBuffer, heldFrameLeft: heldFrameLeft, frameHasSecondary: frameHasSecondary, size: self.view.bounds.size)
        if drawn == self.drawn {
            return
        }
        self.drawn = drawn
        self.view.update(layout: layout, frame: shown.frame, frameLeft: frameLeft, heldFrame: held, heldFrameLeft: heldFrameLeft, frameHasSecondary: frameHasSecondary)
    }

    /// Whether the frame at `time`, with `left` on its main side, holds the other camera on its secondary side: the
    /// recorder writes it there only while the layout draws it (`DualRoundVideoCompositor.renderSides`). Asked also a
    /// moment before the frame's time (`roundingMargin`): a received message's times are its file's ticks, rounded, so
    /// an input that came just after a frame may be read as coming on it. The side is then taken as white, which costs a
    /// frame of the main side's picture, never as holding a picture the recorder did not write.
    private func frameHasSecondary(at time: Double, left: DualCameraPosition) -> Bool {
        if let cached = self.frameSecondary, cached.time == time, cached.left == left {
            return cached.holds
        }
        let holds = self.frameReplay.layout(at: time - Self.roundingMargin).drawsPicture(of: left.other) && self.frameReplay.layout(at: time).drawsPicture(of: left.other)
        self.frameSecondary = (time, left, holds)
        return holds
    }
}

import Foundation

/// The frame playback draws, and the time whose layout goes with it.
///
/// - The output may have no frame for the time drawn: a seek, a scrub or the loop's wrap flushes the frames decoded.
///   The last frame shown stays until the next one is decoded; once a frame was drawn, the preview (the message drawn
///   at its start) never comes back between two frames.
/// - A frame of another time than the clock (a seek's start, a stall, the last frame held over the wrap) is drawn with
///   its own time's layout, so an old picture is never cut to the new time's shapes; within `staleInterval` (the frame
///   or two a playing output's newest frame trails by) the layout is the clock's.
public struct DualRoundVideoShownFrame<Frame> {
    public static var staleInterval: Double {
        return 0.1
    }

    private var last: (frame: Frame, time: Double)?

    public init() {
    }

    /// The frame to draw at `clock`, `fresh` being the output's for it (nil: it has none); nil until a first frame.
    public mutating func resolve(clock: Double, fresh: (frame: Frame, time: Double)?) -> (frame: Frame, time: Double, layoutTime: Double)? {
        if let fresh {
            self.last = fresh
        }
        guard let last = self.last else {
            return nil
        }
        let layoutTime = abs(last.time - clock) > Self.staleInterval ? last.time : clock
        return (last.frame, last.time, layoutTime)
    }

    /// Forgets the last frame: the preview shows until the next one.
    public mutating func reset() {
        self.last = nil
    }
}

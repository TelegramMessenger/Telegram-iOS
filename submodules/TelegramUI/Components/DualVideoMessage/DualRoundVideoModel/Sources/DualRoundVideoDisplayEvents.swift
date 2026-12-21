import Foundation

/// A square in the video frame, in tenths of a pixel: the square a track's circle fills (the round shape is inscribed
/// in it). The server's `rect` (layer 239).
public struct DualRoundVideoDisplayRect: Equatable {
    public var x: Int32
    public var y: Int32
    public var w: Int32
    public var h: Int32

    public init(x: Int32, y: Int32, w: Int32, h: Int32) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }
}

/// One event of a dual round video message's layout as the server keeps it (`videoMessageTrackEvent`, layer 239), with
/// no TelegramCore here. What each means, permanently (other apps follow it):
/// `docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`, "What the events mean".
public struct DualRoundVideoDisplayEvent: Equatable {
    public enum Data: Equatable {
        /// Where each camera's picture is in the frame from this frame on. `primary`: the camera in the big circle at
        /// the start; `secondary`: the other one, nil for a message that never shows it.
        case trackMap(primary: DualRoundVideoDisplayRect, secondary: DualRoundVideoDisplayRect?)
        /// `swapped`: the secondary camera is in the big circle; `pip`: the small circle is shown.
        case layout(swapped: Bool, pip: Bool)
        case shape(DualRoundVideoShape)
        /// The small circle's shown centre, in tenths of a pixel, in the space of the first TrackMap's primary rect.
        case pipMove(x: Int32, y: Int32)
        /// The corner the small circle rests in; neither is top right.
        case pipCorner(left: Bool, bottom: Bool)
    }

    /// Ticks of the file's video track timescale; 0 is the file's first frame.
    public var pts: Int64
    public var isInstant: Bool
    public var data: Data

    public init(pts: Int64, isInstant: Bool, data: Data) {
        self.pts = pts
        self.isInstant = isInstant
        self.data = data
    }
}

/// A message's events with what a reader needs besides them: the frame they are measured in (the attribute's `w`, `h`)
/// and the file's length.
public struct DualRoundVideoDisplayEvents: Equatable {
    public var events: [DualRoundVideoDisplayEvent]
    public var frameWidth: Int
    public var frameHeight: Int
    /// Seconds.
    public var duration: Double

    public init(events: [DualRoundVideoDisplayEvent], frameWidth: Int, frameHeight: Int, duration: Double) {
        self.events = events
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.duration = duration
    }
}

public extension DualRoundVideoCorner {
    /// The corner as a PipCorner event says it.
    var displayCorner: (left: Bool, bottom: Bool) {
        switch self {
        case .topRight:
            return (false, false)
        case .topLeft:
            return (true, false)
        case .bottomLeft:
            return (true, true)
        case .bottomRight:
            return (false, true)
        }
    }

    init(displayLeft left: Bool, bottom: Bool) {
        switch (left, bottom) {
        case (false, false):
            self = .topRight
        case (true, false):
            self = .topLeft
        case (true, true):
            self = .bottomLeft
        case (false, true):
            self = .bottomRight
        }
    }
}

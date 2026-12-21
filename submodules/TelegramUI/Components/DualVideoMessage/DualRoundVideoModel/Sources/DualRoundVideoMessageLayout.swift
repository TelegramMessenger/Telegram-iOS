import Foundation
import CoreGraphics

/// What a dual round video message plays its layout from: an older message's derived-data entry, kept on the device
/// that sent it before the server's display metadata (layer 239), or that metadata's events, whose times wait for the
/// file's video track's timescale. What needs no time (whether it is dual, the room for its shapes, the layout and the
/// outline it starts in, its frame) comes from either at once: the chat needs it before the file is here.
public enum DualRoundVideoMessageLayout: Equatable {
    /// An older message's entry; its signs are never drawn (the lookup removes them).
    case recorded(DualRoundVideoMetadata)
    /// Events that pass their check.
    case events(DualRoundVideoDisplayEvents)
    /// Events that fail their check, played plain as a round video of their first TrackMap's primary rect (the
    /// design's "Check"): one camera in a circle, never the whole side-by-side frame. Only for a rect that is a part of
    /// the frame (`failing(_:)`); otherwise the message is a plain round video.
    case failed(DualRoundVideoDisplayEvents)

    /// Events that fail their check as the message plays them: `.failed` when their first TrackMap's primary rect is a
    /// part of the frame, else nil (the whole frame plays, as any round video).
    public static func failing(_ events: DualRoundVideoDisplayEvents) -> DualRoundVideoMessageLayout? {
        guard let rect = events.plainRect, rect != CGRect(x: 0.0, y: 0.0, width: CGFloat(events.frameWidth), height: CGFloat(events.frameHeight)) else {
            return nil
        }
        return .failed(events)
    }

    /// Whether the message plays plain whatever the playback switch says (`.failed`).
    public var playsPlain: Bool {
        if case .failed = self {
            return true
        }
        return false
    }

    /// How far the message's shapes reach past its circle's square above and below it, as fractions of its diameter.
    public var overhang: (top: CGFloat, bottom: CGFloat) {
        switch self {
        case let .recorded(metadata):
            return metadata.overhang
        case let .events(events):
            return events.overhang
        case .failed:
            return (0.0, 0.0)
        }
    }

    /// The state the message opens in, with nothing replayed (what the playback killswitch cuts its preview to): an
    /// entry's recorded initial state, the events' Layout at 0; failed events' primary camera (named `.back`) alone.
    public var initialState: DualRoundVideoState {
        switch self {
        case let .recorded(metadata):
            return metadata.initialState
        case let .events(events):
            return DualRoundVideoDisplayDecoding.decode(Array(events.events.prefix(while: { $0.pts == 0 })), space: nil, timescale: 1.0).initialState
        case .failed:
            return DualRoundVideoState(mainCamera: .back, isDualEnabled: false)
        }
    }

    /// The layout at the file's start.
    public var startLayout: DualRoundVideoLayout {
        switch self {
        case let .recorded(metadata):
            return metadata.makeReplay().layout(at: 0.0)
        case let .events(events):
            return events.startLayout
        case .failed:
            return DualRoundVideoLayout.target(for: self.initialState)
        }
    }

    /// The outline the message starts in, in `canvas`, the whole picture around the circle's square (y down): what a
    /// picture of the message at its start (its thumbnail) is cut to.
    public func startOutline(inCanvas canvas: CGRect) -> CGPath {
        return self.startLayout.silhouette(in: DualRoundVideoLayout.square(in: canvas))
    }

    /// The part of the file's frame (a unit rect, y down) whose camera is in the big circle at the start, with the
    /// canvas around its circle: what a picture of the whole frame is cut to, to stand for the message drawn at its start
    /// over its canvas. The server makes a dual message's thumbnails from its file's first frame, both sides on white,
    /// not from the drawn start the sender uploads. Failed events: the canvas around their first TrackMap's primary rect
    /// (the camera they play), as far as the frame goes.
    public var startPictureContentsRect: CGRect {
        switch self {
        case let .recorded(metadata):
            // Without the file's side track, the camera on its main side is the one the recorder put there.
            let layout = self.startLayout
            return metadata.frame.contentsRect(of: Self.largeSide(of: layout, frameLeft: layout.leftCamera))
        case let .events(events):
            let layout = self.startLayout
            return self.frame.contentsRect(of: Self.largeSide(of: layout, frameLeft: events.startLeft ?? layout.leftCamera))
        case let .failed(events):
            let frame = CGRect(x: 0.0, y: 0.0, width: CGFloat(events.frameWidth), height: CGFloat(events.frameHeight))
            guard let rect = events.plainRect else {
                return CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
            }
            return Self.unitRect(DualRoundVideoLayout.canvas(around: rect).intersection(frame), in: frame)
        }
    }

    /// The small circle over the big one at the start: the part of the file's frame with its camera and the canvas around
    /// it, and where that part goes in the message's canvas (unit rects, y down). Nil with one camera, and for a message
    /// that plays plain. `startSmallOutline(inCanvas:)` is the circle.
    public var startSmallPicture: (contentsRect: CGRect, canvasRect: CGRect)? {
        let layout = self.startLayout
        let frame: DualRoundVideoFrameGeometry
        let frameLeft: DualCameraPosition
        switch self {
        case let .recorded(metadata):
            frame = metadata.frame
            frameLeft = layout.leftCamera
        case let .events(events):
            frame = self.frame
            frameLeft = events.startLeft ?? layout.leftCamera
        case .failed:
            return nil
        }
        let square = DualRoundVideoLayout.square(in: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
        let camera = layout.orderedCameras[1]
        guard layout.pictureInPicture(in: square) != nil, let source = layout.pictureSources(frameLeft: frameLeft, heldFrameLeft: nil, frameHasSecondary: true)[camera] else {
            return nil
        }
        let item = layout[camera]
        let side = item.scale * square.width
        let circle = CGRect(x: square.minX + item.center.x * square.width - side / 2.0, y: square.minY + item.center.y * square.height - side / 2.0, width: side, height: side)
        return (frame.contentsRect(of: source.side), DualRoundVideoLayout.canvas(around: circle))
    }

    /// The small circle at the start (`startSmallPicture`), in `canvas` as `startOutline(inCanvas:)`'s.
    public func startSmallOutline(inCanvas canvas: CGRect) -> CGPath? {
        return self.startLayout.pictureInPicture(in: DualRoundVideoLayout.square(in: canvas))?.path
    }

    /// What the message shows when it plays plain (the playback killswitch, failed events), a unit rect of the file's
    /// frame, y down: an entry's main side; events' first TrackMap's primary rect, the whole frame when they have none.
    public var plainContentsRect: CGRect {
        switch self {
        case let .recorded(metadata):
            return metadata.frame.contentsRect(of: .main)
        case let .events(events), let .failed(events):
            guard let rect = events.plainRect else {
                return CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
            }
            return Self.unitRect(rect, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(events.frameWidth), height: CGFloat(events.frameHeight)))
        }
    }

    /// The side of the frame holding the camera in `layout`'s big circle (its `leftCamera`, the larger of the two), with
    /// `frameLeft` on the frame's main side.
    private static func largeSide(of layout: DualRoundVideoLayout, frameLeft: DualCameraPosition) -> DualRoundVideoFrameSide {
        return layout.pictureSources(frameLeft: frameLeft, heldFrameLeft: nil, frameHasSecondary: true)[layout.leftCamera]?.side ?? .main
    }

    private static func unitRect(_ rect: CGRect, in frame: CGRect) -> CGRect {
        guard !rect.isNull, frame.width > 0.0, frame.height > 0.0 else {
            return CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        }
        return CGRect(x: rect.minX / frame.width, y: rect.minY / frame.height, width: rect.width / frame.width, height: rect.height / frame.height)
    }

    /// Where each camera's side sits in the file's frame. Events that fail their check give the whole frame for both
    /// (they play plain, cut to their primary rect by the player).
    public var frame: DualRoundVideoFrameGeometry {
        switch self {
        case let .recorded(metadata):
            return metadata.frame
        case let .events(events), let .failed(events):
            if case let .valid(frame) = events.check() {
                return frame
            }
            let whole = CGRect(x: 0.0, y: 0.0, width: CGFloat(events.frameWidth), height: CGFloat(events.frameHeight))
            return DualRoundVideoFrameGeometry(width: events.frameWidth, height: events.frameHeight, main: whole, secondary: whole)
        }
    }

    /// The timed layout: an entry's own; the events' once `timescale` (the file's video track's) is known, else nil;
    /// never for failed events.
    public func metadata(timescale: Int32?) -> DualRoundVideoMetadata? {
        switch self {
        case let .recorded(metadata):
            return metadata
        case let .events(events):
            guard let timescale else {
                return nil
            }
            return events.metadata(timescale: timescale)
        case .failed:
            return nil
        }
    }
}

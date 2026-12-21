import Foundation
import CoreGraphics

/// A received message's display metadata (layer 239) back into the playback model: the design's "Receiving"
/// (`docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`). The events are untrusted, so
/// nothing is read from them before `check()` passes; a message that fails it plays plain (`plainRect`).
///
/// Tracks get camera names, which playback only uses as names: the primary track (the camera in the big circle at the
/// start) is `.back`, the secondary one `.front`.
public extension DualRoundVideoDisplayEvents {
    enum Check: Equatable {
        /// Where each side is in the frame: the larger of the first two-track TrackMap's rects the main side, the
        /// smaller the secondary one, each grown by the room for shapes around its circle (a tenth of its side each
        /// way). A message with one track has one side, which is both.
        case valid(DualRoundVideoFrameGeometry)
        case invalid(String)
    }

    /// The server's rules and what playback needs: at least one event and at most 1024; a TrackMap at pts 0 first; pts
    /// never negative nor going back; every TrackMap's rects with a size and, grown, inside the frame (within a pixel)
    /// and on one of its two sides; every PipMove inside the first TrackMap's primary rect, with a tenth of its side to
    /// spare. A file with no room around its rects (the server's own 640 px example) fails the growing.
    func check() -> Check {
        switch self.read() {
        case let .success(reading):
            return .valid(reading.frame)
        case let .failure(problem):
            return .invalid(problem.description)
        }
    }

    /// The timed layout (inputs, flips, frame, duration) once the file's video track's `timescale` is known; nil when
    /// the check fails, or when an event falls past the message (`isWithinLength`). No signs: the events carry none.
    func metadata(timescale: Int32) -> DualRoundVideoMetadata? {
        guard timescale > 0, self.isWithinLength(timescale: timescale), case let .success(reading) = self.read() else {
            return nil
        }
        let decoded = DualRoundVideoDisplayDecoding.decode(self.events, space: reading.space, timescale: Double(timescale))
        let end = self.duration > 0.0 ? self.duration : Double.greatestFiniteMagnitude
        let hadDual = self.events.contains(where: { event in
            if case .layout(_, true) = event.data {
                return true
            }
            return false
        })
        return DualRoundVideoMetadata(hadDual: hadDual, frame: reading.frame, duration: self.duration, initialState: decoded.initialState, inputs: decoded.inputs, reactions: [], flips: DualRoundVideoDisplayDecoding.flips(initialState: decoded.initialState, inputs: decoded.inputs, end: end))
    }

    /// Which camera is on the main side from each TrackMap on (what the side track says for a file of ours, which a
    /// message read from its events does not read); nil when the check fails or an event falls past the message.
    func sides(timescale: Int32) -> DualRoundVideoSideTimeline? {
        guard timescale > 0, self.isWithinLength(timescale: timescale), case let .success(reading) = self.read() else {
            return nil
        }
        var samples: [DualRoundVideoSideTimeline.Sample] = []
        for (pts, left) in reading.lefts where samples.last?.left != left {
            samples.append(DualRoundVideoSideTimeline.Sample(time: Double(pts) / Double(timescale), left: left))
        }
        return DualRoundVideoSideTimeline(samples: samples)
    }

    /// Whether the last event (times never go back once the check passes) is at most a second past the message's
    /// length at `timescale`, and the length taken at most `DualRoundVideoDisplayDecoding.maxLength`: received times and
    /// the attribute's length are both the sender's word, and a drag is followed `dragRate` times a second.
    private func isWithinLength(timescale: Int32) -> Bool {
        guard let last = self.events.map(\.pts).max() else {
            return true
        }
        let maxLength = DualRoundVideoDisplayDecoding.maxLength
        let length = self.duration > 0.0 ? min(self.duration, maxLength) : maxLength
        return Double(last) / Double(timescale) <= length + 1.0
    }

    /// What a message that plays plain shows: the first TrackMap's primary rect in pixels, the camera in the big circle
    /// at the start (the part inside the frame); nil when there is none, and the whole frame plays.
    var plainRect: CGRect? {
        guard self.frameWidth > 0, self.frameHeight > 0 else {
            return nil
        }
        for event in self.events {
            guard case let .trackMap(primary, _) = event.data else {
                continue
            }
            let frame = CGRect(x: 0.0, y: 0.0, width: CGFloat(self.frameWidth), height: CGFloat(self.frameHeight))
            let rect = DualRoundVideoDisplayDecoding.pixels(primary).intersection(frame)
            guard !rect.isNull, rect.width > 0.0, rect.height > 0.0 else {
                return nil
            }
            return rect
        }
        return nil
    }

    /// The camera on the frame's main side at the start (its first TrackMap's), nil when the events cannot be read.
    var startLeft: DualCameraPosition? {
        guard case let .success(reading) = self.read() else {
            return nil
        }
        return reading.lefts.first?.left
    }

    /// The layout the message starts in, from its events at pts 0 alone: what needs no time (and no timescale).
    var startLayout: DualRoundVideoLayout {
        let space: DualRoundVideoDisplayRect?
        if case let .success(reading) = self.read() {
            space = reading.space
        } else {
            space = nil
        }
        let decoded = DualRoundVideoDisplayDecoding.decode(Array(self.events.prefix(while: { $0.pts == 0 })), space: space, timescale: 1.0)
        return DualRoundVideoLayoutReplay(initialState: decoded.initialState, inputs: decoded.inputs).layout(at: 0.0)
    }

    /// How far the message's shapes reach past its circle's square above and below it, at rest: every shape it is
    /// ever drawn in (see `DualRoundVideoMetadata.overhang`).
    var overhang: (top: CGFloat, bottom: CGFloat) {
        var shapes: [DualRoundVideoShape] = [.circle]
        for event in self.events {
            if case let .shape(shape) = event.data {
                shapes.append(shape)
            }
        }
        return DualRoundVideoMetadata.overhang(of: shapes)
    }

    private struct Problem: Error, CustomStringConvertible {
        var description: String
    }

    /// What the check found: the frame, the PipMoves' space (the first TrackMap's primary rect) and the camera on the
    /// main side at each TrackMap.
    private struct Reading {
        var frame: DualRoundVideoFrameGeometry
        var space: DualRoundVideoDisplayRect
        var lefts: [(pts: Int64, left: DualCameraPosition)]
    }

    private func read() -> Result<Reading, Problem> {
        guard self.frameWidth > 0, self.frameHeight > 0 else {
            return .failure(Problem(description: "a frame of \(self.frameWidth)×\(self.frameHeight)"))
        }
        guard let first = self.events.first else {
            return .failure(Problem(description: "no events"))
        }
        guard self.events.count <= DualRoundVideoDisplayEncoding.maxEvents else {
            return .failure(Problem(description: "\(self.events.count) events"))
        }
        guard first.pts == 0, case let .trackMap(space, _) = first.data else {
            return .failure(Problem(description: "the first event is not a TrackMap at 0"))
        }
        let bounds = CGRect(x: 0.0, y: 0.0, width: CGFloat(self.frameWidth), height: CGFloat(self.frameHeight))
        /// The side a rect's circle fills: the rect grown by the room for shapes, in whole pixels, inside the frame
        /// (a pixel past its edge is a rounding, and taken back).
        func side(_ rect: DualRoundVideoDisplayRect) -> CGRect? {
            guard rect.w > 0, rect.h > 0 else {
                return nil
            }
            let canvas = DualRoundVideoLayout.canvas(around: DualRoundVideoDisplayDecoding.pixels(rect))
            let minX = canvas.minX.rounded()
            let minY = canvas.minY.rounded()
            let maxX = canvas.maxX.rounded()
            let maxY = canvas.maxY.rounded()
            guard minX >= -1.0, minY >= -1.0, maxX <= bounds.maxX + 1.0, maxY <= bounds.maxY + 1.0 else {
                return nil
            }
            let result = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(bounds)
            guard !result.isNull, result.width > 0.0, result.height > 0.0 else {
                return nil
            }
            return result
        }
        func matches(_ a: CGRect, _ b: CGRect) -> Bool {
            return abs(a.minX - b.minX) <= 1.0 && abs(a.minY - b.minY) <= 1.0 && abs(a.maxX - b.maxX) <= 1.0 && abs(a.maxY - b.maxY) <= 1.0
        }

        // The frame, from the first TrackMap with both tracks (or the first one's only track).
        var main: CGRect?
        var secondary: CGRect?
        for event in self.events {
            guard case let .trackMap(primaryRect, secondaryRect?) = event.data else {
                continue
            }
            guard let a = side(primaryRect), let b = side(secondaryRect) else {
                return .failure(Problem(description: "a TrackMap at pts \(event.pts) leaves the \(self.frameWidth)×\(self.frameHeight) frame (with the room around its circles)"))
            }
            if b.width * b.height > a.width * a.height {
                main = b
                secondary = a
            } else {
                main = a
                secondary = b
            }
            break
        }
        if main == nil {
            guard let only = side(space) else {
                return .failure(Problem(description: "the first TrackMap leaves the \(self.frameWidth)×\(self.frameHeight) frame (with the room around its circle)"))
            }
            main = only
            secondary = only
        }
        guard let main, let secondary else {
            return .failure(Problem(description: "no frame"))
        }
        let frame = DualRoundVideoFrameGeometry(width: self.frameWidth, height: self.frameHeight, main: main, secondary: secondary)
        guard frame.isSane else {
            return .failure(Problem(description: "the sides \(main) and \(secondary) do not fit the frame"))
        }

        let slackX = Int64(space.w) / 10
        let slackY = Int64(space.h) / 10
        var lefts: [(pts: Int64, left: DualCameraPosition)] = []
        var previous: Int64 = 0
        for (index, event) in self.events.enumerated() {
            if event.pts < 0 {
                return .failure(Problem(description: "event \(index) at pts \(event.pts)"))
            }
            if event.pts < previous {
                return .failure(Problem(description: "event \(index) goes back to pts \(event.pts) from \(previous)"))
            }
            previous = event.pts
            switch event.data {
            case let .trackMap(primaryRect, secondaryRect):
                guard let primarySide = side(primaryRect) else {
                    return .failure(Problem(description: "TrackMap \(index) leaves the frame"))
                }
                // The primary camera is on the main side, or (traded) on the secondary one.
                let left: DualCameraPosition
                if matches(primarySide, main) {
                    left = .back
                } else if matches(primarySide, secondary) {
                    left = .front
                } else {
                    return .failure(Problem(description: "TrackMap \(index) puts a track off the frame's two sides"))
                }
                if let secondaryRect {
                    guard let secondarySide = side(secondaryRect), matches(secondarySide, left == .back ? secondary : main) else {
                        return .failure(Problem(description: "TrackMap \(index) puts its secondary track off the side left for it"))
                    }
                }
                lefts.append((event.pts, left))
            case let .pipMove(x, y):
                let minX = Int64(space.x) - slackX
                let maxX = Int64(space.x) + Int64(space.w) + slackX
                let minY = Int64(space.y) - slackY
                let maxY = Int64(space.y) + Int64(space.h) + slackY
                if Int64(x) < minX || Int64(x) > maxX || Int64(y) < minY || Int64(y) > maxY {
                    return .failure(Problem(description: "PipMove \(index) leaves the first primary rect"))
                }
            case .layout, .shape, .pipCorner:
                break
            }
        }
        return .success(Reading(frame: frame, space: space, lefts: lefts))
    }
}

/// Events back to the inputs of the layout animator, which plays them as it played the recording's: the design's
/// "Events back to inputs".
enum DualRoundVideoDisplayDecoding {
    typealias Event = DualRoundVideoDisplayEvent

    /// A drag's points are followed this many times a second, along the straight lines between them.
    static let dragRate: Double = 60.0

    /// The longest a message's events may run, in seconds, whatever length its attribute claims (that is the sender's
    /// word too): ten times a round video's minute.
    static let maxLength: Double = 600.0

    /// The most times one drag is followed: `maxLength` and the second an event may run over, at `dragRate`.
    static let maxDragSteps = Int((maxLength + 1.0) * dragRate)

    static func pixels(_ rect: DualRoundVideoDisplayRect) -> CGRect {
        return CGRect(x: CGFloat(rect.x) / 10.0, y: CGFloat(rect.y) / 10.0, width: CGFloat(rect.w) / 10.0, height: CGFloat(rect.h) / 10.0)
    }

    /// The state at 0 and the inputs after it (the first a reset to that state at 0). `space`: the PipMoves' (the
    /// first TrackMap's primary rect); without it they are left out.
    static func decode(_ events: [Event], space: DualRoundVideoDisplayRect?, timescale: Double) -> (initialState: DualRoundVideoState, inputs: [DualRoundVideoTimedInput]) {
        func state(swapped: Bool, pip: Bool) -> DualRoundVideoState {
            return DualRoundVideoState(mainCamera: swapped ? .front : .back, isDualEnabled: pip)
        }
        func time(_ pts: Int64) -> Double {
            return Double(pts) / timescale
        }

        // The state at 0: the instant events at pts 0 that open the list, each kind once (another of a kind there is
        // a change made at 0).
        var startLayout: (swapped: Bool, pip: Bool)?
        var startShape: DualRoundVideoShape?
        var startCorner: DualRoundVideoCorner?
        var index = 0
        scan: while index < events.count, events[index].pts == 0, events[index].isInstant {
            switch events[index].data {
            case .trackMap:
                break
            case let .layout(swapped, pip):
                if startLayout != nil {
                    break scan
                }
                startLayout = (swapped, pip)
            case let .shape(shape):
                if startShape != nil {
                    break scan
                }
                startShape = shape
            case let .pipCorner(left, bottom):
                if startCorner != nil {
                    break scan
                }
                startCorner = DualRoundVideoCorner(displayLeft: left, bottom: bottom)
            case .pipMove:
                break scan
            }
            index += 1
        }
        let initialState = state(swapped: startLayout?.swapped ?? false, pip: startLayout?.pip ?? false)
        var current = (state: initialState, shape: startShape ?? .circle, corner: startCorner ?? .topRight)

        // Inputs in the order their events come; sorted by time at the end (a drag's moves are made when it ends).
        var inputs: [(time: Double, order: Int, input: DualRoundVideoLayoutInput)] = []
        func append(_ time: Double, _ input: DualRoundVideoLayoutInput) {
            inputs.append((time, inputs.count, input))
        }
        append(0.0, .reset(initialState, shape: current.shape, corner: current.corner))

        // The open drag's points: the small circle's shown centre, in the circle's square.
        var run: [(time: Double, point: CGPoint)] = []
        func point(at t: Double) -> CGPoint {
            guard let first = run.first, let last = run.last else {
                return CGPoint()
            }
            if t <= first.time {
                return first.point
            }
            if t >= last.time {
                return last.point
            }
            for k in 1 ..< run.count where run[k].time >= t {
                let a = run[k - 1]
                let b = run[k]
                let f = b.time > a.time ? CGFloat((t - a.time) / (b.time - a.time)) : 1.0
                return CGPoint(x: a.point.x + (b.point.x - a.point.x) * f, y: a.point.y + (b.point.y - a.point.y) * f)
            }
            return last.point
        }
        /// The speed of the run's last line (square sides per second).
        func lastLine() -> CGPoint {
            guard run.count >= 2 else {
                return CGPoint()
            }
            let a = run[run.count - 2]
            let b = run[run.count - 1]
            guard b.time > a.time else {
                return CGPoint()
            }
            let dt = CGFloat(b.time - a.time)
            return CGPoint(x: (b.point.x - a.point.x) / dt, y: (b.point.y - a.point.y) / dt)
        }
        /// The run's moves: each reaches the line's point one step later (the animator moves to a touch in the time
        /// since the last one), so the circle is on the line at every step.
        func closeRun() {
            guard let first = run.first, let last = run.last else {
                return
            }
            defer {
                run = []
            }
            let duration = last.time - first.time
            guard duration > 0.0 else {
                append(first.time, .updatePipDrag(center: DualRoundVideoLayoutAnimator.dragTarget(shownPipCenter: first.point)))
                return
            }
            // At most `maxDragSteps`, whatever the times: decoding takes events from any caller.
            let steps = max(1, Int(min((duration * self.dragRate - 1e-6).rounded(.up), Double(self.maxDragSteps))))
            let step = duration / Double(steps)
            for k in 0 ..< steps {
                let target = point(at: first.time + Double(k + 1) * step)
                append(first.time + Double(k) * step, .updatePipDrag(center: DualRoundVideoLayoutAnimator.dragTarget(shownPipCenter: target)))
            }
        }

        var position = index
        while position < events.count {
            let pts = events[position].pts
            var end = position
            while end < events.count, events[end].pts == pts {
                end += 1
            }
            let t = time(pts)
            // An instant Layout, Shape and PipCorner at one time are one reset: everything at rest from here (a
            // continued take's join), not changes that animate.
            func firstInstant(_ matches: (Event.Data) -> Bool) -> Int? {
                return (position ..< end).first(where: { events[$0].isInstant && matches(events[$0].data) })
            }
            let trio = (
                firstInstant({ if case .layout = $0 { return true } else { return false } }),
                firstInstant({ if case .shape = $0 { return true } else { return false } }),
                firstInstant({ if case .pipCorner = $0 { return true } else { return false } })
            )
            var reset: Set<Int> = []
            if let a = trio.0, let b = trio.1, let c = trio.2 {
                reset = [a, b, c]
            }
            for i in position ..< end {
                let event = events[i]
                if reset.contains(i) {
                    guard i == reset.min() else {
                        continue
                    }
                    guard case let .layout(swapped, pip) = events[trio.0 ?? i].data, case let .shape(shape) = events[trio.1 ?? i].data, case let .pipCorner(left, bottom) = events[trio.2 ?? i].data else {
                        continue
                    }
                    closeRun()
                    current = (state(swapped: swapped, pip: pip), shape, DualRoundVideoCorner(displayLeft: left, bottom: bottom))
                    append(t, .reset(current.state, shape: current.shape, corner: current.corner))
                    continue
                }
                switch event.data {
                case .trackMap:
                    break
                case let .layout(swapped, pip):
                    let value = state(swapped: swapped, pip: pip)
                    if value != current.state {
                        // (A change of the state lets go of a drag still held, as when it was recorded.)
                        closeRun()
                        current.state = value
                        append(t, .setState(value, animated: !event.isInstant, flipDirection: nil))
                    }
                case let .shape(shape):
                    if shape != current.shape {
                        current.shape = shape
                        append(t, .setShape(shape, animated: !event.isInstant))
                    }
                case let .pipMove(x, y):
                    guard let space else {
                        break
                    }
                    let center = CGPoint(x: (CGFloat(x) - CGFloat(space.x)) / CGFloat(space.w), y: (CGFloat(y) - CGFloat(space.y)) / CGFloat(space.h))
                    if run.isEmpty {
                        append(t, .beginPipDrag)
                    }
                    // (Of points at one time the last counts.)
                    if let last = run.last, last.time == t {
                        run[run.count - 1] = (t, center)
                    } else {
                        run.append((t, center))
                    }
                case let .pipCorner(left, bottom):
                    let corner = DualRoundVideoCorner(displayLeft: left, bottom: bottom)
                    if !run.isEmpty {
                        let velocity = lastLine()
                        closeRun()
                        current.corner = corner
                        append(t, .settlePip(corner: corner, velocity: velocity, animated: true))
                    } else if corner != current.corner {
                        current.corner = corner
                        append(t, .settlePip(corner: corner, velocity: CGPoint(), animated: !event.isInstant))
                    }
                }
            }
            position = end
        }
        // A drag still held at the end.
        closeRun()

        let sorted = inputs.sorted(by: { ($0.time, $0.order) < ($1.time, $1.order) })
        return (initialState, sorted.map { DualRoundVideoTimedInput(time: $0.time, input: $0.input) })
    }

    /// The single-camera flips an animator plays for `inputs` (each from its start, as the recorder logs them),
    /// those starting before `end`, cut at it.
    static func flips(initialState: DualRoundVideoState, inputs: [DualRoundVideoTimedInput], end: Double) -> [ClosedRange<Double>] {
        let animator = DualRoundVideoLayoutAnimator(state: initialState)
        var flips: [ClosedRange<Double>] = []
        for item in inputs {
            guard case let .setState(state, animated, direction) = item.input else {
                animator.apply(item.input, at: item.time)
                continue
            }
            guard let transition = animator.setState(state, animated: animated, flipDirection: direction, at: item.time), transition.kind == .flip else {
                continue
            }
            let start = item.time + transition.startDelay
            if start < end {
                flips.append(start ... min(start + DualRoundVideoLayoutAnimator.flipDuration, end))
            }
        }
        return flips
    }
}

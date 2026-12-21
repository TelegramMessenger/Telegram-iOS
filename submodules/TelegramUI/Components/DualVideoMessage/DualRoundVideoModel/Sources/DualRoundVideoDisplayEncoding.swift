import Foundation
import CoreGraphics

/// A recording's layout (`DualRoundVideoMetadata`) as the server's display metadata events, against the finished file:
/// its video track's timescale and its side track. The meanings and the rules (thinning, the budget, the check and its
/// fallback): `docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`, "What the events mean" and
/// "Sending".
public enum DualRoundVideoDisplayEncoding {
    public typealias Event = DualRoundVideoDisplayEvent
    public typealias Rect = DualRoundVideoDisplayRect

    /// The server keeps at most this many events.
    public static let maxEvents = 1024
    /// A drag's point is dropped while the line between the points kept around it, at its own time, stays this close
    /// (tenths of a pixel: 0.5 px of the 480 px circle).
    public static let thinningTolerance: Int32 = 5
    /// Changes of the layout or the shape closer than this to the next one (seconds) were interrupted before their
    /// animation ended: what a message over the budget drops first, after its drags (a swap runs 0.38 s, a morph less).
    static let burstGap: Double = 0.5

    /// The events of `metadata`'s recording in the file whose video track has `timescale` and whose side track is
    /// `sides`. When our own check fails (a bug, which `log` names), only the TrackMaps and the state at 0 (a Layout at
    /// each trade, so the right camera stays in the big circle); nil only when even that fails (the frame itself is
    /// broken).
    public static func events(of metadata: DualRoundVideoMetadata, sides: DualRoundVideoSideTimeline, timescale: Int32, log: ((String) -> Void)? = nil) -> [Event]? {
        return self.events(of: metadata, sides: sides, timescale: timescale, thinningTolerance: self.thinningTolerance, log: log)
    }

    static func events(of metadata: DualRoundVideoMetadata, sides: DualRoundVideoSideTimeline, timescale: Int32, thinningTolerance: Int32, log: ((String) -> Void)? = nil) -> [Event]? {
        guard timescale > 0 else {
            log?("display metadata: no timescale (\(timescale))")
            return nil
        }
        let recorded = self.record(metadata, sides: sides, timescale: timescale)
        let fitted = self.fit(recorded, tolerance: thinningTolerance, timescale: timescale)
        return self.finish(fitted, frameWidth: metadata.frame.width, frameHeight: metadata.frame.height, log: log)
    }

    /// The square each side's circle fills (the side less the room for shapes around it), in tenths of a pixel.
    static func rects(of geometry: DualRoundVideoFrameGeometry) -> (main: Rect, secondary: Rect) {
        func rect(_ side: CGRect) -> Rect {
            let square = DualRoundVideoLayout.square(in: side)
            return Rect(x: self.tenths(square.minX), y: self.tenths(square.minY), w: self.tenths(square.width), h: self.tenths(square.height))
        }
        return (rect(geometry.main), rect(geometry.secondary))
    }

    // MARK: Recording → events

    private struct Item {
        var event: Event
        /// The drag a PipMove belongs to.
        var drag: Int = -1
    }

    private static func record(_ metadata: DualRoundVideoMetadata, sides: DualRoundVideoSideTimeline, timescale: Int32) -> [Item] {
        let rects = self.rects(of: metadata.frame)
        let inputs = metadata.inputs.enumerated().sorted(by: { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }).map(\.element)
        let animator = DualRoundVideoLayoutAnimator(state: metadata.initialState)

        // Picked before the file starts: the state at 0 (an animation running across 0 starts at its end).
        var next = 0
        while next < inputs.count, inputs[next].time < 0.0 {
            animator.apply(inputs[next].input, at: inputs[next].time)
            next += 1
        }
        let start = animator.currentState
        let primary = start.mainCamera
        let leftAtStart = sides.left(at: 0.0) ?? primary
        let showsSecondary = metadata.hadDual || !metadata.flips.isEmpty || start.isDualEnabled || leftAtStart != primary || sides.samples.contains(where: { $0.left != primary }) || inputs.contains(where: { input in
            switch input.input {
            case let .setState(state, _, _), let .reset(state, _, _):
                return state.isDualEnabled || state.mainCamera != primary
            default:
                return false
            }
        })
        func trackMap(left: DualCameraPosition) -> Event.Data {
            if left == primary {
                return .trackMap(primary: rects.main, secondary: showsSecondary ? rects.secondary : nil)
            } else {
                return .trackMap(primary: rects.secondary, secondary: rects.main)
            }
        }
        // PipMoves are in the space of the first TrackMap's primary rect.
        let space = leftAtStart == primary ? rects.main : rects.secondary
        func move(at time: Double) -> Event.Data {
            let center = animator.layout(at: time)[animator.currentState.mainCamera.other].center
            let x = min(max(Double(space.x) + Double(center.x) * Double(space.w), Double(space.x)), Double(space.x) + Double(space.w))
            let y = min(max(Double(space.y) + Double(center.y) * Double(space.h), Double(space.y)), Double(space.y) + Double(space.h))
            return .pipMove(x: self.tenths(CGFloat(x / 10.0)), y: self.tenths(CGFloat(y / 10.0)))
        }
        func pts(_ time: Double) -> Int64 {
            let value = (time * Double(timescale)).rounded()
            guard value.isFinite else {
                return 0
            }
            return Int64(max(0.0, min(value, 1e15)))
        }

        var items: [Item] = []
        var layout = (swapped: false, pip: start.isDualEnabled)
        var shape = animator.currentShape
        // Nil while a drag is held: its end always says where the small circle settles.
        var corner: DualRoundVideoCorner? = animator.pipCorner
        var drag = 0

        func emitLayout(_ pts: Int64, instant: Bool, always: Bool = false) {
            let state = animator.currentState
            let value = (swapped: state.mainCamera != primary, pip: state.isDualEnabled)
            guard always || value != layout else {
                return
            }
            layout = value
            items.append(Item(event: Event(pts: pts, isInstant: instant, data: .layout(swapped: value.swapped, pip: value.pip))))
        }
        func emitShape(_ pts: Int64, instant: Bool, always: Bool = false) {
            let value = animator.currentShape
            guard always || value != shape else {
                return
            }
            shape = value
            items.append(Item(event: Event(pts: pts, isInstant: instant, data: .shape(value))))
        }
        func emitCorner(_ pts: Int64, instant: Bool, always: Bool = false) {
            let value = animator.pipCorner
            guard always || value != corner else {
                return
            }
            corner = value
            let display = value.displayCorner
            items.append(Item(event: Event(pts: pts, isInstant: instant, data: .pipCorner(left: display.left, bottom: display.bottom))))
        }
        func emitMove(_ pts: Int64, _ data: Event.Data) {
            corner = nil
            items.append(Item(event: Event(pts: pts, isInstant: false, data: data), drag: drag))
        }

        items.append(Item(event: Event(pts: 0, isInstant: true, data: trackMap(left: leftAtStart))))
        emitLayout(0, instant: true, always: true)
        emitShape(0, instant: true, always: true)
        emitCorner(0, instant: true, always: true)
        if animator.isHoldingPip {
            // A drag held across the start goes on from where the small circle is at 0.
            emitMove(0, move(at: 0.0))
        }

        // The file's trades: where the camera on its main side changes, at that frame.
        var trades: [(time: Double, left: DualCameraPosition)] = []
        var left = leftAtStart
        for sample in sides.samples where sample.time > DualRoundVideoSideTimeline.timeTolerance && sample.left != left {
            trades.append((sample.time, sample.left))
            left = sample.left
        }

        var nextTrade = 0
        while true {
            let input = next < inputs.count && inputs[next].time <= metadata.duration ? inputs[next] : nil
            let trade = nextTrade < trades.count ? trades[nextTrade] : nil
            if let trade, input.flatMap({ $0.time > trade.time }) ?? true {
                items.append(Item(event: Event(pts: pts(trade.time), isInstant: true, data: trackMap(left: trade.left))))
                nextTrade += 1
                continue
            }
            guard let input else {
                break
            }
            next += 1
            let time = input.time
            let at = pts(time)
            let wasHolding = animator.isHoldingPip
            let heldAt: Event.Data? = wasHolding ? move(at: time) : nil
            animator.apply(input.input, at: time)
            let isHolding = animator.isHoldingPip
            // A drag ends where the small circle was, then says where it settles.
            let dragEnded = wasHolding && !isHolding
            if dragEnded, let heldAt {
                emitMove(at, heldAt)
                drag += 1
            }
            switch input.input {
            case let .setState(_, animated, _):
                if dragEnded {
                    emitCorner(at, instant: !animated)
                }
                emitLayout(at, instant: !animated)
            case let .setShape(_, animated):
                emitShape(at, instant: !animated)
            case .beginPipDrag:
                if isHolding && !wasHolding {
                    emitMove(at, move(at: time))
                }
            case .updatePipDrag:
                if isHolding {
                    emitMove(at, move(at: time))
                }
            case .endPipDrag:
                if dragEnded {
                    emitCorner(at, instant: false)
                }
            case let .settlePip(_, _, animated):
                // (A received message's input, never a recording's: what it says, said back.)
                emitCorner(at, instant: !dragEnded && !animated)
            case .reset:
                // All three, so a reader sees one reset (everything at rest from here), not changes that animate.
                emitLayout(at, instant: true, always: true)
                emitShape(at, instant: true, always: true)
                emitCorner(at, instant: true, always: true)
            }
        }
        return items
    }

    // MARK: Thinning and the budget

    private static func fit(_ items: [Item], tolerance: Int32, timescale: Int32) -> [Event] {
        var tolerance = max(0, tolerance)
        var result = self.thin(items, tolerance: tolerance)
        // (Past twice the frame's diagonal every drag is already down to its two ends.)
        while result.count > self.maxEvents, tolerance < 200_000 {
            tolerance = max(1, tolerance * 2)
            result = self.thin(items, tolerance: tolerance)
        }
        if result.count > self.maxEvents {
            result = self.coalesce(result, gap: Int64((self.burstGap * Double(timescale)).rounded()))
        }
        return result
    }

    /// Each drag's points, less those that the line between the points kept around them, at their own time, passes
    /// within `tolerance` of (Douglas–Peucker on time). Of points at one time only the last counts.
    private static func thin(_ items: [Item], tolerance: Int32) -> [Event] {
        var drags: [Int: [Int]] = [:]
        for (index, item) in items.enumerated() where item.drag >= 0 {
            drags[item.drag, default: []].append(index)
        }
        var dropped = Set<Int>()
        for (_, indices) in drags {
            var points: [Int] = []
            for index in indices {
                if let last = points.last, items[last].event.pts == items[index].event.pts {
                    dropped.insert(last)
                    points.removeLast()
                }
                points.append(index)
            }
            guard points.count > 2 else {
                continue
            }
            var kept = [Bool](repeating: false, count: points.count)
            kept[0] = true
            kept[points.count - 1] = true
            var stack: [(Int, Int)] = [(0, points.count - 1)]
            while let segment = stack.popLast() {
                let (a, b) = segment
                guard b - a > 1 else {
                    continue
                }
                let pa = self.point(items[points[a]].event)
                let pb = self.point(items[points[b]].event)
                var farthest = -1
                var distance = Double(tolerance)
                for k in (a + 1) ..< b {
                    let pk = self.point(items[points[k]].event)
                    let f = pb.t > pa.t ? (pk.t - pa.t) / (pb.t - pa.t) : 0.0
                    let d = hypot(pa.x + (pb.x - pa.x) * f - pk.x, pa.y + (pb.y - pa.y) * f - pk.y)
                    if d > distance {
                        distance = d
                        farthest = k
                    }
                }
                if farthest >= 0 {
                    kept[farthest] = true
                    stack.append((a, farthest))
                    stack.append((farthest, b))
                }
            }
            for (k, index) in points.enumerated() where !kept[k] {
                dropped.insert(index)
            }
        }
        return items.enumerated().compactMap { dropped.contains($0.offset) ? nil : $0.element.event }
    }

    private static func point(_ event: Event) -> (t: Double, x: Double, y: Double) {
        guard case let .pipMove(x, y) = event.data else {
            return (Double(event.pts), 0.0, 0.0)
        }
        return (Double(event.pts), Double(x), Double(y))
    }

    /// A change of the layout or the shape that the next one of its kind interrupts within `gap` goes: bursts come down
    /// to where each ends. Instant ones (resets) stay, and so does every TrackMap.
    private static func coalesce(_ events: [Event], gap: Int64) -> [Event] {
        func kind(_ event: Event) -> Int? {
            guard !event.isInstant else {
                return nil
            }
            switch event.data {
            case .layout:
                return 0
            case .shape:
                return 1
            default:
                return nil
            }
        }
        var result: [Event] = []
        for (index, event) in events.enumerated() {
            if let kind = kind(event), let following = events[(index + 1)...].first(where: { other in
                if case .layout = other.data, kind == 0 {
                    return true
                }
                if case .shape = other.data, kind == 1 {
                    return true
                }
                return false
            }), !following.isInstant, following.pts - event.pts < gap {
                continue
            }
            result.append(event)
        }
        return result
    }

    // MARK: The check

    static func isValid(_ events: [Event], frameWidth: Int, frameHeight: Int) -> Bool {
        return self.problem(in: events, frameWidth: frameWidth, frameHeight: frameHeight) == nil
    }

    /// `events` if they pass the check, else the fallback if it does, else nil.
    static func finish(_ events: [Event], frameWidth: Int, frameHeight: Int, log: ((String) -> Void)? = nil) -> [Event]? {
        guard let problem = self.problem(in: events, frameWidth: frameWidth, frameHeight: frameHeight) else {
            return events
        }
        log?("display metadata: \(problem); sending the TrackMaps and the state at 0")
        let fallback = self.fallback(of: events)
        if let fallbackProblem = self.problem(in: fallback, frameWidth: frameWidth, frameHeight: frameHeight) {
            log?("display metadata: the fallback fails too (\(fallbackProblem)); sending none")
            return nil
        }
        return fallback
    }

    /// What is wrong with `events`, or nil: the server's rules and ours.
    static func problem(in events: [Event], frameWidth: Int, frameHeight: Int) -> String? {
        guard let first = events.first else {
            return "no events"
        }
        guard events.count <= self.maxEvents else {
            return "\(events.count) events"
        }
        guard first.pts == 0, case let .trackMap(space, firstSecondary) = first.data else {
            return "the first event is not a TrackMap at 0"
        }
        let width = Int64(frameWidth) * 10
        let height = Int64(frameHeight) * 10
        func inside(_ rect: Rect) -> Bool {
            return rect.w > 0 && rect.h > 0 && rect.x >= 0 && rect.y >= 0 && Int64(rect.x) + Int64(rect.w) <= width && Int64(rect.y) + Int64(rect.h) <= height
        }
        var previous: Int64 = 0
        for (index, event) in events.enumerated() {
            if event.pts < 0 {
                return "event \(index) at pts \(event.pts)"
            }
            if event.pts < previous {
                return "event \(index) goes back to pts \(event.pts) from \(previous)"
            }
            previous = event.pts
            switch event.data {
            case let .trackMap(primary, secondary):
                if !event.isInstant {
                    return "TrackMap \(index) is not instant"
                }
                if !inside(primary) || !(secondary.map(inside) ?? true) {
                    return "TrackMap \(index) leaves the \(frameWidth)×\(frameHeight) frame"
                }
                if (secondary == nil) != (firstSecondary == nil) {
                    return "TrackMap \(index) lists other tracks than the first"
                }
            case let .shape(shape):
                if ![.circle, .heart, .hexagon, .squircle].contains(shape) {
                    return "event \(index) has shape \(shape)"
                }
            case let .pipMove(x, y):
                if x < space.x || y < space.y || Int64(x) > Int64(space.x) + Int64(space.w) || Int64(y) > Int64(space.y) + Int64(space.h) {
                    return "PipMove \(index) leaves the first primary rect"
                }
            case .layout, .pipCorner:
                break
            }
        }
        return nil
    }

    /// The TrackMaps and the state at 0, with a Layout at each trade that keeps the camera on the main side in the big
    /// circle: every frame shows the right camera, the layout holds still.
    static func fallback(of events: [Event]) -> [Event] {
        let maps = events.filter { event in
            if case .trackMap = event.data {
                return true
            }
            return false
        }
        guard let first = maps.first else {
            return []
        }
        var result: [Event] = [first]
        var pip = false
        let atStart = events.filter { $0.pts == 0 }
        if let layout = atStart.first(where: { if case .layout = $0.data { return true } else { return false } }), case let .layout(_, value) = layout.data {
            pip = value
            result.append(Event(pts: 0, isInstant: true, data: layout.data))
        }
        if let shape = atStart.first(where: { if case .shape = $0.data { return true } else { return false } }) {
            result.append(Event(pts: 0, isInstant: true, data: shape.data))
        }
        if let corner = atStart.first(where: { if case .pipCorner = $0.data { return true } else { return false } }) {
            result.append(Event(pts: 0, isInstant: true, data: corner.data))
        }
        for map in maps.dropFirst() {
            result.append(map)
            if case let .trackMap(primary, secondary) = map.data, let secondary {
                result.append(Event(pts: map.pts, isInstant: true, data: .layout(swapped: primary.w < secondary.w, pip: pip)))
            }
        }
        return result
    }

    // MARK: Units

    /// Pixels to tenths of a pixel, rounded.
    static func tenths(_ value: CGFloat) -> Int32 {
        let scaled = (Double(value) * 10.0).rounded()
        guard scaled.isFinite else {
            return 0
        }
        return Int32(max(Double(Int32.min), min(Double(Int32.max), scaled)))
    }
}

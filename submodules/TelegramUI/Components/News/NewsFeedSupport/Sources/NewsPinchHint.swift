import Foundation
import CoreGraphics
import QuartzCore

// For you's pinch hint (the design of 2026-12-05): a row with a looping card in which two fingertips pinch a schematic
// post between the feed's two layouts, and a caption under it. The designer's motion spec ("Pinch to Zoom", the
// "Detailed" variant) is `NewsPinchHintSpec`, value for value; the loop it plays is `NewsPinchHintTimeline`.

/// The card's gesture. The Expanded list's card pinches in (an expanded post shrinks into a compact list's middle row),
/// the Compact list's pinches out (the reverse): each shows how to reach the other layout.
public enum NewsPinchHintDirection: Equatable {
    case pinchIn
    case pinchOut

    /// The post rows above the hint: one in Expanded (`pinchIn`), two in Compact (`pinchOut`), as in the mockups.
    public var postsAbove: Int {
        switch self {
        case .pinchIn:
            return 1
        case .pinchOut:
            return 2
        }
    }

    /// The hint's bottom separator, as the posts' of its mode: from the content column in Expanded (`pinchIn`), from
    /// the row's inset in Compact; both end at the 16 pt right inset.
    public func separatorFrame(width: CGFloat, height: CGFloat, pixel: CGFloat) -> CGRect {
        let x: CGFloat
        switch self {
        case .pinchIn:
            x = NewsExpandedPostMetrics.contentX(leftInset: 0.0)
        case .pinchOut:
            x = NewsPostRowMetrics.sideInset
        }
        return CGRect(x: x, y: height - pixel, width: max(0.0, width - x - NewsExpandedPostMetrics.rightInset), height: pixel)
    }
}

/// A cubic Bézier timing curve from (0, 0) to (1, 1), as CSS's `cubic-bezier()` and `CAMediaTimingFunction`.
public struct NewsCubicBezier: Equatable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    public static let linear = NewsCubicBezier(0.0, 0.0, 1.0, 1.0)
    /// CSS `ease` (Core Animation's `.default`).
    public static let ease = NewsCubicBezier(0.25, 0.1, 0.25, 1.0)
    /// CSS `ease-out` (Core Animation's `.easeOut`).
    public static let easeOut = NewsCubicBezier(0.0, 0.0, 0.58, 1.0)

    private static func coordinate(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
        let r = 1.0 - s
        return 3.0 * r * r * s * p1 + 3.0 * r * s * s * p2 + s * s * s
    }

    /// The curve's parameter where its x is `x` (x is monotonic for control points' x in 0...1).
    private func parameter(forX x: Double) -> Double {
        var low = 0.0
        var high = 1.0
        for _ in 0 ..< 64 {
            let s = (low + high) * 0.5
            if NewsCubicBezier.coordinate(s, self.x1, self.x2) < x {
                low = s
            } else {
                high = s
            }
        }
        return (low + high) * 0.5
    }

    /// The progress at time fraction `x` (0...1).
    public func value(at x: Double) -> Double {
        if x <= 0.0 {
            return 0.0
        }
        if x >= 1.0 {
            return 1.0
        }
        return NewsCubicBezier.coordinate(self.parameter(forX: x), self.y1, self.y2)
    }

    /// The curve's first part, up to time fraction `x`, as a curve of its own: for an animation cut short at `x` (the
    /// spec's ripple, whose 0.46 s animation stops when the touch phase ends at 0.38 s). Its progress p at fraction f is
    /// `value(at: f * x) / value(at: x)`.
    public func prefix(untilX x: Double) -> NewsCubicBezier {
        let s = self.parameter(forX: x)
        // De Casteljau's split of (0, 0), (x1, y1), (x2, y2), (1, 1) at s; the first part's end is the curve at s.
        let q1x = self.x1 * s
        let q1y = self.y1 * s
        let p12x = self.x1 + (self.x2 - self.x1) * s
        let p12y = self.y1 + (self.y2 - self.y1) * s
        let q2x = q1x + (p12x - q1x) * s
        let q2y = q1y + (p12y - q1y) * s
        let endX = NewsCubicBezier.coordinate(s, self.x1, self.x2)
        let endY = NewsCubicBezier.coordinate(s, self.y1, self.y2)
        guard endX > 0.0, endY > 0.0 else {
            return .linear
        }
        return NewsCubicBezier(q1x / endX, q1y / endY, q2x / endX, q2y / endY)
    }

    public var timingFunction: CAMediaTimingFunction {
        return CAMediaTimingFunction(controlPoints: Float(self.x1), Float(self.y1), Float(self.x2), Float(self.y2))
    }
}

/// The designer's motion spec ("Pinch to Zoom", 2026-12-05, the "Detailed" variant), as its page states it: compare a
/// value here with the page, not with the clips (`News_Pinch_In.mp4`, `News_Pinch_Out.mp4`), which were recorded from it
/// and agree on the motion (the dots' travel matches `morph` within 0.003 at every measured frame).
public enum NewsPinchHintSpec {
    // MARK: The row ("Stage 160 × 96 pt inside the service card, same paddings as the interests card")

    /// The card (the page's "stage"): clipped to its rounded rect.
    public static let stageSize = CGSize(width: 160.0, height: 96.0)
    public static let stageCornerRadius: CGFloat = 18.0
    /// `.hint { padding: 8px 16px 12px; gap: 8px }`. The clips put the card 16 pt under the separator above it.
    public static let rowTopInset: CGFloat = 8.0
    public static let rowSideInset: CGFloat = 16.0
    public static let captionSpacing: CGFloat = 8.0
    public static let rowBottomInset: CGFloat = 12.0
    /// `.cap { font-weight: 600; font-size: 15px; line-height: 22px }`, centred. Its `letter-spacing: -.015em` is the
    /// page's stand-in for SF's own tracking at 15 pt, which the system font applies by itself.
    public static let captionFontSize: CGFloat = 15.0
    public static let captionLineHeight: CGFloat = 22.0

    // MARK: The schematic (the page's `DET` table)

    /// What an element is drawn in: the page's `--sk1`…`--sk5`.
    public enum Tone: Equatable {
        /// `.av`, `--sk1`.
        case avatar
        /// `.nm`, `--sk2`.
        case name
        /// `.ln`, `--sk3`.
        case line
        /// `.th`, `--sk4`: a thumbnail, or the expanded post's media.
        case media
        /// `.sp`, `--sk5`: the list's hairlines.
        case separator
    }

    /// An element's state: `[x, y, w, h, cornerRadius, opacity]` in the card's points.
    public struct Frame: Equatable {
        public let x: CGFloat
        public let y: CGFloat
        public let width: CGFloat
        public let height: CGFloat
        public let cornerRadius: CGFloat
        public let opacity: CGFloat

        public init(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ cornerRadius: CGFloat, _ opacity: CGFloat) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.cornerRadius = cornerRadius
            self.opacity = opacity
        }

        /// The page's `off(g, dy)`: moved by `dy`, transparent (the compact list's first and last rows outside an
        /// expanded post).
        public func offset(_ dy: CGFloat) -> Frame {
            return Frame(self.x, self.y + dy, self.width, self.height, self.cornerRadius, 0.0)
        }
    }

    /// One element, in its compact-list and its expanded-post state; every one animates its frame, corner radius and
    /// opacity between the two.
    public struct Element: Equatable {
        public let name: String
        public let tone: Tone
        public let compact: Frame
        public let expanded: Frame

        public init(_ name: String, _ tone: Tone, compact: Frame, expanded: Frame) {
            self.name = name
            self.tone = tone
            self.compact = compact
            self.expanded = expanded
        }
    }

    /// The compact list's first and last rows slide this far out of an expanded post (up and down) as they fade.
    public static let outerRowsOffset: CGFloat = 60.0

    private static let firstRow: [(String, Tone, Frame)] = [
        ("av", .avatar, Frame(10.0, 10.5, 7.0, 7.0, 3.5, 1.0)),
        ("nm", .name, Frame(20.0, 12.0, 34.0, 4.0, 2.0, 1.0)),
        ("l1", .line, Frame(10.0, 20.0, 108.0, 3.5, 1.75, 1.0)),
        ("l2", .line, Frame(10.0, 26.0, 84.0, 3.5, 1.75, 1.0)),
        ("th", .media, Frame(128.0, 10.0, 22.0, 22.0, 5.0, 1.0))
    ]
    private static let lastRow: [(String, Tone, Frame)] = [
        ("av", .avatar, Frame(10.0, 66.5, 7.0, 7.0, 3.5, 1.0)),
        ("nm", .name, Frame(20.0, 68.0, 40.0, 4.0, 2.0, 1.0)),
        ("l1", .line, Frame(10.0, 76.0, 130.0, 3.5, 1.75, 1.0)),
        ("l2", .line, Frame(10.0, 82.0, 100.0, 3.5, 1.75, 1.0))
    ]

    /// Every element in the page's order, which is their stacking order (later ones above).
    public static let elements: [Element] = {
        var result: [Element] = []
        for (name, tone, frame) in firstRow {
            result.append(Element("r1" + name, tone, compact: frame, expanded: frame.offset(-outerRowsOffset)))
        }
        result.append(Element("sp1", .separator, compact: Frame(10.0, 35.0, 140.0, 0.6, 0.3, 1.0), expanded: Frame(10.0, -25.0, 140.0, 0.6, 0.3, 0.0)))
        // The middle row: the post that grows into the expanded layout.
        result.append(Element("hav", .avatar, compact: Frame(10.0, 38.5, 7.0, 7.0, 3.5, 1.0), expanded: Frame(10.0, 8.0, 14.0, 14.0, 7.0, 1.0)))
        result.append(Element("hnm", .name, compact: Frame(20.0, 40.0, 34.0, 4.0, 2.0, 1.0), expanded: Frame(30.0, 11.0, 46.0, 5.0, 2.5, 1.0)))
        result.append(Element("hl1", .line, compact: Frame(10.0, 48.0, 108.0, 3.5, 1.75, 1.0), expanded: Frame(30.0, 21.0, 118.0, 4.5, 2.25, 1.0)))
        result.append(Element("hl2", .line, compact: Frame(10.0, 54.0, 84.0, 3.5, 1.75, 1.0), expanded: Frame(30.0, 29.0, 112.0, 4.5, 2.25, 1.0)))
        result.append(Element("hl3", .line, compact: Frame(10.0, 54.0, 60.0, 3.5, 1.75, 0.0), expanded: Frame(30.0, 37.0, 80.0, 4.5, 2.25, 1.0)))
        result.append(Element("hth", .media, compact: Frame(128.0, 38.0, 22.0, 22.0, 5.0, 1.0), expanded: Frame(30.0, 47.0, 100.0, 41.0, 7.0, 1.0)))
        result.append(Element("sp2", .separator, compact: Frame(10.0, 63.0, 140.0, 0.6, 0.3, 1.0), expanded: Frame(10.0, 123.0, 140.0, 0.6, 0.3, 0.0)))
        for (name, tone, frame) in lastRow {
            result.append(Element("r3" + name, tone, compact: frame, expanded: frame.offset(outerRowsOffset)))
        }
        return result
    }()

    // MARK: The fingertips

    /// The fingertips sit on a line through the card's centre at 31° (up to the right), at ±r from the centre: A at −r
    /// (lower left), B at +r (upper right).
    public static let center = CGPoint(x: 80.0, y: 48.0)
    public static let angleDegrees: Double = 31.0
    public static let innerRadius: CGFloat = 12.0
    public static let outerRadius: CGFloat = 52.0
    /// `--ds`: a fingertip's diameter; it appears from and lifts to `dotHiddenScale`.
    public static let dotSize: CGFloat = 20.0
    public static let dotHiddenScale: CGFloat = 0.55
    /// `--tw`: a trail's thickness. A trail is a capsule from a start point along the motion, its gradient from the
    /// accent at 0 % (the start) to `trailAlpha` (the fingertip's end), as long as the thickness at rest and longer by
    /// the travel once moved.
    public static let trailWidth: CGFloat = 20.0
    public static let trailAlpha: CGFloat = 0.3
    /// A ripple at each start point on touch down: a 44 pt circle of the accent at 20 %, scaling 0.3 → 1 while it fades
    /// 1 → 0 over 0.46 s, ease-out.
    public static let rippleSize: CGFloat = 44.0
    public static let rippleAlpha: CGFloat = 0.2
    public static let rippleStartScale: CGFloat = 0.3
    public static let rippleDuration: Double = 0.46

    /// The point at `radius` from the centre on the fingertips' line (negative: lower left).
    public static func point(radius: CGFloat) -> CGPoint {
        let angle = angleDegrees * Double.pi / 180.0
        return CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y - radius * CGFloat(sin(angle)))
    }

    // MARK: The loop ("Touch 380 ms, Pinch 720 ms, Lift 300 ms, Hold 1.3 s, Reset 0.8 s")

    /// The fingertips land: they appear (opacity 0 → 1, scale 0.55 → 1, `dotFadeDuration`, ease) and the ripples play.
    public static let downDuration: Double = 0.38
    /// The fingertips travel, the trails grow and every element morphs to the other state, together on `morph`.
    public static let moveDuration: Double = 0.72
    /// The fingertips lift (back to opacity 0, scale 0.55, ease) and the trails fade (`trailFadeDuration`, ease).
    public static let upDuration: Double = 0.3
    public static let holdDuration: Double = 1.3
    /// The whole schematic fades out (`layerFadeDuration`, ease)…
    public static let fadeDuration: Double = 0.2
    /// …jumps to the start state while invisible and fades back in (`layerFadeDuration`, ease), then rests.
    public static let restDuration: Double = 0.6
    public static let dotFadeDuration: Double = 0.2
    public static let trailFadeDuration: Double = 0.22
    public static let layerFadeDuration: Double = 0.2
    /// The page waits this long before its first cycle.
    public static let firstCycleDelay: Double = 0.5

    public static var cycleDuration: Double {
        return downDuration + moveDuration + upDuration + holdDuration + fadeDuration + restDuration
    }

    /// `--e`: the morph's and the fingertips' travel curve.
    public static let morph = NewsCubicBezier(0.45, 0.0, 0.2, 1.0)

    // MARK: Colours (the page's `light-dark()` pairs)

    public struct Palette: Equatable {
        /// `--st`: the card.
        public let stage: UInt32
        public let avatar: UInt32
        public let name: UInt32
        public let line: UInt32
        public let media: UInt32
        public let separator: UInt32
        /// `--accent`: the fingertips, their trails and ripples.
        public let accent: UInt32

        public func color(_ tone: Tone) -> UInt32 {
            switch tone {
            case .avatar:
                return self.avatar
            case .name:
                return self.name
            case .line:
                return self.line
            case .media:
                return self.media
            case .separator:
                return self.separator
            }
        }
    }

    public static let lightPalette = Palette(stage: 0xe6f2ff, avatar: 0x80bcff, name: 0xa3cfff, line: 0xcce4ff, media: 0xb8daff, separator: 0xd4e8ff, accent: 0x007aff)
    public static let darkPalette = Palette(stage: 0x1a2b3e, avatar: 0x115aa5, name: 0x144b83, line: 0x173b62, media: 0x154474, separator: 0x183554, accent: 0x0a84ff)

    public static func palette(isDark: Bool) -> Palette {
        return isDark ? darkPalette : lightPalette
    }
}

/// One animated value over the loop: its values at key times (seconds into the cycle) and the curve of each segment
/// between them.
public struct NewsPinchHintTrack: Equatable {
    public let keyTimes: [Double]
    public let values: [CGFloat]
    public let curves: [NewsCubicBezier]

    public init(keyTimes: [Double], values: [CGFloat], curves: [NewsCubicBezier]) {
        precondition(keyTimes.count == values.count && curves.count == keyTimes.count - 1)
        self.keyTimes = keyTimes
        self.values = values
        self.curves = curves
    }

    public static func constant(_ value: CGFloat) -> NewsPinchHintTrack {
        return NewsPinchHintTrack(keyTimes: [0.0, NewsPinchHintSpec.cycleDuration], values: [value, value], curves: [.linear])
    }

    public var isConstant: Bool {
        return self.values.allSatisfy { $0 == self.values[0] }
    }

    /// The value at `time` seconds into the cycle.
    public func value(at time: Double) -> CGFloat {
        if time <= self.keyTimes[0] {
            return self.values[0]
        }
        for index in 0 ..< self.curves.count {
            let start = self.keyTimes[index]
            let end = self.keyTimes[index + 1]
            if time <= end {
                guard end > start else {
                    return self.values[index + 1]
                }
                let progress = self.curves[index].value(at: (time - start) / (end - start))
                return self.values[index] + (self.values[index + 1] - self.values[index]) * CGFloat(progress)
            }
        }
        return self.values[self.values.count - 1]
    }

    /// The track as a key-frame animation of `keyPath` over the whole cycle (key times as fractions of it), or nil when
    /// it never changes.
    public func makeAnimation(keyPath: String) -> CAKeyframeAnimation? {
        guard !self.isConstant else {
            return nil
        }
        let duration = NewsPinchHintSpec.cycleDuration
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.keyTimes = self.keyTimes.map { NSNumber(value: $0 / duration) }
        animation.values = self.values.map { NSNumber(value: Double($0)) }
        animation.timingFunctions = self.curves.map(\.timingFunction)
        animation.calculationMode = .linear
        animation.duration = duration
        return animation
    }
}

/// A layer's tracks, by the key path each animates.
public typealias NewsPinchHintTracks = [(keyPath: String, track: NewsPinchHintTrack)]

/// The loop a card plays, as tracks per layer, from `NewsPinchHintSpec`, and its two stills: the start state (what
/// shows before the first cycle and whenever the loop is not running) and the end state (Reduce Motion: the page's
/// `still()`).
///
/// One cycle, in seconds: touch down at 0 (the fingertips appear over 0.2, the ripples play until the touch phase ends
/// at 0.38, cutting their 0.46 s animation), the move from 0.38 to 1.10, the lift from 1.10 (fingertips 0.2 s, trails
/// 0.22 s), the hold until 2.70, the fade out until 2.90, the jump back to the start (invisible) and the fade in until
/// 3.10, the rest until 3.50.
public struct NewsPinchHintTimeline {
    /// How long the jump back to the start takes (instant on the page): the schematic is invisible then.
    public static let jumpDuration: Double = 0.001

    public let direction: NewsPinchHintDirection

    public init(direction: NewsPinchHintDirection) {
        self.direction = direction
    }

    public var moveStart: Double {
        return NewsPinchHintSpec.downDuration
    }

    public var moveEnd: Double {
        return NewsPinchHintSpec.downDuration + NewsPinchHintSpec.moveDuration
    }

    public var liftStart: Double {
        return self.moveEnd
    }

    public var fadeStart: Double {
        return self.liftStart + NewsPinchHintSpec.upDuration + NewsPinchHintSpec.holdDuration
    }

    public var restStart: Double {
        return self.fadeStart + NewsPinchHintSpec.fadeDuration
    }

    /// The fingertips' radii from the centre at the start and at the end of the move.
    public var radii: (start: CGFloat, end: CGFloat) {
        switch self.direction {
        case .pinchIn:
            return (NewsPinchHintSpec.outerRadius, NewsPinchHintSpec.innerRadius)
        case .pinchOut:
            return (NewsPinchHintSpec.innerRadius, NewsPinchHintSpec.outerRadius)
        }
    }

    /// Fingertip A (lower left, index 0) or B (upper right, index 1) at the start or the end of the move.
    public func fingertip(_ index: Int, atEnd: Bool) -> CGPoint {
        let radius = atEnd ? self.radii.end : self.radii.start
        return NewsPinchHintSpec.point(radius: index == 0 ? -radius : radius)
    }

    /// A trail's rotation, about its start point (radians, clockwise on screen): along its fingertip's motion. The page's
    /// "away" (180° − 31°) and "toward" (−31°).
    public func trailAngle(_ index: Int) -> CGFloat {
        let away = (180.0 - NewsPinchHintSpec.angleDegrees) * Double.pi / 180.0
        let toward = -NewsPinchHintSpec.angleDegrees * Double.pi / 180.0
        let outward = self.direction == .pinchOut
        // A (lower left) moves away from the centre's upper right when the fingers spread, B toward it.
        if index == 0 {
            return CGFloat(outward ? away : toward)
        } else {
            return CGFloat(outward ? toward : away)
        }
    }

    public func startFrame(_ element: NewsPinchHintSpec.Element) -> NewsPinchHintSpec.Frame {
        return self.direction == .pinchOut ? element.compact : element.expanded
    }

    public func endFrame(_ element: NewsPinchHintSpec.Element) -> NewsPinchHintSpec.Frame {
        return self.direction == .pinchOut ? element.expanded : element.compact
    }

    /// Holds `start` until the move, travels to `end` on the morph's curve, holds it, and jumps back at the rest.
    private func moveTrack(_ start: CGFloat, _ end: CGFloat) -> NewsPinchHintTrack {
        let rest = self.restStart
        return NewsPinchHintTrack(
            keyTimes: [0.0, self.moveStart, self.moveEnd, rest, rest + NewsPinchHintTimeline.jumpDuration, NewsPinchHintSpec.cycleDuration],
            values: [start, start, end, end, start, start],
            curves: [.linear, NewsPinchHintSpec.morph, .linear, .linear, .linear]
        )
    }

    /// An element's tracks (`anchorPoint` (0, 0): its position is its origin).
    public func elementTracks(_ element: NewsPinchHintSpec.Element) -> NewsPinchHintTracks {
        let start = self.startFrame(element)
        let end = self.endFrame(element)
        return [
            ("position.x", self.moveTrack(start.x, end.x)),
            ("position.y", self.moveTrack(start.y, end.y)),
            ("bounds.size.width", self.moveTrack(start.width, end.width)),
            ("bounds.size.height", self.moveTrack(start.height, end.height)),
            ("cornerRadius", self.moveTrack(start.cornerRadius, end.cornerRadius)),
            ("opacity", self.moveTrack(start.opacity, end.opacity))
        ]
    }

    /// Down: appears over `dotFadeDuration`; up: lifts over as long. Both ease.
    private func touchTrack(hidden: CGFloat, shown: CGFloat) -> NewsPinchHintTrack {
        let fade = NewsPinchHintSpec.dotFadeDuration
        return NewsPinchHintTrack(
            keyTimes: [0.0, fade, self.liftStart, self.liftStart + fade, NewsPinchHintSpec.cycleDuration],
            values: [hidden, shown, shown, hidden, hidden],
            curves: [.ease, .linear, .ease, .linear]
        )
    }

    /// A fingertip's tracks (its position is its centre).
    public func dotTracks(_ index: Int) -> NewsPinchHintTracks {
        let start = self.fingertip(index, atEnd: false)
        let end = self.fingertip(index, atEnd: true)
        return [
            ("position.x", self.moveTrack(start.x, end.x)),
            ("position.y", self.moveTrack(start.y, end.y)),
            ("opacity", self.touchTrack(hidden: 0.0, shown: 1.0)),
            ("transform.scale", self.touchTrack(hidden: NewsPinchHintSpec.dotHiddenScale, shown: 1.0))
        ]
    }

    /// A trail's length: the thickness at rest, longer by the travel once moved.
    public var trailLengths: (start: CGFloat, end: CGFloat) {
        let width = NewsPinchHintSpec.trailWidth
        return (width, width + NewsPinchHintSpec.outerRadius - NewsPinchHintSpec.innerRadius)
    }

    /// A trail's tracks (its `anchorPoint` at its start cap, so its width grows along the motion); it fades in as the
    /// move begins and out as the fingertips lift.
    public func trailTracks() -> NewsPinchHintTracks {
        let fade = NewsPinchHintSpec.trailFadeDuration
        let lengths = self.trailLengths
        return [
            ("bounds.size.width", self.moveTrack(lengths.start, lengths.end)),
            ("opacity", NewsPinchHintTrack(
                keyTimes: [0.0, self.moveStart, self.moveStart + fade, self.liftStart, self.liftStart + fade, NewsPinchHintSpec.cycleDuration],
                values: [0.0, 0.0, 1.0, 1.0, 0.0, 0.0],
                curves: [.linear, .ease, .linear, .ease, .linear]
            ))
        ]
    }

    /// A ripple's tracks: from touch down along its 0.46 s ease-out, cut where the touch phase ends (the page's rule
    /// holds only while touching down), when it drops to its rest (transparent, at full scale).
    public func rippleTracks() -> NewsPinchHintTracks {
        let cut = self.moveStart
        let fraction = cut / NewsPinchHintSpec.rippleDuration
        let curve = NewsCubicBezier.easeOut
        let progressAtCut = CGFloat(curve.value(at: fraction))
        let prefix = curve.prefix(untilX: fraction)
        let startScale = NewsPinchHintSpec.rippleStartScale
        let times = [0.0, cut, cut + NewsPinchHintTimeline.jumpDuration, NewsPinchHintSpec.cycleDuration]
        return [
            ("opacity", NewsPinchHintTrack(keyTimes: times, values: [1.0, 1.0 - progressAtCut, 0.0, 0.0], curves: [prefix, .linear, .linear])),
            ("transform.scale", NewsPinchHintTrack(keyTimes: times, values: [startScale, startScale + (1.0 - startScale) * progressAtCut, 1.0, 1.0], curves: [prefix, .linear, .linear]))
        ]
    }

    /// The whole schematic's layer: fades out after the hold and back in after the jump.
    public func contentTracks() -> NewsPinchHintTracks {
        let fade = NewsPinchHintSpec.layerFadeDuration
        return [
            ("opacity", NewsPinchHintTrack(
                keyTimes: [0.0, self.fadeStart, self.restStart, self.restStart + fade, NewsPinchHintSpec.cycleDuration],
                values: [1.0, 1.0, 0.0, 1.0, 1.0],
                curves: [.linear, .ease, .ease, .linear]
            ))
        ]
    }

    /// A still of the card: the start state (`atEnd` false; fingertips, trails and ripples hidden) or the end state with
    /// the fingertips down at their end points and the trails at full length (Reduce Motion, the page's `still()`).
    public struct Still: Equatable {
        public let elements: [NewsPinchHintSpec.Frame]
        public let dots: [CGPoint]
        public let dotOpacity: CGFloat
        public let dotScale: CGFloat
        public let trailLength: CGFloat
        public let trailOpacity: CGFloat
        public let rippleOpacity: CGFloat
    }

    public func still(atEnd: Bool) -> Still {
        return Still(
            elements: NewsPinchHintSpec.elements.map { atEnd ? self.endFrame($0) : self.startFrame($0) },
            dots: [self.fingertip(0, atEnd: atEnd), self.fingertip(1, atEnd: atEnd)],
            dotOpacity: atEnd ? 1.0 : 0.0,
            dotScale: atEnd ? 1.0 : NewsPinchHintSpec.dotHiddenScale,
            trailLength: atEnd ? self.trailLengths.end : self.trailLengths.start,
            trailOpacity: atEnd ? 1.0 : 0.0,
            rippleOpacity: 0.0
        )
    }

    /// A layer's loop: its tracks' animations in one repeating group, or nil when nothing of it moves. `beginTime` is the
    /// layer's own time (`convertTime`); the model values must be the start state, which shows until then.
    public static func makeLoop(_ tracks: NewsPinchHintTracks, beginTime: Double) -> CAAnimationGroup? {
        let animations = tracks.compactMap { $0.track.makeAnimation(keyPath: $0.keyPath) }
        guard !animations.isEmpty else {
            return nil
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = NewsPinchHintSpec.cycleDuration
        group.repeatCount = .infinity
        group.beginTime = beginTime
        // Kept through the app's trips to the background; a layer that leaves the window loses it anyway, and the row
        // adds it again on the way back.
        group.isRemovedOnCompletion = false
        return group
    }
}

// MARK: Where and when the hint shows

/// Where For you's hint row goes: the index in the feed's rows (posts and the interests block; sponsored posts and the
/// prompts at the top are not in them) right after the `direction.postsAbove`-th post row. Posts count, nothing else.
/// nil while the feed has fewer posts.
public func newsPinchHintRowIndex(isPost: [Bool], direction: NewsPinchHintDirection) -> Int? {
    var posts = 0
    for (index, post) in isPost.enumerated() where post {
        posts += 1
        if posts == direction.postsAbove {
            return index + 1
        }
    }
    return nil
}

/// Whether For you shows its pinch hint (the user, 2026-12-05): until the user switches the feed's mode with a pinch (the
/// header's switch and the menu do not count), and for at most three visits. A visit counts once per News visit, the
/// first time the row is half on screen with For you shown; the third stays until its visit ends (`leftTab`). Both
/// facts are the account's notices (`TelegramNotices`); nothing shows before they are read.
public struct NewsPinchHintState: Equatable {
    public static let maximumVisits = 3

    /// A pinch switched the feed's mode: nil until the notice is read.
    public var pinched: Bool?
    /// The visits the hint was seen on: nil until the notice is read.
    public var visits: Int?
    /// The debug override (`TG_NEWS_PINCH_HINT=1`): shown whatever the notices say, and nothing is stored.
    public var isForced: Bool
    /// This visit counted: the hint stays for it, whatever the stored count says since.
    public private(set) var countedThisVisit = false

    public init(pinched: Bool? = nil, visits: Int? = nil, isForced: Bool = false) {
        self.pinched = pinched
        self.visits = visits
        self.isForced = isForced
    }

    public var isShown: Bool {
        if self.isForced {
            return true
        }
        guard let pinched = self.pinched, let visits = self.visits, !pinched else {
            return false
        }
        return visits < NewsPinchHintState.maximumVisits || self.countedThisVisit
    }

    /// The row is half on screen with For you shown and News on screen. Returns the visit count to store when this
    /// begins a counted visit.
    public mutating func seen() -> Int? {
        guard !self.isForced, self.isShown, !self.countedThisVisit, let visits = self.visits else {
            return nil
        }
        self.countedThisVisit = true
        self.visits = visits + 1
        return visits + 1
    }

    /// A pinch switched the feed's mode: true when that is news to store. The row leaves at once (the pinch's own morph
    /// pass), unless forced.
    public mutating func didPinch() -> Bool {
        guard !self.isForced, self.pinched != true else {
            return false
        }
        self.pinched = true
        return true
    }

    /// News left its tab: the next visit counts anew, and a third visit's hint does not show again.
    public mutating func endVisit() {
        self.countedThisVisit = false
    }
}

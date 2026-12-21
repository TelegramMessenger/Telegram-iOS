import CoreGraphics
import Foundation
import DualRoundVideoModel
import Vision

/// The geometry of the reaction signs — hand poses and mouth shapes — on Vision's hand joints and face
/// landmarks in pixels (y up, so distances and directions are true). Pure functions: they can be checked away
/// from the camera.
enum ReactionSigns {
    typealias Joint = VNHumanHandPoseObservation.JointName
    typealias Kind = DualRoundVideoReaction.Kind

    // MARK: Hands

    enum Finger: CaseIterable {
        case index
        case middle
        case ring
        case little

        var tip: Joint {
            switch self {
            case .index:
                return .indexTip
            case .middle:
                return .middleTip
            case .ring:
                return .ringTip
            case .little:
                return .littleTip
            }
        }

        var pip: Joint {
            switch self {
            case .index:
                return .indexPIP
            case .middle:
                return .middlePIP
            case .ring:
                return .ringPIP
            case .little:
                return .littlePIP
            }
        }

        var mcp: Joint {
            switch self {
            case .index:
                return .indexMCP
            case .middle:
                return .middleMCP
            case .ring:
                return .ringMCP
            case .little:
                return .littleMCP
            }
        }
    }

    enum FingerState: Equatable {
        case extended
        case curled
        /// Half bent, or not seen well enough to say.
        case unknown
    }

    struct Hand {
        /// The joints Vision is reasonably sure of, in pixels (y up).
        let points: [Joint: CGPoint]
        let wrist: CGPoint
        /// The hand's scale: its longest wrist-to-knuckle distance.
        let palm: CGFloat

        init?(points: [Joint: CGPoint]) {
            guard let wrist = points[.wrist] else {
                return nil
            }
            let knuckles = Finger.allCases.compactMap { points[$0.mcp] }
            guard knuckles.count >= 2, let palm = knuckles.map({ ReactionSigns.distance(wrist, $0) }).max(), palm > 1.0 else {
                return nil
            }
            self.points = points
            self.wrist = wrist
            self.palm = palm
        }

        init?(_ observation: VNHumanHandPoseObservation, size: CGSize) {
            guard let recognized = try? observation.recognizedPoints(.all) else {
                return nil
            }
            var points: [Joint: CGPoint] = [:]
            for (joint, point) in recognized where point.confidence >= 0.25 {
                points[joint] = CGPoint(x: point.location.x * size.width, y: point.location.y * size.height)
            }
            self.init(points: points)
        }

        subscript(_ joint: Joint) -> CGPoint? {
            return self.points[joint]
        }

        var centre: CGPoint {
            return ReactionSigns.mean(Array(self.points.values))
        }

        /// Stretched out (reaching well past its middle joint, nearly straight), curled in (its tip back towards
        /// the wrist — or hidden in the fist), or neither.
        func state(_ finger: Finger) -> FingerState {
            guard let pip = self[finger.pip] else {
                return .unknown
            }
            guard let tip = self[finger.tip] else {
                return .curled
            }
            let reach = ReactionSigns.distance(self.wrist, tip) / max(ReactionSigns.distance(self.wrist, pip), 1.0)
            if reach < 1.0 {
                return .curled
            }
            if reach > 1.12, let mcp = self[finger.mcp], ReactionSigns.straightness(mcp, pip, tip) > 0.75 {
                return .extended
            }
            return .unknown
        }

        /// The thumb stands out from the hand, nearly straight.
        var thumbOut: Bool {
            guard let tip = self[.thumbTip], let ip = self[.thumbIP], let mp = self[.thumbMP], let indexMCP = self[.indexMCP] else {
                return false
            }
            return ReactionSigns.distance(tip, indexMCP) > 0.6 * self.palm && ReactionSigns.straightness(mp, ip, tip) > 0.5
        }
    }

    /// One hand's sign, and where it bursts from (pixels, y up). `minimumPalm`: smaller hands (far away) don't
    /// count; an open hand must be nearer still, as it is so easily shown by chance.
    static func sign(_ hand: Hand, minimumPalm: CGFloat) -> (kind: Kind, point: CGPoint)? {
        guard hand.palm >= minimumPalm else {
            return nil
        }
        if let point = self.thumb(hand, up: true) {
            return (.like, point)
        }
        if let point = self.thumb(hand, up: false) {
            return (.dislike, point)
        }
        let index = hand.state(.index)
        let middle = hand.state(.middle)
        let ring = hand.state(.ring)
        let little = hand.state(.little)

        // ✌️ index and middle finger stretched and apart (at an angle, not side by side), the others in, roughly
        // upwards.
        if index == .extended, middle == .extended, ring == .curled, little != .extended, !hand.thumbOut, let indexTip = hand[.indexTip], let middleTip = hand[.middleTip], let indexMCP = hand[.indexMCP], let middleMCP = hand[.middleMCP] {
            let a = CGPoint(x: indexTip.x - indexMCP.x, y: indexTip.y - indexMCP.y)
            let b = CGPoint(x: middleTip.x - middleMCP.x, y: middleTip.y - middleMCP.y)
            let apart = (a.x * b.x + a.y * b.y) / max(hypot(a.x, a.y) * hypot(b.x, b.y), 1.0) < 0.978
            let direction = CGPoint(x: a.x + b.x, y: a.y + b.y)
            if apart, self.distance(indexTip, middleTip) > 0.28 * hand.palm, direction.y > 0.3 * hypot(direction.x, direction.y) {
                return (.peace, self.mean([indexTip, middleTip, hand.wrist]))
            }
        }

        // 🤘 index and little finger stretched, middle and ring curled in.
        if index == .extended, little == .extended, middle == .curled, ring == .curled {
            return (.rock, hand.centre)
        }

        // 👌 thumb and index fingertips touching in a ring, the other fingers not curled in (fanned out, they are
        // seldom quite straight).
        if let thumbTip = hand[.thumbTip], let indexTip = hand[.indexTip], self.distance(thumbTip, indexTip) < 0.3 * hand.palm, middle != .curled, ring != .curled, little != .curled, [middle, ring, little].contains(.extended) || hand[.middleTip] != nil {
            // (The ring is open: the index finger's middle joint stays clear of the thumb.)
            if let indexPIP = hand[.indexPIP], self.distance(indexPIP, thumbTip) > 0.25 * hand.palm {
                return (.ok, CGPoint(x: (thumbTip.x + indexTip.x) / 2.0, y: (thumbTip.y + indexTip.y) / 2.0))
            }
        }

        // 👋 an open hand: every finger stretched and spread, fingers up — and near the camera. (The thumb as it
        // may be: held up to the camera it often lies along the palm.)
        if index == .extended, middle == .extended, ring == .extended, little == .extended, hand.palm >= minimumPalm * 1.7, let indexTip = hand[.indexTip], let littleTip = hand[.littleTip], let middleTip = hand[.middleTip] {
            let up = CGPoint(x: middleTip.x - hand.wrist.x, y: middleTip.y - hand.wrist.y)
            if self.distance(indexTip, littleTip) > 0.8 * hand.palm, up.y > 0.7 * hypot(up.x, up.y) {
                return (.wave, hand.centre)
            }
        }
        return nil
    }

    /// A thumbs-up (or down): the thumb long, straight and pointing up (down), standing clear above (below) a
    /// fist whose fingers are curled in — no fingertip much farther from the wrist than its middle joint.
    static func thumb(_ hand: Hand, up: Bool) -> CGPoint? {
        guard let tip = hand[.thumbTip], let ip = hand[.thumbIP], let mp = hand[.thumbMP] else {
            return nil
        }
        let thumb = CGPoint(x: tip.x - mp.x, y: tip.y - mp.y)
        let length = hypot(thumb.x, thumb.y)
        guard length > 0.4 * hand.palm, (up ? thumb.y : -thumb.y) > 0.76 * length, self.straightness(mp, ip, tip) > 0.5 else {
            return nil
        }
        var fist = Finger.allCases.compactMap { hand[$0.mcp] }
        var curled = 0
        for finger in Finger.allCases {
            guard let pip = hand[finger.pip] else {
                continue
            }
            fist.append(pip)
            guard let fingerTip = hand[finger.tip] else {
                curled += 1
                continue
            }
            if self.distance(hand.wrist, fingerTip) > 1.15 * self.distance(hand.wrist, pip) {
                return nil
            }
            fist.append(fingerTip)
            curled += 1
        }
        guard curled >= 3 else {
            return nil
        }
        if up {
            guard let top = fist.map(\.y).max(), tip.y > top + 0.2 * hand.palm else {
                return nil
            }
        } else {
            guard let bottom = fist.map(\.y).min(), tip.y < bottom - 0.2 * hand.palm else {
                return nil
            }
        }
        return self.mean(fist + [hand.wrist, mp, ip, tip])
    }

    /// Two hands together: 🫶 a heart (index fingertips meeting above, thumb tips below, the hands either side of
    /// it) or 🙏 palms pressed together (fingertips and wrists together, fingers up).
    static func sign(_ a: Hand, _ b: Hand, minimumPalm: CGFloat) -> (kind: Kind, point: CGPoint)? {
        guard a.palm >= minimumPalm, b.palm >= minimumPalm else {
            return nil
        }
        let palm = (a.palm + b.palm) / 2.0
        if let ai = a[.indexTip], let bi = b[.indexTip], let at = a[.thumbTip], let bt = b[.thumbTip] {
            let top = CGPoint(x: (ai.x + bi.x) / 2.0, y: (ai.y + bi.y) / 2.0)
            let bottom = CGPoint(x: (at.x + bt.x) / 2.0, y: (at.y + bt.y) / 2.0)
            if self.distance(ai, bi) < 0.45 * palm, self.distance(at, bt) < 0.45 * palm, top.y - bottom.y > 0.5 * palm, (a.wrist.x - top.x) * (b.wrist.x - top.x) < 0.0 {
                return (.heartHands, CGPoint(x: (top.x + bottom.x) / 2.0, y: (top.y + bottom.y) / 2.0))
            }
        }
        if let am = a[.middleTip], let bm = b[.middleTip], self.distance(am, bm) < 0.4 * palm, self.distance(a.wrist, b.wrist) < 0.8 * palm, a.state(.middle) == .extended, b.state(.middle) == .extended {
            let upA = CGPoint(x: am.x - a.wrist.x, y: am.y - a.wrist.y)
            let upB = CGPoint(x: bm.x - b.wrist.x, y: bm.y - b.wrist.y)
            if upA.y > 0.6 * hypot(upA.x, upA.y), upB.y > 0.6 * hypot(upB.x, upB.y) {
                return (.pray, self.mean([a.centre, b.centre]))
            }
        }
        return nil
    }

    // MARK: Faces

    /// The mouth, measured against the face (Vision's face box: square, about forehead to chin; a mouth at rest
    /// is ~0.28 of its width, lips just parted open ~0.045 of its height).
    struct Mouth {
        /// Mouth width over face width.
        let width: CGFloat
        /// The lips' inner opening, over face height.
        let opening: CGFloat
        /// How far the corners sit above the middle of the lips, over face height (a smile lifts them).
        let lift: CGFloat
        /// The middle of the mouth (pixels, y up).
        let centre: CGPoint

        init(face: CGRect, outerLips: [CGPoint], innerLips: [CGPoint]) {
            let outer = ReactionSigns.bounds(outerLips)
            let inner = ReactionSigns.bounds(innerLips)
            self.width = outer.width / max(face.width, 1.0)
            self.opening = inner.height / max(face.height, 1.0)
            let left = outerLips.min(by: { $0.x < $1.x }) ?? .zero
            let right = outerLips.max(by: { $0.x < $1.x }) ?? .zero
            self.lift = ((left.y + right.y) / 2.0 - outer.midY) / max(face.height, 1.0)
            self.centre = CGPoint(x: outer.midX, y: outer.midY)
        }

        init?(_ observation: VNFaceObservation, size: CGSize) {
            guard let landmarks = observation.landmarks, let outer = landmarks.outerLips, let inner = landmarks.innerLips, outer.pointCount >= 6, inner.pointCount >= 4 else {
                return nil
            }
            let box = observation.boundingBox
            let face = CGRect(x: box.minX * size.width, y: box.minY * size.height, width: box.width * size.width, height: box.height * size.height)
            self.init(face: face, outerLips: outer.pointsInImage(imageSize: size), innerLips: inner.pointsInImage(imageSize: size))
        }
    }

    /// A mouth at rest, before this face's own is known (measured on real faces).
    static let restingMouthWidth: CGFloat = 0.28

    /// 😂 a real laugh — the mouth wide open (about twice as open as a smile's parted lips) and stretched well
    /// past its width at rest, its corners up. A smile, even with the lips parted, talking and an "O" don't count.
    static func expression(_ mouth: Mouth, restingWidth: CGFloat?) -> Kind? {
        let rest = restingWidth ?? self.restingMouthWidth
        if mouth.opening > 0.11, mouth.width > max(0.34, rest * 1.15), mouth.lift > 0.0 {
            return .laugh
        }
        return nil
    }

    // MARK: Geometry

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        return hypot(a.x - b.x, a.y - b.y)
    }

    /// How straight a joint chain is: the cosine of the bend at `b` (1 = straight).
    static func straightness(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
        let u = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let v = CGPoint(x: c.x - b.x, y: c.y - b.y)
        let lengths = hypot(u.x, u.y) * hypot(v.x, v.y)
        guard lengths > 0.0 else {
            return 0.0
        }
        return (u.x * v.x + u.y * v.y) / lengths
    }

    static func mean(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else {
            return .zero
        }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    static func bounds(_ points: [CGPoint]) -> CGRect {
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(), let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else {
            return .zero
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

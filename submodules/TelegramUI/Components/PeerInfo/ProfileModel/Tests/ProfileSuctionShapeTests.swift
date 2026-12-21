import CoreGraphics
import XCTest
@testable import ProfileModel

/// The avatar's suck-in into the Dynamic Island as paths (ProfileScreen/CLAUDE.md, "The suck-in into the island"):
/// the island's capsule and a neck in black, the avatar's shape and the hole it leaves, each with the same elements at
/// every step, so the header's bake interpolates them. The avatar is a circle, or a forum's rounded square (its corner
/// half its half side: `cornerFraction` 0.5 here), each with its own neck (`ProfileSuctionNeck.table`,
/// `roundedSquareTable`).
final class ProfileSuctionShapeTests: XCTestCase {
    private let size = CGSize(width: 402.0, height: 300.0)
    /// The real header on an iPhone 18 Pro (Simulator B): its island (`DeviceMetrics`, measured in the simulator), and the 120 pt
    /// avatar 136 pt down (`rowCenterY` 86 + 50).
    private let island = CGRect(x: 153.667, y: 14.0, width: 94.667, height: 36.667)
    private let restCenter = CGPoint(x: 201.0, y: 136.0)
    private let restRadius: CGFloat = 60.0

    /// The avatar at `suction`, as `profileCollapse` moves it: toward the island's centre, shrinking.
    private func avatar(_ suction: CGFloat) -> (center: CGPoint, radius: CGFloat) {
        let center = CGPoint(x: self.restCenter.x + (self.island.midX - self.restCenter.x) * suction, y: self.restCenter.y + (self.island.midY - self.restCenter.y) * suction)
        return (center, self.restRadius * pow(max(0.0, 1.0 - suction), 0.85))
    }

    /// Core Animation interpolates two paths only when their elements match one for one, types included.
    private func elementTypes(_ path: CGPath) -> [CGPathElementType] {
        var types: [CGPathElementType] = []
        path.applyWithBlock { element in
            types.append(element.pointee.type)
        }
        return types
    }

    /// The neck's table for an avatar whose corner is `cornerFraction` of its half side: the circle at 1, else a forum's.
    private func shape(_ cornerFraction: CGFloat) -> ProfileSuctionAvatarShape {
        return cornerFraction < 1.0 ? .roundedSquare : .circle
    }

    private func paths(_ suction: CGFloat, cornerFraction: CGFloat, island: CGRect? = nil) -> ProfileSuctionPaths {
        let (center, radius) = self.avatar(suction)
        return profileSuctionPaths(size: self.size, island: island ?? self.island, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius * cornerFraction, neck: profileSuctionNeck(suction: suction, avatar: self.shape(cornerFraction)), screenScale: 3.0)
    }

    /// The signed distance to the rounded square around `center` (half side `r`, corner `corner`; a circle at `r`):
    /// negative inside.
    private func distance(_ p: CGPoint, center: CGPoint, r: CGFloat, corner: CGFloat) -> CGFloat {
        let c = max(0.0, min(corner, r))
        let qx = abs(p.x - center.x) - (r - c)
        let qy = abs(p.y - center.y) - (r - c)
        return hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - c
    }

    /// The rounded square's outward normal at `p`, if `p` lies on its outline (within 0.01 pt): from its geometry, not
    /// from the code under test.
    private func outlineNormal(_ p: CGPoint, center: CGPoint, r: CGFloat, corner: CGFloat) -> CGPoint? {
        guard abs(self.distance(p, center: center, r: r, corner: corner)) < 0.01 else {
            return nil
        }
        let c = max(0.0, min(corner, r))
        let dx = p.x - center.x
        let dy = p.y - center.y
        let qx = max(abs(dx) - (r - c), 0.0)
        let qy = max(abs(dy) - (r - c), 0.0)
        if qx > 0.0 && qy > 0.0 {
            let length = hypot(qx, qy)
            return CGPoint(x: (dx < 0.0 ? -qx : qx) / length, y: (dy < 0.0 ? -qy : qy) / length)
        } else if qy > 0.0 {
            return CGPoint(x: 0.0, y: dy < 0.0 ? -1.0 : 1.0)
        } else {
            return CGPoint(x: dx < 0.0 ? -1.0 : 1.0, y: 0.0)
        }
    }

    /// The neck's two sides (the second subpath's curves): the right one from its foot to the avatar, the left one from
    /// the avatar to its foot, each as (start, control 1, control 2, end).
    private func neckSides(_ path: CGPath) -> [[CGPoint]] {
        var sides: [[CGPoint]] = []
        var current = CGPoint()
        var subpath = 0
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                subpath += 1
                current = points[0]
            case .addLineToPoint:
                current = points[0]
            case .addQuadCurveToPoint:
                current = points[1]
            case .addCurveToPoint:
                if subpath == 2 {
                    sides.append([current, points[0], points[1], points[2]])
                }
                current = points[2]
            case .closeSubpath:
                break
            @unknown default:
                break
            }
        }
        return sides
    }

    private func cubic(_ c: [CGPoint], _ t: CGFloat) -> CGPoint {
        let u = 1.0 - t
        let a = u * u * u
        let b = 3.0 * u * u * t
        let d = 3.0 * u * t * t
        let e = t * t * t
        return CGPoint(x: a * c[0].x + b * c[1].x + d * c[2].x + e * c[3].x, y: a * c[0].y + b * c[1].y + d * c[2].y + e * c[3].y)
    }

    func test_theElementCountNeverChanges() {
        for cornerFraction in [1.0, 0.5] as [CGFloat] {
            let first = self.paths(0.0, cornerFraction: cornerFraction)
            for suction in stride(from: 0.0 as CGFloat, through: 1.0, by: 0.05) {
                let paths = self.paths(suction, cornerFraction: cornerFraction)
                XCTAssertEqual(self.elementTypes(paths.black), self.elementTypes(first.black), "black at \(suction), corner \(cornerFraction)")
                XCTAssertEqual(self.elementTypes(paths.avatar), self.elementTypes(first.avatar), "avatar at \(suction), corner \(cornerFraction)")
                XCTAssertEqual(self.elementTypes(paths.hole), self.elementTypes(first.hole), "hole at \(suction), corner \(cornerFraction)")
            }
        }
    }

    func test_apartTheNeckHasNoArea() {
        let center = CGPoint(x: 201.0, y: 120.0)
        let paths = profileSuctionPaths(size: self.size, island: self.island, avatarCenter: center, avatarRadius: 50.0, avatarCornerRadius: 50.0, neck: ProfileSuctionNeck(islandSpread: 0.0, avatarSpread: 0.0, islandHandle: 0.0, avatarHandle: 0.0), screenScale: 3.0)
        // Just off the centre line: a zero-width outline lies on it, and a point on an edge may count as inside.
        let midGapY = (self.island.maxY + (center.y - 50.0)) / 2.0
        XCTAssertFalse(paths.black.contains(CGPoint(x: 201.25, y: midGapY)))
        XCTAssertFalse(paths.black.contains(CGPoint(x: 200.75, y: midGapY)))
    }

    func test_metTheShapeIsConnected() {
        // The avatar 20 pt below the island.
        let radius: CGFloat = 30.0
        let center = CGPoint(x: 201.0, y: self.island.maxY + 20.0 + radius)
        let paths = profileSuctionPaths(size: self.size, island: self.island, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: ProfileSuctionNeck(islandSpread: 0.8, avatarSpread: 0.6, islandHandle: 0.4, avatarHandle: 0.5), screenScale: 3.0)
        XCTAssertTrue(paths.black.contains(CGPoint(x: 201.0, y: self.island.maxY + 10.0)))
    }

    func test_theHoleLeavesTheAvatarOut() {
        let (center, radius) = self.avatar(0.4)
        let paths = profileSuctionPaths(size: self.size, island: self.island, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: profileSuctionNeck(suction: 0.4), screenScale: 3.0)
        XCTAssertFalse(paths.hole.contains(center, using: .evenOdd))
        XCTAssertTrue(paths.hole.contains(CGPoint(x: center.x + radius + 5.0, y: center.y), using: .evenOdd))
    }

    /// The black stops at the photo's edge, as the shader's did: masked 0.5 pt inside it, it laid a 0.5 pt black ring
    /// on the photo under the neck, which ended where the neck ends and made the neck's tapering sides read as ~1 pt
    /// lines along the photo (the user, 2026-11-17). Where black meets the photo the shared edge pixels only darken.
    func test_theBlackStopsAtThePhotosEdge() {
        let (center, radius) = self.avatar(0.45)
        let paths = profileSuctionPaths(size: self.size, island: self.island, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: profileSuctionNeck(suction: 0.45), screenScale: 3.0)
        for angle in stride(from: 0.0 as CGFloat, to: 2.0 * CGFloat.pi, by: CGFloat.pi / 8.0) {
            let inside = CGPoint(x: center.x + (radius - 0.25) * sin(angle), y: center.y - (radius - 0.25) * cos(angle))
            let outside = CGPoint(x: center.x + (radius + 0.25) * sin(angle), y: center.y - (radius + 0.25) * cos(angle))
            XCTAssertFalse(paths.hole.contains(inside, using: .evenOdd), "0.25 pt inside at \(angle)")
            XCTAssertTrue(paths.hole.contains(outside, using: .evenOdd), "0.25 pt outside at \(angle)")
        }
    }

    /// The darkening is masked to the avatar grown by half a display pixel (the user, 2026-11-17): at the shape exactly,
    /// the photo's anti-aliased edge pixels were darkened only partly and showed a light rim under the island's shade.
    /// The black's hole still stops at the photo's exact edge (`test_theBlackStopsAtThePhotosEdge`).
    func test_theDarkeningsMaskReachesHalfAPixelPastThePhoto() {
        let (center, radius) = self.avatar(0.45)
        let paths = profileSuctionPaths(size: self.size, island: self.island, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: profileSuctionNeck(suction: 0.45), screenScale: 3.0)
        let half: CGFloat = 0.5 / 3.0
        for angle in stride(from: 0.0 as CGFloat, to: 2.0 * CGFloat.pi, by: CGFloat.pi / 8.0) {
            let within = CGPoint(x: center.x + (radius + half - 0.03) * sin(angle), y: center.y - (radius + half - 0.03) * cos(angle))
            let beyond = CGPoint(x: center.x + (radius + half + 0.03) * sin(angle), y: center.y - (radius + half + 0.03) * cos(angle))
            XCTAssertTrue(paths.avatar.contains(within), "within half a pixel at \(angle)")
            XCTAssertFalse(paths.avatar.contains(beyond), "past half a pixel at \(angle)")
        }
    }

    /// A notch, or the stand-in pill without a Dynamic Island: wide and short.
    func test_aWideShortIslandStillFormsTheNeck() {
        let notch = CGRect(x: 86.0, y: 0.0, width: 230.0, height: 30.0)
        let first = self.paths(0.0, cornerFraction: 1.0, island: notch)
        let later = self.paths(0.6, cornerFraction: 1.0, island: notch)
        XCTAssertEqual(self.elementTypes(later.black), self.elementTypes(first.black))
        let radius: CGFloat = 30.0
        let center = CGPoint(x: 201.0, y: notch.maxY + 20.0 + radius)
        let met = profileSuctionPaths(size: self.size, island: notch, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: ProfileSuctionNeck(islandSpread: 0.8, avatarSpread: 0.6, islandHandle: 0.4, avatarHandle: 0.5), screenScale: 3.0)
        XCTAssertTrue(met.black.contains(CGPoint(x: 201.0, y: notch.maxY + 10.0)))
    }

    /// On a notch the island's black stays inside the notch until the neck forms. The iPhone 16e's notch, fitted to its
    /// simulator's screen mask (iOS 27, 2026-11-26): a body 161.66 pt wide centred on the 390 pt screen, its bottom at
    /// 33.67, its bottom corners 22.9 pt arcs (larger than half its height). Its cutout as `DeviceMetrics` gives it, a
    /// capsule of the notch's height poked out of those corners.
    func test_aNotchsIslandStaysInsideTheNotch() {
        let size = CGSize(width: 390.0, height: 300.0)
        let cutout = CGRect(x: 343.0 / 3.0, y: 0.0, width: 484.0 / 3.0, height: 101.0 / 3.0)
        let bodyHalfWidth: CGFloat = 161.66 / 2.0
        let maskRadius: CGFloat = 22.9
        func notchHalfWidth(_ y: CGFloat) -> CGFloat {
            let cornerTop = cutout.maxY - maskRadius
            if y <= cornerTop {
                return bodyHalfWidth
            }
            let dy = y - cornerTop
            return bodyHalfWidth - maskRadius + (maskRadius * maskRadius - dy * dy).squareRoot()
        }
        func blackOutside(_ islandCornerRadius: CGFloat?, suction: CGFloat) -> Int {
            let center = CGPoint(x: 195.0 + (cutout.midX - 195.0) * suction, y: 136.0 + (cutout.midY - 136.0) * suction)
            let radius = self.restRadius * pow(max(0.0, 1.0 - suction), 0.85)
            let black = profileSuctionPaths(size: size, island: cutout, islandCornerRadius: islandCornerRadius, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: profileSuctionNeck(suction: suction), screenScale: 3.0).black
            var outside = 0
            // Pixel centres above the notch's bottom; off the centre line x 195, where a neck not formed yet is a
            // zero-width outline (`test_apartTheNeckHasNoArea`).
            for x in stride(from: 1.0 / 6.0 as CGFloat, through: size.width, by: 1.0 / 3.0) {
                for y in stride(from: 1.0 / 6.0 as CGFloat, to: cutout.maxY, by: 1.0 / 3.0) where black.contains(CGPoint(x: x, y: y)) {
                    // A pixel's tolerance for the fit.
                    if abs(x - 195.0) > notchHalfWidth(y) + 1.0 / 3.0 {
                        outside += 1
                    }
                }
            }
            return outside
        }
        for suction in [0.0, 0.1, 0.2, 0.29] as [CGFloat] {
            XCTAssertEqual(blackOutside(23.0, suction: suction), 0, "black beside the notch at \(suction)")
        }
        XCTAssertGreaterThan(blackOutside(nil, suction: 0.0), 0, "a capsule pokes out of the notch's corners")

        // The black still reaches the notch's bottom across its flat part, where the neck leaves it.
        let black = profileSuctionPaths(size: size, island: cutout, islandCornerRadius: 23.0, avatarCenter: CGPoint(x: 195.0, y: 136.0), avatarRadius: 60.0, avatarCornerRadius: 60.0, neck: profileSuctionNeck(suction: 0.0), screenScale: 3.0).black
        for x in [140.0, 195.0 - 20.0, 250.0] as [CGFloat] {
            XCTAssertTrue(black.contains(CGPoint(x: x, y: cutout.maxY - 0.25)), "at x \(x)")
        }
    }

    /// The element count is the same with a notch's outline (the bake interpolates the paths).
    func test_aNotchsOutlineKeepsTheElementCount() {
        let cutout = CGRect(x: 343.0 / 3.0, y: 0.0, width: 484.0 / 3.0, height: 101.0 / 3.0)
        func black(_ suction: CGFloat) -> CGPath {
            let center = CGPoint(x: 195.0 + (cutout.midX - 195.0) * suction, y: 136.0 + (cutout.midY - 136.0) * suction)
            let radius = self.restRadius * pow(max(0.0, 1.0 - suction), 0.85)
            return profileSuctionPaths(size: CGSize(width: 390.0, height: 300.0), island: cutout, islandCornerRadius: 23.0, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: profileSuctionNeck(suction: suction), screenScale: 3.0).black
        }
        let first = self.elementTypes(black(0.0))
        XCTAssertEqual(first, self.elementTypes(self.paths(0.0, cornerFraction: 1.0).black))
        for suction in stride(from: 0.0 as CGFloat, through: 1.0, by: 0.05) {
            XCTAssertEqual(self.elementTypes(black(suction)), first, "at \(suction)")
        }
    }

    /// Without a cutout the stand-in pill is just above the screen's top (`profileIslandRect`): nothing black shows on
    /// the screen until the neck, which then reaches up to the screen's edge (the user, 2026-11-18: the pill drawn at the
    /// top showed as a line, as if there were a notch; without the black there was no suck-in at all).
    func test_aStandInPillNeverPeeksFromTheTop() {
        guard let pill = profileIslandRect(cutout: nil, statusBarHeight: 24.0, reachesScreenTop: true, bandMinX: 0.0, bandWidth: self.size.width) else {
            return XCTFail("No stand-in")
        }
        func paths(_ suction: CGFloat) -> (paths: ProfileSuctionPaths, center: CGPoint, radius: CGFloat) {
            let center = CGPoint(x: self.restCenter.x + (pill.midX - self.restCenter.x) * suction, y: self.restCenter.y + (pill.midY - self.restCenter.y) * suction)
            let radius = self.restRadius * pow(max(0.0, 1.0 - suction), 0.85)
            return (profileSuctionPaths(size: self.size, island: pill, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius, neck: profileSuctionNeck(suction: suction), screenScale: 3.0), center, radius)
        }
        for suction in [0.0, 0.1, 0.2, 0.29] as [CGFloat] {
            let black = paths(suction).paths.black
            var shown = 0
            // Off the avatar's centre line (x 201): apart, the neck is a zero-width outline on it, which fills nothing
            // (`test_apartTheNeckHasNoArea`) but whose points may count as inside.
            for x in stride(from: 0.5 as CGFloat, through: self.size.width, by: 1.0) {
                for y in stride(from: 0.25 as CGFloat, through: 60.0, by: 1.0) where black.contains(CGPoint(x: x, y: y)) {
                    shown += 1
                }
            }
            XCTAssertEqual(shown, 0, "black on the screen at \(suction)")
        }
        let joined = paths(0.5)
        XCTAssertTrue(joined.paths.black.contains(CGPoint(x: pill.midX, y: 0.25)), "the neck reaches the screen's edge")
        XCTAssertTrue(joined.paths.black.contains(CGPoint(x: pill.midX, y: (joined.center.y - joined.radius) / 2.0)), "the neck spans the gap")
    }

    /// One contour cannot part in two: a neck before the shapes join pinched to a point and drew a hairline from the
    /// island to the avatar on Simulator B. It stays collapsed until the shader's shapes join (suction 0.299 on Simulator B's island),
    /// then starts where the shader's does, its foot already 31 pt out (the final review: the table had been measured on
    /// a 126 × 37 island, the 16 Pro's, and joined at 0.3205 there).
    func test_beforeTheShapesJoinThereIsNoNeck() {
        let none = ProfileSuctionNeck(islandSpread: 0.0, avatarSpread: 0.0, islandHandle: 0.0, avatarHandle: 0.0)
        // A forum's square joins at the same suction: above its top's middle it is as far from the island as the circle.
        for shape in [ProfileSuctionAvatarShape.circle, .roundedSquare] {
            for suction in [0.1, 0.25, 0.29, 0.298] as [CGFloat] {
                XCTAssertEqual(profileSuctionNeck(suction: suction, avatar: shape), none, "\(shape) at \(suction)")
            }
            XCTAssertGreaterThan(profileSuctionNeck(suction: 0.299, avatar: shape).islandSpread, 0.5)
            XCTAssertGreaterThan(profileSuctionNeck(suction: 0.299, avatar: shape).islandHandle, 0.1)
            XCTAssertGreaterThan(profileSuctionNeck(suction: 0.299, avatar: shape).avatarHandle, 0.1)
        }
    }

    /// The neck read as a third shape between the island and the avatar (the user, 2026-11-17): its sides met both at
    /// an angle. Each side now leaves the island along its outline and reaches the avatar along its circle, as the
    /// shader's smooth minimum blends into both: a curve's first handle points along the outline it starts on (the
    /// direction the shape's outline runs, clockwise) and its last handle along the outline it ends on.
    func test_theNeckLeavesTheIslandAndMeetsTheAvatarAlongTheirOutlines() {
        self.assertTheNeckRunsAlongTheOutlines(cornerFraction: 1.0)
    }

    /// A forum's rounded square has its own neck (the product owner, 2026-12-08): with the circle's it met the circle
    /// inside the square and crossed the square's edge at an angle. Each side reaches the square along its actual outline
    /// (its top edge, corners and sides at the current size), where the black's hole flips: the side ends on the photo's
    /// edge. A crisp, non-tangent tip into the photo read as a notch (the user, 2026-11-17).
    func test_aForumsNeckLeavesTheIslandAndMeetsTheSquareAlongTheirOutlines() {
        self.assertTheNeckRunsAlongTheOutlines(cornerFraction: 0.5)
    }

    private func assertTheNeckRunsAlongTheOutlines(cornerFraction: CGFloat) {
        let corner = self.island.height / 2.0
        let halfStraight = self.island.width / 2.0 - corner
        for suction in [0.299, 0.3, 0.31, 0.35, 0.4, 0.45, 0.5, 0.55, 0.6, 0.65, 0.7, 0.75, 0.8, 0.85] as [CGFloat] {
            let (center, radius) = self.avatar(suction)
            let avatarCorner = radius * cornerFraction
            let paths = profileSuctionPaths(size: self.size, island: self.island, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: avatarCorner, neck: profileSuctionNeck(suction: suction, avatar: self.shape(cornerFraction)), screenScale: 3.0)
            // The outline's clockwise direction at a point of the avatar's outline or of the capsule.
            func tangent(_ p: CGPoint) -> CGPoint {
                if let normal = self.outlineNormal(p, center: center, r: radius, corner: avatarCorner) {
                    // The black stops at the photo's edge right there: the hole (outside the avatar) flips across it.
                    XCTAssertTrue(paths.hole.contains(CGPoint(x: p.x + normal.x * 0.05, y: p.y + normal.y * 0.05), using: .evenOdd), "outside the avatar at the side's end, \(suction), corner \(cornerFraction)")
                    XCTAssertFalse(paths.hole.contains(CGPoint(x: p.x - normal.x * 0.05, y: p.y - normal.y * 0.05), using: .evenOdd), "inside the avatar at the side's end, \(suction), corner \(cornerFraction)")
                    return CGPoint(x: -normal.y, y: normal.x)
                }
                if abs(p.y - self.island.maxY) < 0.01 && abs(p.x - self.island.midX) <= halfStraight + 0.01 {
                    return CGPoint(x: -1.0, y: 0.0)
                }
                let end = CGPoint(x: self.island.midX + (p.x > self.island.midX ? halfStraight : -halfStraight), y: self.island.midY)
                XCTAssertEqual(hypot(p.x - end.x, p.y - end.y), corner, accuracy: 0.01, "an end of the neck off both shapes at \(suction), corner \(cornerFraction)")
                return CGPoint(x: -(p.y - end.y), y: p.x - end.x)
            }
            func assertAlong(_ handle: CGPoint, _ direction: CGPoint, _ what: String) {
                let length = hypot(handle.x, handle.y)
                XCTAssertGreaterThan(length, 0.01, "\(what) has no handle at \(suction), corner \(cornerFraction)")
                let d = hypot(direction.x, direction.y)
                let cross = (handle.x * direction.y - handle.y * direction.x) / (length * d)
                let dot = (handle.x * direction.x + handle.y * direction.y) / (length * d)
                XCTAssertEqual(cross, 0.0, accuracy: 0.0001, "\(what) at \(suction), corner \(cornerFraction)")
                XCTAssertGreaterThan(dot, 0.0, "\(what) at \(suction), corner \(cornerFraction)")
            }
            var current = CGPoint()
            var subpath = 0
            var curves = 0
            paths.black.applyWithBlock { element in
                let points = element.pointee.points
                switch element.pointee.type {
                case .moveToPoint:
                    subpath += 1
                    current = points[0]
                case .addLineToPoint:
                    current = points[0]
                case .addQuadCurveToPoint:
                    current = points[1]
                case .addCurveToPoint:
                    if subpath == 2 {
                        curves += 1
                        let start = current
                        let end = points[2]
                        assertAlong(CGPoint(x: points[0].x - start.x, y: points[0].y - start.y), tangent(start), "the side's start")
                        assertAlong(CGPoint(x: end.x - points[1].x, y: end.y - points[1].y), tangent(end), "the side's end")
                    }
                    current = points[2]
                case .closeSubpath:
                    break
                @unknown default:
                    break
                }
            }
            XCTAssertEqual(curves, 2, "the neck's two sides at \(suction)")
        }
    }

    /// The photo closing over a scrolled page draws the suction on the photo's circle, up to twice the avatar's: the
    /// neck's spread, in radii, then reached past the island's ends as a flat-topped band that squared them off (the
    /// final review). The neck's feet now slide along the capsule's outline no further than its ends' outermost points,
    /// so nothing black shows past the ends above the island's middle: they stay round. (Below it the neck may reach
    /// out toward the larger circle, as the shader's blend of the two does.)
    func test_aLargerCircleKeepsTheIslandsEndsRound() {
        // A forum's photo closes as a rounded square, with its own neck.
        for cornerFraction in [1.0, 0.5] as [CGFloat] {
            for suction in [0.5, 0.6, 0.7] as [CGFloat] {
                let (center, radius) = self.avatar(suction)
                let photoRadius = radius * 2.0
                let paths = profileSuctionPaths(size: self.size, island: self.island, avatarCenter: center, avatarRadius: photoRadius, avatarCornerRadius: photoRadius * cornerFraction, neck: profileSuctionNeck(suction: suction, avatar: self.shape(cornerFraction)), screenScale: 3.0)
                for y in stride(from: self.island.minY + 0.5, through: self.island.midY - 0.5, by: 0.5) {
                    XCTAssertFalse(paths.black.contains(CGPoint(x: self.island.minX - 0.5, y: y)), "left at \(suction), y \(y), corner \(cornerFraction)")
                    XCTAssertFalse(paths.black.contains(CGPoint(x: self.island.maxX + 0.5, y: y)), "right at \(suction), y \(y), corner \(cornerFraction)")
                }
            }
        }
    }

    /// The forum's neck reaches the square only at its ends: in between, its sides never go into the photo, where the
    /// hole would cut them and the visible join would be the crossing, at an angle (with the circle's table they crossed
    /// the square's top edge 11–25 pt out). On Simulator B's island, where the table was fitted, and on a notch (the 16e's), at
    /// the avatar's own size. (On the photo's twice larger square while it closes, and over the stand-in pill late in the
    /// suck-in, the sides do go in, as the circle's go into its circle there: both tables were fitted on the avatar under
    /// an island.)
    func test_aForumsNeckNeverEntersTheSquare() {
        let notch = CGRect(x: 343.0 / 3.0, y: 0.0, width: 484.0 / 3.0, height: 101.0 / 3.0)
        let cases: [(island: CGRect, islandCornerRadius: CGFloat?, rest: CGPoint)] = [(self.island, nil, self.restCenter), (notch, 23.0, CGPoint(x: 195.0, y: 136.0))]
        for (island, islandCornerRadius, rest) in cases {
            for suction in stride(from: 0.299 as CGFloat, through: 1.0, by: 0.0025) {
                let center = CGPoint(x: rest.x + (island.midX - rest.x) * suction, y: rest.y + (island.midY - rest.y) * suction)
                let radius = self.restRadius * pow(max(0.0, 1.0 - suction), 0.85)
                let paths = profileSuctionPaths(size: self.size, island: island, islandCornerRadius: islandCornerRadius, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: radius * 0.5, neck: profileSuctionNeck(suction: suction, avatar: .roundedSquare), screenScale: 3.0)
                let sides = self.neckSides(paths.black)
                XCTAssertEqual(sides.count, 2)
                var deepest: CGFloat = 0.0
                for side in sides {
                    for i in 2 ... 98 {
                        deepest = max(deepest, -self.distance(self.cubic(side, CGFloat(i) / 100.0), center: center, r: radius, corner: radius * 0.5))
                    }
                }
                XCTAssertLessThanOrEqual(deepest, 0.05, "island \(island) at \(suction)")
            }
        }
    }

    /// The neck's right side on Simulator B at the avatar's own size: its foot and where it ends on the avatar (from the avatar's
    /// centre line; the end also as its depth below the avatar's top), its waist (the black's narrowest width between the
    /// island's bottom and the avatar's top, outside both: `greatestFiniteMagnitude` once that gap has closed), the
    /// curvature radius at its end, and the tightest one along the part of it outside both shapes.
    private func neckMeasure(_ suction: CGFloat, cornerFraction: CGFloat) -> (foot: CGFloat, waist: CGFloat, endDx: CGFloat, endBelowTop: CGFloat, endRadius: CGFloat, tightest: CGFloat) {
        let (center, radius) = self.avatar(suction)
        let corner = radius * cornerFraction
        let side = self.neckSides(self.paths(suction, cornerFraction: cornerFraction).black)[0]
        func curvatureRadius(_ t: CGFloat) -> CGFloat {
            let u = 1.0 - t
            let dx = 3.0 * u * u * (side[1].x - side[0].x) + 6.0 * u * t * (side[2].x - side[1].x) + 3.0 * t * t * (side[3].x - side[2].x)
            let dy = 3.0 * u * u * (side[1].y - side[0].y) + 6.0 * u * t * (side[2].y - side[1].y) + 3.0 * t * t * (side[3].y - side[2].y)
            let ddx = 6.0 * u * (side[2].x - 2.0 * side[1].x + side[0].x) + 6.0 * t * (side[3].x - 2.0 * side[2].x + side[1].x)
            let ddy = 6.0 * u * (side[2].y - 2.0 * side[1].y + side[0].y) + 6.0 * t * (side[3].y - 2.0 * side[2].y + side[1].y)
            let speed = hypot(dx, dy)
            return speed * speed * speed / max(1e-12, abs(dx * ddy - dy * ddx))
        }
        let capsuleCorner = self.island.height / 2.0
        let halfStraight = self.island.width / 2.0 - capsuleCorner
        var waist = CGFloat.greatestFiniteMagnitude
        var tightest = CGFloat.greatestFiniteMagnitude
        for i in 0 ... 2000 {
            let t = CGFloat(i) / 2000.0
            let p = self.cubic(side, t)
            let outsideCapsule = hypot(max(abs(p.x - self.island.midX) - halfStraight, 0.0), p.y - self.island.midY) > capsuleCorner
            guard outsideCapsule, self.distance(p, center: center, r: radius, corner: corner) > 0.0 else {
                continue
            }
            if p.y > self.island.maxY && p.y < center.y - radius {
                waist = min(waist, 2.0 * (p.x - center.x))
            }
            tightest = min(tightest, curvatureRadius(t))
        }
        return (side[0].x - center.x, waist, side[3].x - center.x, side[3].y - (center.y - radius), curvatureRadius(1.0), tightest)
    }

    /// A forum's first neck is the circle's (the user, 2026-12-08): fitted to the shader, the square joined along its
    /// whole flat top at once, a band 45 pt across meeting the square 7 pt down its corners, a wide pop beside the
    /// circle's narrow join. Right after the join its waist and feet are the circle's (within 1.2 and 2 pt), and it
    /// meets the square on its flat top.
    func test_aForumsFirstNeckIsTheCircles() {
        for suction in [0.299, 0.3007, 0.3031, 0.3063, 0.3101] as [CGFloat] {
            let square = self.neckMeasure(suction, cornerFraction: 0.5)
            let circle = self.neckMeasure(suction, cornerFraction: 1.0)
            let (_, radius) = self.avatar(suction)
            XCTAssertEqual(square.waist, circle.waist, accuracy: 1.2, "the waist at \(suction)")
            XCTAssertEqual(square.foot, circle.foot, accuracy: 2.0, "the foot at \(suction)")
            XCTAssertLessThanOrEqual(square.endDx, radius * 0.5 + 0.5, "on the flat top at \(suction)")
            XCTAssertLessThanOrEqual(square.endBelowTop, 0.05, "on the flat top at \(suction)")
        }
    }

    /// From the join until the gap closes, on a grid off the table's entries, the forum's waist only grows, no part of
    /// its sides is more than 10% tighter than the circle's at the same suction (or 4 pt; 6% at worst today), and its
    /// ends on the square are no tighter than 7.5 pt: a crisp tip into the photo read as a notch (the user, 2026-11-17), and the shader-fitted entries'
    /// sides had nearly a corner where the hole cut them (a 0.04 pt radius at the join).
    func test_aForumsNeckWidensWithoutSharpTips() {
        var lastWaist: CGFloat = 0.0
        for suction in stride(from: 0.2993 as CGFloat, to: 0.5, by: 0.0007) {
            let square = self.neckMeasure(suction, cornerFraction: 0.5)
            let circle = self.neckMeasure(suction, cornerFraction: 1.0)
            if square.waist < CGFloat.greatestFiniteMagnitude {
                XCTAssertGreaterThanOrEqual(square.waist, lastWaist - 0.01, "the waist at \(suction)")
                lastWaist = square.waist
            }
            XCTAssertGreaterThanOrEqual(square.tightest, min(circle.tightest, 4.0) * 0.9, "the tightest curve at \(suction)")
            XCTAssertGreaterThanOrEqual(square.endRadius, 7.5, "the end on the square at \(suction)")
        }
    }

    /// The circle's neck is what it was: on a circle the meeting point `avatarSpread` along the outline is the angle from
    /// its top, with the circle's tangent there (the table's 3.142, a hair past the bottom, included).
    func test_theCirclesMeetingPointIsTheAngleFromItsTop() {
        for radius in [8.5, 33.287, 44.362, 120.0] as [CGFloat] {
            for angle in stride(from: 0.0 as CGFloat, through: 3.142, by: 0.0005) {
                let meet = profileSuctionAvatarOutline(center: CGPoint(x: 201.0, y: 100.0), r: radius, corner: radius, spread: angle)
                XCTAssertEqual(meet.dx, radius * sin(angle), accuracy: 1e-9)
                XCTAssertEqual(meet.y, 100.0 - radius * cos(angle), accuracy: 1e-9)
                XCTAssertEqual(meet.direction.x, cos(angle), accuracy: 1e-9)
                XCTAssertEqual(meet.direction.y, sin(angle), accuracy: 1e-9)
            }
        }
    }

    /// Around a rounded square the meeting point walks its outline: half its top edge, the corner, the side, the lower
    /// corner, half its bottom edge, and no further.
    func test_aSquaresMeetingPointWalksItsOutline() {
        let center = CGPoint(x: 201.0, y: 100.0)
        let r: CGFloat = 40.0
        let corner: CGFloat = 20.0
        let arc = CGFloat.pi / 2.0 * 0.5
        let diagonal = CGFloat.pi / 4.0
        let checks: [(spread: CGFloat, dx: CGFloat, y: CGFloat, direction: CGPoint)] = [
            (0.0, 0.0, 60.0, CGPoint(x: 1.0, y: 0.0)),
            (0.25, 10.0, 60.0, CGPoint(x: 1.0, y: 0.0)),
            (0.5 + arc / 2.0, 20.0 + 20.0 * sin(diagonal), 80.0 - 20.0 * cos(diagonal), CGPoint(x: cos(diagonal), y: sin(diagonal))),
            (0.5 + arc + 0.5, 40.0, 100.0, CGPoint(x: 0.0, y: 1.0)),
            (1.5 + arc + arc / 2.0, 20.0 + 20.0 * sin(3.0 * diagonal), 120.0 - 20.0 * cos(3.0 * diagonal), CGPoint(x: cos(3.0 * diagonal), y: sin(3.0 * diagonal))),
            (1.5 + 2.0 * arc + 0.25, 10.0, 140.0, CGPoint(x: -1.0, y: 0.0)),
            (2.0 + 2.0 * arc, 0.0, 140.0, CGPoint(x: -1.0, y: 0.0)),
            (5.0, 0.0, 140.0, CGPoint(x: -1.0, y: 0.0))
        ]
        for check in checks {
            let meet = profileSuctionAvatarOutline(center: center, r: r, corner: corner, spread: check.spread)
            XCTAssertEqual(meet.dx, check.dx, accuracy: 1e-9, "at \(check.spread)")
            XCTAssertEqual(meet.y, check.y, accuracy: 1e-9, "at \(check.spread)")
            XCTAssertEqual(meet.direction.x, check.direction.x, accuracy: 1e-9, "at \(check.spread)")
            XCTAssertEqual(meet.direction.y, check.direction.y, accuracy: 1e-9, "at \(check.spread)")
            XCTAssertEqual(self.distance(CGPoint(x: center.x + meet.dx, y: meet.y), center: center, r: r, corner: corner), 0.0, accuracy: 1e-9, "on the outline at \(check.spread)")
        }
    }

    /// Once the avatar is inside the island, the neck's ends on the avatar are above the island's bottom: the neck ran
    /// the other way round from the capsule and, filled non-zero, cut a light wedge out of it (the final review; on the
    /// stand-in pill a 7 × 6 pt wedge). Every point of the capsule outside the avatar stays black.
    func test_insideTheIslandTheNeckNeverCutsTheBlack() {
        // Simulator B's island, and a wide short one (the stand-in pill's size, `profileIslandRect`: 126 pt wide, the status bar's
        // height; a notch is wide and short too) at the top, with an avatar drawn in from 92 pt down.
        let pill = CGRect(x: 124.5, y: 0.0, width: 126.0, height: 20.0)
        let cases: [(island: CGRect, rest: CGPoint)] = [(self.island, self.restCenter), (pill, CGPoint(x: pill.midX, y: 92.0))]
        for (island, rest) in cases {
            let corner = island.height / 2.0
            // A forum's rounded square too, with its own neck.
            for cornerFraction in [1.0, 0.5] as [CGFloat] {
                for suction in stride(from: 0.88 as CGFloat, through: 0.995, by: 0.005) {
                    let center = CGPoint(x: rest.x + (island.midX - rest.x) * suction, y: rest.y + (island.midY - rest.y) * suction)
                    let radius = self.restRadius * pow(max(0.0, 1.0 - suction), 0.85)
                    let avatarCorner = radius * cornerFraction
                    let paths = profileSuctionPaths(size: self.size, island: island, avatarCenter: center, avatarRadius: radius, avatarCornerRadius: avatarCorner, neck: profileSuctionNeck(suction: suction, avatar: self.shape(cornerFraction)), screenScale: 3.0)
                    var holes = 0
                    for x in stride(from: island.minX + 1.0, through: island.maxX - 1.0, by: 0.5) {
                        for y in stride(from: island.minY + 1.0, through: island.maxY - 1.0, by: 0.5) {
                            // Inside the capsule by at least 0.75 pt, outside the avatar by at least 1 pt.
                            let dx = max(0.0, abs(x - island.midX) - (island.width / 2.0 - corner))
                            let dy = y - island.midY
                            if (dx * dx + dy * dy).squareRoot() > corner - 0.75 {
                                continue
                            }
                            if self.distance(CGPoint(x: x, y: y), center: center, r: radius, corner: avatarCorner) < 1.0 {
                                continue
                            }
                            if !paths.black.contains(CGPoint(x: x, y: y)) {
                                holes += 1
                            }
                        }
                    }
                    XCTAssertEqual(holes, 0, "island \(island) at \(suction), corner \(cornerFraction)")
                }
            }
        }
    }

    func test_theTableInterpolatesAndClamps() {
        let tables: [(ProfileSuctionAvatarShape, [(suction: CGFloat, neck: ProfileSuctionNeck)])] = [(.circle, ProfileSuctionNeck.table), (.roundedSquare, ProfileSuctionNeck.roundedSquareTable)]
        for (shape, entries) in tables {
            XCTAssertEqual(profileSuctionNeck(suction: 0.0, avatar: shape), ProfileSuctionNeck(islandSpread: 0.0, avatarSpread: 0.0, islandHandle: 0.0, avatarHandle: 0.0))
            XCTAssertEqual(profileSuctionNeck(suction: -1.0, avatar: shape), profileSuctionNeck(suction: 0.0, avatar: shape))
            XCTAssertEqual(profileSuctionNeck(suction: 2.0, avatar: shape), profileSuctionNeck(suction: 1.0, avatar: shape))
            XCTAssertGreaterThan(entries.count, 3)
            let (a, b) = (entries[2], entries[3])
            let mid = profileSuctionNeck(suction: (a.suction + b.suction) / 2.0, avatar: shape)
            XCTAssertEqual(mid.islandSpread, (a.neck.islandSpread + b.neck.islandSpread) / 2.0, accuracy: 0.0001)
            XCTAssertEqual(mid.avatarSpread, (a.neck.avatarSpread + b.neck.avatarSpread) / 2.0, accuracy: 0.0001)
            XCTAssertEqual(mid.islandHandle, (a.neck.islandHandle + b.neck.islandHandle) / 2.0, accuracy: 0.0001)
            XCTAssertEqual(mid.avatarHandle, (a.neck.avatarHandle + b.neck.avatarHandle) / 2.0, accuracy: 0.0001)
        }
    }
}

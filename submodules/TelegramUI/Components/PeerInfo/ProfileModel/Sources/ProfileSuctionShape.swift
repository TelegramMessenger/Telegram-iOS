import CoreGraphics

/// The neck between the island and the avatar as it is drawn in (the suck-in, F §3.7), in avatar radii: each side is
/// one curve from a foot on the island's outline to a point on the avatar's edge, leaving and reaching both along their
/// outlines, as the shader it replaces blends into both shapes.
/// - `islandSpread`: how far the foot is from the centre line, measured along the capsule's outline (its straight bottom,
///   then around its end, at most to the end's outermost point);
/// - `avatarAngle`: where the side meets the avatar, in radians from its top;
/// - `islandHandle`, `avatarHandle`: the curve's handle lengths at the foot and at the avatar.
///
/// All zero: no neck.
public struct ProfileSuctionNeck: Equatable {
    public var islandSpread: CGFloat
    public var avatarAngle: CGFloat
    public var islandHandle: CGFloat
    public var avatarHandle: CGFloat

    public init(islandSpread: CGFloat, avatarAngle: CGFloat, islandHandle: CGFloat, avatarHandle: CGFloat) {
        self.islandSpread = islandSpread
        self.avatarAngle = avatarAngle
        self.islandHandle = islandHandle
        self.avatarHandle = avatarHandle
    }

    /// The neck over `suction`, fitted to the Metal shader it replaces (the smooth minimum of the island's capsule and
    /// the avatar's circle, `k` = `bridgeSoftness`) on an iPhone 18 Pro's header: its 94.67 × 36.67 island at y 14
    /// (`DeviceMetrics`) and the 120 pt avatar centred 136 pt down (`rowCenterY` 86 + `avatarCenterOffset` 50). Each
    /// entry's foot, handles and angle make the shape's right edge, row by row from the island's middle to the avatar,
    /// within 0.14–0.35 pt RMS of the shader's (0.8 pt at the join); the foot's position was smoothed over suction. The
    /// shapes join at 0.299, the foot already 31 pt out; the avatar reaches the island at 0.5; by 0.85 the neck wraps
    /// the whole avatar, and it holds that shape while the avatar goes into the island. Interpolated linearly between the
    /// entries. The neck follows the gap in points, so a device whose cutout and status bar differ sees it a little
    /// earlier or later (a 16 Pro's 126 × 37.3 island at y 13.7 joins at about 0.32).
    ///
    /// No neck before the join: one contour cannot part in two, and the shader's separate flares (a few points tall,
    /// over the last 0.05 before it) drew a hairline between the island and the avatar on K2.
    public static let table: [(suction: CGFloat, neck: ProfileSuctionNeck)] = [
        (0.0, ProfileSuctionNeck(islandSpread: 0.0, avatarAngle: 0.0, islandHandle: 0.0, avatarHandle: 0.0)),
        (0.298, ProfileSuctionNeck(islandSpread: 0.0, avatarAngle: 0.0, islandHandle: 0.0, avatarHandle: 0.0)),
        (0.299, ProfileSuctionNeck(islandSpread: 0.699, avatarAngle: 0.525, islandHandle: 0.925, avatarHandle: 0.600)),
        (0.304, ProfileSuctionNeck(islandSpread: 0.703, avatarAngle: 0.551, islandHandle: 0.725, avatarHandle: 0.575)),
        (0.309, ProfileSuctionNeck(islandSpread: 0.707, avatarAngle: 0.576, islandHandle: 0.650, avatarHandle: 0.525)),
        (0.319, ProfileSuctionNeck(islandSpread: 0.739, avatarAngle: 0.623, islandHandle: 0.450, avatarHandle: 0.600)),
        (0.35, ProfileSuctionNeck(islandSpread: 0.977, avatarAngle: 0.747, islandHandle: 0.350, avatarHandle: 0.725)),
        (0.4, ProfileSuctionNeck(islandSpread: 1.218, avatarAngle: 0.892, islandHandle: 0.425, avatarHandle: 0.700)),
        (0.45, ProfileSuctionNeck(islandSpread: 1.357, avatarAngle: 1.008, islandHandle: 0.450, avatarHandle: 0.675)),
        (0.5, ProfileSuctionNeck(islandSpread: 1.442, avatarAngle: 1.134, islandHandle: 0.425, avatarHandle: 0.650)),
        (0.55, ProfileSuctionNeck(islandSpread: 1.511, avatarAngle: 1.274, islandHandle: 0.400, avatarHandle: 0.625)),
        (0.6, ProfileSuctionNeck(islandSpread: 1.683, avatarAngle: 1.434, islandHandle: 0.425, avatarHandle: 0.675)),
        (0.65, ProfileSuctionNeck(islandSpread: 1.844, avatarAngle: 1.627, islandHandle: 0.500, avatarHandle: 0.775)),
        (0.7, ProfileSuctionNeck(islandSpread: 1.994, avatarAngle: 1.877, islandHandle: 0.575, avatarHandle: 0.950)),
        (0.75, ProfileSuctionNeck(islandSpread: 2.076, avatarAngle: 2.160, islandHandle: 0.825, avatarHandle: 1.225)),
        (0.8, ProfileSuctionNeck(islandSpread: 2.117, avatarAngle: 2.478, islandHandle: 0.975, avatarHandle: 1.100)),
        (0.85, ProfileSuctionNeck(islandSpread: 2.173, avatarAngle: 3.142, islandHandle: 1.200, avatarHandle: 1.075)),
        (1.0, ProfileSuctionNeck(islandSpread: 2.173, avatarAngle: 3.142, islandHandle: 1.200, avatarHandle: 1.075))
    ]
}

/// The table at `suction` (clamped to 0…1).
public func profileSuctionNeck(suction: CGFloat) -> ProfileSuctionNeck {
    let table = ProfileSuctionNeck.table
    let s = max(0.0, min(1.0, suction))
    guard let upperIndex = table.firstIndex(where: { $0.suction >= s }) else {
        return table[table.count - 1].neck
    }
    if upperIndex == 0 {
        return table[0].neck
    }
    let lower = table[upperIndex - 1]
    let upper = table[upperIndex]
    let t = (s - lower.suction) / max(0.0001, upper.suction - lower.suction)
    return ProfileSuctionNeck(
        islandSpread: lower.neck.islandSpread + (upper.neck.islandSpread - lower.neck.islandSpread) * t,
        avatarAngle: lower.neck.avatarAngle + (upper.neck.avatarAngle - lower.neck.avatarAngle) * t,
        islandHandle: lower.neck.islandHandle + (upper.neck.islandHandle - lower.neck.islandHandle) * t,
        avatarHandle: lower.neck.avatarHandle + (upper.neck.avatarHandle - lower.neck.avatarHandle) * t
    )
}

/// The suck-in's paths, each with the same elements at every step (the header's bake interpolates them).
public struct ProfileSuctionPaths {
    /// The island's capsule and the neck, clockwise both (they overlap under the island).
    public var black: CGPath
    /// The darkening's mask: the avatar's shape grown by half a display pixel, so the darkening covers the photo's
    /// anti-aliased edge (at the shape exactly, the edge pixels were darkened only partly and showed a light rim under
    /// the island's shade: the user, 2026-11-17).
    public var avatar: CGPath
    /// The area and the avatar's shape, for an even-odd mask: the black stops at the photo's edge, as the shader's did.
    /// (Inset 0.5 pt, it laid a 0.5 pt black ring on the photo under the neck that ended where the neck ends, and the
    /// neck's tapering sides read as ~1 pt lines along the photo: the user, 2026-11-17. Where black meets the photo the
    /// shared edge pixels only darken, so no light seam shows.)
    public var hole: CGPath
}

/// A rounded rect of `rect` with corner `corner` (clamped to half the shorter side), clockwise from the top edge, with
/// the same elements for any corner (a circle at half the side, as `profilePhotoMaskPath`).
private func addRoundedRect(_ path: CGMutablePath, _ rect: CGRect, corner: CGFloat) {
    let c = max(0.0, min(corner, rect.width / 2.0, rect.height / 2.0))
    path.move(to: CGPoint(x: rect.minX + c, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX - c, y: rect.minY))
    path.addArc(center: CGPoint(x: rect.maxX - c, y: rect.minY + c), radius: c, startAngle: -CGFloat.pi / 2.0, endAngle: 0.0, clockwise: false)
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
    path.addArc(center: CGPoint(x: rect.maxX - c, y: rect.maxY - c), radius: c, startAngle: 0.0, endAngle: CGFloat.pi / 2.0, clockwise: false)
    path.addLine(to: CGPoint(x: rect.minX + c, y: rect.maxY))
    path.addArc(center: CGPoint(x: rect.minX + c, y: rect.maxY - c), radius: c, startAngle: CGFloat.pi / 2.0, endAngle: CGFloat.pi, clockwise: false)
    path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + c))
    path.addArc(center: CGPoint(x: rect.minX + c, y: rect.minY + c), radius: c, startAngle: CGFloat.pi, endAngle: CGFloat.pi * 1.5, clockwise: false)
    path.closeSubpath()
}

/// In the suck-in area's coordinates (`size` its size): the island's capsule (`island`, radius half its shorter side),
/// or a notch's outline where `islandCornerRadius` is larger than half the island's height (its bottom corners; drawn as
/// a capsule as tall as two of them, sharing the island's bottom: its upper half is inside the notch, never seen), the
/// avatar (a rounded rect around `avatarCenter`, half side `avatarRadius`, corner `avatarCornerRadius`: the radius
/// for a circle) and the neck between them (`neck`). `screenScale`: the display's pixels per point.
///
/// The neck's sides each run from a foot on the capsule's outline (`islandSpread·r` along it from the avatar's centre
/// x, that clamped to the straight bottom; at most to the end's outermost point, so never past the island's ends) to the
/// avatar's edge at ∓`avatarAngle` from its top. Each leaves the foot along the capsule's outline and reaches the avatar
/// along its circle, its handles `islandHandle·r` and `avatarHandle·r` long: no corner where the neck meets either
/// shape (the user's report of three parts, 2026-11-17). The neck closes through the capsule, 2 pt inside the feet.
///
/// With the avatar inside the island (its meeting point above the line 1 pt over the island's bottom) the neck would
/// run the other way round from the capsule, which non-zero filling turns into a light wedge in it (the final review):
/// the meeting points stay on that line and the handles shrink to nothing over the last 2 pt, so the neck flattens.
public func profileSuctionPaths(size: CGSize, island cutout: CGRect, islandCornerRadius: CGFloat? = nil, avatarCenter: CGPoint, avatarRadius: CGFloat, avatarCornerRadius: CGFloat, neck: ProfileSuctionNeck, screenScale: CGFloat) -> ProfileSuctionPaths {
    let r = max(0.0, avatarRadius)
    let avatarRect = CGRect(x: avatarCenter.x - r, y: avatarCenter.y - r, width: r * 2.0, height: r * 2.0)

    // The outline's capsule: the island's own, or a notch's (its bottom corners round with the notch's, its sides up to
    // where the corners end: a capsule of the notch's height poked out of its corners).
    var island = cutout
    if let islandCornerRadius, islandCornerRadius * 2.0 > cutout.height {
        let height = min(islandCornerRadius, cutout.width / 2.0) * 2.0
        island = CGRect(x: cutout.minX, y: cutout.maxY - height, width: cutout.width, height: height)
    }
    let corner = min(island.width, island.height) / 2.0
    let black = CGMutablePath()
    addRoundedRect(black, island, corner: corner)

    let halfStraight = max(0.0, island.width / 2.0 - corner)
    let x0 = max(island.midX - halfStraight, min(island.midX + halfStraight, avatarCenter.x))
    // A foot `distance` along the capsule's outline from x0 toward the end on `side` (+1 right, −1 left): the point,
    // the outline's direction there heading back toward the centre line, and a point 2 pt inside the capsule.
    func foot(_ distance: CGFloat, side: CGFloat) -> (point: CGPoint, inward: CGPoint, inside: CGPoint) {
        let straight = halfStraight - side * (x0 - island.midX)
        let phi = distance <= straight ? 0.0 : min(CGFloat.pi / 2.0, (distance - straight) / max(0.0001, corner))
        let point: CGPoint
        if distance <= straight {
            point = CGPoint(x: x0 + side * distance, y: island.maxY)
        } else {
            point = CGPoint(x: island.midX + side * (halfStraight + corner * sin(phi)), y: island.midY + corner * cos(phi))
        }
        let depth = min(2.0, corner * 0.5)
        return (point, CGPoint(x: -side * cos(phi), y: sin(phi)), CGPoint(x: point.x - side * depth * sin(phi), y: point.y - depth * cos(phi)))
    }
    let left = foot(max(0.0, neck.islandSpread * r), side: -1.0)
    let right = foot(max(0.0, neck.islandSpread * r), side: 1.0)

    let sinA = sin(neck.avatarAngle)
    let cosA = cos(neck.avatarAngle)
    let floorY = island.maxY - 1.0
    let meetY = avatarCenter.y - r * cosA
    let handleScale = max(0.0, min(1.0, (meetY - floorY) / 2.0))
    let attachY = max(floorY, meetY)
    let p2 = CGPoint(x: avatarCenter.x - r * sinA, y: attachY)
    let p3 = CGPoint(x: avatarCenter.x + r * sinA, y: attachY)
    let islandHandle = neck.islandHandle * r * handleScale
    let avatarHandle = neck.avatarHandle * r * handleScale

    // Clockwise, as the capsule: up into the capsule, across, down to the right foot, the right side to the avatar,
    // back along the avatar, the left side up to the left foot.
    black.move(to: left.point)
    black.addLine(to: left.inside)
    black.addLine(to: right.inside)
    black.addLine(to: right.point)
    black.addCurve(
        to: p3,
        control1: CGPoint(x: right.point.x + islandHandle * right.inward.x, y: right.point.y + islandHandle * right.inward.y),
        control2: CGPoint(x: p3.x - avatarHandle * cosA, y: p3.y - avatarHandle * sinA)
    )
    black.addLine(to: p2)
    black.addCurve(
        to: left.point,
        control1: CGPoint(x: p2.x + avatarHandle * cosA, y: p2.y - avatarHandle * sinA),
        control2: CGPoint(x: left.point.x + islandHandle * left.inward.x, y: left.point.y + islandHandle * left.inward.y)
    )
    black.closeSubpath()

    let avatar = CGMutablePath()
    let halfPixel = 0.5 / max(1.0, screenScale)
    addRoundedRect(avatar, avatarRect.insetBy(dx: -halfPixel, dy: -halfPixel), corner: avatarCornerRadius + halfPixel)

    let hole = CGMutablePath()
    hole.addRect(CGRect(origin: CGPoint(), size: size))
    addRoundedRect(hole, avatarRect, corner: avatarCornerRadius)

    return ProfileSuctionPaths(black: black, avatar: avatar, hole: hole)
}

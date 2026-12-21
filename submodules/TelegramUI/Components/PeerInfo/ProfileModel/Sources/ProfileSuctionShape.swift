import CoreGraphics

/// The neck between the island and the avatar as it is drawn in (the suck-in, F §3.7), in avatar radii (half sides):
/// each side is one curve from a foot on the island's outline to a point on the avatar's outline, leaving and reaching
/// both along their outlines, as the shader it replaces blends into both shapes.
/// - `islandSpread`: how far the foot is from the centre line, measured along the capsule's outline (its straight bottom,
///   then around its end, at most to the end's outermost point);
/// - `avatarSpread`: where the side meets the avatar, measured along its outline from its top's middle (around a circle
///   that is the angle from its top, in radians; around a rounded square its top edge, corner, side, corner and bottom
///   edge, at most to the bottom's middle);
/// - `islandHandle`, `avatarHandle`: the curve's handle lengths at the foot and at the avatar.
///
/// All zero: no neck.
public struct ProfileSuctionNeck: Equatable {
    public var islandSpread: CGFloat
    public var avatarSpread: CGFloat
    public var islandHandle: CGFloat
    public var avatarHandle: CGFloat

    public init(islandSpread: CGFloat, avatarSpread: CGFloat, islandHandle: CGFloat, avatarHandle: CGFloat) {
        self.islandSpread = islandSpread
        self.avatarSpread = avatarSpread
        self.islandHandle = islandHandle
        self.avatarHandle = avatarHandle
    }

    /// The neck over `suction` for the round avatar, fitted to the Metal shader it replaces (the smooth minimum of the
    /// island's capsule and the avatar's circle, `k` = `bridgeSoftness`) on an iPhone 18 Pro's header: its 94.67 × 36.67
    /// island at y 14 (`DeviceMetrics`) and the 120 pt avatar centred 136 pt down (`rowCenterY` 86 +
    /// `avatarCenterOffset` 50). Each entry's foot, handles and angle make the shape's right edge, row by row from the
    /// island's middle to the avatar, within 0.14–0.35 pt RMS of the shader's (0.8 pt at the join); the foot's position
    /// was smoothed over suction. The shapes join at 0.299, the foot already 31 pt out; the avatar reaches the island at
    /// 0.5; by 0.85 the neck wraps the whole avatar, and it holds that shape while the avatar goes into the island.
    /// Interpolated linearly between the entries. The neck follows the gap in points, so a device whose cutout and status
    /// bar differ sees it a little earlier or later (a 16 Pro's 126 × 37.3 island at y 13.7 joins at about 0.32).
    ///
    /// No neck before the join: one contour cannot part in two, and the shader's separate flares (a few points tall,
    /// over the last 0.05 before it) drew a hairline between the island and the avatar on Simulator B.
    public static let table: [(suction: CGFloat, neck: ProfileSuctionNeck)] = [
        (0.0, ProfileSuctionNeck(islandSpread: 0.0, avatarSpread: 0.0, islandHandle: 0.0, avatarHandle: 0.0)),
        (0.298, ProfileSuctionNeck(islandSpread: 0.0, avatarSpread: 0.0, islandHandle: 0.0, avatarHandle: 0.0)),
        (0.299, ProfileSuctionNeck(islandSpread: 0.699, avatarSpread: 0.525, islandHandle: 0.925, avatarHandle: 0.600)),
        (0.304, ProfileSuctionNeck(islandSpread: 0.703, avatarSpread: 0.551, islandHandle: 0.725, avatarHandle: 0.575)),
        (0.309, ProfileSuctionNeck(islandSpread: 0.707, avatarSpread: 0.576, islandHandle: 0.650, avatarHandle: 0.525)),
        (0.319, ProfileSuctionNeck(islandSpread: 0.739, avatarSpread: 0.623, islandHandle: 0.450, avatarHandle: 0.600)),
        (0.35, ProfileSuctionNeck(islandSpread: 0.977, avatarSpread: 0.747, islandHandle: 0.350, avatarHandle: 0.725)),
        (0.4, ProfileSuctionNeck(islandSpread: 1.218, avatarSpread: 0.892, islandHandle: 0.425, avatarHandle: 0.700)),
        (0.45, ProfileSuctionNeck(islandSpread: 1.357, avatarSpread: 1.008, islandHandle: 0.450, avatarHandle: 0.675)),
        (0.5, ProfileSuctionNeck(islandSpread: 1.442, avatarSpread: 1.134, islandHandle: 0.425, avatarHandle: 0.650)),
        (0.55, ProfileSuctionNeck(islandSpread: 1.511, avatarSpread: 1.274, islandHandle: 0.400, avatarHandle: 0.625)),
        (0.6, ProfileSuctionNeck(islandSpread: 1.683, avatarSpread: 1.434, islandHandle: 0.425, avatarHandle: 0.675)),
        (0.65, ProfileSuctionNeck(islandSpread: 1.844, avatarSpread: 1.627, islandHandle: 0.500, avatarHandle: 0.775)),
        (0.7, ProfileSuctionNeck(islandSpread: 1.994, avatarSpread: 1.877, islandHandle: 0.575, avatarHandle: 0.950)),
        (0.75, ProfileSuctionNeck(islandSpread: 2.076, avatarSpread: 2.160, islandHandle: 0.825, avatarHandle: 1.225)),
        (0.8, ProfileSuctionNeck(islandSpread: 2.117, avatarSpread: 2.478, islandHandle: 0.975, avatarHandle: 1.100)),
        (0.85, ProfileSuctionNeck(islandSpread: 2.173, avatarSpread: 3.142, islandHandle: 1.200, avatarHandle: 1.075)),
        (1.0, ProfileSuctionNeck(islandSpread: 2.173, avatarSpread: 3.142, islandHandle: 1.200, avatarHandle: 1.075))
    ]

    /// The neck over `suction` for a forum's rounded square (its corner a quarter of its side, half its half side:
    /// `ProfileHeaderView.avatarCornerFraction` 0.25), on the same header as the circle's `table` (2026-12-08). The
    /// circle's table met the circle inside the square, so the neck crossed the square's top edge at an angle, 11–25 pt
    /// out.
    ///
    /// Until 0.5 the entries copy the circle's neck rather than the shader's: the shader's square joined along the
    /// whole flat top at once, a band 45 pt wide at its waist whose sides had nearly a corner (a 0.04 pt curvature
    /// radius),
    /// which read as a wide pop with sharp tips beside the circle's narrow, rounded join (the user, 2026-12-08). Each
    /// was fitted to the circle's neck at the same suction, its rows from the island's middle down squeezed so that the
    /// circle's outline lands on the square's (the band between the circle and its neck kept in proportion, so the neck
    /// flares onto the flat top as it flares onto the circle), with no part of either side tighter than an 8 pt radius at
    /// its ends. So the first neck is the circle's: feet 30 pt out (31), the waist 5.8 pt (5.4), meeting the flat top
    /// 20 pt out. From 0.30 the target slides from that to the shader-fitted entries below, which it reaches at 0.5, so
    /// it widens toward the square's sides earlier than the circle's (61 pt across at 0.4 against 49). Fitted entry
    /// after entry with a penalty on the change from the previous one; thinned to entries whose interpolation stays
    /// within 0.6 pt of that fit. Between 0.299 and 0.5 the waist only grows, and no curve is more than 6% tighter
    /// than the circle's at the same suction (or than 4 pt). At the avatar's own size on Simulator B (and a notch) its sides
    /// never enter the square. From about 0.33 to 0.45 its feet stay on the island's straight bottom while the circle's
    /// move onto its round ends, so the ends stay round with a small bite under them where the circle's neck has
    /// shoulders: pulled toward the circle's feet, the fit jumped from one shape to the other (feet 37 to 44 pt out within
    /// 0.005), as one curve per side cannot keep the narrow waist with a foot on the end.
    ///
    /// From 0.5 the shader fit: each entry within 0.04–0.29 pt RMS of the shader's right edge (the shader's own
    /// `dAvatar` as that rounded square), rows from the island's middle to the avatar's bottom. It meets the square's
    /// sides, and by 0.85 it wraps them down to the bottom edge.
    public static let roundedSquareTable: [(suction: CGFloat, neck: ProfileSuctionNeck)] = [
        (0.0, ProfileSuctionNeck(islandSpread: 0.0, avatarSpread: 0.0, islandHandle: 0.0, avatarHandle: 0.0)),
        (0.298, ProfileSuctionNeck(islandSpread: 0.0, avatarSpread: 0.0, islandHandle: 0.0, avatarHandle: 0.0)),
        (0.299, ProfileSuctionNeck(islandSpread: 0.679, avatarSpread: 0.456, islandHandle: 1.149, avatarHandle: 0.137)),
        (0.3015, ProfileSuctionNeck(islandSpread: 0.680, avatarSpread: 0.465, islandHandle: 1.052, avatarHandle: 0.140)),
        (0.304, ProfileSuctionNeck(islandSpread: 0.680, avatarSpread: 0.480, islandHandle: 0.924, avatarHandle: 0.172)),
        (0.309, ProfileSuctionNeck(islandSpread: 0.678, avatarSpread: 0.501, islandHandle: 0.721, avatarHandle: 0.240)),
        (0.314, ProfileSuctionNeck(islandSpread: 0.682, avatarSpread: 0.512, islandHandle: 0.612, avatarHandle: 0.239)),
        (0.319, ProfileSuctionNeck(islandSpread: 0.684, avatarSpread: 0.515, islandHandle: 0.525, avatarHandle: 0.204)),
        (0.3315, ProfileSuctionNeck(islandSpread: 0.721, avatarSpread: 0.536, islandHandle: 0.446, avatarHandle: 0.132)),
        (0.3515, ProfileSuctionNeck(islandSpread: 0.734, avatarSpread: 0.631, islandHandle: 0.236, avatarHandle: 0.133)),
        (0.3715, ProfileSuctionNeck(islandSpread: 0.799, avatarSpread: 0.724, islandHandle: 0.182, avatarHandle: 0.127)),
        (0.3915, ProfileSuctionNeck(islandSpread: 0.918, avatarSpread: 0.882, islandHandle: 0.251, avatarHandle: 0.142)),
        (0.4065, ProfileSuctionNeck(islandSpread: 1.021, avatarSpread: 1.049, islandHandle: 0.329, avatarHandle: 0.285)),
        (0.4215, ProfileSuctionNeck(islandSpread: 1.116, avatarSpread: 1.155, islandHandle: 0.417, avatarHandle: 0.408)),
        (0.4465, ProfileSuctionNeck(islandSpread: 1.289, avatarSpread: 1.226, islandHandle: 0.512, avatarHandle: 0.611)),
        (0.5, ProfileSuctionNeck(islandSpread: 1.426, avatarSpread: 1.487, islandHandle: 0.402, avatarHandle: 0.554)),
        (0.55, ProfileSuctionNeck(islandSpread: 1.567, avatarSpread: 1.650, islandHandle: 0.363, avatarHandle: 0.564)),
        (0.6, ProfileSuctionNeck(islandSpread: 1.748, avatarSpread: 1.775, islandHandle: 0.437, avatarHandle: 0.586)),
        (0.65, ProfileSuctionNeck(islandSpread: 1.897, avatarSpread: 1.942, islandHandle: 0.534, avatarHandle: 0.642)),
        (0.7, ProfileSuctionNeck(islandSpread: 2.022, avatarSpread: 2.162, islandHandle: 0.567, avatarHandle: 0.701)),
        (0.725, ProfileSuctionNeck(islandSpread: 2.109, avatarSpread: 2.324, islandHandle: 0.661, avatarHandle: 0.893)),
        (0.75, ProfileSuctionNeck(islandSpread: 2.175, avatarSpread: 2.385, islandHandle: 0.700, avatarHandle: 0.974)),
        (0.7625, ProfileSuctionNeck(islandSpread: 2.196, avatarSpread: 2.417, islandHandle: 0.702, avatarHandle: 1.003)),
        (0.775, ProfileSuctionNeck(islandSpread: 2.196, avatarSpread: 2.451, islandHandle: 0.695, avatarHandle: 1.011)),
        (0.7875, ProfileSuctionNeck(islandSpread: 2.183, avatarSpread: 2.490, islandHandle: 0.692, avatarHandle: 1.002)),
        (0.8, ProfileSuctionNeck(islandSpread: 2.168, avatarSpread: 2.534, islandHandle: 0.703, avatarHandle: 0.974)),
        (0.8125, ProfileSuctionNeck(islandSpread: 2.167, avatarSpread: 2.587, islandHandle: 0.732, avatarHandle: 0.930)),
        (0.825, ProfileSuctionNeck(islandSpread: 2.191, avatarSpread: 2.650, islandHandle: 0.780, avatarHandle: 0.883)),
        (0.8375, ProfileSuctionNeck(islandSpread: 2.188, avatarSpread: 2.752, islandHandle: 0.866, avatarHandle: 0.802)),
        (0.85, ProfileSuctionNeck(islandSpread: 2.102, avatarSpread: 3.071, islandHandle: 1.010, avatarHandle: 0.755)),
        (1.0, ProfileSuctionNeck(islandSpread: 2.102, avatarSpread: 3.071, islandHandle: 1.010, avatarHandle: 0.755))
    ]
}

/// The avatar's shape the neck is drawn for: its table (`ProfileSuctionNeck`).
public enum ProfileSuctionAvatarShape: Equatable {
    case circle
    /// A forum's: its corner a quarter of its side.
    case roundedSquare
}

/// The shape's table at `suction` (clamped to 0…1).
public func profileSuctionNeck(suction: CGFloat, avatar: ProfileSuctionAvatarShape = .circle) -> ProfileSuctionNeck {
    let table: [(suction: CGFloat, neck: ProfileSuctionNeck)]
    switch avatar {
    case .circle:
        table = ProfileSuctionNeck.table
    case .roundedSquare:
        table = ProfileSuctionNeck.roundedSquareTable
    }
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
        avatarSpread: lower.neck.avatarSpread + (upper.neck.avatarSpread - lower.neck.avatarSpread) * t,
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

/// Where the neck's right side meets the avatar: the point `spread` radii along the outline of the rounded square around
/// `center` (half side `r`, corner `corner`, clamped to `r` as the hole's: the circle at `r`) from its top's middle,
/// clockwise (its top edge, corner, side, corner, bottom edge, at most to the bottom's middle; a circle's angle runs on,
/// as its table's 3.142), as its offset from the centre line (the left side's is the mirror) and its y, and the outline's
/// clockwise direction there. For the circle the same numbers as `r·sin`, `−r·cos` and (cos, sin) of the angle.
func profileSuctionAvatarOutline(center: CGPoint, r: CGFloat, corner: CGFloat, spread: CGFloat) -> (dx: CGFloat, y: CGFloat, direction: CGPoint) {
    let s = max(0.0, spread)
    guard r > 0.0 else {
        return (0.0, center.y, CGPoint(x: 1.0, y: 0.0))
    }
    let c = max(0.0, min(corner, r))
    // In radii: half the top edge (none on a circle) and a corner's arc.
    let flat = (r - c) / r
    let arcRadius = c / r
    let arc = arcRadius * CGFloat.pi / 2.0
    if s <= flat {
        return (s * r, center.y - r, CGPoint(x: 1.0, y: 0.0))
    }
    if s <= flat + arc {
        let phi = (s - flat) / arcRadius
        return ((r - c) + c * sin(phi), center.y - (r - c) - c * cos(phi), CGPoint(x: cos(phi), y: sin(phi)))
    }
    if s <= 3.0 * flat + arc {
        return (r, center.y - (r - c) + (s - flat - arc) * r, CGPoint(x: 0.0, y: 1.0))
    }
    // The bottom corner; a circle's angle runs on along it.
    if s <= 3.0 * flat + 2.0 * arc || flat <= 0.0 {
        let phi = (s - 3.0 * flat) / arcRadius
        return ((r - c) + c * sin(phi), center.y + (r - c) - c * cos(phi), CGPoint(x: cos(phi), y: sin(phi)))
    }
    let along = min(s - 3.0 * flat - 2.0 * arc, flat)
    return ((r - c) - along * r, center.y + r, CGPoint(x: -1.0, y: 0.0))
}

/// In the suck-in area's coordinates (`size` its size): the island's capsule (`island`, radius half its shorter side),
/// or a notch's outline where `islandCornerRadius` is larger than half the island's height (its bottom corners; drawn as
/// a capsule as tall as two of them, sharing the island's bottom: its upper half is inside the notch, never seen), the
/// avatar (a rounded rect around `avatarCenter`, half side `avatarRadius`, corner `avatarCornerRadius`: the radius
/// for a circle) and the neck between them (`neck`, the table for that shape: `profileSuctionNeck(suction:avatar:)`).
/// `screenScale`: the display's pixels per point.
///
/// The neck's sides each run from a foot on the capsule's outline (`islandSpread·r` along it from the avatar's centre
/// x, that clamped to the straight bottom; at most to the end's outermost point, so never past the island's ends) to the
/// avatar's outline `avatarSpread·r` along it from its top's middle, on either side (`profileSuctionAvatarOutline`). Each
/// leaves the foot along the capsule's outline and reaches the avatar along its outline, its handles `islandHandle·r` and
/// `avatarHandle·r` long: no corner where the neck meets either shape (the user's report of three parts, 2026-11-17; a
/// crisp tip into the photo left a notch). The neck closes through the capsule, 2 pt inside the feet.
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

    // Where the sides meet the avatar, on its outline (the hole's shape), and the outline's direction there: (tx, ty) on
    // the right, clockwise; its mirror (tx, −ty) leaving on the left.
    let meet = profileSuctionAvatarOutline(center: avatarCenter, r: r, corner: avatarCornerRadius, spread: neck.avatarSpread)
    let floorY = island.maxY - 1.0
    let meetY = meet.y
    let handleScale = max(0.0, min(1.0, (meetY - floorY) / 2.0))
    let attachY = max(floorY, meetY)
    let p2 = CGPoint(x: avatarCenter.x - meet.dx, y: attachY)
    let p3 = CGPoint(x: avatarCenter.x + meet.dx, y: attachY)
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
        control2: CGPoint(x: p3.x - avatarHandle * meet.direction.x, y: p3.y - avatarHandle * meet.direction.y)
    )
    black.addLine(to: p2)
    black.addCurve(
        to: left.point,
        control1: CGPoint(x: p2.x + avatarHandle * meet.direction.x, y: p2.y - avatarHandle * meet.direction.y),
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

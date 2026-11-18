import Foundation
import CoreGraphics

/// A gift the profile's gifts list holds, as the orbits choose from it (slice 8a): its slug, whether it is pinned to the
/// top, and its collectible's id (nil for a gift that is not a collectible).
public struct ProfileOrbitGiftCandidate: Equatable {
    public let id: String
    public let isPinned: Bool
    public let uniqueId: Int64?

    public init(id: String, isPinned: Bool, uniqueId: Int64?) {
        self.id = id
        self.isPinned = isPinned
        self.uniqueId = uniqueId
    }
}

/// The gifts on the orbits (today's cover, P §1.1): pinned collectibles in pin order, without the one the peer wears as
/// its emoji status (a user's or a channel's, P §5 #6 fixed), at most `limit` (`stargifts_pinned_to_top_limit`).
public func profileOrbitGifts(_ candidates: [ProfileOrbitGiftCandidate], wornGiftId: Int64?, limit: Int) -> [String] {
    guard limit > 0 else {
        return []
    }
    var result: [String] = []
    for candidate in candidates {
        guard candidate.isPinned, let uniqueId = candidate.uniqueId, uniqueId != wornGiftId else {
            continue
        }
        if result.contains(candidate.id) {
            continue
        }
        result.append(candidate.id)
        if result.count >= limit {
            break
        }
    }
    return result
}

/// The profiles that draw gifts on orbits (P §0).
public enum ProfileGiftOrbitsKind: Equatable {
    case user
    case secretChat
    case myProfile
    case channel
    case bot
    case group
    case savedMessages
}

public func profileShowsGiftOrbits(kind: ProfileGiftOrbitsKind) -> Bool {
    switch kind {
    case .user, .secretChat, .myProfile, .channel:
        return true
    case .bot, .group, .savedMessages:
        return false
    }
}

/// The page's say over the drops this frame (`GiftsLayer.swift:128-187`, `ProfileScroll.swift:110-115`).
public struct ProfileGiftOrbitsGates: Equatable {
    /// 1 shown, 0 hidden (edit mode, search, selection); the view fades between them over 0.2 s.
    public var shown: CGFloat
    /// Where the photo's scatter is heading, 0…1: the drops fly off past the screen's edges as the photo opens.
    public var scatterTarget: CGFloat
    /// The suction's draw behind the avatar, 0…1.
    public var suck: CGFloat
    /// The drops take touches and VoiceOver reads them.
    public var isInteractive: Bool
    /// Every drop is away (drawn in, or scattered): the clock may stop.
    public var isGone: Bool

    public init(shown: CGFloat, scatterTarget: CGFloat, suck: CGFloat, isInteractive: Bool, isGone: Bool) {
        self.shown = shown
        self.scatterTarget = scatterTarget
        self.suck = suck
        self.isInteractive = isInteractive
        self.isGone = isGone
    }
}

/// The scroll at which the drops are drawn in: 0.72 of the suction's run (`Spec.giftsGoneScroll`).
public var profileGiftOrbitsGoneScroll: CGFloat {
    return ProfileCollapseMetrics.suctionStart + 0.72 * (ProfileCollapseMetrics.suctionEnd - ProfileCollapseMetrics.suctionStart)
}

/// Whether the orbits tell VoiceOver the layout changed: their drops became tappable or stopped being, which matters only
/// with gifts shown (a kind that shows orbits makes empty ones before any gift is known).
public func profileGiftOrbitsPostsLayoutChange(hasGifts: Bool, wasInteractive: Bool, isInteractive: Bool) -> Bool {
    return hasGifts && wasInteractive != isInteractive
}

public func profileGiftOrbitsGates(isEditing: Bool, isSearching: Bool, isSelecting: Bool, expand: CGFloat, expandIsRising: Bool, suction: CGFloat, scroll: CGFloat) -> ProfileGiftOrbitsGates {
    typealias C = ProfileCurve
    // The drops leave almost at once as the photo opens, and come back once it is half closed.
    let scatterTarget = expandIsRising ? C.smooth(C.ramp(expand, 0.02, 0.25)) : C.smooth(C.ramp(expand, 0.05, 0.6))
    let suck = C.smooth(C.ramp(suction, 0.0, 0.7))
    let shown: CGFloat = (isEditing || isSearching || isSelecting) ? 0.0 : 1.0
    let isGone = scroll >= profileGiftOrbitsGoneScroll || expand >= 0.999
    let isInteractive = shown > 0.0 && expand < 0.02 && suck < 0.05
    return ProfileGiftOrbitsGates(shown: shown, scatterTarget: scatterTarget, suck: suck, isInteractive: isInteractive, isGone: isGone)
}

/// How much stronger than the demo's the lens bends (the user, 2026-11-13: "Increase refraction", then "we need to
/// significantly increase refraction strength"): 3.5 times.
public let profileGiftLensStrength: Double = 3.5

/// The demo's curve (`Blob.metal:334`) is `1 − 0.34·(1 − ρ²) + 0.42·ρ⁴`: the middle's magnification and the rim's pull.
/// The rim's pull is scaled by the strength; the magnification too, but at most 0.7 (3.3 times in the middle): past 1 the
/// middle would sample the backdrop upside down.
public var profileGiftLensMagnification: Double {
    return min(0.34 * profileGiftLensStrength, 0.7)
}

public var profileGiftLensRimPull: Double {
    return 0.42 * profileGiftLensStrength
}

/// The drop's lens (slice 8d, the demo's `glassBack`, `Blob.metal:333-338`): the factor a point at `rho` (0 the middle, 1
/// the rim) samples the backdrop at, from the middle: under 1 it magnifies, over 1 it pulls the backdrop in from further
/// out and squeezes it into a ring; the rise is smooth (a sharp one makes rings). `ProfileGiftDrop.metal`'s
/// `profileGiftLensMapFragment` computes the same.
public func profileGiftLensProfile(rho: Double) -> Double {
    return 1.0 - profileGiftLensMagnification * (1.0 - rho * rho) + profileGiftLensRimPull * pow(rho, 4.0)
}

/// The displacement filter's amount for a drop (points): a tenth above the largest shift (the rim's pull, and the sway's
/// 0.02 r), so the map's encoding never saturates; the backdrop is captured that far beyond the drop.
public func profileGiftLensAmount(radius: CGFloat) -> CGFloat {
    return radius * CGFloat(profileGiftLensRimPull + 0.02) * 1.1
}

/// The filter's amount for a drop of `radius`, given the current one: kept while it is within [needed, 1.3 × needed],
/// else 1.15 × needed (on 2 pt), so the perspective's breathing does not re-set the filters every frame (8d review I3).
/// The map encodes with the same amount, so the shift is exact whatever it is.
public func profileGiftLensNextAmount(radius: CGFloat, current: CGFloat) -> CGFloat {
    let needed = profileGiftLensAmount(radius: radius)
    if current >= needed && current <= needed * 1.3 {
        return current
    }
    return (needed * 1.15 / 2.0).rounded(.up) * 2.0
}

/// The lens's capture in the drop's view, for a drop at `center` of `radius` and the filter's `amount`: it reaches the
/// amount beyond the drop (the rim samples from out there), its side in 32 pt steps and its corner on whole points, so it
/// keeps its size as the drop moves and breathes (8d review I1).
public func profileGiftLensFrame(center: CGPoint, radius: CGFloat, amount: CGFloat) -> CGRect {
    let side = max(32.0, ((radius + amount + 2.0) * 2.0 / 32.0).rounded(.up) * 32.0)
    return CGRect(x: (center.x - side * 0.5).rounded(), y: (center.y - side * 0.5).rounded(), width: side, height: side)
}

import Foundation

/// When a New posts pill that comes back with the rows fades in (For you's fresh feed kept, offline: the skeleton goes and
/// the rows cascade in): with the cascade's first row, rather than about 150 ms ahead of it (the review of 2026-12-16).
/// `cascadeElapsed`: the time since the rows' cascade began, 0 when it begins with this update, nil without one. nil:
/// the pill appears as it always did.
public func newsPillAppearDelay(cascadeElapsed: Double?) -> Double? {
    guard let cascadeElapsed, cascadeElapsed <= NewsCascade.window else {
        return nil
    }
    return max(0.0, NewsCascade.delay(position: 0) - cascadeElapsed)
}

import Foundation

/// How long after the glass bar's scheduled start the content clipped to it waits before it opens on its own: the bar's
/// main-queue timer fires a few milliseconds late (dispatch leeway, a run loop busy with the picker's own opening), and a
/// bar that starts within this window still has the content at its source to grow with it.
public let reactionContextContentClipResyncTolerance: Double = 1.0 / 30.0

/// The delay after which the content of an opening picker opens on its own, on the bar's spring, given the bar's
/// scheduled `barGrowthDelay`. It never waits longer for the bar: a main queue busy past the delay starts the bar late,
/// and content held at its source until then left an empty bar for as long (#207).
public func reactionContextContentClipDelay(barGrowthDelay: Double) -> Double {
    return barGrowthDelay + reactionContextContentClipResyncTolerance
}

/// Whether the content restarts on the bar's own animation when the bar starts growing at `barStart`, given that the
/// content opens on its own at `contentClipStart` (both in `CACurrentMediaTime`): only while it has not begun to, as it
/// is then still at its source. A later restart would send the content back to its source and open it again.
public func reactionContextContentClipFollowsBar(barStart: Double, contentClipStart: Double) -> Bool {
    return barStart <= contentClipStart
}

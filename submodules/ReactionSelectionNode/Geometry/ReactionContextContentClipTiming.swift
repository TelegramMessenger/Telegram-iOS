import Foundation

/// How late the glass bar of an opening picker may start growing out of its source and still have the content clipped
/// to it restart on the bar's own animation: a timer firing a few milliseconds after its delay, within one 120 Hz frame.
/// The restart goes back to the source, so a later one would show the content stepping back.
public let reactionContextContentClipResyncTolerance: Double = 1.0 / 120.0

/// Whether the content's clip, which opens on its own at `contentClipStart` (the bar's scheduled start, on the bar's
/// spring), restarts on the bar's animation when the bar starts growing at `barStart` (both in `CACurrentMediaTime`).
/// A bar that starts later, its main-queue timer delayed under load, is not followed: the content would go back to its
/// source and wait for it, an empty bar for as long as the main queue is busy (#207).
public func reactionContextContentClipFollowsBar(barStart: Double, contentClipStart: Double) -> Bool {
    return barStart <= contentClipStart + reactionContextContentClipResyncTolerance
}

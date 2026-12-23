import Foundation
import CoreGraphics

/// The drop now (Refresh.swift:416-466).
public struct NewsRefreshDropPose: Equatable {
    public var isVisible: Bool = false
    public var diameter: CGFloat = 0.0
    /// The drop's top below the island's bottom edge; negative overlaps the island.
    public var top: CGFloat = 0.0
    public var iconScale: CGFloat = 1.0
    public var iconAlpha: CGFloat = 0.0
    /// Seconds into the icon's motion at the tab bar's timing (60 fps; the drop's file is a slower copy of it,
    /// `NewsStickerFrames`).
    public var iconTime: Double = 0.0
    /// Radians.
    public var iconAngle: CGFloat = 0.0

    public init() {
    }
}

public extension NewsRefreshModel {
    /// The drop in the idle phase (no refresh running: a fling's bounce at the top, a pull before it begins), a function
    /// of the gap alone, so a flight can record it.
    static func idleDropPose(gap g: CGFloat, canPull: Bool) -> NewsRefreshDropPose {
        let M = NewsRefreshMetrics.self
        let C = NewsRefreshCurves.self
        var pose = NewsRefreshDropPose()
        guard g > 0.5, canPull else {
            return pose
        }
        let p = min(g / M.threshold, 1.0)
        pose.isVisible = true
        pose.diameter = C.mix(M.dropMinSize, M.dropSize, C.outQuad(min(g / 56.0, 1.0)))
        pose.top = NewsRefreshModel.pullTop(gap: g, diameter: pose.diameter)
        pose.iconScale = pose.diameter / M.dropSize
        pose.iconAlpha = C.ramp(p, 0.12, 0.45)
        pose.iconTime = Double(C.smooth(C.ramp(p, 0.3, 1.0))) * M.popFrames / M.stickerFramesPerSecond
        return pose
    }

    /// The drop's top below the island's bottom edge for a drop of `diameter` pulled `gap`: out of the island over the
    /// pull's threshold, then on with the pull at a fraction of its speed.
    private static func pullTop(gap g: CGFloat, diameter d: CGFloat) -> CGFloat {
        let M = NewsRefreshMetrics.self
        let p = min(g / M.threshold, 1.0)
        return g <= M.threshold ? -d + (M.pullSpacing + d) * p : M.pullSpacing + (g - M.threshold) * 0.45
    }

    func dropPose(now: Double, input: NewsRefreshInput) -> NewsRefreshDropPose {
        let M = NewsRefreshMetrics.self
        let C = NewsRefreshCurves.self
        var pose = NewsRefreshDropPose()
        let g = input.gap
        func pullTop(_ d: CGFloat) -> CGFloat {
            return NewsRefreshModel.pullTop(gap: g, diameter: d)
        }
        // While loading the drop sits centred between the island and the search field, which moves down with the pull
        // (user decision, 2026-10-15).
        let centredTop = (input.restingSearchFieldTop + g - input.islandFrame.maxY - M.dropSize) * 0.5

        switch self.phase {
        case .idle:
            return NewsRefreshModel.idleDropPose(gap: g, canPull: input.canPull)
        case let .loading(since):
            let t = now - since
            pose.isVisible = true
            pose.diameter = M.dropSize
            let k = C.inOutCubic(C.ramp(t, 0.0, 0.3))
            let bob = 1.5 * CGFloat(sin(t * 2.0 * Double.pi / 1.6)) * C.smooth(C.ramp(t, 0.2, 0.6))
            pose.top = C.mix(pullTop(M.dropSize), centredTop, k) + bob
            pose.iconScale = 1.0
            pose.iconAlpha = 1.0
            pose.iconTime = t.truncatingRemainder(dividingBy: M.loopDuration)
            pose.iconAngle = CGFloat(4.0 * Double.pi / 180.0 * sin(t * 2.0 * Double.pi / 1.5)) * C.smooth(C.ramp(t, 0.3, 0.8))
        case let .retracting(since, fromTop, fromDiameter):
            let e = C.smooth(C.ramp(now - since, 0.0, M.retractDuration))
            guard e < 1.0 else {
                return pose
            }
            pose.isVisible = true
            pose.diameter = C.mix(fromDiameter, M.dropMinSize, e)
            pose.top = C.mix(fromTop, -pose.diameter, e)
            pose.iconScale = pose.diameter / M.dropSize
            pose.iconAlpha = 1.0 - e
            pose.iconTime = M.loopDuration - 1.0 / M.stickerFramesPerSecond
        }
        return pose
    }
}

/// The drop's frame in the island's coordinates: centred under it, its top `pose.top` below the island's bottom edge.
/// Hidden, it stays in the hierarchy at 0.01 pt inside the island, at its centre: a recorded flight that bounces at the
/// top keeps its glass on all the way (`newsRefreshDropGlassIsOn`), and on the island's edge its rim showed as a line
/// under the island for the whole flight; inside, the island's own glass covers it.
public func newsRefreshDropFrame(pose: NewsRefreshDropPose, islandSize: CGSize) -> CGRect {
    guard pose.isVisible else {
        return CGRect(x: islandSize.width * 0.5 - 0.005, y: islandSize.height * 0.5 - 0.005, width: 0.01, height: 0.01)
    }
    let diameter = max(pose.diameter, 0.01)
    return CGRect(x: islandSize.width * 0.5 - diameter * 0.5, y: islandSize.height + pose.top, width: diameter, height: diameter)
}

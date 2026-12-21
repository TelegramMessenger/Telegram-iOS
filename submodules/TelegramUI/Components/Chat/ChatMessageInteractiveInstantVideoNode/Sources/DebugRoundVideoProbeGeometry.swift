#if DEBUG
import Foundation
import CoreGraphics
import DualRoundVideoModel

/// Video message v2, Task 0: where the probe's bar is at a given file time, shared by the file the chat sends
/// (`ChatControllerDebugRoundVideoProbe`) and the clip the bubble cuts over it. Unit square, y down.
public enum DebugRoundVideoProbeGeometry {
    public static let derivedDataKey = "dualRoundVideoProbe"
    /// Revision 2's side-by-side probe (`TG_DEBUG_ROUND_VIDEO_PROBE=dual`): not clipped, its received file's side
    /// track is logged.
    public static let sideBySideDerivedDataKey = "dualRoundVideoSideProbe"
    public static let duration: Double = 4.0
    /// One sweep: the bar enters at the left edge and has left at the right one.
    public static let sweepPeriod: Double = 2.0
    public static let barWidth: CGFloat = 1.0 / 12.0
    /// The clip shows this much of the white around the bar on either side; the offset between the clip and the frame
    /// on screen is half the difference between the two white margins.
    public static let clipMargin: CGFloat = 0.05
    /// The clip also shows the top strip, where each frame's number is drawn.
    public static let numberStripHeight: CGFloat = 0.14

    /// A side-by-side probe frame of `width`×`height`: the standard layout's proportions, the secondary side 272/848 of
    /// the width, the main side the rest up to the height (848×848 is `.standard`).
    public static func sideBySideGeometry(width: Int, height: Int) -> DualRoundVideoFrameGeometry {
        let secondary = Int((Double(width) * 272.0 / 848.0).rounded())
        let main = min(height, width - secondary)
        return DualRoundVideoFrameGeometry(width: width, height: height, main: CGRect(x: 0, y: 0, width: main, height: main), secondary: CGRect(x: main, y: 0, width: secondary, height: secondary))
    }

    public static func barRect(at time: Double) -> CGRect {
        let wrapped = time - floor(time / self.sweepPeriod) * self.sweepPeriod
        let phase = CGFloat(wrapped / self.sweepPeriod)
        let x = -self.barWidth + phase * (1.0 + self.barWidth)
        return CGRect(x: x, y: 0.0, width: self.barWidth, height: 1.0)
    }

    /// The clip at `time`, in a square of `side` points: the number strip and the bar with its margins.
    public static func clipPath(at time: Double, side: CGFloat) -> CGPath {
        let bar = self.barRect(at: time).insetBy(dx: -self.clipMargin, dy: 0.0)
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0.0, y: 0.0, width: side, height: self.numberStripHeight * side))
        path.addRect(CGRect(x: bar.minX * side, y: bar.minY * side, width: bar.width * side, height: bar.height * side))
        return path
    }
}
#endif

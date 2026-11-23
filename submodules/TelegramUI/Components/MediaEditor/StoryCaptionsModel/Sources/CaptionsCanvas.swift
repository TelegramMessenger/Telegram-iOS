import Foundation
import CoreGraphics

/// The image both hosts (the editor's canvas view and the export entity) show for a captions object: the layout box
/// with a margin on every side, so ink drawn outside a run's frame (the stroke, the shadow, a pill's padding) is not
/// clipped at the box edge. The margin depends only on the style, so the object's size does not change between frames.
public enum CaptionsCanvas {
    public static func margin(style: CaptionsStyle) -> CGFloat {
        // Pills pad a line by 0.3 of its height (1.2 × font size), and the words animation scales a line up to 2.5×.
        let factor: CGFloat = style.animation == .words ? 1.0 : 0.45
        return ceil(style.fontSize * factor)
    }

    public static func size(boxSize: CGSize, style: CaptionsStyle) -> CGSize {
        let margin = self.margin(style: style)
        return CGSize(width: boxSize.width + margin * 2.0, height: boxSize.height + margin * 2.0)
    }

    /// `scale` = pixels per layout point. Nil when the state is empty.
    public static func image(_ state: CaptionsFrameState, style: CaptionsStyle, boxSize: CGSize, scale: CGFloat) -> CGImage? {
        let margin = self.margin(style: style)
        return CaptionsRenderer.image(state.offsetBy(dx: margin, dy: margin), style: style, size: self.size(boxSize: boxSize, style: style), scale: scale)
    }
}

public extension CaptionsFrameState {
    func offsetBy(dx: CGFloat, dy: CGFloat) -> CaptionsFrameState {
        if dx == 0.0 && dy == 0.0 {
            return self
        }
        return CaptionsFrameState(
            runs: self.runs.map { CaptionsFrameState.Run(text: $0.text, frame: $0.frame.offsetBy(dx: dx, dy: dy), face: $0.face, fontSize: $0.fontSize, alpha: $0.alpha) },
            cursor: self.cursor?.offsetBy(dx: dx, dy: dy),
            backgroundRects: self.backgroundRects.map { $0.offsetBy(dx: dx, dy: dy) },
            backgroundAlphas: self.backgroundAlphas
        )
    }
}

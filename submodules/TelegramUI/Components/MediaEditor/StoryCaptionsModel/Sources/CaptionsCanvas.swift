import Foundation
import CoreGraphics

/// The image both hosts (the editor's canvas view and the export entity) show for a captions object: the layout box
/// with a margin on every side, so ink drawn outside a run's frame (the stroke, the shadow, a pill's padding) is not
/// clipped at the box edge. The margin depends only on the style, so the object's size does not change between frames.
public enum CaptionsCanvas {
    public static func margin(style: CaptionsStyle) -> CGFloat {
        // Pills pad a line by 0.3 of its height (1.2 × font size), and the words animation scales a line up to 2.5×.
        // The typewriter's block cursor (0.55 × font size) sits past a line's end. The word-highlight plate
        // (`CaptionsRenderer.highlightPlateRect`) reaches 0.18 × font size past a word, inside the pills' padding.
        let factor: CGFloat
        switch style.animation {
        case .words:
            factor = 1.0
        case .typewriter:
            factor = 0.6
        case .phrases, .highlight, .wordHighlight:
            factor = 0.45
        }
        return ceil(style.fontSize * factor)
    }

    /// The most pixels one captions image may have (8 MP, 32 MB of BGRA): a large font at a large object scale would
    /// otherwise ask for hundreds of megabytes per frame, in the editor and again in the export.
    public static let maxPixelCount: CGFloat = 8_000_000.0

    /// `scale`, lowered as far as needed for the canvas image to stay within `maxPixelCount`. `image` applies it, so
    /// both hosts get the same cap.
    public static func pixelScale(_ scale: CGFloat, boxSize: CGSize, style: CaptionsStyle) -> CGFloat {
        let size = self.size(boxSize: boxSize, style: style)
        if size.width <= 0.0 || size.height <= 0.0 || scale <= 0.0 {
            return scale
        }
        if (size.width * scale).rounded(.up) * (size.height * scale).rounded(.up) <= self.maxPixelCount {
            return scale
        }
        // The rounded-up pixel counts add at most one pixel per side: shrink by that much first.
        var capped = (self.maxPixelCount / (size.width * size.height)).squareRoot()
        while capped > 0.0 && (size.width * capped).rounded(.up) * (size.height * capped).rounded(.up) > self.maxPixelCount {
            capped *= 0.999
        }
        return capped
    }

    public static func size(boxSize: CGSize, style: CaptionsStyle) -> CGSize {
        let margin = self.margin(style: style)
        return CGSize(width: boxSize.width + margin * 2.0, height: boxSize.height + margin * 2.0)
    }

    /// `scale` = pixels per layout point. Nil when the state is empty.
    public static func image(_ state: CaptionsFrameState, style: CaptionsStyle, boxSize: CGSize, scale: CGFloat) -> CGImage? {
        let margin = self.margin(style: style)
        let scale = self.pixelScale(scale, boxSize: boxSize, style: style)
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
            backgroundAlphas: self.backgroundAlphas,
            highlight: self.highlight.flatMap { CaptionsFrameState.Highlight(rect: $0.rect.offsetBy(dx: dx, dy: dy), alpha: $0.alpha) }
        )
    }
}

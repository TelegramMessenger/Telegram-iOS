import Foundation
import AVFoundation
import UIKit
import StoryCaptionsModel

/// A captions entity in an export: per frame, the layout's state at the frame's time drawn with `CaptionsCanvas`,
/// the same image the editor's canvas view shows. Frames whose state equals the previous one reuse its image.
///
/// `time` is the source sample's presentation time, which is asset time: a later segment of a long video exports
/// with `videoTrimRange = start ..< start + 60` and its reader passes the asset's own timestamps, so the words'
/// main-asset timings need no offset.
final class MediaEditorComposerCaptionsEntity: MediaEditorComposerEntity {
    let position: CGPoint
    let scale: CGFloat
    let rotation: CGFloat
    let baseSize: CGSize?
    let baseScale: CGFloat? = nil
    let baseDrawingSize: CGSize? = nil
    let mirrored = false

    private let layout: CaptionsLayout
    private let style: CaptionsStyle
    private let trimRange: Range<Double>?
    private let pixelScale: CGFloat
    private let colorSpace: CGColorSpace?

    private let lock = NSLock()
    private var cached: (state: CaptionsFrameState, frame: MediaEditorComposerEntityFrame)?

    init(entity: DrawingCaptionsEntity, trimRange: Range<Double>?, textScale: CGFloat = 2.0, colorSpace: CGColorSpace? = nil) {
        let style = entity.captionsStyle
        let layout = CaptionsLayout(words: entity.payload.words, style: style, width: entity.width, measurer: CoreTextCaptionsMeasurer())
        self.layout = layout
        self.style = style
        self.trimRange = trimRange
        self.position = entity.position
        self.scale = entity.scale
        self.rotation = entity.rotation
        // The composer maps the image's width to `baseSize.width` reference points, whatever its pixel width.
        self.baseSize = CaptionsCanvas.size(boxSize: layout.boxSize, style: style)
        // Pixels per reference point, as the static text entities get from `prerenderTextTransformations`.
        self.pixelScale = max(1.0, entity.scale * 0.5 * textScale)
        self.colorSpace = colorSpace
    }

    func frame(for time: CMTime, frameRate: Float, completion: @escaping (MediaEditorComposerEntityFrame?) -> Void) {
        let state = self.layout.state(at: time.seconds, trimRange: self.trimRange)
        if state.isEmpty {
            completion(nil)
            return
        }
        self.lock.lock()
        if let cached = self.cached, cached.state == state {
            self.lock.unlock()
            completion(cached.frame)
            return
        }
        self.lock.unlock()

        guard var image = CaptionsCanvas.image(state, style: self.style, boxSize: self.layout.boxSize, scale: self.pixelScale) else {
            completion(nil)
            return
        }
        if let colorSpace = self.colorSpace, let converted = image.copy(colorSpace: colorSpace) {
            image = converted
        }
        let frame = MediaEditorComposerEntityFrame(content: .image(image), alphaMask: nil)
        self.lock.lock()
        self.cached = (state, frame)
        self.lock.unlock()
        completion(frame)
    }
}

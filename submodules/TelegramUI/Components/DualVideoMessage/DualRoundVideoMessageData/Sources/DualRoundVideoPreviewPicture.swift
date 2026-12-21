import Foundation
import UIKit
import ImageIO
import SwiftSignalKit
import TelegramCore
import Display
import FastBlur
import TinyThumbnail
import MediaResources
import DualRoundVideoModel

/// The sender's drawn start of a dual message: the message drawn at its start over its canvas, flattened onto white
/// (`DualRoundVideoPreviewImage`), kept under a key of its own beside the file's first frame. Any device may make that
/// first frame from the file itself (`mediaGridMessageVideo` fetches it), and then it is the file's whole frame, both
/// sides: only this key says that a picture is the drawn start.
public final class CachedDualRoundVideoStartRepresentation: EngineMediaResourceRepresentation {
    public let keepDuration: EngineCachedMediaRepresentationKeepDuration = .general

    public var uniqueId: String {
        return "dual-round-video-start"
    }

    public init() {
    }

    public func isEqual(to: EngineRawCachedMediaResourceRepresentation) -> Bool {
        return to is CachedDualRoundVideoStartRepresentation
    }
}

public extension DualRoundVideoMessageLayout {
    /// The keys that may hold the message drawn at its start, in the order read: its own; for an entry (sent before
    /// display metadata, by builds that kept the drawn start only as the first frame) the first frame after it. None for
    /// failed events: they play plain, and a drawn start is of the dual message.
    var drawnStartRepresentations: [EngineMediaResourceRepresentation] {
        switch self {
        case .recorded:
            return [CachedDualRoundVideoStartRepresentation(), CachedVideoFirstFrameRepresentation()]
        case .events:
            return [CachedDualRoundVideoStartRepresentation()]
        case .failed:
            return []
        }
    }

    /// The key whose picture is the file's whole first frame, both sides, to be cut: the video's first frame, which any
    /// device makes from the file once its start is here (the moov is at the front). None for an entry: its builds kept
    /// the drawn start under that key, which is read as the drawn start, and a frame made there would be read as one too.
    var wholeFrameRepresentation: EngineMediaResourceRepresentation? {
        switch self {
        case .recorded:
            return nil
        case .events, .failed:
            return CachedVideoFirstFrameRepresentation()
        }
    }
}

/// The picture a dual message shows before its video plays, drawn over its canvas: the drawn start when the device
/// keeps one (the sender's), and nothing else; otherwise its stripped thumbnail at once, cut to `wholeFrameContentsRect`
/// (`DualRoundVideoMessageLayout.startPictureContentsRect`, or the circle a message that plays plain shows) and blurred,
/// then, for a message with display metadata, the file's first frame cut the same way once the file's start is here
/// (while subscribed; it fetches nothing of the file), or that frame alone when it is already made. The server keeps no
/// picture thumbnail of a round video, only the stripped one and a small video, both made from the file, both sides on
/// white.
public func dualRoundVideoPreviewImage(engine: TelegramEngine, fileReference: FileMediaReference, userLocation: MediaResourceUserLocation, layout: DualRoundVideoMessageLayout, wholeFrameContentsRect: CGRect) -> Signal<UIImage?, NoError> {
    return dualRoundVideoPreviewImage(engine: engine, fileReference: fileReference, userLocation: userLocation, layout: layout, wholeFramePicture: { dualRoundVideoCut($0, to: wholeFrameContentsRect) }, sendsNoPicture: false)
}

/// The same with `wholeFramePicture` of the pictures of the whole frame. With `sendsNoPicture`, a file with nothing to
/// show yet sends nil at once.
func dualRoundVideoPreviewImage(engine: TelegramEngine, fileReference: FileMediaReference, userLocation: MediaResourceUserLocation, layout: DualRoundVideoMessageLayout, wholeFramePicture: @escaping (CGImage) -> CGImage?, sendsNoPicture: Bool) -> Signal<UIImage?, NoError> {
    let file = fileReference.media
    let resource = EngineMediaResource(file.resource)
    let drawnStart = layout.drawnStartRepresentations.reversed().reduce(Signal<UIImage?, NoError>.single(nil)) { next, representation in
        return engine.resources.cachedRepresentation(resource: resource, representation: representation, complete: false, fetch: false)
        |> take(1)
        |> mapToSignal { data -> Signal<UIImage?, NoError> in
            if data.isComplete, let image = data.read().flatMap(UIImage.init(data:)) {
                return .single(image)
            }
            return next
        }
    }
    var wholeFrameAtHand: Signal<UIImage?, NoError> = .single(nil)
    var thumbnail: Signal<UIImage?, NoError>?
    if let representation = layout.wholeFrameRepresentation {
        wholeFrameAtHand = dualRoundVideoFirstValueOffMain(engine.resources.cachedRepresentation(resource: resource, representation: representation, complete: false, fetch: false), transform: { data -> UIImage? in
            guard data.isComplete else {
                return nil
            }
            return data.read().flatMap { dualRoundVideoFramePreview(data: $0, picture: wholeFramePicture) }
        })
        thumbnail = dualRoundVideoFirstValueOffMain(engine.resources.cachedRepresentation(resource: resource, representation: representation, complete: true, fetch: true) |> filter { $0.isComplete }, transform: { data -> UIImage? in
            return data.read().flatMap { dualRoundVideoFramePreview(data: $0, picture: wholeFramePicture) }
        })
        |> filter { $0 != nil }
    }
    return dualRoundVideoPreviewImage(drawnStart: drawnStart, wholeFrameAtHand: wholeFrameAtHand, stripped: { dualRoundVideoStrippedPreview(file: file, picture: wholeFramePicture) }, thumbnail: thumbnail, sendsNoPicture: sendsNoPicture)
}

/// `transform` of `signal`'s first value, worked out off main, sent before the end. Not `deliverOn` a concurrent queue
/// and `map`: that sends the value and the end as two blocks, which may run at once, and an end that overtakes the work
/// on the value drops it (a stored picture's data ends at once, and the chat list showed nothing).
public func dualRoundVideoFirstValueOffMain<T, R>(_ signal: Signal<T, NoError>, transform: @escaping (T) -> R) -> Signal<R, NoError> {
    return signal
    |> take(1)
    |> mapToSignal { value -> Signal<R, NoError> in
        return deferred {
            return .single(transform(value))
        }
        |> runOn(Queue.concurrentDefaultQueue())
    }
}

/// The preview's order: the drawn start (the sender's own copy) and nothing else; otherwise the picture of the whole
/// frame when it is already made (`wholeFrameAtHand`, cut) and nothing else; otherwise the stripped thumbnail (decoded
/// only then), followed by `thumbnail` (the whole frame once made) when there is one. Only the first value of the drawn
/// start and of the frame at hand is read. One picture where a better one is already at hand: an image node draws its
/// values on a concurrent queue, and two in quick succession can be drawn out of order. With `sendsNoPicture`, nil in
/// place of a stripped thumbnail there is none of, for a node that may still show another message's picture.
public func dualRoundVideoPreviewImage(drawnStart: Signal<UIImage?, NoError>, wholeFrameAtHand: Signal<UIImage?, NoError>, stripped: @escaping () -> UIImage?, thumbnail: Signal<UIImage?, NoError>?, sendsNoPicture: Bool = false) -> Signal<UIImage?, NoError> {
    return drawnStart
    |> take(1)
    |> mapToSignal { image -> Signal<UIImage?, NoError> in
        if let image {
            return .single(image)
        }
        return wholeFrameAtHand
        |> take(1)
        |> mapToSignal { frame -> Signal<UIImage?, NoError> in
            if let frame {
                return .single(frame)
            }
            let strippedImage: Signal<UIImage?, NoError> = stripped().flatMap { .single($0) } ?? (sendsNoPicture ? .single(nil) : .complete())
            return strippedImage |> then(thumbnail ?? .complete())
        }
    }
}

/// `file`'s stripped thumbnail (of the file's whole first frame) cut to `contentsRect` (a unit rect, y down) and
/// blurred; nil when it has none or it cannot be decoded.
public func dualRoundVideoStrippedPreview(file: TelegramMediaFile, contentsRect: CGRect) -> UIImage? {
    return dualRoundVideoStrippedPreview(file: file, picture: { dualRoundVideoCut($0, to: contentsRect) })
}

private func dualRoundVideoStrippedPreview(file: TelegramMediaFile, picture: (CGImage) -> CGImage?) -> UIImage? {
    guard let jpeg = file.immediateThumbnailData.flatMap(decodeTinyThumbnail), let image = dualRoundVideoDecodedImage(jpeg).flatMap(picture) else {
        return nil
    }
    return dualRoundVideoBlurredPreview(image: image)
}

/// A picture of the file's whole frame (its first frame, as kept under `wholeFrameRepresentation`) cut to
/// `contentsRect`, not blurred; nil when it cannot be decoded.
public func dualRoundVideoFramePreview(data: Data, contentsRect: CGRect) -> UIImage? {
    return dualRoundVideoFramePreview(data: data, picture: { dualRoundVideoCut($0, to: contentsRect) })
}

private func dualRoundVideoFramePreview(data: Data, picture: (CGImage) -> CGImage?) -> UIImage? {
    return dualRoundVideoDecodedImage(data).flatMap(picture).map { UIImage(cgImage: $0) }
}

/// `wholeFrame`, a picture of the file's whole first frame, as the message at its start over its canvas: the camera in
/// the big circle over all of it, the other in the small circle (its side of the frame; the drawn start the sender keeps
/// shows it there too). For a message that plays plain, the circle it plays.
public func dualRoundVideoStartPicture(wholeFrame: CGImage, layout: DualRoundVideoMessageLayout) -> CGImage? {
    guard !layout.playsPlain else {
        return dualRoundVideoCut(wholeFrame, to: layout.plainContentsRect)
    }
    guard let large = dualRoundVideoCut(wholeFrame, to: layout.startPictureContentsRect) else {
        return nil
    }
    let canvas = CGRect(x: 0.0, y: 0.0, width: CGFloat(large.width), height: CGFloat(large.height))
    guard let small = layout.startSmallPicture, let outline = layout.startSmallOutline(inCanvas: canvas), let smallPicture = dualRoundVideoCut(wholeFrame, to: small.contentsRect), let context = DrawingContext(size: canvas.size, scale: 1.0) else {
        return large
    }
    let smallRect = CGRect(x: small.canvasRect.minX * canvas.width, y: small.canvasRect.minY * canvas.height, width: small.canvasRect.width * canvas.width, height: small.canvasRect.height * canvas.height)
    context.withFlippedContext { c in
        c.interpolationQuality = .high
        c.draw(large, in: canvas)
        // Core Graphics is y up here, the outline and the rect y down.
        var flip = CGAffineTransform(a: 1.0, b: 0.0, c: 0.0, d: -1.0, tx: 0.0, ty: canvas.height)
        if let outline = outline.copy(using: &flip) {
            c.addPath(outline)
            c.clip()
            c.draw(smallPicture, in: smallRect.applying(flip))
        }
    }
    return context.generateImage()?.cgImage
}

/// `image` cut to `contentsRect` (a unit rect, y down), its edges rounded to the nearest pixel; nil when nothing of it
/// is left.
public func dualRoundVideoCut(_ image: CGImage, to contentsRect: CGRect) -> CGImage? {
    let width = CGFloat(image.width)
    let height = CGFloat(image.height)
    let minX = max(0.0, (contentsRect.minX * width).rounded())
    let minY = max(0.0, (contentsRect.minY * height).rounded())
    let maxX = min(width, (contentsRect.maxX * width).rounded())
    let maxY = min(height, (contentsRect.maxY * height).rounded())
    guard maxX - minX >= 1.0, maxY - minY >= 1.0 else {
        return nil
    }
    return image.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
}

/// A small picture blurred as a plain round video's stripped thumbnail is (`PhotoResources`): drawn into 20 pixels a
/// side, blurred, drawn into 100 and blurred again, so that its pixels never show in the circle.
public func dualRoundVideoBlurredPreview(image: CGImage) -> UIImage? {
    let size = CGSize(width: image.width, height: image.height)
    guard size.width > 0.0, size.height > 0.0 else {
        return nil
    }
    let smallSize = size.aspectFilled(CGSize(width: 20.0, height: 20.0))
    guard let small = DrawingContext(size: smallSize, scale: 1.0) else {
        return nil
    }
    small.withFlippedContext { context in
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(origin: CGPoint(), size: smallSize))
    }
    imageFastBlur(Int32(smallSize.width), Int32(smallSize.height), Int32(small.bytesPerRow), small.bytes)
    let largeSize = size.aspectFitted(CGSize(width: 100.0, height: 100.0))
    guard let smallImage = small.generateImage()?.cgImage, let large = DrawingContext(size: largeSize, scale: 1.0) else {
        return nil
    }
    large.withFlippedContext { context in
        context.interpolationQuality = .none
        context.draw(smallImage, in: CGRect(origin: CGPoint(), size: largeSize))
    }
    imageFastBlur(Int32(largeSize.width), Int32(largeSize.height), Int32(large.bytesPerRow), large.bytes)
    return large.generateImage()
}

private func dualRoundVideoDecodedImage(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
        return nil
    }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

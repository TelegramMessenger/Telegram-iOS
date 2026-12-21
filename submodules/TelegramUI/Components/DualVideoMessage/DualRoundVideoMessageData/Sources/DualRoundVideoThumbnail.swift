import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import Display
import DualRoundVideoModel

/// A dual message's thumbnail where a plain round video's is a small circle (a reply header, the input's reply panel, a
/// row of the voice messages list): the message at its start (`dualRoundVideoPreviewImage`), cut to the shape it starts
/// in, that shape as large as the box. Not one of `PhotoResources`' pictures of the file: those are its whole frame, both
/// cameras side by side on white. Sends a clear box while there is no picture: the image node may still show another
/// message's. `blurred` for a message under a spoiler; `overlayColor` darkens the shape.
public func dualRoundVideoThumbnail(engine: TelegramEngine, fileReference: FileMediaReference, userLocation: MediaResourceUserLocation, layout: DualRoundVideoMessageLayout, blurred: Bool = false, overlayColor: UIColor? = nil) -> Signal<(TransformImageArguments) -> DrawingContext?, NoError> {
    return dualRoundVideoPreviewImage(engine: engine, fileReference: fileReference, userLocation: userLocation, layout: layout, wholeFramePicture: { dualRoundVideoStartPicture(wholeFrame: $0, layout: layout) }, sendsNoPicture: true)
    |> map { image -> (TransformImageArguments) -> DrawingContext? in
        let shown = blurred ? image?.cgImage.flatMap(dualRoundVideoBlurredPreview(image:)) : image
        return { arguments in
            return dualRoundVideoThumbnailContext(image: shown, layout: layout, arguments: arguments, overlayColor: overlayColor)
        }
    }
}

/// `image` (the message at its start over its canvas; for a message that plays plain, its circle's square) drawn into
/// `arguments`' box, cut to the shape the message starts in, which fills the box. The box's own corners are not cut: the
/// shape may reach into them.
public func dualRoundVideoThumbnailContext(image: UIImage?, layout: DualRoundVideoMessageLayout, arguments: TransformImageArguments, overlayColor: UIColor? = nil) -> DrawingContext? {
    guard let context = DrawingContext(size: arguments.drawingSize, scale: arguments.scale ?? 0.0, clear: true) else {
        return nil
    }
    let box = arguments.drawingRect
    guard let cgImage = image?.cgImage, box.width > 0.0, box.height > 0.0 else {
        return context
    }
    let picture: CGRect
    let outline: CGPath
    if layout.playsPlain {
        picture = box
        outline = CGPath(ellipseIn: box, transform: nil)
    } else {
        picture = dualRoundVideoThumbnailCanvas(layout: layout, box: box)
        outline = layout.startOutline(inCanvas: picture)
    }
    // The drawn start is on white, and a pixel at its outline mixes the two: drawn 1 pt past the outline on each side, as
    // a plain round video's picture is past its circle, it leaves no light edge.
    let pictureRect = picture.insetBy(dx: -picture.width / box.width, dy: -picture.height / box.height)
    context.withContext { c in
        c.addPath(outline)
        c.clip()
        c.saveGState()
        c.translateBy(x: pictureRect.minX, y: pictureRect.maxY)
        c.scaleBy(x: 1.0, y: -1.0)
        c.interpolationQuality = .medium
        c.draw(cgImage, in: CGRect(origin: CGPoint(), size: pictureRect.size))
        c.restoreGState()
        if let overlayColor {
            c.setFillColor(overlayColor.cgColor)
            c.fill(box)
        }
    }
    return context
}

/// The canvas whose start outline fills `box`: as large as it goes in it, in its middle.
private func dualRoundVideoThumbnailCanvas(layout: DualRoundVideoMessageLayout, box: CGRect) -> CGRect {
    let unit = layout.startOutline(inCanvas: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)).boundingBoxOfPath
    guard !unit.isNull, unit.width > 0.0, unit.height > 0.0 else {
        return box
    }
    let side = min(box.width / unit.width, box.height / unit.height)
    return CGRect(x: box.midX - unit.midX * side, y: box.midY - unit.midY * side, width: side, height: side)
}

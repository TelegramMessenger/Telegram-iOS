import Foundation
import UIKit
import CoreGraphics
import SwiftSignalKit
import Display
import TelegramCore
import DualRoundVideoModel
import DualRoundVideoMessageData

/// How a dual round video message's thumbnail is drawn in a box: the message at its start over its canvas (the box),
/// cut to the shape it starts in, so no white shows around a heart or a hexagon. Its picture is the sender's drawn
/// start, or a picture of the file's whole frame (the server's thumbnails, made from its first frame, both sides on
/// white) cut to the camera in the big circle at the start.
struct ChatListDualRoundVideoThumbnailCut {
    var layout: DualRoundVideoMessageLayout
    /// The outline the thumbnail is cut to; nil for a message that plays plain (display metadata that fails its check:
    /// one camera in a circle), whose thumbnail is cut round as any round video's.
    var outline: CGPath?
    /// The part of a picture of the file's whole frame shown in the box (a unit rect, y down): the camera in the big
    /// circle at the start with the canvas around it; for a message that plays plain, the circle it plays.
    var wholeFrameContentsRect: CGRect

    /// The cached pictures that may hold the sender's drawn start, shown as it is.
    var drawnStartRepresentations: [EngineMediaResourceRepresentation] {
        return self.layout.drawnStartRepresentations
    }
}

/// The cut of `message`'s thumbnail in a `size` box, nil for any other message. A layout this build cannot read (an
/// entry of another version) leaves the thumbnail as it is, as the chat then plays the message as a plain round video.
func chatListDualRoundVideoThumbnailCut(message: EngineMessage, size: CGSize) -> ChatListDualRoundVideoThumbnailCut? {
    guard let layout = dualRoundVideoMessageLayout(of: message) else {
        return nil
    }
    if layout.playsPlain {
        return ChatListDualRoundVideoThumbnailCut(layout: layout, outline: nil, wholeFrameContentsRect: layout.plainContentsRect)
    }
    return ChatListDualRoundVideoThumbnailCut(layout: layout, outline: layout.startOutline(inCanvas: CGRect(origin: CGPoint(), size: size)), wholeFrameContentsRect: layout.startPictureContentsRect)
}

/// The thumbnail's picture (`dualRoundVideoPreviewImage`), drawn over the whole box.
func chatListDualRoundVideoThumbnail(engine: TelegramEngine, message: EngineMessage, file: TelegramMediaFile, cut: ChatListDualRoundVideoThumbnailCut) -> Signal<(TransformImageArguments) -> DrawingContext?, NoError> {
    let fileReference = FileMediaReference.message(message: MessageReference(message._asMessage()), media: file)
    return dualRoundVideoPreviewImage(engine: engine, fileReference: fileReference, userLocation: .peer(message.id.peerId), layout: cut.layout, wholeFrameContentsRect: cut.wholeFrameContentsRect)
    |> map { image -> (TransformImageArguments) -> DrawingContext? in
        return { arguments in
            guard let context = DrawingContext(size: arguments.drawingSize, clear: true) else {
                return nil
            }
            if let cgImage = image?.cgImage {
                let drawingRect = arguments.drawingRect
                let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
                let fittedSize = imageSize.aspectFilled(drawingRect.size)
                let fittedRect = CGRect(origin: CGPoint(x: drawingRect.midX - fittedSize.width / 2.0, y: drawingRect.midY - fittedSize.height / 2.0), size: fittedSize)
                context.withFlippedContext { c in
                    c.interpolationQuality = .medium
                    c.draw(cgImage, in: fittedRect)
                }
            }
            addCorners(context, arguments: arguments)
            return context
        }
    }
}

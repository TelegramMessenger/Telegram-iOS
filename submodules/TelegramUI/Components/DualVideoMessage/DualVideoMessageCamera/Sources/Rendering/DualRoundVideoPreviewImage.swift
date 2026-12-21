import Foundation
import UIKit
import AVFoundation
import CoreImage
import DualRoundVideoFile
import DualRoundVideoModel
import DualRoundVideoRendering

/// The message as the chat shows it before its video plays (its thumbnail, the first frame the chat keeps): the file's
/// frame at time 0 cut into its sides and drawn by the compositor with the layout at 0, flattened onto white,
/// `DualRoundVideoPipeline.outputSide` square. The file's own first frame is its two sides, which nobody should see.
enum DualRoundVideoPreviewImage {
    /// Nil when the file's first frame cannot be read.
    static func make(fileURL: URL, metadata: DualRoundVideoMetadata) async -> UIImage? {
        guard let frame = self.firstFrame(of: AVURLAsset(url: fileURL)) else {
            return nil
        }
        let layout = metadata.makeReplay().layout(at: 0.0)
        // The side track says which camera the main side holds; without it, the rule the recorder wrote it by.
        let sides = await DualRoundVideoFileReader.sides(of: fileURL)
        let left = sides?.left(at: 0.0) ?? layout.leftCamera
        let picture = CIImage(cgImage: frame)
        let geometry = metadata.frame
        let cut = { (side: DualRoundVideoFrameSide) -> CIImage in
            // The geometry is y down; Core Image is y up.
            let rect = geometry.rect(of: side)
            let upRect = CGRect(x: rect.minX, y: picture.extent.height - rect.maxY, width: rect.width, height: rect.height)
            return picture.cropped(to: upRect).transformed(by: CGAffineTransform(translationX: -upRect.minX, y: -upRect.minY))
        }
        let side = CGFloat(DualRoundVideoPipeline.outputSide)
        let canvas = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        let image = DualRoundVideoCompositor.compose(sides: [left: cut(.main), left.other: cut(.secondary)], layout: layout, side: side)
            .composited(over: CIImage(color: .white).cropped(to: canvas))
        let compositor = DualRoundVideoCompositor(outputSide: DualRoundVideoPipeline.outputSide)
        guard let cgImage = compositor.context.createCGImage(image, from: canvas) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    /// The frame the player shows at time 0.
    private static func firstFrame(of asset: AVAsset) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? generator.copyCGImage(at: .zero, actualTime: nil)
    }
}

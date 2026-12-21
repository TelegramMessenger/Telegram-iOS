import XCTest
import CoreGraphics
import CoreImage
import DualRoundVideoModel
import DualRoundVideoRendering

/// The silhouette the chat cuts the opaque file to covers what the compositor draws, and nothing else.
final class DualRoundVideoCompositorSilhouetteTests: XCTestCase {
    private let side = 576

    private func layouts() -> [(String, DualRoundVideoLayout)] {
        let single = DualRoundVideoState(mainCamera: .front, isDualEnabled: false)
        let dual = DualRoundVideoState(mainCamera: .back, isDualEnabled: true)
        var result: [(String, DualRoundVideoLayout)] = []
        result.append(("single circle", DualRoundVideoLayoutReplay(initialState: single, inputs: []).layout(at: 1.0)))
        for corner in DualRoundVideoCorner.allCases {
            let replay = DualRoundVideoLayoutReplay(initialState: dual, inputs: [DualRoundVideoTimedInput(time: 0.0, input: .reset(dual, shape: .circle, corner: corner))])
            result.append(("dual \(corner)", replay.layout(at: 1.0)))
        }
        for shape in [DualRoundVideoShape.heart, .hexagon] {
            let replay = DualRoundVideoLayoutReplay(initialState: single, inputs: [DualRoundVideoTimedInput(time: 0.0, input: .setShape(shape, animated: false))])
            result.append(("\(shape)", replay.layout(at: 1.0)))
        }
        let swap = DualRoundVideoLayoutReplay(initialState: dual, inputs: [
            DualRoundVideoTimedInput(time: 0.0, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil))
        ])
        result.append(("mid-swap", swap.layout(at: 0.2)))
        let flip = DualRoundVideoLayoutReplay(initialState: single, inputs: [
            DualRoundVideoTimedInput(time: 0.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: nil))
        ])
        let flipLayout = flip.layout(at: 0.18)
        XCTAssertNotNil(flipLayout.stickerFlip, "no flip at 0.18 s")
        result.append(("flip", flipLayout))
        return result
    }

    /// The compositor's alpha, a byte per pixel, rows from the top.
    private func compositorAlpha(_ layout: DualRoundVideoLayout, compositor: DualRoundVideoCompositor) -> [UInt8] {
        let frame = CGRect(x: 0.0, y: 0.0, width: 640.0, height: 480.0)
        let images: [DualCameraPosition: CIImage] = [
            .front: CIImage(color: CIColor(red: 0.9, green: 0.2, blue: 0.2)).cropped(to: frame),
            .back: CIImage(color: CIColor(red: 0.2, green: 0.3, blue: 0.9)).cropped(to: frame)
        ]
        let image = DualRoundVideoCompositor.compose(images: images, layout: layout, side: CGFloat(self.side))
        var pixels = [UInt8](repeating: 0, count: self.side * self.side * 4)
        compositor.context.render(image, toBitmap: &pixels, rowBytes: self.side * 4, bounds: CGRect(x: 0, y: 0, width: self.side, height: self.side), format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    }

    /// The silhouette filled, a byte per pixel, rows from the top.
    private func silhouetteCoverage(_ layout: DualRoundVideoLayout) -> [UInt8] {
        let canvas = CGRect(x: 0.0, y: 0.0, width: CGFloat(self.side), height: CGFloat(self.side))
        let path = layout.silhouette(in: DualRoundVideoLayout.square(in: canvas))
        var pixels = [UInt8](repeating: 0, count: self.side * self.side)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: self.side, height: self.side, bitsPerComponent: 8, bytesPerRow: self.side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            // The path is y down; the bitmap's first row is its top.
            context.translateBy(x: 0.0, y: CGFloat(self.side))
            context.scaleBy(x: 1.0, y: -1.0)
            context.setFillColor(gray: 1.0, alpha: 1.0)
            context.addPath(path)
            context.fillPath(using: .winding)
        }
        return pixels
    }

    func testCompositorAlphaMatchesSilhouette() {
        let compositor = DualRoundVideoCompositor(outputSide: self.side)
        for (name, layout) in self.layouts() {
            let alpha = self.compositorAlpha(layout, compositor: compositor)
            let coverage = self.silhouetteCoverage(layout)
            var intersection = 0
            var union = 0
            for i in 0 ..< alpha.count {
                let a = alpha[i] > 127
                let b = coverage[i] > 127
                if a && b {
                    intersection += 1
                }
                if a || b {
                    union += 1
                }
            }
            let iou = union > 0 ? Double(intersection) / Double(union) : 0.0
            XCTAssertGreaterThan(iou, 0.995, "\(name): IoU \(iou) (alpha \(alpha.filter { $0 > 127 }.count) px, silhouette \(coverage.filter { $0 > 127 }.count) px)")
        }
    }
}

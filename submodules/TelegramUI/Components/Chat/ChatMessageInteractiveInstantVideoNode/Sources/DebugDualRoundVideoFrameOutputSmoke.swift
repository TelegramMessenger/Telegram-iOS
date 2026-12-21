#if DEBUG
import Foundation
import UIKit
import AVFoundation
import CoreMedia
import VideoToolbox
import Display
import TelegramCore
import UniversalMediaPlayer
import DualRoundVideoModel

/// Video message v2, revision 2, Task 5 step 0 (`TG_DEBUG_DUAL_FRAME_OUTPUT_SMOKE=1`): the side-by-side probe's bubble
/// shows its file's main side through `MediaPlayerFrameOutput` in one layer: the decoded frame as contents, the main
/// side by `contentsRect`, a circle mask, and on iOS 26 a constant ripple by the `displacementMap` filter. Proves that
/// layers show the output's frames before the renderer is built on them.
final class DebugDualRoundVideoFrameOutputSmoke {
    /// `1`: each decoded (420v) frame's IOSurface as the contents, rippled. Words in the value switch parts:
    /// `noripple` (no filter), `bgra` (each frame converted to 32BGRA first, VTPixelTransferSession), `pixelbuffer` (the
    /// CVPixelBuffer itself as the contents: on the iOS 26 simulator that draws nothing). Two green 32BGRA squares in the
    /// middle compare the two: the CVPixelBuffer left, its IOSurface right. The magenta background shows through only
    /// where the picture draws nothing.
    private static var mode: String? {
        return ProcessInfo.processInfo.environment["TG_DEBUG_DUAL_FRAME_OUTPUT_SMOKE"]
    }

    static var isEnabled: Bool {
        return self.mode != nil
    }

    let rootLayer = CALayer()
    private let warpLayer = CALayer()
    private let mapLayer = CALayer()
    private let pictureLayer = CALayer()
    private let maskLayer = CAShapeLayer()
    /// Left of centre: a green CVPixelBuffer as contents; right of centre: its IOSurface.
    private let referenceLayer = CALayer()
    private let surfaceReferenceLayer = CALayer()
    private let convertsToBGRA: Bool
    private let usesSurface: Bool
    /// `calibrate` (Task 6): no video. Two warp containers, each over a white square with a red cross through its
    /// centre and a blue unwarped cross over it, warped by a constant map encoded as the renderer's
    /// (`DualRoundVideoDisplacementMap`: sRGB, R = 255, G = 128, B = A = 255) with `inputAmount` 20: on the left at
    /// identity, on the right inside a parent scaled 0.5. The red cross's offset from the blue one gives the filter's
    /// sign and units (sampled at p + 20 pt: the red line 20 pt left of the blue), and whether its amount scales with
    /// the layer's transform (10 pt on the right) or not (20 pt); a red horizontal line off the blue one means G = 128
    /// is not neutral.
    private let calibrates: Bool
    private var calibrationContainers: [(container: CALayer, warp: CALayer, picture: CALayer, map: CALayer, reference: CAShapeLayer, scale: CGFloat)] = []
    /// A `VTPixelTransferSession` (iOS 16+).
    private var transferSession: AnyObject?

    private let samples: [CMSampleBuffer]
    private let duration: Double
    private let output = MediaPlayerFrameOutput()
    private let clock: CMTimebase
    private var nextSample = 0
    private var startTime: Double?
    private var link: SharedDisplayLinkDriver.Link?
    private var shownTime: Double?
    private var didLogFirstFrame = false

    /// The file's compressed video samples, in decode order (pass-through), read at once (the probe is 4 s), and the
    /// probe's side-by-side geometry for its frame size.
    static func readSamples(of url: URL) -> (samples: [CMSampleBuffer], duration: Double, geometry: DualRoundVideoFrameGeometry)? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            return nil
        }
        var samples: [CMSampleBuffer] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 {
                samples.append(sample)
            }
        }
        let size = track.naturalSize
        let geometry = DebugRoundVideoProbeGeometry.sideBySideGeometry(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        return (samples, asset.duration.seconds, geometry)
    }

    init(samples: [CMSampleBuffer], duration: Double, geometry: DualRoundVideoFrameGeometry) {
        self.samples = samples
        self.duration = max(0.1, duration)
        var clock: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &clock)
        self.clock = clock!
        CMTimebaseSetTime(self.clock, time: .zero)
        CMTimebaseSetRate(self.clock, rate: 1.0)
        self.output.setTimebase(self.clock)

        self.pictureLayer.contentsGravity = .resize
        self.pictureLayer.contentsRect = geometry.contentsRect(of: .main)
        // Over the bubble's video content node, which its container may add after this layer.
        self.rootLayer.zPosition = 1000.0
        // Magenta shows through only where the picture draws nothing.
        self.rootLayer.backgroundColor = UIColor(red: 1.0, green: 0.0, blue: 1.0, alpha: 0.5).cgColor
        self.rootLayer.mask = self.maskLayer
        self.rootLayer.addSublayer(self.warpLayer)
        self.warpLayer.addSublayer(self.pictureLayer)
        self.rootLayer.addSublayer(self.referenceLayer)
        self.rootLayer.addSublayer(self.surfaceReferenceLayer)
        let green = Self.greenSurfaceBuffer()
        self.referenceLayer.contents = green
        if let green, let surface = CVPixelBufferGetIOSurface(green)?.takeUnretainedValue() {
            self.surfaceReferenceLayer.contents = surface
        }

        let mode = Self.mode ?? "1"
        self.convertsToBGRA = mode.contains("bgra")
        self.usesSurface = !mode.contains("pixelbuffer")
        self.calibrates = mode.contains("calibrate")
        let ripples = !mode.contains("noripple") && !self.calibrates
        if self.calibrates {
            self.rootLayer.mask = nil
            self.rootLayer.backgroundColor = UIColor.white.cgColor
            self.warpLayer.isHidden = true
            self.referenceLayer.isHidden = true
            self.surfaceReferenceLayer.isHidden = true
            if #available(iOS 26.0, *) {
                for scale in [1.0, 0.5] as [CGFloat] {
                    guard let filter = CALayer.displacementMap() else {
                        Logger.shared.log("DualFrameOutputSmoke", "calibrate: no filter")
                        break
                    }
                    let container = CALayer()
                    let warp = CALayer()
                    let picture = CALayer()
                    let map = CALayer()
                    let reference = CAShapeLayer()
                    map.name = "calibrationMap"
                    map.zPosition = -1.0
                    map.contents = Self.constantMap()
                    map.magnificationFilter = .linear
                    picture.contentsGravity = .resize
                    picture.contents = Self.crossImage()
                    warp.addSublayer(map)
                    warp.addSublayer(picture)
                    filter.setValue("calibrationMap", forKey: "inputSourceSublayerName")
                    filter.setValue(20.0 as NSNumber, forKey: "inputAmount")
                    filter.setValue(NSValue(cgPoint: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
                    warp.filters = [filter]
                    reference.strokeColor = UIColor.blue.cgColor
                    reference.fillColor = nil
                    reference.lineWidth = 1.0
                    container.addSublayer(warp)
                    container.addSublayer(reference)
                    container.transform = CATransform3DMakeScale(scale, scale, 1.0)
                    self.rootLayer.addSublayer(container)
                    self.calibrationContainers.append((container, warp, picture, map, reference, scale))
                }
                Logger.shared.log("DualFrameOutputSmoke", "calibrate: \(self.calibrationContainers.count) containers")
            }
        }
        Logger.shared.log("DualFrameOutputSmoke", "mode=\(mode) bgra=\(self.convertsToBGRA) surface=\(self.usesSurface) ripple=\(ripples)")
        if ripples, #available(iOS 26.0, *), let filter = CALayer.displacementMap() {
            self.mapLayer.name = "displacementMapLayer"
            self.mapLayer.zPosition = -1.0
            self.mapLayer.contents = Self.rippleMap()
            self.mapLayer.magnificationFilter = .linear
            self.warpLayer.addSublayer(self.mapLayer)
            filter.setValue("displacementMapLayer", forKey: "inputSourceSublayerName")
            filter.setValue(10.0 as NSNumber, forKey: "inputAmount")
            filter.setValue(NSValue(cgPoint: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
            self.warpLayer.filters = [filter]
            Logger.shared.log("DualFrameOutputSmoke", "ripple on")
        } else {
            Logger.shared.log("DualFrameOutputSmoke", "no ripple (below iOS 26 or no filter)")
        }
        self.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
            self?.tick()
        })
        Logger.shared.log("DualFrameOutputSmoke", "started: \(samples.count) samples, \(duration) s")
    }

    deinit {
        self.link?.invalidate()
    }

    func invalidate() {
        self.link?.invalidate()
        self.link = nil
    }

    /// The layers' frame: the bubble's content square (the superlayer's bounds).
    private func update(bounds: CGRect) {
        if self.rootLayer.frame == bounds {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.rootLayer.frame = bounds
        let local = CGRect(origin: .zero, size: bounds.size)
        self.warpLayer.frame = local
        self.pictureLayer.frame = local
        self.mapLayer.frame = local
        self.maskLayer.frame = local
        self.maskLayer.path = CGPath(ellipseIn: local, transform: nil)
        self.referenceLayer.frame = CGRect(x: local.midX - 44.0, y: local.midY - 20.0, width: 40.0, height: 40.0)
        self.surfaceReferenceLayer.frame = CGRect(x: local.midX + 4.0, y: local.midY - 20.0, width: 40.0, height: 40.0)
        // The calibration squares: 100 pt each before their scale, centred in the left and right halves.
        for (index, entry) in self.calibrationContainers.enumerated() {
            let size = CGSize(width: 100.0, height: 100.0)
            let square = CGRect(origin: .zero, size: size)
            entry.container.bounds = square
            entry.container.position = CGPoint(x: local.width * (index == 0 ? 0.25 : 0.75), y: local.midY)
            entry.warp.frame = square
            entry.picture.frame = square
            entry.map.frame = square
            entry.reference.frame = square
            let path = CGMutablePath()
            path.move(to: CGPoint(x: square.midX, y: 0.0))
            path.addLine(to: CGPoint(x: square.midX, y: square.height))
            path.move(to: CGPoint(x: 0.0, y: square.midY))
            path.addLine(to: CGPoint(x: square.width, y: square.midY))
            entry.reference.path = path
        }
        CATransaction.commit()
    }

    /// The frame as 32BGRA in an IOSurface-backed buffer (the `bgra` modes).
    @available(iOS 16.0, *)
    private func bgra(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        if self.transferSession == nil {
            var session: VTPixelTransferSession?
            VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session)
            self.transferSession = session
        }
        guard let session = self.transferSession.map({ $0 as! VTPixelTransferSession }) else {
            return nil
        }
        var destination: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        guard CVPixelBufferCreate(kCFAllocatorDefault, CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer), kCVPixelFormatType_32BGRA, attributes as CFDictionary, &destination) == kCVReturnSuccess, let destination else {
            return nil
        }
        guard VTPixelTransferSessionTransferImage(session, from: pixelBuffer, to: destination) == noErr else {
            return nil
        }
        return destination
    }

    private static func greenSurfaceBuffer() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        guard CVPixelBufferCreate(kCFAllocatorDefault, 16, 16, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else {
            return nil
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0 ..< 16 {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0 ..< 16 {
                    row[x * 4 + 0] = 0
                    row[x * 4 + 1] = 200
                    row[x * 4 + 2] = 0
                    row[x * 4 + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func tick() {
        if let superlayer = self.rootLayer.superlayer {
            self.update(bounds: superlayer.bounds)
        }
        if self.calibrates {
            return
        }
        // Loops: at the end of the file the clock goes back to 0 and the samples start over.
        let time = CMTimebaseGetTime(self.clock).seconds
        if time >= self.duration {
            CMTimebaseSetTime(self.clock, time: .zero)
            self.output.flush()
            self.nextSample = 0
            self.shownTime = nil
        }
        while self.nextSample < self.samples.count && self.output.isReadyForMoreMediaData {
            self.output.enqueue(self.samples[self.nextSample])
            self.nextSample += 1
        }
        guard let frame = self.output.frame(atOrBefore: self.output.time(atHostTime: CACurrentMediaTime())) else {
            return
        }
        if self.shownTime != frame.presentationTime {
            if !self.didLogFirstFrame {
                self.didLogFirstFrame = true
                Logger.shared.log("DualFrameOutputSmoke", "first frame t=\(frame.presentationTime) \(CVPixelBufferGetWidth(frame.pixelBuffer))x\(CVPixelBufferGetHeight(frame.pixelBuffer)) surface=\(CVPixelBufferGetIOSurface(frame.pixelBuffer) != nil) bounds=\(self.rootLayer.frame)")
            }
            self.shownTime = frame.presentationTime
            var contents: CVPixelBuffer? = frame.pixelBuffer
            if self.convertsToBGRA, #available(iOS 16.0, *) {
                contents = self.bgra(frame.pixelBuffer)
            }
            var contentsObject: Any? = contents
            if self.usesSurface, let contents {
                contentsObject = CVPixelBufferGetIOSurface(contents)?.takeUnretainedValue()
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.pictureLayer.contents = contentsObject
            CATransaction.commit()
        }
    }

    /// 4×4, every texel R = 255, G = 128, B = A = 255, in the renderer's encoding (sRGB, 32-bit little-endian ARGB).
    private static func constantMap() -> CGImage? {
        let texels = [UInt32](repeating: 0xFFFF80FF, count: 16)
        let data = texels.withUnsafeBufferPointer { Data(buffer: $0) } as CFData
        guard let provider = CGDataProvider(data: data), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        return CGImage(width: 4, height: 4, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 16, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// 100×100 pt: white, a 2 pt red cross through the centre, black ticks every 10 pt along the top and left edges.
    private static func crossImage() -> CGImage? {
        let size = CGSize(width: 100.0, height: 100.0)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.red.setFill()
            context.fill(CGRect(x: size.width / 2.0 - 1.0, y: 0.0, width: 2.0, height: size.height))
            context.fill(CGRect(x: 0.0, y: size.height / 2.0 - 1.0, width: size.width, height: 2.0))
            UIColor.black.setFill()
            for i in 0 ... 10 {
                let position = CGFloat(i) * 10.0
                context.fill(CGRect(x: position - 0.5, y: 0.0, width: 1.0, height: i % 5 == 0 ? 10.0 : 5.0))
                context.fill(CGRect(x: 0.0, y: position - 0.5, width: i % 5 == 0 ? 10.0 : 5.0, height: 1.0))
            }
        }
        return image.cgImage
    }

    /// 64×64, R = x and G = y displacement (0.5 neutral): four horizontal and four vertical sine waves.
    private static func rippleMap() -> CGImage? {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let u = Double(x) / Double(side - 1)
                let v = Double(y) / Double(side - 1)
                let dx = sin(v * .pi * 8.0)
                let dy = sin(u * .pi * 8.0)
                let index = (y * side + x) * 4
                pixels[index + 0] = UInt8(max(0.0, min(255.0, (0.5 + 0.5 * dx) * 255.0)))
                pixels[index + 1] = UInt8(max(0.0, min(255.0, (0.5 + 0.5 * dy) * 255.0)))
                // B = 1 as SpaceWarpView writes it: at 0.5 the filtered content came out at about half opacity.
                pixels[index + 2] = 255
                pixels[index + 3] = 255
            }
        }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else {
            return nil
        }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
#endif

import Foundation
import DualRoundVideoModel
import AVFoundation
import CoreGraphics
import CoreText
import QuartzCore

// Simulator only: a device never sends drawn frames.
#if targetEnvironment(simulator)

/// Fake two-camera source for the Simulator (no cameras there). Draws animated
/// "back" (landscape) and "front" (selfie) scenes so the whole pipeline —
/// preview, transitions, compositing and recording — can be exercised without a device.
public final class SyntheticDualCameraSource: DualCameraSource {
    public weak var delegate: DualCameraSourceDelegate?
    public let queue = DispatchQueue(label: "SyntheticDualCameraSource.queue", qos: .userInteractive)
    public let isDualSupported = true

    private let size = CGSize(width: 540.0, height: 960.0)
    private var timer: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var formatDescription: CMVideoFormatDescription?
    private let startTime = CACurrentMediaTime()
    /// As an iPhone 17 Pro's triple camera.
    public let backZoom = DualCameraZoom(presets: [0.5, 1.0, 2.0, 4.0, 8.0], range: 0.5 ... 20.0)
    private let zoomLock = NSLock()
    private var zoomFactor: CGFloat = 1.0

    public init() {
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(self.size.width),
            kCVPixelBufferHeightKey as String: Int(self.size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &self.pool)
    }

    /// Synthetic frames are drawn upright.
    public func orientation(of camera: DualCameraPosition) -> CGImagePropertyOrientation {
        return .up
    }

    public func setActiveCamera(_ camera: DualCameraPosition) {
    }

    public func setBackZoom(_ factor: CGFloat) {
        self.zoomLock.lock()
        self.zoomFactor = factor
        self.zoomLock.unlock()
    }

    public func startRunning() {
        self.queue.async { [weak self] in
            guard let self, self.timer == nil else {
                return
            }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            #if DEBUG
            // `-DVMSlowCamera 1` makes the first frame come late, like a real camera starting up.
            let startDelay = UserDefaults.standard.bool(forKey: "DVMSlowCamera") ? 2.5 : 0.0
            #else
            let startDelay = 0.0
            #endif
            timer.schedule(deadline: .now() + startDelay, repeating: 1.0 / 30.0)
            timer.setEventHandler { [weak self] in
                self?.emitFrames()
            }
            timer.resume()
            self.timer = timer
        }
    }

    public func stopRunning() {
        self.queue.async {
            self.timer?.cancel()
            self.timer = nil
        }
    }

    private func emitFrames() {
        let now = CACurrentMediaTime()
        let time = now - self.startTime
        for camera in DualCameraPosition.allCases {
            guard let sampleBuffer = self.makeSampleBuffer(camera: camera, time: time, hostTime: now) else {
                continue
            }
            self.delegate?.cameraSource(self, didOutputVideo: sampleBuffer, camera: camera)
        }
    }

    private func makeSampleBuffer(camera: DualCameraPosition, time: Double, hostTime: Double) -> CMSampleBuffer? {
        guard let pool = self.pool else {
            return nil
        }
        var pixelBufferOut: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
        guard let pixelBuffer = pixelBufferOut else {
            return nil
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: Int(self.size.width),
            height: Int(self.size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            // Flip to UIKit-like coordinates (origin top-left).
            context.translateBy(x: 0.0, y: self.size.height)
            context.scaleBy(x: 1.0, y: -1.0)
            switch camera {
            case .back:
                self.zoomLock.lock()
                let zoom = self.zoomFactor
                self.zoomLock.unlock()
                // As a camera zoomed that far would see the scene: scaled about the middle.
                context.translateBy(x: self.size.width / 2.0, y: self.size.height / 2.0)
                context.scaleBy(x: zoom, y: zoom)
                context.translateBy(x: -self.size.width / 2.0, y: -self.size.height / 2.0)
                Self.drawLandscape(context: context, size: self.size, time: time, zoom: zoom)
            case .front:
                Self.drawSelfie(context: context, size: self.size, time: time)
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        // Fully describe the color up front so no consumer needs to add attachments later.
        CVBufferSetAttachment(pixelBuffer, kCVImageBufferCGColorSpaceKey, Self.colorSpace, .shouldPropagate)
        CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)

        if self.formatDescription == nil {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &self.formatDescription)
        }
        guard let formatDescription = self.formatDescription else {
            return nil
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: hostTime, preferredTimescale: 1_000_000_000),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescription: formatDescription, sampleTiming: &timing, sampleBufferOut: &sampleBuffer)
        return sampleBuffer
    }

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: Drawing

    private static func gradient(_ context: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else {
            return
        }
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func color(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
        return CGColor(
            red: CGFloat((hex >> 16) & 0xff) / 255.0,
            green: CGFloat((hex >> 8) & 0xff) / 255.0,
            blue: CGFloat(hex & 0xff) / 255.0,
            alpha: alpha
        )
    }

    /// `zoom` below 1 sees more than the frame: the mountains and the sea reach out that far.
    private static func drawLandscape(context: CGContext, size: CGSize, time: Double, zoom: CGFloat) {
        let reach = max(0.0, (1.0 / zoom - 1.0) / 2.0)
        let minX = -size.width * reach
        let maxX = size.width * (1.0 + reach)
        let maxY = size.height * (1.0 + reach)
        gradient(context, [color(0x3C8DD8), color(0x9FD0F0), color(0xF4E9C8)], from: .zero, to: CGPoint(x: 0.0, y: size.height * 0.55))

        // Sun
        let sunCenter = CGPoint(x: size.width * 0.72, y: size.height * 0.24 + CGFloat(sin(time * 0.5)) * 6.0)
        context.setFillColor(color(0xFFF4C2, 0.35))
        context.fillEllipse(in: CGRect(x: sunCenter.x - 70.0, y: sunCenter.y - 70.0, width: 140.0, height: 140.0))
        context.setFillColor(color(0xFFF8DC))
        context.fillEllipse(in: CGRect(x: sunCenter.x - 38.0, y: sunCenter.y - 38.0, width: 76.0, height: 76.0))

        // Clouds drifting
        context.setFillColor(color(0xFFFFFF, 0.85))
        for i in 0 ..< 3 {
            let x = (CGFloat(time) * (14.0 + CGFloat(i) * 6.0) + CGFloat(i) * 210.0).truncatingRemainder(dividingBy: size.width + 240.0) - 120.0
            let y = size.height * (0.12 + CGFloat(i) * 0.07)
            context.fillEllipse(in: CGRect(x: x, y: y, width: 120.0, height: 36.0))
            context.fillEllipse(in: CGRect(x: x + 30.0, y: y - 18.0, width: 70.0, height: 44.0))
        }

        // Mountains (parallax)
        let layers: [(UInt32, CGFloat, CGFloat, CGFloat)] = [
            (0x6C8FA8, 0.46, 60.0, 4.0),
            (0x3F7A55, 0.56, 90.0, 9.0),
            (0x2A5E3A, 0.68, 120.0, 16.0)
        ]
        for (hex, baseline, amplitude, speed) in layers {
            let path = CGMutablePath()
            let offset = CGFloat(time) * speed
            path.move(to: CGPoint(x: minX, y: maxY))
            var x = minX
            while x <= maxX + 10.0 {
                let p = (x + offset) / size.width * .pi * 2.0
                let y = size.height * baseline - amplitude * (0.6 * sin(p * 1.3) + 0.4 * sin(p * 3.1 + 1.0)).magnitude
                path.addLine(to: CGPoint(x: x, y: y))
                x += 10.0
            }
            path.addLine(to: CGPoint(x: x, y: maxY))
            path.closeSubpath()
            context.setFillColor(color(hex))
            context.addPath(path)
            context.fillPath()
        }

        // Sea (drawLinearGradient fills the whole clip, so clip to the sea band)
        context.saveGState()
        context.clip(to: CGRect(x: minX, y: size.height * 0.78, width: maxX - minX, height: maxY - size.height * 0.78))
        gradient(context, [color(0x2C7DA0), color(0x184E77)], from: CGPoint(x: 0.0, y: size.height * 0.78), to: CGPoint(x: 0.0, y: size.height))
        context.restoreGState()
        context.setFillColor(color(0xFFFFFF, 0.25))
        for i in 0 ..< 6 {
            let y = size.height * 0.82 + CGFloat(i) * 26.0
            let x = (CGFloat(time) * 30.0 + CGFloat(i) * 90.0).truncatingRemainder(dividingBy: size.width)
            context.fill(CGRect(x: x, y: y, width: 80.0, height: 2.0))
        }

        drawLabel(context: context, text: "BACK", center: CGPoint(x: size.width / 2.0, y: size.height * 0.62))
    }

    private static func drawSelfie(context: CGContext, size: CGSize, time: Double) {
        gradient(context, [color(0xF7B267), color(0xF4845F), color(0xC0566F)], from: .zero, to: CGPoint(x: size.width, y: size.height))

        let sway = CGFloat(sin(time * 1.2)) * 10.0
        let center = CGPoint(x: size.width / 2.0 + sway, y: size.height * 0.5)

        // Shoulders
        context.setFillColor(color(0x264653))
        context.fillEllipse(in: CGRect(x: center.x - 190.0, y: center.y + 120.0, width: 380.0, height: 320.0))
        // Head
        context.setFillColor(color(0xF2C9A0))
        context.fillEllipse(in: CGRect(x: center.x - 105.0, y: center.y - 150.0, width: 210.0, height: 250.0))
        // Hair
        context.setFillColor(color(0x3D2C2E))
        context.fillEllipse(in: CGRect(x: center.x - 112.0, y: center.y - 168.0, width: 224.0, height: 120.0))
        // Sunglasses
        context.setFillColor(color(0x111111))
        context.fillEllipse(in: CGRect(x: center.x - 80.0, y: center.y - 50.0, width: 70.0, height: 46.0))
        context.fillEllipse(in: CGRect(x: center.x + 10.0, y: center.y - 50.0, width: 70.0, height: 46.0))
        context.fill(CGRect(x: center.x - 12.0, y: center.y - 36.0, width: 24.0, height: 5.0))
        // Smile
        let smile = 0.5 + 0.5 * CGFloat(sin(time * 2.0))
        context.setStrokeColor(color(0x8A3B2E))
        context.setLineWidth(7.0)
        context.setLineCap(.round)
        context.addArc(center: CGPoint(x: center.x, y: center.y + 22.0), radius: 40.0, startAngle: .pi * (0.15 - 0.05 * smile), endAngle: .pi * (0.85 + 0.05 * smile), clockwise: false)
        context.strokePath()

        drawLabel(context: context, text: "FRONT", center: CGPoint(x: size.width / 2.0, y: size.height * 0.3))
    }

    private static func drawLabel(context: CGContext, text: String, center: CGPoint) {
        let font = CTFontCreateWithName("SFProRounded-Bold" as CFString, 34.0, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(0xFFFFFF, 0.9)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.saveGState()
        // Text draws in a y-up space; undo the flip locally.
        context.translateBy(x: center.x - bounds.width / 2.0, y: center.y + bounds.height / 2.0)
        context.scaleBy(x: 1.0, y: -1.0)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

#endif

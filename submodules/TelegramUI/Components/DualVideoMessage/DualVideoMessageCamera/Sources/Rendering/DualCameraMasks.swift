import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import DualRoundVideoModel
import Vision

/// A mask on the front camera's picture, following the face — for now what Vision and Core Image allow: beauty (a
/// retoucher's work, not an airbrush), a pixelated face and a meme face.
/// Telegram's own masks take `DualCameraMasks`'s place: it gets every front frame and gives back what to show and
/// record.
public enum DualCameraMask: Int, CaseIterable {
    case none
    case beauty
    case incognito
    case meme

    /// On the dial: its icon (an SF Symbol); its name is `DualVideoMessageStrings.maskNames`.
    var symbol: String {
        switch self {
        case .none:
            return "circle.slash"
        case .beauty:
            return "sparkles"
        case .incognito:
            return "square.grid.3x3"
        case .meme:
            return "eyes"
        }
    }

    fileprivate var followsFace: Bool {
        return self != .none
    }
}

/// Puts the chosen mask on the front camera's frames as they arrive, so the screen and the file get it alike.
/// Changing masks cross-fades; a face mask eases in once Vision finds the face, and out a moment after it's lost.
final class DualCameraMasks {
    private let lock = NSLock()
    private var chosen = DualCameraMask.none
    private let faces = FaceTracker()
    private let beauty = BeautyRetouch()

    // Capture queue.
    private var shown = DualCameraMask.none
    private var previous = DualCameraMask.none
    private var changeTime = -Double.greatestFiniteMagnitude

    private static let fadeDuration = 0.3

    /// Compiles what the masks need, off the calling queue (a mask chosen before starts as soon as it is ready).
    func prepare() {
        BeautyRetouch.prepare()
    }

    /// Any queue.
    var mask: DualCameraMask {
        get {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.chosen
        }
        set {
            self.lock.lock()
            self.chosen = newValue
            self.lock.unlock()
            if newValue == .beauty {
                BeautyRetouch.prepare()
            }
        }
    }

    /// Capture queue: `image` is the frame as shown (upright, mirrored), made from `pixelBuffer` turned by
    /// `orientation`. `isVisible`: whether it is on screen (only then is the face looked for).
    func apply(to image: CIImage, pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, time: Double, isVisible: () -> Bool) -> CIImage {
        let mask = self.mask
        if mask != self.shown {
            let fade = (time - self.changeTime) / Self.fadeDuration
            if fade >= 0.0, fade < 1.0, mask == self.previous {
                // Back to it before the change was through: from the mix on screen, back (the dissolve is symmetric).
                self.previous = self.shown
                self.changeTime = time - (1.0 - fade) * Self.fadeDuration
            } else {
                // (Mid-change to yet another: from whichever of the two shows more.)
                if !(fade >= 0.0 && fade < 0.5) {
                    self.previous = self.shown
                }
                self.changeTime = time
            }
            self.shown = mask
        }
        let fade = (time - self.changeTime) / Self.fadeDuration
        let isFading = fade >= 0.0 && fade < 1.0 && self.previous != mask
        guard mask != .none || isFading else {
            return image
        }
        var face: (face: FaceTracker.Face, amount: CGFloat)?
        if mask.followsFace || (isFading && self.previous.followsFace) {
            if isVisible() {
                self.faces.offer(pixelBuffer, orientation: orientation, time: time)
            }
            face = self.faces.face(at: time)
        }
        let output = self.render(mask, image, face: face)
        guard isFading else {
            return output
        }
        let t = CGFloat(fade * fade * (3.0 - 2.0 * fade))
        return self.render(self.previous, image, face: face).applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: output, kCIInputTimeKey: t]).cropped(to: image.extent)
    }

    private func render(_ mask: DualCameraMask, _ image: CIImage, face: (face: FaceTracker.Face, amount: CGFloat)?) -> CIImage {
        switch mask {
        case .none:
            return image
        case .beauty:
            return face.map { self.beauty.apply(to: image, face: $0.face, amount: $0.amount) } ?? image
        case .incognito:
            return face.map { Self.incognito(image, face: $0.face, amount: $0.amount) } ?? image
        case .meme:
            return face.map { Self.meme(image, face: $0.face, amount: $0.amount) } ?? image
        }
    }

    /// Googly eyes and a big mouth that follows every word: a bulge over each eye and one over the mouth.
    private static func meme(_ image: CIImage, face: FaceTracker.Face, amount: CGFloat) -> CIImage {
        let extent = image.extent
        guard let face = FaceGeometry(face, in: extent) else {
            return image
        }
        var bulges: [(center: CGPoint, radius: CGFloat, scale: CGFloat)] = face.eyes.map { ($0, face.span * 0.62, 0.62) }
        if let lips = face.features[.outerLips], lips.count > 2 {
            let across = lips.map { face.local($0).x }
            let width = ((across.max() ?? 0.0) - (across.min() ?? 0.0)) * face.span
            bulges.append((lips.centroid, max(width * 0.9, face.span * 0.55), 0.75))
        }
        var output = image.clampedToExtent()
        for bulge in bulges {
            output = output.applyingFilter("CIBumpDistortion", parameters: [
                kCIInputCenterKey: CIVector(cgPoint: bulge.center),
                kCIInputRadiusKey: bulge.radius,
                kCIInputScaleKey: bulge.scale * amount,
            ])
        }
        return output.cropped(to: extent)
    }

    /// The head in big pixels: an oval over the face and up over the hair, soft at its edge, tilted with it.
    private static func incognito(_ image: CIImage, face: FaceTracker.Face, amount: CGFloat) -> CIImage {
        let extent = image.extent
        let box = CGRect(x: extent.minX + face.bounds.minX * extent.width, y: extent.minY + face.bounds.minY * extent.height, width: face.bounds.width * extent.width, height: face.bounds.height * extent.height)
        let eyes = face.eyes.map { CGPoint(x: extent.minX + $0.x * extent.width, y: extent.minY + $0.y * extent.height) }
        let roll = atan2(eyes[1].y - eyes[0].y, eyes[1].x - eyes[0].x)
        let center = CGPoint(x: box.midX, y: box.midY + box.height * 0.1)
        let pixels = image.clampedToExtent().applyingFilter("CIPixellate", parameters: [
            kCIInputCenterKey: CIVector(x: extent.minX, y: extent.minY),
            kCIInputScaleKey: max((box.width / 8.0 / 4.0).rounded() * 4.0, 8.0),
        ]).cropped(to: extent)
        let oval = CIFilter(name: "CIRadialGradient", parameters: [
            kCIInputCenterKey: CIVector(x: 0.0, y: 0.0),
            "inputRadius0": 86.0,
            "inputRadius1": 100.0,
            "inputColor0": CIColor(red: amount, green: amount, blue: amount),
            "inputColor1": CIColor(red: 0.0, green: 0.0, blue: 0.0),
        ])?.outputImage?.transformed(by: CGAffineTransform(translationX: center.x, y: center.y).rotated(by: roll).scaledBy(x: box.width * 0.72 / 100.0, y: box.height * 0.9 / 100.0)).cropped(to: extent)
        guard let oval else {
            return image
        }
        return pixels.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: oval])
    }
}

/// Beauty the way a retoucher does it, and only that much: blotches, redness and the shadows of fine lines go,
/// while the pores, the skin's sheen and every hair (brows, lashes, stubble, a beard) stay; a softer light on the
/// skin, a little more under the eyes; crisper eyes, whiter eye whites and teeth. Nothing is reshaped. Core
/// Image has no such filter, so it is two small kernels over a mask drawn from Vision's landmarks.
private final class BeautyRetouch {
    /// The last mask drawn (capture queue): a face only moves when Vision answers.
    private var cache: (face: FaceTracker.Face, extent: CGRect, mask: CIImage)?

    func apply(to image: CIImage, face: FaceTracker.Face, amount: CGFloat) -> CIImage {
        let extent = image.extent
        guard let kernels = Self.kernels, let geometry = FaceGeometry(face, in: extent) else {
            return image
        }
        let mask: CIImage
        if let cache = self.cache, cache.face == face, cache.extent == extent {
            mask = cache.mask
        } else {
            guard let drawn = Self.mask(geometry) else {
                return image
            }
            mask = drawn
            self.cache = (face, extent, drawn)
        }
        // Two scales, from the face's size: the pores' (and the camera's grain) and the blotches'.
        let blur = { (input: CIImage, sigma: CGFloat) in input.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma)).cropped(to: extent) }
        let coarseSigma = max(geometry.span / 22.0, 2.0)
        let fine = blur(image, max(geometry.span / 110.0, 0.6))
        let coarse = blur(image, coarseSigma)
        guard let grain = kernels.grain.apply(extent: extent, arguments: [image, fine]), let retouched = kernels.retouch.apply(extent: extent, arguments: [image, fine, coarse, blur(grain, coarseSigma), mask, NSNumber(value: Double(amount))]) else {
            return image
        }
        // Colours a touch livelier (skin tones are kept as they are).
        return retouched.applyingFilter("CIVibrance", parameters: [kCIInputAmountKey: 0.15 * amount])
    }

    /// The mask, drawn small and soft-edged: red the skin (the face but its eyes, brows and lips), green the eyes
    /// and the teeth, blue under the eyes.
    private static func mask(_ face: FaceGeometry) -> CIImage? {
        guard let contour = face.features[.contour], contour.count >= 5 else {
            return nil
        }
        // The face: the jaw's line, closed over the forehead by an arch a span above the eyes.
        let start = face.local(contour[0])
        let end = face.local(contour[contour.count - 1])
        let archCenter = CGPoint(x: (start.x + end.x) / 2.0, y: (start.y + end.y) / 2.0)
        let archRadius = CGSize(width: abs(end.x - start.x) / 2.0, height: max(1.0 - archCenter.y, 0.3))
        var outline = contour
        for step in 0 ... 12 {
            let t = CGFloat(step) / 12.0
            let angle = CGFloat.pi * (end.x > start.x ? t : 1.0 - t)
            outline.append(face.point(archCenter.x + archRadius.width * cos(angle), archCenter.y + archRadius.height * sin(angle)))
        }
        let region = outline.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -face.span * 0.3, dy: -face.span * 0.3)
        // About 48 pixels between the eyes is plenty for a soft mask.
        let scale = min(48.0 / face.span, 1.0)
        let width = Int((region.width * scale).rounded(.up))
        let height = Int((region.height * scale).rounded(.up))
        guard width > 4, height > 4, width < 1024, height < 1024, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return nil
        }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -region.minX, y: -region.minY)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let draw = { (points: [CGPoint]?, fill: Bool, lineWidth: CGFloat) in
            guard let points, points.count > 1 else {
                return
            }
            let path = CGMutablePath()
            path.addLines(between: points)
            if fill {
                path.closeSubpath()
                context.addPath(path)
                context.fillPath()
            }
            if lineWidth > 0.0 {
                context.setLineWidth(lineWidth)
                context.addPath(path)
                context.strokePath()
            }
        }
        // The skin…
        context.setFillColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
        draw(outline, true, 0.0)
        // …but the eyes with their lashes, the brows and the lips.
        context.setFillColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        context.setStrokeColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        draw(face.features[.leftEye]?.scaled(1.4), true, face.span * 0.1)
        draw(face.features[.rightEye]?.scaled(1.4), true, face.span * 0.1)
        draw(face.features[.leftBrow], false, face.span * 0.24)
        draw(face.features[.rightBrow], false, face.span * 0.24)
        draw(face.features[.outerLips], true, face.span * 0.06)
        // Under the eyes, softly (added: it lies on the skin).
        context.setBlendMode(.plusLighter)
        let roll = atan2(face.across.y, face.across.x)
        for eye in face.eyes {
            context.saveGState()
            context.translateBy(x: eye.x - face.up.x * face.span * 0.3, y: eye.y - face.up.y * face.span * 0.3)
            context.rotate(by: roll)
            context.scaleBy(x: face.span * 0.3, y: face.span * 0.14)
            context.drawRadialGradient(Self.underEye, startCenter: .zero, startRadius: 0.0, endCenter: .zero, endRadius: 1.0, options: [])
            context.restoreGState()
        }
        // The eyes and the teeth (added: they lie in the skin's holes).
        context.setFillColor(red: 0.0, green: 1.0, blue: 0.0, alpha: 1.0)
        draw(face.features[.leftEye]?.scaled(1.05), true, 0.0)
        draw(face.features[.rightEye]?.scaled(1.05), true, 0.0)
        draw(face.features[.innerLips], true, 0.0)
        guard let picture = context.makeImage() else {
            return nil
        }
        return CIImage(cgImage: picture, options: [.colorSpace: NSNull()])
            .applyingGaussianBlur(sigma: Double(face.span * scale * 0.07))
            .transformed(by: CGAffineTransform(translationX: region.minX, y: region.minY).scaledBy(x: 1.0 / scale, y: 1.0 / scale))
    }

    private static let underEye = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0), CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)] as CFArray, locations: [0.0, 1.0])!

    // MARK: Kernels

    private static let lock = NSLock()
    private static var compiled: (grain: CIColorKernel, retouch: CIColorKernel)?
    private static var isPreparing = false

    private static var kernels: (grain: CIColorKernel, retouch: CIColorKernel)? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.compiled
    }

    /// Compiles the kernels off the capture queue, once (beauty starts as soon as they're ready).
    static func prepare() {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard !self.isPreparing else {
            return
        }
        self.isPreparing = true
        DispatchQueue.global(qos: .utility).async {
            do {
                let kernels = try CIKernel.kernels(withMetalString: Self.source)
                let named = { (name: String) in kernels.first { $0.name == name } as? CIColorKernel }
                if let grain = named("beautyGrain"), let retouch = named("beautyRetouch") {
                    self.lock.lock()
                    self.compiled = (grain, retouch)
                    self.lock.unlock()
                }
            } catch {
                #if DEBUG
                DebugLog.print("beauty kernels failed: \(error)")
                #endif
            }
        }
    }

    /// In the picture's sRGB values. `grain`: how much fine grain there is at a point, squared — averaged around,
    /// it tells hair from skin. `retouch`: the image, it blurred at the pores' and the blotches' scales, the grain
    /// averaged, and the mask.
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    [[stitchable]] float4 beautyGrain(coreimage::sample_t image, coreimage::sample_t fine) {
        float d = dot(image.rgb - fine.rgb, float3(0.299, 0.587, 0.114));
        return float4(float3(d * d), 1.0);
    }

    [[stitchable]] float4 beautyRetouch(coreimage::sample_t image, coreimage::sample_t fine, coreimage::sample_t coarse, coreimage::sample_t grain, coreimage::sample_t mask, float amount) {
        const float3 luma = float3(0.299, 0.587, 0.114);
        float3 color = image.rgb;
        // Hair (brows, lashes, stubble, a beard) has much more fine grain than skin: it is left as it is.
        float skin = mask.r * amount * (1.0 - smoothstep(0.016, 0.036, sqrt(grain.r)));
        float sparkle = mask.g * amount;
        float under = mask.b * amount;
        // Blotches (between the two scales) go: darker ones (spots, redness, the shadows of fine lines) more
        // than lighter ones (the skin's sheen); strong edges stay, and most of the finest grain (the pores).
        float3 band = fine.rgb - coarse.rgb;
        float bandLuma = dot(band, luma);
        float edges = 1.0 - smoothstep(0.03, 0.09, abs(bandLuma));
        float3 blotches = edges * ((bandLuma < 0.0 ? 0.85 : 0.45) * bandLuma + 0.9 * (band - bandLuma));
        color -= skin * (blotches + 0.2 * (image.rgb - fine.rgb));
        // A softer light on the skin, a little more under the eyes.
        color *= pow(max(dot(color, luma), 0.004), -(0.045 * skin + 0.09 * under));
        // Eyes and teeth: crisper, their whites whiter.
        color += sparkle * 0.3 * (image.rgb - coarse.rgb);
        float bright = dot(color, luma);
        color = mix(color, float3(bright * 1.05), sparkle * 0.4 * smoothstep(0.35, 0.75, bright));
        return float4(color, image.a);
    }
    """
}

/// A face in the picture's pixels, with its own axes: across (from eye to eye) and up (from the chin to the
/// brows), the distance between the eyes for a unit.
private struct FaceGeometry {
    let eyes: [CGPoint]
    let features: [FaceTracker.Feature: [CGPoint]]
    let span: CGFloat
    let mid: CGPoint
    let across: CGPoint
    let up: CGPoint

    init?(_ face: FaceTracker.Face, in extent: CGRect) {
        let place = { (point: CGPoint) in CGPoint(x: extent.minX + point.x * extent.width, y: extent.minY + point.y * extent.height) }
        let eyes = face.eyes.map(place)
        guard eyes.count == 2 else {
            return nil
        }
        let span = hypot(eyes[1].x - eyes[0].x, eyes[1].y - eyes[0].y)
        guard span > 4.0 else {
            return nil
        }
        self.eyes = eyes
        self.features = face.features.mapValues { $0.map(place) }
        self.span = span
        self.mid = CGPoint(x: (eyes[0].x + eyes[1].x) / 2.0, y: (eyes[0].y + eyes[1].y) / 2.0)
        self.across = CGPoint(x: (eyes[1].x - eyes[0].x) / span, y: (eyes[1].y - eyes[0].y) / span)
        // Away from the chin (the jaw's line lies below the eyes).
        var up = CGPoint(x: -self.across.y, y: self.across.x)
        if let jaw = self.features[.contour]?.centroid, (self.mid.x - jaw.x) * up.x + (self.mid.y - jaw.y) * up.y < 0.0 {
            up = CGPoint(x: -up.x, y: -up.y)
        }
        self.up = up
    }

    /// A point given in the face's own coordinates: spans from between the eyes, across and up.
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        return CGPoint(x: self.mid.x + (self.across.x * x + self.up.x * y) * self.span, y: self.mid.y + (self.across.y * x + self.up.y * y) * self.span)
    }

    /// A picture's point in the face's own coordinates.
    func local(_ point: CGPoint) -> CGPoint {
        let dx = (point.x - self.mid.x) / self.span
        let dy = (point.y - self.mid.y) / self.span
        return CGPoint(x: dx * self.across.x + dy * self.across.y, y: dx * self.up.x + dy * self.up.y)
    }
}

private extension Array where Element == CGPoint {
    var centroid: CGPoint {
        let sum = self.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        let count = CGFloat(Swift.max(self.count, 1))
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    /// Grown (or shrunk) about its centroid.
    func scaled(_ factor: CGFloat) -> [CGPoint] {
        let center = self.centroid
        return self.map { CGPoint(x: center.x + ($0.x - center.x) * factor, y: center.y + ($0.y - center.y) * factor) }
    }
}

/// Finds the face in the front camera's frames with Vision, off the capture queue, as often as it keeps up.
private final class FaceTracker {
    enum Feature: CaseIterable {
        case contour
        case leftEye
        case rightEye
        case leftBrow
        case rightBrow
        case outerLips
        case innerLips
    }

    struct Face: Equatable {
        /// In the picture as shown, 0…1 with y up (as Core Image has it): the eyes (left to right), the face, and
        /// the outlines of its features.
        var eyes: [CGPoint]
        var bounds: CGRect
        var features: [Feature: [CGPoint]]

        init(eyes: [CGPoint], bounds: CGRect, features: [Feature: [CGPoint]]) {
            self.eyes = eyes
            self.bounds = bounds
            self.features = features
        }

        init?(_ observation: VNFaceObservation) {
            let box = observation.boundingBox
            let points = { (region: VNFaceLandmarkRegion2D?) -> [CGPoint]? in
                guard let region, region.pointCount > 0 else {
                    return nil
                }
                return region.normalizedPoints.map { CGPoint(x: box.minX + $0.x * box.width, y: box.minY + $0.y * box.height) }
            }
            guard let landmarks = observation.landmarks, let left = (points(landmarks.leftPupil) ?? points(landmarks.leftEye))?.centroid, let right = (points(landmarks.rightPupil) ?? points(landmarks.rightEye))?.centroid else {
                return nil
            }
            self.eyes = [left, right].sorted { $0.x < $1.x }
            self.bounds = box
            let regions: [Feature: VNFaceLandmarkRegion2D?] = [
                .contour: landmarks.faceContour,
                .leftEye: landmarks.leftEye,
                .rightEye: landmarks.rightEye,
                .leftBrow: landmarks.leftEyebrow,
                .rightBrow: landmarks.rightEyebrow,
                .outerLips: landmarks.outerLips,
                .innerLips: landmarks.innerLips,
            ]
            self.features = regions.compactMapValues { points($0) }
        }

        func mixed(with other: Face, _ t: CGFloat) -> Face {
            let mix = { (a: CGFloat, b: CGFloat) in a + (b - a) * t }
            let point = { (a: CGPoint, b: CGPoint) in CGPoint(x: mix(a.x, b.x), y: mix(a.y, b.y)) }
            var features = other.features
            for (feature, points) in self.features {
                if let next = other.features[feature], next.count == points.count {
                    features[feature] = zip(points, next).map(point)
                }
            }
            return Face(eyes: zip(self.eyes, other.eyes).map(point), bounds: CGRect(x: mix(self.bounds.minX, other.bounds.minX), y: mix(self.bounds.minY, other.bounds.minY), width: mix(self.bounds.width, other.bounds.width), height: mix(self.bounds.height, other.bounds.height)), features: features)
        }
    }

    private let queue = DispatchQueue(label: "org.telegram.dual-video.masks", qos: .userInitiated)
    private let request = VNDetectFaceLandmarksRequest()
    private let lock = NSLock()
    private var isBusy = false
    private var latest: (face: Face, time: Double)?
    private var amount: CGFloat = 0.0
    private var lastQuery: Double?

    /// Capture queue: looks for the face in this frame, unless still busy with the last one.
    func offer(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, time: Double) {
        self.lock.lock()
        guard !self.isBusy else {
            self.lock.unlock()
            return
        }
        self.isBusy = true
        self.lock.unlock()
        self.queue.async {
            try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:]).perform([self.request])
            // The biggest face (the nearest).
            let face = (self.request.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }).flatMap(Face.init)
            self.lock.lock()
            if let face {
                // A little smoothed: Vision's points tremble.
                if let last = self.latest, time - last.time < 0.25 {
                    self.latest = (last.face.mixed(with: face, 0.6), time)
                } else {
                    self.latest = (face, time)
                }
            }
            self.isBusy = false
            self.lock.unlock()
        }
    }

    /// Capture queue, every frame: the face to draw on, and how much — easing in as it is found, and out a moment
    /// after it is lost (a face turned away for an instant stays covered).
    func face(at time: Double) -> (face: Face, amount: CGFloat)? {
        self.lock.lock()
        defer { self.lock.unlock() }
        let dt = CGFloat(min(max(time - (self.lastQuery ?? time), 0.0), 0.1))
        self.lastQuery = time
        let isSeen = self.latest.map { abs(time - $0.time) < 0.5 } ?? false
        self.amount = isSeen ? min(self.amount + dt / 0.2, 1.0) : max(self.amount - dt / 0.3, 0.0)
        guard let latest = self.latest, self.amount > 0.0 else {
            return nil
        }
        return (latest.face, self.amount * self.amount * (3.0 - 2.0 * self.amount))
    }
}

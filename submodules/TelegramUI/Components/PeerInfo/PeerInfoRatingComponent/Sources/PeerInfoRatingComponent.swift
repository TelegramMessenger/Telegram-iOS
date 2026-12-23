import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import Svg

// The SVG badges have transparent margins inside their 26 pt image canvas.
private func ratingImageLeftInset(_ image: UIImage?) -> CGFloat? {
    guard let image, let cgImage = image.cgImage else { return nil }
    let width = cgImage.width
    let height = cgImage.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    return pixels.withUnsafeMutableBytes { buffer -> CGFloat? in
        guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
            return nil
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        for x in 0 ..< width {
            for y in 0 ..< height {
                if buffer[(y * width + x) * 4 + 3] > 0 {
                    return CGFloat(x) / image.scale
                }
            }
        }
        return nil
    }
}

// How far each level's number (1 to 99) is moved down from the badge's middle: the badge shapes differ, and some carry
// their visual centre a little higher or lower. Horizontally the number is centred by its glyphs.
private let numberOffsetsY: [CGFloat] = [
    -0.33,
    -0.495,
    -1.4025,
    -0.495,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.41250000000000003,
    1.32,
    1.32,
    0.41250000000000003,
    0.2475,
    0.33,
    0.49500000000000005,
    0.9075000000000001,
    0.49500000000000005,
    0.5775,
    -0.9075,
    -0.41250000000000003,
    -0.9075,
    -0.66,
    -0.49500000000000005,
    -0.165,
    -0.16499999999999998,
    0.0,
    0.0,
    -0.0825,
    0.08249999999999998,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
]

private func ratingLevelIndex(_ level: Int) -> Int {
    if level < 0 {
        return 1
    } else if level <= 10 {
        return max(1, level)
    } else if level <= 90 {
        return (level / 10) * 10
    } else {
        return 90
    }
}

private let ratingBackgroundOffsetsY: [Int: CGFloat] = [
    3: -0.8250000000000001,
    7: 0.33,
    40: 1.0,
    60: 0.2475,
    70: 0.33,
    80: 0.2475,
]

private struct RatingTextLayout {
    var size: CGSize
    var opticalBounds: CGRect
}

/// The badge's inner image: the level's shape in `backgroundColor`, with the level number in `foregroundColor`, drawn at
/// `scale` (the screen's when nil). The shape's SVG comes from `bundle`; `drawsNumber` false draws the shape alone.
func ratingBackgroundImage(level: Int, size: CGSize, backgroundColor: UIColor, foregroundColor: UIColor, scale: CGFloat? = nil, bundle: Bundle = .main, drawsNumber: Bool = true) -> UIImage? {
    let levelIndex = ratingLevelIndex(level)
    
    let weight: CGFloat = UIFont.Weight.semibold.rawValue
    let width: CGFloat = -0.1
    
    let descriptor: UIFontDescriptor
    if #available(iOS 14.0, *) {
        descriptor = UIFont.systemFont(ofSize: 10.0).fontDescriptor
    } else {
        descriptor = UIFont.systemFont(ofSize: 10.0, weight: UIFont.Weight.semibold).fontDescriptor
    }

    let symbolicTraits = descriptor.symbolicTraits
    var updatedDescriptor: UIFontDescriptor? = descriptor.withSymbolicTraits(symbolicTraits)
    updatedDescriptor = updatedDescriptor?.withDesign(.default)
    if #available(iOS 14.0, *) {
        updatedDescriptor = updatedDescriptor?.addingAttributes([
            UIFontDescriptor.AttributeName.traits: [UIFontDescriptor.TraitKey.weight: weight]
        ])
    }
    if #available(iOS 16.0, *) {
        updatedDescriptor = updatedDescriptor?.addingAttributes([
            UIFontDescriptor.AttributeName.traits: [UIFontDescriptor.TraitKey.width: width]
        ])
    }
    
    let font: UIFont
    if let updatedDescriptor {
        font = UIFont(descriptor: updatedDescriptor, size: 10.0)
    } else {
        font = UIFont(descriptor: descriptor, size: 10.0)
    }
    
    let attributedText = NSAttributedString(string: "\(level)", attributes: [
        NSAttributedString.Key.font: font,
        NSAttributedString.Key.foregroundColor: foregroundColor
    ])
    
    var boundingRect = attributedText.boundingRect(with: CGSize(width: 100.0, height: 100.0), options: .usesLineFragmentOrigin, context: nil)
    boundingRect.size.width = ceil(boundingRect.size.width)
    boundingRect.size.height = ceil(boundingRect.size.height)
    
    // The number's ink, drawn opaque whatever its colour: a clear number (cut out of the shape) has the same place as a
    // visible one, which the tinted layers (`ratingTintableImages`) rely on.
    let measuredText = NSAttributedString(string: "\(level)", attributes: [
        NSAttributedString.Key.font: font,
        NSAttributedString.Key.foregroundColor: UIColor.black
    ])
    var textLayout: RatingTextLayout?
    if let context = DrawingContext(size: boundingRect.size, scale: scale ?? 0.0, opaque: false, clear: true) {
        context.withContext { c in
            UIGraphicsPushContext(c)
            defer {
                UIGraphicsPopContext()
            }
            
            measuredText.draw(at: CGPoint())
        }
        var minFilledLineY = Int(context.scaledSize.height) - 1
        var maxFilledLineY = 0
        var minFilledLineX = Int(context.scaledSize.width) - 1
        var maxFilledLineX = 0
        for y in 0 ..< Int(context.scaledSize.height) {
            let linePtr = context.bytes.advanced(by: max(0, y) * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            
            for x in 0 ..< Int(context.scaledSize.width) {
                let pixelPtr = linePtr.advanced(by: x)
                if pixelPtr.pointee != 0 {
                    minFilledLineY = min(y, minFilledLineY)
                    maxFilledLineY = max(y, maxFilledLineY)
                    minFilledLineX = min(x, minFilledLineX)
                    maxFilledLineX = max(x, maxFilledLineX)
                }
            }
        }
        
        var opticalBounds = CGRect()
        if minFilledLineX <= maxFilledLineX && minFilledLineY <= maxFilledLineY {
            opticalBounds.origin.x = CGFloat(minFilledLineX) / context.scale
            opticalBounds.origin.y = CGFloat(minFilledLineY) / context.scale
            opticalBounds.size.width = CGFloat(maxFilledLineX - minFilledLineX + 1) / context.scale
            opticalBounds.size.height = CGFloat(maxFilledLineY - minFilledLineY + 1) / context.scale
        }
        
        textLayout = RatingTextLayout(size: boundingRect.size, opticalBounds: opticalBounds)
    }
    
    return generateImage(size, scale: scale, rotatedContext: { size, context in
        UIGraphicsPushContext(context)
        defer {
            UIGraphicsPopContext()
        }
        
        context.clear(CGRect(origin: CGPoint(), size: size))
        
        if level < 0 {
            if let image = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/InlineRatingWarning"), color: backgroundColor) {
                image.draw(in: CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - image.size.width) * 0.5), y: floorToScreenPixels((size.height - image.size.height) * 0.5)), size: image.size))
            }
            return
        }
        
        if let url = bundle.url(forResource: "profile_level\(levelIndex)_inner", withExtension: "svg"), let data = try? Data(contentsOf: url) {
            if let image = generateTintedImage(image: drawSvgImage(data: data, size: size, backgroundColor: nil, foregroundColor: nil, scale: 0.0, opaque: false), color: backgroundColor) {
                image.draw(in: CGRect(origin: CGPoint(x: 0.0, y: ratingBackgroundOffsetsY[levelIndex] ?? 0.0), size: size), blendMode: .normal, alpha: 1.0)
            }
        }
        
        if foregroundColor.alpha < 1.0 {
            context.setBlendMode(.copy)
        } else {
            context.setBlendMode(.normal)
        }
        
        if let textLayout, drawsNumber {
            let titleScale: CGFloat
            if level < 0 {
                if abs(level) < 10 {
                    titleScale = 0.8
                } else if abs(level) < 100 {
                    titleScale = 0.6
                } else {
                    titleScale = 0.4
                }
            } else if level < 10 {
                titleScale = 1.0
            } else if level < 100 {
                titleScale = 0.8
            } else {
                titleScale = 0.6
            }
            
            let textFrame = CGRect(origin: CGPoint(x: (size.width - textLayout.size.width) * 0.5, y: (size.height - textLayout.size.height) * 0.5), size: textLayout.size)
            
            context.saveGState()
            context.translateBy(x: textFrame.midX, y: textFrame.midY)
            context.scaleBy(x: titleScale, y: titleScale)
            context.translateBy(x: -textFrame.midX, y: -textFrame.midY)
            
            var drawPoint: CGPoint
            drawPoint = textFrame.origin
            
            // Centred by what the glyphs draw, not by their advances: digits have side bearings and the system font's
            // are proportional, so an advance-centred "88" or "100" sits off the middle.
            if !textLayout.opticalBounds.isEmpty {
                drawPoint.x += textFrame.width * 0.5 - textLayout.opticalBounds.midX
            }
            if level >= 1 && level <= 99 {
                drawPoint.y += numberOffsetsY[level - 1]
            }
            
            attributedText.draw(at: drawPoint)
            
            context.restoreGState()
        }
    })
}

/// The badge as white layers to tint (`PeerInfoRatingComponent.tintsColors`): the shape, tinted with the background colour,
/// and the number, tinted with the foreground colour above it. Under a clear number the shape is `cutShape`, the number cut
/// out of it; under a visible one `shape`, solid, since a number laid over its own hole leaves a seam of what is behind at
/// its antialiased edges (up to a quarter of it). Nil for no level.
func ratingTintableImages(level: Int, size: CGSize, scale: CGFloat? = nil, bundle: Bundle = .main) -> (shape: UIImage, cutShape: UIImage, number: UIImage?)? {
    guard let shape = ratingBackgroundImage(level: level, size: size, backgroundColor: .white, foregroundColor: .white, scale: scale, bundle: bundle, drawsNumber: false) else {
        return nil
    }
    // A clear number is cut out of the shape (`ratingBackgroundImage` draws it with the copy blend); a clear shape leaves
    // the number alone.
    guard let cutShape = ratingBackgroundImage(level: level, size: size, backgroundColor: .white, foregroundColor: .clear, scale: scale, bundle: bundle) else {
        return nil
    }
    let number = level < 0 ? nil : ratingBackgroundImage(level: level, size: size, backgroundColor: .clear, foregroundColor: .white, scale: scale, bundle: bundle)
    return (shape, cutShape, number)
}

public final class PeerInfoRatingComponent: Component {
    let backgroundColor: UIColor
    let borderColor: UIColor
    let foregroundColor: UIColor
    let level: Int
    let action: () -> Void
    let debugLevel: Bool
    let accessibilityLabel: String?
    /// The colours animate as layer properties through the update's transition (`ratingTintableImages`: white layers,
    /// tinted), with no cross-fade of redrawn images; for a theme update that must not cross-fade (Profile v2's look
    /// switch).
    let tintsColors: Bool

    public init(
        backgroundColor: UIColor,
        borderColor: UIColor,
        foregroundColor: UIColor,
        level: Int,
        action: @escaping () -> Void,
        debugLevel: Bool = false,
        accessibilityLabel: String? = nil,
        tintsColors: Bool = false
    ) {
        self.backgroundColor = backgroundColor
        self.borderColor = borderColor
        self.foregroundColor = foregroundColor
        self.level = level
        self.action = action
        self.debugLevel = debugLevel
        self.accessibilityLabel = accessibilityLabel
        self.tintsColors = tintsColors
    }
    
    public static func ==(lhs: PeerInfoRatingComponent, rhs: PeerInfoRatingComponent) -> Bool {
        if lhs.backgroundColor != rhs.backgroundColor {
            return false
        }
        if lhs.borderColor != rhs.borderColor {
            return false
        }
        if lhs.foregroundColor != rhs.foregroundColor {
            return false
        }
        if lhs.level != rhs.level {
            return false
        }
        if lhs.debugLevel != rhs.debugLevel {
            return false
        }
        if lhs.accessibilityLabel != rhs.accessibilityLabel {
            return false
        }
        if lhs.tintsColors != rhs.tintsColors {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        public private(set) var visibleLeftInset: CGFloat = 0.0
        private let borderLayer: SimpleLayer
        private let backgroundLayer: SimpleLayer
        /// The number, above the shape, when the colours are tinted (`tintsColors`).
        private let numberLayer: SimpleLayer
        /// The tinted layers' images, for the level they were drawn for.
        private var tintableImages: (level: Int, shape: UIImage, cutShape: UIImage, number: UIImage?, border: UIImage?)?
        /// The shape shown is the cut one (`tintsColors`).
        private var showsCutShape = false
        /// The tinted layers hold colours set here (`tintsColors`). Not read from a layer: a multiply colour is opaque
        /// white until set (never nil), and white is a real tint.
        private var hasTints = false

        private var debugLevel: Int = 1
        
        private var component: PeerInfoRatingComponent?
        private weak var state: EmptyComponentState?
        
        override public init(frame: CGRect) {
            self.borderLayer = SimpleLayer()
            self.backgroundLayer = SimpleLayer()
            self.numberLayer = SimpleLayer()

            super.init(frame: frame)

            self.layer.addSublayer(self.borderLayer)
            self.layer.addSublayer(self.backgroundLayer)
            self.layer.addSublayer(self.numberLayer)
            
            self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.onTapGesture(_:))))
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override public func accessibilityActivate() -> Bool {
            guard let component = self.component, !component.debugLevel else {
                return false
            }
            component.action()
            return true
        }
        
        @objc private func onTapGesture(_ recognizer: UITapGestureRecognizer) {
            guard let component = self.component else {
                return
            }
            if case .ended = recognizer.state {
                if component.debugLevel {
                    if self.debugLevel < 10 {
                        self.debugLevel += 1
                    } else {
                        self.debugLevel += 10
                    }
                    if self.debugLevel >= 110 {
                        self.debugLevel = 1
                    }
                    self.state?.updated(transition: .immediate)
                } else {
                    self.component?.action()
                }
            }
        }
        
        func update(component: PeerInfoRatingComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let size = CGSize(width: 30.0, height: 30.0)
            
            let alphaTransition: ComponentTransition = transition.animation.isImmediate ? .immediate : .easeInOut(duration: 0.2)
            
            let previousComponent = self.component
            self.component = component
            self.state = state
            
            let level: Int
            if component.debugLevel {
                level = self.debugLevel
            } else {
                level = component.level
            }
            
            // VoiceOver: one button, labelled by the host, whose value is the level the badge shows.
            self.isAccessibilityElement = component.accessibilityLabel != nil
            self.accessibilityLabel = component.accessibilityLabel
            self.accessibilityValue = "\(level)"
            self.accessibilityTraits = .button
            
            let iconSize = CGSize(width: 26.0, height: 26.0)
            
            let alwaysRedraw: Bool = component.debugLevel

            if component.tintsColors {
                self.updateTinted(component: component, level: level, iconSize: iconSize, size: size, transition: transition)
            } else if previousComponent?.level != level || previousComponent?.borderColor != component.borderColor || previousComponent?.foregroundColor != component.foregroundColor || previousComponent?.backgroundColor != component.backgroundColor || previousComponent?.tintsColors == true || alwaysRedraw {
                if previousComponent?.tintsColors == true {
                    // Back from the tinted layers: their images and tints go, and the drawn images replace them at once.
                    self.tintableImages = nil
                    self.showsCutShape = false
                    self.hasTints = false
                    self.numberLayer.contents = nil
                    for layer in [self.backgroundLayer, self.numberLayer, self.borderLayer] {
                        layer.removeAnimation(forKey: "contentsMultiplyColor")
                        layer.layerTintColor = nil
                        layer.contents = nil
                    }
                }
                let levelIndex = ratingLevelIndex(level)
                
                let borderImage = generateImage(iconSize, rotatedContext: { size, context in
                    UIGraphicsPushContext(context)
                    defer {
                        UIGraphicsPopContext()
                    }
                    
                    context.clear(CGRect(origin: CGPoint(), size: size))
                    
                    if level < 0 {
                        return
                    }
                    
                    if let url = Bundle.main.url(forResource: "profile_level\(levelIndex)_outer", withExtension: "svg"), let data = try? Data(contentsOf: url) {
                        if let image = generateTintedImage(image: drawSvgImage(data: data, size: size, backgroundColor: nil, foregroundColor: nil, scale: 0.0, opaque: false), color: component.borderColor) {
                            image.draw(in: CGRect(origin: CGPoint(x: 0.0, y: ratingBackgroundOffsetsY[levelIndex] ?? 0.0), size: size), blendMode: .normal, alpha: 1.0)
                        }
                    }
                })
                
                if let previousContents = self.borderLayer.contents, CFGetTypeID(previousContents as CFTypeRef) == CGImage.typeID {
                    self.borderLayer.contents = borderImage!.cgImage
                    alphaTransition.animateContentsImage(layer: self.borderLayer, from: previousContents as! CGImage, to: borderImage!.cgImage!, duration: 0.2, curve: .easeInOut)
                } else {
                    self.borderLayer.contents = borderImage!.cgImage
                }
                
                let backgroundImage = ratingBackgroundImage(level: level, size: iconSize, backgroundColor: component.backgroundColor, foregroundColor: component.foregroundColor)
                let imageLeftInset = [ratingImageLeftInset(backgroundImage), ratingImageLeftInset(borderImage)].compactMap { $0 }.min() ?? 0.0
                self.visibleLeftInset = floorToScreenPixels((size.width - iconSize.width) * 0.5) + imageLeftInset

                if let previousContents = self.backgroundLayer.contents, CFGetTypeID(previousContents as CFTypeRef) == CGImage.typeID {
                    self.backgroundLayer.contents = backgroundImage!.cgImage
                    alphaTransition.animateContentsImage(layer: self.backgroundLayer, from: previousContents as! CGImage, to: backgroundImage!.cgImage!, duration: 0.2, curve: .easeInOut)
                } else {
                    self.backgroundLayer.contents = backgroundImage!.cgImage
                }
            }
            
            let backgroundFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - iconSize.width) * 0.5), y: floorToScreenPixels((size.height - iconSize.height) * 0.5)), size: iconSize)
            transition.setFrame(layer: self.backgroundLayer, frame: backgroundFrame)
            transition.setFrame(layer: self.borderLayer, frame: backgroundFrame)
            transition.setFrame(layer: self.numberLayer, frame: backgroundFrame)

            return size
        }

        /// `tintsColors`: white images drawn once per level, their colours the layers' multiply colours through
        /// `transition`. Under a clear number the shape is the cut one, under a visible one the solid one
        /// (`ratingTintableImages`). To a clear number the shape is cut at once and the number fades out over the hole; to a
        /// visible one the number fades in over the hole, which is filled once it has (filled at once, the number vanished
        /// and faded back: the photo's collapse).
        private func updateTinted(component: PeerInfoRatingComponent, level: Int, iconSize: CGSize, size: CGSize, transition: ComponentTransition) {
            // Shown for the first time: its colours apply at once, not fading in from white.
            let transition: ComponentTransition = self.hasTints ? transition : .immediate
            self.hasTints = true
            if self.tintableImages?.level != level {
                self.tintableImages = nil
                if let images = ratingTintableImages(level: level, size: iconSize) {
                    let levelIndex = ratingLevelIndex(level)
                    let border: UIImage? = level < 0 ? nil : generateImage(iconSize, rotatedContext: { size, context in
                        UIGraphicsPushContext(context)
                        defer {
                            UIGraphicsPopContext()
                        }
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        if let url = Bundle.main.url(forResource: "profile_level\(levelIndex)_outer", withExtension: "svg"), let data = try? Data(contentsOf: url) {
                            if let image = generateTintedImage(image: drawSvgImage(data: data, size: size, backgroundColor: nil, foregroundColor: nil, scale: 0.0, opaque: false), color: .white) {
                                image.draw(in: CGRect(origin: CGPoint(x: 0.0, y: ratingBackgroundOffsetsY[levelIndex] ?? 0.0), size: size), blendMode: .normal, alpha: 1.0)
                            }
                        }
                    })
                    self.tintableImages = (level, images.shape, images.cutShape, images.number, border)
                }
                self.borderLayer.contents = self.tintableImages?.border?.cgImage
                self.numberLayer.contents = self.tintableImages?.number?.cgImage
                let imageLeftInset = [ratingImageLeftInset(self.tintableImages?.shape), ratingImageLeftInset(self.tintableImages?.border)].compactMap { $0 }.min() ?? 0.0
                self.visibleLeftInset = floorToScreenPixels((size.width - iconSize.width) * 0.5) + imageLeftInset
            }
            let showsCut = component.foregroundColor.alpha < 1.0
            // A number still fading in over the hole keeps it, whatever this update's transition.
            let isNumberFading = self.numberLayer.animation(forKey: "contentsMultiplyColor") != nil
            let fillsLater = !showsCut && self.showsCutShape && (!transition.animation.isImmediate || isNumberFading)
            if fillsLater {
                self.backgroundLayer.contents = self.tintableImages?.cutShape.cgImage
            } else {
                self.showsCutShape = showsCut
                self.backgroundLayer.contents = (showsCut ? self.tintableImages?.cutShape : self.tintableImages?.shape)?.cgImage
            }
            transition.setTintColor(layer: self.backgroundLayer, color: component.backgroundColor)
            transition.setTintColor(layer: self.numberLayer, color: component.foregroundColor, completion: fillsLater ? { [weak self] _ in
                // Filled only once no fade of the number runs (a newer one, or this one still going when the tint was
                // already the target).
                guard let self, let component = self.component, component.tintsColors, component.foregroundColor.alpha >= 1.0, self.numberLayer.animation(forKey: "contentsMultiplyColor") == nil else {
                    return
                }
                self.showsCutShape = false
                self.backgroundLayer.contents = self.tintableImages?.shape.cgImage
            } : nil)
            transition.setTintColor(layer: self.borderLayer, color: component.borderColor)
        }
    }
    
    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import GlassBackgroundComponent

/// One entry of the style menu: one of the account's AI text styles.
public struct ChatInputDictationStyleItem: Equatable {
    public let id: String
    public let title: String
    public let emojiFileId: Int64?
    public let emojiFile: TelegramMediaFile?
    public let reference: TelegramComposeAIMessageMode.CloudStyle.Reference?

    public init(id: String, title: String, emojiFileId: Int64?, emojiFile: TelegramMediaFile?, reference: TelegramComposeAIMessageMode.CloudStyle.Reference?) {
        self.id = id
        self.title = title
        self.emojiFileId = emojiFileId
        self.emojiFile = emojiFile
        self.reference = reference
    }
}

/// The floating control over the composer after a dictation: "Enhance" (fix the text up), a chevron that opens the
/// style menu, and an undo button once something was applied. It hangs from the field's leading edge (the chat's
/// own floating buttons live on the trailing side).
///
/// The menu is the app's context menu, presented by the owner from `openMenu` with the control's glass as its source:
/// on iOS 26 and later the glass itself turns into the menu (UIKit's liquid morph, the lens of a system menu) and the
/// menu folds back into it when it closes.
public final class ChatInputDictationEnhanceView: UIView {
    public enum Mode: Equatable {
        case collapsed
        case processing
    }

    public struct Texts: Equatable {
        public var enhance: String
        public var enhancing: String
        /// VoiceOver: the undo button (after Edit or a stopped send from the live card, the way back to the voice) and
        /// the style menu's button; nil where the control never shows them (over the live card).
        public var undo: String?
        public var menu: String?

        public init(enhance: String, enhancing: String, undo: String? = nil, menu: String? = nil) {
            self.enhance = enhance
            self.enhancing = enhancing
            self.undo = undo
            self.menu = menu
        }
    }

    public var enhance: (() -> Void)?
    /// Asks the owner to present the style menu out of `sourceView`, the control's glass.
    public var openMenu: ((_ sourceView: UIView) -> Void)?
    public var undo: (() -> Void)?

    private static let height: CGFloat = 40.0

    private let undoBackground: GlassBackgroundView
    private let undoIcon: UIImageView
    private let undoButton: HighlightTrackingButton

    private let background: GlassContextExtractableContainer
    /// What the glass shows, apart from the glass's own content view, whose alpha the glass resets on every update.
    private let contentContainer: UIView
    private let aiIcon: ChatInputDictationAIIconView
    private let titleLabel: ImmediateTextView
    private let separator: UIView
    private let enhanceButton: HighlightTrackingButton
    private let chevronIcon: UIImageView
    private let chevronButton: HighlightTrackingButton

    private var theme: PresentationTheme?
    public private(set) var mode: Mode = .collapsed
    private var canUndo: Bool = false

    /// While it unfolds out of a drop of glass, its own glass is hidden.
    private var isGlassHidden = false
    /// With the style menu's part (the chevron); without it the control is Enhance alone (as over the live field).
    public var showsMenu = true
    private var glassParams: (size: CGSize, isDark: Bool)?

    override public init(frame: CGRect) {
        self.undoBackground = GlassBackgroundView()
        self.undoIcon = UIImageView()
        self.undoButton = HighlightTrackingButton()

        self.background = GlassContextExtractableContainer()
        self.background.morphsIntoContextMenu = true
        self.contentContainer = UIView()
        self.contentContainer.isUserInteractionEnabled = false
        self.aiIcon = ChatInputDictationAIIconView()
        self.titleLabel = ImmediateTextView()
        self.separator = UIView()
        self.enhanceButton = HighlightTrackingButton()
        self.chevronIcon = UIImageView()
        self.chevronButton = HighlightTrackingButton()

        super.init(frame: frame)

        self.addSubview(self.undoBackground)
        self.undoBackground.contentView.addSubview(self.undoIcon)
        self.undoBackground.contentView.addSubview(self.undoButton)

        self.addSubview(self.background)
        self.background.contentView.addSubview(self.contentContainer)
        self.contentContainer.addSubview(self.aiIcon)
        self.contentContainer.addSubview(self.titleLabel)
        self.contentContainer.addSubview(self.separator)
        self.contentContainer.addSubview(self.chevronIcon)
        self.background.contentView.addSubview(self.enhanceButton)
        self.background.contentView.addSubview(self.chevronButton)

        self.enhanceButton.addTarget(self, action: #selector(self.enhancePressed), for: .touchUpInside)
        self.chevronButton.addTarget(self, action: #selector(self.chevronPressed), for: .touchUpInside)
        self.undoButton.addTarget(self, action: #selector(self.undoPressed), for: .touchUpInside)

        self.enhanceButton.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            let alpha: CGFloat = highlighted ? 0.55 : 1.0
            let transition: ContainedViewLayoutTransition = highlighted ? .immediate : .animated(duration: 0.2, curve: .easeInOut)
            transition.updateAlpha(layer: self.aiIcon.layer, alpha: alpha)
            transition.updateAlpha(layer: self.titleLabel.layer, alpha: alpha)
        }
        self.chevronButton.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            let transition: ContainedViewLayoutTransition = highlighted ? .immediate : .animated(duration: 0.2, curve: .easeInOut)
            transition.updateAlpha(layer: self.chevronIcon.layer, alpha: highlighted ? 0.55 : 1.0)
        }
        self.undoButton.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            let transition: ContainedViewLayoutTransition = highlighted ? .immediate : .animated(duration: 0.2, curve: .easeInOut)
            transition.updateAlpha(layer: self.undoIcon.layer, alpha: highlighted ? 0.55 : 1.0)
        }

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(self.enhanceLongPressed(_:)))
        longPress.minimumPressDuration = 0.35
        self.enhanceButton.addGestureRecognizer(longPress)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.alpha > 0.01, self.isUserInteractionEnabled else {
            return nil
        }
        for view in [self.background, self.undoBackground] as [UIView] where !view.isHidden && view.alpha > 0.01 {
            let local = self.convert(point, to: view)
            if view.bounds.contains(local) {
                return view.hitTest(local, with: event) ?? view
            }
        }
        return nil
    }

    public func setMode(_ mode: Mode) {
        self.mode = mode
    }

    /// Lays the control out and returns its size. It is anchored at its bottom leading corner.
    public func update(theme: PresentationTheme, texts: Texts, canUndo: Bool, transition: ContainedViewLayoutTransition) -> CGSize {
        let themeUpdated = self.theme !== theme
        self.theme = theme
        self.canUndo = canUndo

        let height = ChatInputDictationEnhanceView.height
        let isDark = theme.overallDarkAppearance
        let tint = GlassBackgroundView.TintColor(kind: .panel)
        let foreground = theme.chat.inputPanel.panelControlColor

        if themeUpdated {
            self.chevronIcon.image = UIImage(systemName: "chevron.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold))?.withRenderingMode(.alwaysTemplate)
            self.undoIcon.image = UIImage(systemName: "arrow.uturn.backward", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold))?.withRenderingMode(.alwaysTemplate)
            self.separator.backgroundColor = foreground.withMultipliedAlpha(0.2)
        }
        // In the title's color.
        self.aiIcon.color = theme.chat.inputPanel.primaryTextColor
        self.chevronIcon.tintColor = foreground
        self.undoIcon.tintColor = foreground

        let isProcessing = self.mode == .processing
        let title = isProcessing ? texts.enhancing : texts.enhance
        // A new title takes the old one's place through a crossfade: animating the label's frame would stretch the old
        // text to the new one's size, which reads as a jump.
        var titleSnapshot: UIView?
        if let previousTitle = self.titleLabel.attributedText?.string, previousTitle != title, transition.isAnimated {
            titleSnapshot = self.titleLabel.snapshotView(afterScreenUpdates: false)
        }
        self.titleLabel.attributedText = NSAttributedString(string: title, font: Font.semibold(15.0), textColor: theme.chat.inputPanel.primaryTextColor)
        let titleSize = self.titleLabel.updateLayout(CGSize(width: 220.0, height: height))

        // [✦ Enhance | ⌃], or [✦ Enhancing…] while the text is being rewritten.
        let iconSize = CGSize(width: 24.0, height: 24.0)
        let leftInset: CGFloat = 12.0
        let enhanceWidth = leftInset + iconSize.width + 6.0 + titleSize.width + 13.0
        let chevronWidth: CGFloat = (isProcessing || !self.showsMenu) ? 0.0 : 38.0
        let glassWidth = enhanceWidth + chevronWidth

        let undoSize = CGSize(width: height, height: height)
        let undoSpacing: CGFloat = 8.0
        let size = CGSize(width: glassWidth + (canUndo ? undoSize.width + undoSpacing : 0.0), height: height)

        let glassFrame = CGRect(x: 0.0, y: 0.0, width: glassWidth, height: height)
        transition.updateFrame(view: self.background, frame: glassFrame)
        self.glassParams = (glassFrame.size, isDark)
        transition.updateFrame(view: self.contentContainer, frame: CGRect(origin: CGPoint(), size: glassFrame.size))
        self.background.update(size: glassFrame.size, cornerRadius: height * 0.5, isDark: isDark, tintColor: tint, isInteractive: true, isVisible: !self.isGlassHidden, transition: ComponentTransition(transition))

        let undoFrame = CGRect(x: glassWidth + undoSpacing, y: 0.0, width: undoSize.width, height: undoSize.height)
        // By bounds and position: it is scaled down while hidden, and a frame set on a scaled view comes out scaled up.
        transition.updateBounds(layer: self.undoBackground.layer, bounds: CGRect(origin: CGPoint(), size: undoFrame.size))
        transition.updatePosition(layer: self.undoBackground.layer, position: CGPoint(x: undoFrame.midX, y: undoFrame.midY))
        self.undoBackground.update(size: undoSize, cornerRadius: height * 0.5, isDark: isDark, tintColor: tint, isInteractive: true, transition: ComponentTransition(transition))
        transition.updateAlpha(layer: self.undoBackground.layer, alpha: canUndo ? 1.0 : 0.0)
        transition.updateTransformScale(layer: self.undoBackground.layer, scale: canUndo ? 1.0 : 0.6)
        self.undoButton.isUserInteractionEnabled = canUndo
        self.undoButton.frame = CGRect(origin: CGPoint(), size: undoSize)
        if let image = self.undoIcon.image {
            self.undoIcon.frame = image.size.centered(in: CGRect(origin: CGPoint(), size: undoSize))
        }

        let iconFrame = CGRect(x: leftInset, y: floor((height - iconSize.height) * 0.5), width: iconSize.width, height: iconSize.height)
        transition.updateFrame(view: self.aiIcon, frame: iconFrame)
        let titleFrame = CGRect(origin: CGPoint(x: iconFrame.maxX + 6.0, y: floor((height - titleSize.height) * 0.5)), size: titleSize)
        if let titleSnapshot {
            titleSnapshot.frame = self.titleLabel.frame
            self.background.contentView.insertSubview(titleSnapshot, aboveSubview: self.titleLabel)
            titleSnapshot.layer.animateAlpha(from: CGFloat(self.titleLabel.layer.presentation()?.opacity ?? 1.0), to: 0.0, duration: 0.16, removeOnCompletion: false, completion: { [weak titleSnapshot] _ in
                titleSnapshot?.removeFromSuperview()
            })
            self.titleLabel.frame = titleFrame
            self.titleLabel.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.22)
        } else {
            transition.updateFrame(view: self.titleLabel, frame: titleFrame)
        }
        self.enhanceButton.frame = CGRect(x: 0.0, y: 0.0, width: enhanceWidth, height: height)
        self.enhanceButton.isUserInteractionEnabled = !isProcessing
        // VoiceOver reads the button by its title ("Enhance", "Enhancing…" while it can't be pressed), undo as "Undo" and
        // the chevron as the style menu's; the parts that are out of sight are not read (undo without an AI change, the
        // menu without its chevron).
        self.enhanceButton.accessibilityLabel = title
        self.enhanceButton.accessibilityTraits = isProcessing ? [.button, .notEnabled, .updatesFrequently] : .button
        self.undoButton.accessibilityLabel = texts.undo
        self.undoButton.isAccessibilityElement = canUndo
        self.chevronButton.accessibilityLabel = texts.menu
        self.chevronButton.isAccessibilityElement = !isProcessing && self.showsMenu

        // While processing, the menu part fades where it stands as the glass closes over it (following the wider
        // title would carry it out past the glass's edge); it comes back in its place without travelling.
        let chevronFrame = CGRect(x: enhanceWidth, y: 0.0, width: 38.0, height: height)
        let separatorFrame = CGRect(x: enhanceWidth - UIScreenPixel, y: 11.0, width: UIScreenPixel * 2.0, height: height - 22.0)
        let chevronIconFrame = self.chevronIcon.image.flatMap { $0.size.centered(in: chevronFrame).offsetBy(dx: -2.0, dy: 0.0) }
        if isProcessing || !self.showsMenu {
            transition.updateAlpha(layer: self.separator.layer, alpha: 0.0)
            transition.updateAlpha(layer: self.chevronIcon.layer, alpha: 0.0)
            transition.updateTransformScale(layer: self.chevronIcon.layer, scale: 0.6)
        } else {
            let wasHidden = self.chevronIcon.alpha < 1.0
            let placeTransition: ContainedViewLayoutTransition = wasHidden ? .immediate : transition
            placeTransition.updateFrame(view: self.separator, frame: separatorFrame)
            if let chevronIconFrame {
                // By bounds and position: it may still be scaled down.
                placeTransition.updateBounds(layer: self.chevronIcon.layer, bounds: CGRect(origin: CGPoint(), size: chevronIconFrame.size))
                placeTransition.updatePosition(layer: self.chevronIcon.layer, position: CGPoint(x: chevronIconFrame.midX, y: chevronIconFrame.midY))
            }
            transition.updateAlpha(layer: self.separator.layer, alpha: 1.0)
            transition.updateAlpha(layer: self.chevronIcon.layer, alpha: 1.0)
            transition.updateTransformScale(layer: self.chevronIcon.layer, scale: 1.0)
        }
        self.chevronButton.frame = chevronFrame
        self.chevronButton.isUserInteractionEnabled = !isProcessing && self.showsMenu

        if isProcessing {
            if self.titleLabel.layer.animation(forKey: "processing") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1.0 as NSNumber
                pulse.toValue = 0.45 as NSNumber
                pulse.duration = 0.7
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                self.titleLabel.layer.add(pulse, forKey: "processing")
            }
        } else {
            self.titleLabel.layer.removeAnimation(forKey: "processing")
        }
        self.aiIcon.setTwinkling(isProcessing)

        return size
    }

    /// The control's visible frame within its own bounds (the glass, plus the undo button when shown).
    public var visibleContentFrame: CGRect {
        var frame = self.background.frame
        if self.canUndo {
            frame = frame.union(self.undoBackground.frame)
        }
        return frame
    }

    public func animateIn() {
        let anchor = CGPoint(x: self.background.frame.minX, y: self.background.frame.maxY)
        for view in [self.background, self.undoBackground] as [UIView] {
            view.layer.animateAlpha(from: 0.0, to: view.alpha, duration: 0.2)
            // Grows out of the field's corner and comes to rest without bouncing past its place.
            view.layer.animateSpring(from: 0.5 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 120.0)
            let offset = CGPoint(x: (anchor.x - view.center.x) * 0.5, y: (anchor.y - view.center.y) * 0.5 + 6.0)
            view.layer.animateSpring(from: NSValue(cgPoint: offset), to: NSValue(cgPoint: CGPoint()), keyPath: "position", duration: 0.5, damping: 120.0, additive: true)
        }
    }

    /// It unfolds out of a drop of glass (`ChatInputDictationEnhanceDrop`), which is its glass meanwhile: its own
    /// stays hidden and its content is not shown yet.
    public func prepareForUnfold() {
        self.isGlassHidden = true
        self.alpha = 1.0
        self.contentContainer.alpha = 0.0
        self.applyGlassVisibility()
    }

    /// Its content comes into focus on the drop as the drop spreads out into its shape.
    public func revealContent() {
        let contentLayer = self.contentContainer.layer
        self.contentContainer.alpha = 1.0
        contentLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.24, delay: 0.04)
        contentLayer.animateScale(from: 0.9, to: 1.0, duration: 0.4, delay: 0.04)
        if let blur = CALayer.blur() {
            blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
            contentLayer.filters = [blur]
            let focus = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
            focus.fromValue = 6.0 as NSNumber
            focus.toValue = 0.0 as NSNumber
            focus.duration = 0.3
            focus.beginTime = contentLayer.convertTime(CACurrentMediaTime() + 0.04, from: nil)
            focus.fillMode = .backwards
            focus.timingFunction = CAMediaTimingFunction(name: .easeOut)
            focus.delegate = ChatInputDictationEnhanceAnimationCompletion { [weak contentLayer] in
                contentLayer?.filters = nil
            }
            contentLayer.add(focus, forKey: "focus")
        }
    }

    /// The drop has settled into its shape: from here on its own glass is there.
    public func finishUnfold() {
        self.isGlassHidden = false
        self.applyGlassVisibility()
    }

    private func applyGlassVisibility() {
        guard let glass = self.glassParams else {
            return
        }
        self.background.update(size: glass.size, cornerRadius: glass.size.height * 0.5, isDark: glass.isDark, tintColor: .init(kind: .panel), isInteractive: true, isVisible: !self.isGlassHidden, transition: .immediate)
    }

    /// The control's glass, in its own bounds.
    public var glassFrame: CGRect {
        return self.background.frame
    }

    public func animateOut(completion: @escaping () -> Void) {
        self.isUserInteractionEnabled = false
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.18, removeOnCompletion: false, completion: { _ in
            completion()
        })
        self.layer.animateScale(from: 1.0, to: 0.9, duration: 0.18, removeOnCompletion: false)
    }

    @objc private func enhancePressed() {
        self.enhance?()
    }

    @objc private func enhanceLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began, self.mode == .collapsed, self.showsMenu {
            HapticFeedback().impact(.light)
            self.openMenu?(self.background)
        }
    }

    @objc private func chevronPressed() {
        guard self.mode == .collapsed else {
            return
        }
        self.openMenu?(self.background)
    }

    @objc private func undoPressed() {
        self.undo?()
    }
}

/// The composer's AI glyph (Chat/Input/Text/InputAIIcon: two sparkles beside "Ai"), drawn in layers so that its
/// sparkles can twinkle while the text is being rewritten: they dim and flare in turn, glowing as they flare, and a
/// third, smaller one flickers between them.
private final class ChatInputDictationAIIconView: UIView {
    private struct Sparkle {
        let center: CGPoint
        let radius: CGFloat
    }

    /// The icon's two sparkles, then the flicker, which shows only while twinkling (in the icon's 24 pt box).
    private static let sparkles: [Sparkle] = [
        Sparkle(center: CGPoint(x: 6.9, y: 5.5), radius: 3.5),
        Sparkle(center: CGPoint(x: 3.5, y: 10.5), radius: 2.5),
        Sparkle(center: CGPoint(x: 13.6, y: 3.6), radius: 1.8)
    ]
    private static let twinkleDuration: Double = 1.5

    private let lettersLayer: SimpleShapeLayer
    private let sparkleLayers: [SimpleShapeLayer]
    private var isTwinkling = false
    /// How strongly a sparkle glows as it flares: a light one shines, a dark one only softens at the edges.
    private var glowOpacity: CGFloat = 0.25

    var color: UIColor = .black {
        didSet {
            for layer in [self.lettersLayer] + self.sparkleLayers {
                layer.fillColor = self.color.cgColor
            }
            for layer in self.sparkleLayers {
                layer.shadowColor = self.color.cgColor
            }
            var white: CGFloat = 0.0
            self.color.getWhite(&white, alpha: nil)
            self.glowOpacity = 0.25 + 0.6 * white
        }
    }

    override init(frame: CGRect) {
        self.lettersLayer = SimpleShapeLayer()
        self.sparkleLayers = ChatInputDictationAIIconView.sparkles.map { _ in SimpleShapeLayer() }

        super.init(frame: frame)

        self.isUserInteractionEnabled = false

        self.lettersLayer.frame = CGRect(origin: CGPoint(), size: CGSize(width: 24.0, height: 24.0))
        self.lettersLayer.path = chatInputDictationAILettersPath()
        self.lettersLayer.fillRule = .evenOdd
        self.layer.addSublayer(self.lettersLayer)

        for (layer, sparkle) in zip(self.sparkleLayers, ChatInputDictationAIIconView.sparkles) {
            // Sparkle space: its center is the origin, so it scales about it.
            layer.bounds = CGRect(x: -sparkle.radius, y: -sparkle.radius, width: sparkle.radius * 2.0, height: sparkle.radius * 2.0)
            layer.position = sparkle.center
            let path = chatInputDictationSparklePath(radius: sparkle.radius)
            layer.path = path
            layer.shadowPath = path
            layer.shadowOffset = CGSize()
            layer.shadowRadius = 2.0
            layer.shadowOpacity = 0.0
            self.layer.addSublayer(layer)
        }
        self.sparkleLayers[2].opacity = 0.0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTwinkling(_ isTwinkling: Bool) {
        if self.isTwinkling == isTwinkling {
            return
        }
        self.isTwinkling = isTwinkling

        let duration = ChatInputDictationAIIconView.twinkleDuration
        if isTwinkling {
            // Each sparkle dims, then flares past its size with a glow and settles; the two alternate, and the
            // flicker comes and goes in between.
            let glow = self.glowOpacity
            let dimFlare: (keyTimes: [Double], scale: [CGFloat], opacity: [CGFloat], glow: [CGFloat]) = ([0.0, 0.4, 0.62, 1.0], [1.0, 0.62, 1.16, 1.0], [1.0, 0.45, 1.0, 1.0], [0.0, 0.0, glow, 0.0])
            let flicker: (keyTimes: [Double], scale: [CGFloat], opacity: [CGFloat], glow: [CGFloat]) = ([0.0, 0.25, 0.42, 0.62, 1.0], [0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0, glow, 0.0, 0.0])
            let tracks = [(dimFlare, 0.0), (dimFlare, duration * 0.5), (flicker, duration * 0.23)]
            for (layer, (track, offset)) in zip(self.sparkleLayers, tracks) {
                for (keyPath, values) in [("transform.scale", track.scale), ("opacity", track.opacity), ("shadowOpacity", track.glow)] {
                    let animation = CAKeyframeAnimation(keyPath: keyPath)
                    animation.values = values.map { $0 as NSNumber }
                    animation.keyTimes = track.keyTimes.map { $0 as NSNumber }
                    animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: values.count - 1)
                    animation.duration = duration
                    animation.timeOffset = offset
                    animation.repeatCount = .infinity
                    layer.add(animation, forKey: "twinkle-\(keyPath)")
                }
            }
        } else {
            // Back to rest from wherever the twinkle is.
            for layer in self.sparkleLayers {
                let presentation = layer.presentation()
                let scale = (presentation?.value(forKeyPath: "transform.scale") as? NSNumber)?.doubleValue ?? 1.0
                let opacity = presentation?.opacity ?? layer.opacity
                let glow = presentation?.shadowOpacity ?? 0.0
                for keyPath in ["transform.scale", "opacity", "shadowOpacity"] {
                    layer.removeAnimation(forKey: "twinkle-\(keyPath)")
                }
                layer.animateScale(from: CGFloat(scale), to: 1.0, duration: 0.25)
                layer.animateAlpha(from: CGFloat(opacity), to: CGFloat(layer.opacity), duration: 0.25)
                if glow > 0.0 {
                    layer.animate(from: glow as NSNumber, to: 0.0 as NSNumber, keyPath: "shadowOpacity", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.25)
                }
            }
        }
    }
}

/// A sparkle of the AI glyph: a four-pointed star with concave sides and softened points, `radius` from its center
/// (the origin) to each point.
func chatInputDictationSparklePath(radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    func point(_ x: CGFloat, _ y: CGFloat, _ quarter: Int) -> CGPoint {
        // A quarter turn clockwise per quarter.
        var p = CGPoint(x: x * radius, y: y * radius)
        for _ in 0 ..< quarter {
            p = CGPoint(x: -p.y, y: p.x)
        }
        return p
    }
    path.move(to: point(0.0, -1.0, 0))
    for quarter in 0 ..< 4 {
        // From one point to the next: round off the point, sweep in along the concave side, round off the next.
        path.addCurve(to: point(0.105, -0.91, quarter), control1: point(0.056, -1.0, quarter), control2: point(0.092, -0.968, quarter))
        path.addCurve(to: point(0.91, -0.105, quarter), control1: point(0.24, -0.245, quarter), control2: point(0.245, -0.24, quarter))
        path.addCurve(to: point(1.0, 0.0, quarter), control1: point(0.968, -0.092, quarter), control2: point(1.0, -0.056, quarter))
    }
    path.closeSubpath()
    return path
}

/// "Ai" of the AI glyph, in its 24 pt box (even-odd: the A's counter).
private func chatInputDictationAILettersPath() -> CGPath {
    let path = UIBezierPath()
    // A.
    path.move(to: CGPoint(x: 11.0, y: 8.17))
    path.addCurve(to: CGPoint(x: 11.763, y: 8.673), controlPoint1: CGPoint(x: 11.332, y: 8.17), controlPoint2: CGPoint(x: 11.632, y: 8.368))
    path.addLine(to: CGPoint(x: 16.263, y: 19.173))
    path.addCurve(to: CGPoint(x: 15.827, y: 20.263), controlPoint1: CGPoint(x: 16.443, y: 19.594), controlPoint2: CGPoint(x: 16.248, y: 20.082))
    path.addCurve(to: CGPoint(x: 14.737, y: 19.827), controlPoint1: CGPoint(x: 15.406, y: 20.443), controlPoint2: CGPoint(x: 14.918, y: 20.248))
    path.addLine(to: CGPoint(x: 13.453, y: 16.83))
    path.addLine(to: CGPoint(x: 8.547, y: 16.83))
    path.addLine(to: CGPoint(x: 7.263, y: 19.827))
    path.addCurve(to: CGPoint(x: 6.173, y: 20.263), controlPoint1: CGPoint(x: 7.082, y: 20.248), controlPoint2: CGPoint(x: 6.594, y: 20.443))
    path.addCurve(to: CGPoint(x: 5.737, y: 19.173), controlPoint1: CGPoint(x: 5.752, y: 20.082), controlPoint2: CGPoint(x: 5.557, y: 19.594))
    path.addLine(to: CGPoint(x: 10.237, y: 8.673))
    path.addLine(to: CGPoint(x: 10.294, y: 8.564))
    path.addCurve(to: CGPoint(x: 11.0, y: 8.17), controlPoint1: CGPoint(x: 10.443, y: 8.322), controlPoint2: CGPoint(x: 10.71, y: 8.17))
    path.close()
    path.move(to: CGPoint(x: 9.259, y: 15.17))
    path.addLine(to: CGPoint(x: 12.741, y: 15.17))
    path.addLine(to: CGPoint(x: 11.0, y: 11.107))
    path.close()
    // i: stem, then dot.
    path.move(to: CGPoint(x: 19.0, y: 13.17))
    path.addCurve(to: CGPoint(x: 19.83, y: 14.0), controlPoint1: CGPoint(x: 19.458, y: 13.17), controlPoint2: CGPoint(x: 19.83, y: 13.542))
    path.addLine(to: CGPoint(x: 19.83, y: 19.5))
    path.addCurve(to: CGPoint(x: 19.0, y: 20.33), controlPoint1: CGPoint(x: 19.83, y: 19.958), controlPoint2: CGPoint(x: 19.458, y: 20.33))
    path.addCurve(to: CGPoint(x: 18.17, y: 19.5), controlPoint1: CGPoint(x: 18.542, y: 20.33), controlPoint2: CGPoint(x: 18.17, y: 19.958))
    path.addLine(to: CGPoint(x: 18.17, y: 14.0))
    path.addCurve(to: CGPoint(x: 19.0, y: 13.17), controlPoint1: CGPoint(x: 18.17, y: 13.542), controlPoint2: CGPoint(x: 18.542, y: 13.17))
    path.close()
    path.move(to: CGPoint(x: 19.0, y: 10.17))
    path.addCurve(to: CGPoint(x: 19.83, y: 11.0), controlPoint1: CGPoint(x: 19.458, y: 10.17), controlPoint2: CGPoint(x: 19.83, y: 10.542))
    path.addLine(to: CGPoint(x: 19.83, y: 11.5))
    path.addCurve(to: CGPoint(x: 19.0, y: 12.33), controlPoint1: CGPoint(x: 19.83, y: 11.958), controlPoint2: CGPoint(x: 19.458, y: 12.33))
    path.addCurve(to: CGPoint(x: 18.17, y: 11.5), controlPoint1: CGPoint(x: 18.542, y: 12.33), controlPoint2: CGPoint(x: 18.17, y: 11.958))
    path.addLine(to: CGPoint(x: 18.17, y: 11.0))
    path.addCurve(to: CGPoint(x: 19.0, y: 10.17), controlPoint1: CGPoint(x: 18.17, y: 10.542), controlPoint2: CGPoint(x: 18.542, y: 10.17))
    path.close()
    return path.cgPath
}

private final class ChatInputDictationEnhanceAnimationCompletion: NSObject, CAAnimationDelegate {
    private let completion: () -> Void

    init(_ completion: @escaping () -> Void) {
        self.completion = completion
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        self.completion()
    }
}

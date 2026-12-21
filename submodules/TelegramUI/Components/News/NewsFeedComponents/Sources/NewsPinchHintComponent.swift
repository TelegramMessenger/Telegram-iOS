import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import MultilineTextComponent
import HierarchyTrackingLayer
import NewsFeedSupport

/// For you's pinch hint row (the design of 2026-12-05): the looping card (`NewsPinchHintSpec`'s stage, 160 × 96 pt,
/// centred) over its caption, with a separator under it inset as the posts' of its mode. The loop is Core Animation only: every
/// layer of the card gets one repeating key-frame group (`NewsPinchHintTimeline`), all begun at one moment, so nothing
/// runs on the main thread while it plays. Under Reduce Motion (the app's or the system's) the card is a still of its
/// end state, the fingertips down at their end points and the trails at full length.
public final class NewsPinchHintComponent: Component {
    public let theme: PresentationTheme
    /// The lists' text size: the caption follows it, the card keeps its size.
    public let typography: NewsFeedTypography
    public let direction: NewsPinchHintDirection
    public let caption: String
    /// The app's Reduce Motion; the view reads the system's.
    public let reduceMotion: Bool

    public init(theme: PresentationTheme, typography: NewsFeedTypography, direction: NewsPinchHintDirection, caption: String, reduceMotion: Bool) {
        self.theme = theme
        self.typography = typography
        self.direction = direction
        self.caption = caption
        self.reduceMotion = reduceMotion
    }

    public static func ==(lhs: NewsPinchHintComponent, rhs: NewsPinchHintComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.typography == rhs.typography && lhs.direction == rhs.direction && lhs.caption == rhs.caption && lhs.reduceMotion == rhs.reduceMotion
    }

    public final class View: UIView {
        private static let loopKey = "newsPinchHint"

        private let stageView = UIView()
        /// The page's `.layer`: everything in the card, faded out and in as one at the loop's reset.
        private let contentLayer = SimpleLayer()
        private let elementLayers: [SimpleLayer]
        /// Rotated about the start points; each holds its trail, anchored at its start cap.
        private let trailContainers: [SimpleLayer]
        private let trailLayers: [CAGradientLayer]
        private let rippleLayers: [SimpleLayer]
        private let dotLayers: [SimpleLayer]
        private let caption = ComponentView<Empty>()
        private let separatorLayer = SimpleLayer()
        /// Core Animation drops the loop when the row leaves the window; it starts again on the way back.
        private let hierarchyTrackingLayer = HierarchyTrackingLayer()

        private var component: NewsPinchHintComponent?
        /// What the layers show: the direction, and whether it loops (no Reduce Motion).
        private var appliedState: (direction: NewsPinchHintDirection, loops: Bool)?
        private var appliedIsDark: Bool?

        override init(frame: CGRect) {
            self.elementLayers = NewsPinchHintSpec.elements.map { _ in SimpleLayer() }
            self.trailContainers = [SimpleLayer(), SimpleLayer()]
            self.trailLayers = [CAGradientLayer(), CAGradientLayer()]
            self.rippleLayers = [SimpleLayer(), SimpleLayer()]
            self.dotLayers = [SimpleLayer(), SimpleLayer()]

            super.init(frame: frame)

            self.stageView.isUserInteractionEnabled = false
            self.stageView.clipsToBounds = true
            self.stageView.layer.cornerRadius = NewsPinchHintSpec.stageCornerRadius
            self.addSubview(self.stageView)
            self.contentLayer.frame = CGRect(origin: CGPoint(), size: NewsPinchHintSpec.stageSize)
            self.stageView.layer.addSublayer(self.contentLayer)

            // The page's order, which is the stacking order: the schematic, the trails, the ripples, the fingertips.
            for layer in self.elementLayers {
                layer.anchorPoint = CGPoint()
                self.contentLayer.addSublayer(layer)
            }
            let thickness = NewsPinchHintSpec.trailWidth
            for (container, trail) in zip(self.trailContainers, self.trailLayers) {
                trail.anchorPoint = CGPoint(x: 0.0, y: 0.5)
                trail.position = CGPoint(x: -thickness * 0.5, y: 0.0)
                trail.cornerRadius = thickness * 0.5
                trail.masksToBounds = true
                trail.startPoint = CGPoint(x: 0.0, y: 0.5)
                trail.endPoint = CGPoint(x: 1.0, y: 0.5)
                trail.actions = ["bounds": NSNull(), "position": NSNull(), "opacity": NSNull(), "colors": NSNull()]
                container.addSublayer(trail)
                self.contentLayer.addSublayer(container)
            }
            let rippleSize = NewsPinchHintSpec.rippleSize
            for ripple in self.rippleLayers {
                ripple.bounds = CGRect(origin: CGPoint(), size: CGSize(width: rippleSize, height: rippleSize))
                ripple.cornerRadius = rippleSize * 0.5
                self.contentLayer.addSublayer(ripple)
            }
            let dotSize = NewsPinchHintSpec.dotSize
            for dot in self.dotLayers {
                dot.bounds = CGRect(origin: CGPoint(), size: CGSize(width: dotSize, height: dotSize))
                dot.cornerRadius = dotSize * 0.5
                self.contentLayer.addSublayer(dot)
            }

            self.layer.addSublayer(self.separatorLayer)
            self.layer.addSublayer(self.hierarchyTrackingLayer)
            self.hierarchyTrackingLayer.didEnterHierarchy = { [weak self] in
                self?.startLoopIfNeeded(restart: false)
            }

            // VoiceOver: one element, the caption.
            self.isAccessibilityElement = true
            self.accessibilityTraits = .staticText

            NotificationCenter.default.addObserver(self, selector: #selector(self.reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func reduceMotionChanged() {
            self.applyCard()
        }

        private var loops: Bool {
            guard let component = self.component else {
                return false
            }
            return !component.reduceMotion && !UIAccessibility.isReduceMotionEnabled
        }

        func update(component: NewsPinchHintComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            // A row first laid out inside an animated pass (a mode switch bringing it into the window) takes its frames
            // at once: its views start at zero and would grow out of a corner.
            let transition: ComponentTransition = self.component == nil ? .immediate : transition
            self.component = component
            self.accessibilityLabel = component.caption

            let width = availableSize.width
            let stageSize = NewsPinchHintSpec.stageSize
            let stageFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((width - stageSize.width) * 0.5), y: NewsPinchHintSpec.rowTopInset), size: stageSize)
            transition.setFrame(view: self.stageView, frame: stageFrame)

            // The caption: centred in its 22 pt line (scaled with the text size), the line's extra height split above and
            // below it, as CSS's line-height does.
            let typography = component.typography
            let font = Font.semibold(typography.fontSize(NewsPinchHintSpec.captionFontSize))
            let captionSize = self.caption.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.caption, font: font, textColor: component.theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 3
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, width - NewsPinchHintSpec.rowSideInset * 2.0), height: 1000.0)
            )
            let leading = max(0.0, typography.lineMeasure(NewsPinchHintSpec.captionLineHeight) - ceil(font.lineHeight))
            let captionTop = stageFrame.maxY + NewsPinchHintSpec.captionSpacing
            let captionBox = captionSize.height + leading
            if let captionView = self.caption.view {
                if captionView.superview == nil {
                    captionView.isUserInteractionEnabled = false
                    self.addSubview(captionView)
                }
                // A new caption (the other mode's) takes its frame at once: a text's size never animates.
                let captionFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((width - captionSize.width) * 0.5), y: captionTop + floorToScreenPixels(leading * 0.5)), size: captionSize)
                captionView.frame = captionFrame
            }
            let height = ceil(captionTop + captionBox + NewsPinchHintSpec.rowBottomInset)

            // Inset as the posts' separators of the mode around it.
            self.separatorLayer.backgroundColor = component.theme.list.itemPlainSeparatorColor.cgColor
            transition.setFrame(layer: self.separatorLayer, frame: component.direction.separatorFrame(width: width, height: height, pixel: UIScreenPixel))

            self.applyCard()
            return CGSize(width: width, height: height)
        }

        /// Colours always; the layers' state and the loop only when the direction or Reduce Motion changed. CoreList
        /// updates rows often, and a loop restarted by each update would never get far.
        private func applyCard() {
            guard let component = self.component else {
                return
            }
            let isDark = component.theme.overallDarkAppearance
            if self.appliedIsDark != isDark {
                self.appliedIsDark = isDark
                self.applyColors(NewsPinchHintSpec.palette(isDark: isDark))
            }
            let state = (direction: component.direction, loops: self.loops)
            if let applied = self.appliedState, applied.direction == state.direction, applied.loops == state.loops {
                return
            }
            self.appliedState = state
            let timeline = NewsPinchHintTimeline(direction: state.direction)
            self.removeLoop()
            // The model is a still: the start state under a loop (shown until its first cycle begins, and whenever the
            // loop is not running), the end state under Reduce Motion.
            self.applyStill(timeline.still(atEnd: !state.loops), timeline: timeline)
            if state.loops {
                self.startLoopIfNeeded(restart: true)
            }
        }

        private func applyColors(_ palette: NewsPinchHintSpec.Palette) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.stageView.backgroundColor = UIColor(rgb: palette.stage)
            for (element, layer) in zip(NewsPinchHintSpec.elements, self.elementLayers) {
                layer.backgroundColor = UIColor(rgb: palette.color(element.tone)).cgColor
            }
            let accent = UIColor(rgb: palette.accent)
            for trail in self.trailLayers {
                // From the accent at 0 % at the start point to `trailAlpha` at the fingertip's end.
                trail.colors = [accent.withAlphaComponent(0.0).cgColor, accent.withAlphaComponent(NewsPinchHintSpec.trailAlpha).cgColor]
            }
            for ripple in self.rippleLayers {
                ripple.backgroundColor = accent.withAlphaComponent(NewsPinchHintSpec.rippleAlpha).cgColor
            }
            for dot in self.dotLayers {
                dot.backgroundColor = accent.cgColor
            }
            CATransaction.commit()
        }

        private func applyStill(_ still: NewsPinchHintTimeline.Still, timeline: NewsPinchHintTimeline) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.contentLayer.opacity = 1.0
            for (frame, layer) in zip(still.elements, self.elementLayers) {
                layer.position = CGPoint(x: frame.x, y: frame.y)
                layer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: frame.width, height: frame.height))
                layer.cornerRadius = frame.cornerRadius
                layer.opacity = Float(frame.opacity)
            }
            for index in 0 ..< 2 {
                let start = timeline.fingertip(index, atEnd: false)
                let container = self.trailContainers[index]
                container.position = start
                container.transform = CATransform3DMakeRotation(timeline.trailAngle(index), 0.0, 0.0, 1.0)
                let trail = self.trailLayers[index]
                trail.bounds = CGRect(origin: CGPoint(), size: CGSize(width: still.trailLength, height: NewsPinchHintSpec.trailWidth))
                trail.opacity = Float(still.trailOpacity)

                let ripple = self.rippleLayers[index]
                ripple.position = start
                ripple.opacity = Float(still.rippleOpacity)
                ripple.transform = CATransform3DIdentity

                let dot = self.dotLayers[index]
                dot.position = still.dots[index]
                dot.opacity = Float(still.dotOpacity)
                dot.transform = CATransform3DMakeScale(still.dotScale, still.dotScale, 1.0)
            }
            CATransaction.commit()
        }

        private func removeLoop() {
            self.contentLayer.removeAnimation(forKey: View.loopKey)
            for layer in self.elementLayers + self.rippleLayers + self.dotLayers {
                layer.removeAnimation(forKey: View.loopKey)
            }
            for layer in self.trailLayers {
                layer.removeAnimation(forKey: View.loopKey)
            }
        }

        /// Every layer's loop at once, from one moment converted to each layer's time (an animation's begin time is its
        /// layer's), after the page's first-cycle wait. Only in the window: a row's first update runs before CoreList
        /// adds it, and the conversion walks the superlayers. `restart: false` (the window again) keeps a loop still
        /// running.
        private func startLoopIfNeeded(restart: Bool) {
            guard let state = self.appliedState, state.loops, self.hierarchyTrackingLayer.isInHierarchy else {
                return
            }
            if !restart, self.contentLayer.animation(forKey: View.loopKey) != nil {
                return
            }
            self.removeLoop()
            let timeline = NewsPinchHintTimeline(direction: state.direction)
            let now = CACurrentMediaTime()
            let delay = NewsPinchHintSpec.firstCycleDelay
            // No backwards fill: until the first cycle the model's start state shows (with the ripples hidden, which the
            // cycle's first frame shows at touch down).
            let add: (CALayer, NewsPinchHintTracks) -> Void = { layer, tracks in
                if let loop = NewsPinchHintTimeline.makeLoop(tracks, beginTime: layer.convertTime(now, from: nil) + delay) {
                    layer.add(loop, forKey: View.loopKey)
                }
            }
            add(self.contentLayer, timeline.contentTracks())
            for (element, layer) in zip(NewsPinchHintSpec.elements, self.elementLayers) {
                add(layer, timeline.elementTracks(element))
            }
            for index in 0 ..< 2 {
                add(self.trailLayers[index], timeline.trailTracks())
                add(self.rippleLayers[index], timeline.rippleTracks())
                add(self.dotLayers[index], timeline.dotTracks(index))
            }
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

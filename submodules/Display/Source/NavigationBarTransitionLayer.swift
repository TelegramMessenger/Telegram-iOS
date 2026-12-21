import Foundation
import UIKit
import AsyncDisplayKit

/// How far a card's leading corners reach along its edges: a continuous corner bends from about 1.53 of its radius away,
/// so twice the radius holds it. Zero for square leading corners.
func navigationBarTransitionCardCornerReach(_ radii: CornerRadii) -> CGFloat {
    return ceil(2.0 * max(radii.topLeft, radii.bottomLeft))
}

/// The card's shape at `card`, as the card's layer draws it (continuous corners). Only its leading corners lie inside the
/// bottom bar's clip, and of them only the top-left one under a lifted bar (they are top bars), so both take its radius
/// where the corners differ (iPhone Duo's cover screen, whose landscapes have 8 and 59 there): the bottom-left one cuts
/// nothing a bar draws.
func navigationBarTransitionCardPath(_ card: CGRect, radii: CornerRadii) -> CGPath {
    if radii.isUniform {
        return UIBezierPath(roundedRect: card, cornerRadius: radii.topLeft).cgPath
    } else {
        return UIBezierPath(roundedRect: card, byRoundingCorners: [.topLeft, .bottomLeft], cornerRadii: CGSize(width: radii.topLeft, height: radii.topLeft)).cgPath
    }
}

/// Above both sliding screens during a push or pop: the renderer's backdrop, the two lifted bar contents (bottom,
/// then top), the renderer's row. Takes no touches.
///
/// As in UIKit, each bar's content rides its own screen while the glass stays put: a lifted content follows its
/// screen's frame, in a clip that matches UIKit's matching views (the bottom bar is cut where the top screen covers it,
/// the top bar is held to its own screen). The renderer's backdrop and glass do not move. A transition running on the
/// render server reaches the clips as keyframes sampled from its timeline; a dragging finger sets them per frame.
final class NavigationBarTransitionLayer: ASDisplayNode {
    private final class Lifted {
        weak var source: NavigationBarTransitionSource?
        let info: NavigationBarTransitionTakeViewInfo
        weak var screenView: UIView?
        /// The content's frame in its screen.
        var frame: CGRect
        let clipView: UIView

        init(source: NavigationBarTransitionSource, info: NavigationBarTransitionTakeViewInfo, screenView: UIView) {
            self.source = source
            self.info = info
            self.screenView = screenView
            self.frame = info.containingView.convert(info.containingView.bounds, to: screenView)
            self.clipView = UIView()
            self.clipView.clipsToBounds = true
            self.clipView.isUserInteractionEnabled = false
        }

        /// The screen's frame in the container's (and so the layer's) coordinates: its model frame, which a dragging
        /// finger sets per frame (a baked transition hands the layer its sampled frames instead).
        var screenFrame: CGRect {
            return self.screenView?.frame ?? CGRect()
        }
    }

    private let renderer: NavigationBarTransitionRenderer
    /// False in an expansion: nothing slides, so each bar keeps its whole width.
    private let clipsToScreens: Bool
    private let bottom: Lifted
    private let top: Lifted
    /// The top screen's corners while the screens are cards (`NavigationTransitionCoordinator`), nil while they are
    /// square. Each bar then takes the shape of what its screen shows: the top bar the card's, the bottom bar everything
    /// beside the card, its rounded corners included. They change only with the screen's corners
    /// (`updateTopCardCornerRadii`).
    private var topCardCornerRadii: CornerRadii?
    /// The bottom bar's clip's mask while the top screen is a card: the clip less the card's shape, both fixed (the clip
    /// rides the card at a fixed size), so nothing of it animates.
    private var bottomCutOut: CAShapeLayer?
    private var bottomCutOutGeometry: (clipSize: CGSize, card: CGRect)?
    /// The fraction on screen.
    private var fraction: CGFloat = 0.0
    /// The linger's own cap: 1.5 s of animation time on a clock of its own, ended by Core Animation's completion (so at
    /// once if the layer leaves the screen).
    private var lingerCap: NavigationAnimationClock?

    init(renderer: NavigationBarTransitionRenderer, bottom: (NavigationBarTransitionSource, NavigationBarTransitionTakeViewInfo, UIView), top: (NavigationBarTransitionSource, NavigationBarTransitionTakeViewInfo, UIView), clipsToScreens: Bool = true, topCardCornerRadii: CornerRadii? = nil) {
        self.renderer = renderer
        self.clipsToScreens = clipsToScreens
        self.bottom = Lifted(source: bottom.0, info: bottom.1, screenView: bottom.2)
        self.top = Lifted(source: top.0, info: top.1, screenView: top.2)
        super.init()
        self.isUserInteractionEnabled = false
        self.applyTopCardCornerRadii(topCardCornerRadii)
        self.view.addSubview(renderer.backdropView)
        for lifted in [self.bottom, self.top] {
            self.view.addSubview(lifted.clipView)
            lifted.clipView.addSubview(lifted.info.contentView)
            lifted.source?.transitionContentFrameUpdated = { [weak self, weak lifted] frame in
                guard let self, let lifted, let screenView = lifted.screenView else {
                    return
                }
                lifted.frame = lifted.info.containingView.convert(frame, to: screenView)
                if let timeline = self.timeline, let timing = timeline.reinstallTiming() {
                    // On the running phase: the moved content and the renderer's glass (whose frames are this
                    // content's) re-installed from now's samples.
                    self.install(timeline: timeline, timing: timing)
                    self.renderer.animate(size: self.bounds.size, timeline: timeline.withTiming(timing), bottomFrame: self.bottom.frame, topFrame: self.top.frame)
                } else {
                    self.apply(fraction: self.fraction)
                }
            }
        }
        self.applyLiftedLayout(self.liftedLayout(topScreen: self.top.screenFrame, bottomScreen: self.bottom.screenFrame))
        self.view.addSubview(renderer.rowView)
    }

    private var timeline: NavigationTransitionTimeline?

    func update(fraction: CGFloat, transition: ContainedViewLayoutTransition) {
        self.timeline = nil
        self.apply(fraction: fraction)
    }

    /// The screen's corners changed mid-transition (iPhone Duo's cover screen turned over, a fold): the top bar's clip
    /// takes the card's new corners now, and the bottom bar's cut-out and both clips follow at the bars' next layout, which
    /// the coordinator runs at once (the clips reach as far past the card as its corners need).
    func updateTopCardCornerRadii(_ radii: CornerRadii?) {
        self.applyTopCardCornerRadii(radii)
    }

    /// Whether the top bar's clip was given per-corner radii, which its layer then draws over `cornerRadius`.
    private var topClipHasCornerRadii = false

    /// One radius on the top bar's clip: on its per-corner radii too once it has them (setting `cornerRadius` does not
    /// clear them).
    private func setTopClipCornerRadius(_ radius: CGFloat) {
        let topClipLayer = self.top.clipView.layer
        topClipLayer.cornerRadius = radius
        if self.topClipHasCornerRadii {
            topClipLayer.setCornerRadii(CornerRadii(uniform: radius))
        }
    }

    private func applyTopCardCornerRadii(_ radii: CornerRadii?) {
        var radii = radii
        if let value = radii, !self.clipsToScreens || navigationBarTransitionCardCornerReach(value) <= 0.0 {
            radii = nil
        }
        self.topCardCornerRadii = radii
        self.bottomCutOutGeometry = nil
        let topClipLayer = self.top.clipView.layer
        if let radii {
            // The top bar's clip is the card's frame; it takes the card's corners as the card takes them (the
            // coordinator passes per-corner radii only where layers support them).
            topClipLayer.cornerCurve = .continuous
            if topClipLayer.applyCornerRadiiIfNeeded(radii.isUniform ? nil : radii) {
                self.topClipHasCornerRadii = true
            } else {
                self.setTopClipCornerRadius(radii.topLeft)
            }
            if self.bottomCutOut == nil {
                let cutOut = CAShapeLayer()
                cutOut.fillRule = .evenOdd
                self.bottomCutOut = cutOut
                self.bottom.clipView.layer.mask = cutOut
            }
        } else {
            if !topClipLayer.applyCornerRadiiIfNeeded(nil) {
                self.setTopClipCornerRadius(0.0)
            }
            if self.bottomCutOut != nil {
                self.bottomCutOut = nil
                self.bottom.clipView.layer.mask = nil
            }
        }
    }

    /// The transition runs on the render server along `timeline`: each lifted content's clip and frame get keyframes
    /// that follow its screen's sampled frames, and the renderer gets the timeline.
    func animate(timeline: NavigationTransitionTimeline) {
        self.timeline = timeline
        self.install(timeline: timeline, timing: timeline.timing)
        let fraction = timeline.fractions.last ?? self.fraction
        self.fraction = fraction
        self.bottom.source?.updateTransition(role: .bottom, fraction: fraction, transition: .immediate)
        self.top.source?.updateTransition(role: .top, fraction: fraction, transition: .immediate)
        self.renderer.animate(size: self.bounds.size, timeline: timeline, bottomFrame: self.bottom.frame, topFrame: self.top.frame)
    }

    var isAnimating: Bool {
        return self.timeline?.reinstallTiming() != nil
    }

    private func install(timeline: NavigationTransitionTimeline, timing: NavigationKeyframeTiming) {
        let layouts = zip(timeline.topFrames, timeline.bottomFrames).map { self.liftedLayout(topScreen: $0, bottomScreen: $1) }
        guard let final = layouts.last else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.applyLiftedLayout(final)
        CATransaction.commit()
        let prefix = navigationBarTransitionKeyframeKeyPrefix
        for (index, lifted) in [self.bottom, self.top].enumerated() {
            let clips = layouts.map { $0[index].clip }
            let contents = layouts.map { $0[index].content }
            addNavigationKeyframes(to: lifted.clipView.layer, key: prefix + "position", keyPath: "position", values: clips.map { NSValue(cgPoint: CGPoint(x: $0.midX, y: $0.midY)) }, timing: timing)
            addNavigationKeyframes(to: lifted.clipView.layer, key: prefix + "bounds", keyPath: "bounds", values: clips.map { NSValue(cgRect: CGRect(origin: CGPoint(), size: $0.size)) }, timing: timing)
            addNavigationKeyframes(to: lifted.info.contentView.layer, key: prefix + "position", keyPath: "position", values: contents.map { NSValue(cgPoint: CGPoint(x: $0.midX, y: $0.midY)) }, timing: timing)
        }
    }

    func beginTransition(isInteractive: Bool, toTop: Bool) {
        self.renderer.beginTransition(isInteractive: isInteractive, toTop: toTop)
    }

    func endInteraction(towardTop: Bool) {
        self.renderer.endInteraction(towardTop: towardTop)
    }

    func beginInteraction() {
        self.renderer.beginInteraction()
    }

    /// Where each lifted content goes with its screen at these frames, in UIKit's matching-view clip: the top bar held
    /// to its own screen, the bottom bar to the part of its screen the top screen does not cover. Index 0 is the bottom
    /// bar, 1 the top one; the content's frame is in its clip, and `card` is the top card's frame in the bottom bar's
    /// clip when the card's shape cuts that clip (`bottomCutOut`).
    private func liftedLayout(topScreen: CGRect, bottomScreen: CGRect) -> [(clip: CGRect, content: CGRect, card: CGRect?)] {
        if !self.clipsToScreens {
            // An expansion: nothing slides, so each bar keeps its whole width where its screen is.
            let height = max(self.bounds.height, self.bottom.frame.maxY, self.top.frame.maxY)
            return [self.bottom, self.top].map { lifted in
                let clip = CGRect(x: 0.0, y: 0.0, width: self.bounds.width, height: height)
                return (clip, lifted.frame, nil)
            }
        }
        let height = max(self.bounds.height, self.bottom.frame.maxY, self.top.frame.maxY)
        let topRange = (minX: topScreen.minX, maxX: topScreen.minX + topScreen.width)
        var bottomRange = (minX: bottomScreen.minX, maxX: bottomScreen.minX + bottomScreen.width)
        var bottomCard: CGRect?
        if topRange.minX >= bottomRange.minX {
            if let radii = self.topCardCornerRadii {
                // The top screen is a card: the bottom screen shows beside it and under its rounded leading corners,
                // and so does its bar. Cut straight at the card's edge, those corners showed the bottom screen without
                // its bar, dimmed and without the bar's backdrop (a darker patch at an incoming chat's top-left corner,
                // Simulator C 2026-12-17). The clip rides the card at a fixed size, reaching `reach` past its edge, and the
                // card's shape is cut out of it; at that size its leading edge never passes the bottom screen's.
                let reach = navigationBarTransitionCardCornerReach(radii)
                let width = bottomScreen.width + topScreen.width + reach
                bottomRange = (minX: topRange.minX + reach - width, maxX: topRange.minX + reach)
                bottomCard = CGRect(x: width - reach, y: topScreen.minY, width: topScreen.width, height: topScreen.height)
            } else {
                bottomRange.maxX = min(bottomRange.maxX, topRange.minX)
            }
        } else {
            bottomRange.minX = max(bottomRange.minX, topRange.maxX)
        }
        var result: [(clip: CGRect, content: CGRect, card: CGRect?)] = []
        for (lifted, screen, range, card) in [(self.bottom, bottomScreen, bottomRange, bottomCard), (self.top, topScreen, topRange, nil)] {
            let clipFrame = CGRect(x: range.minX, y: 0.0, width: max(0.0, range.maxX - range.minX), height: height)
            result.append((clipFrame, lifted.frame.offsetBy(dx: screen.minX - clipFrame.minX, dy: screen.minY), card))
        }
        return result
    }

    private func applyLiftedLayout(_ layout: [(clip: CGRect, content: CGRect, card: CGRect?)]) {
        for (index, lifted) in [self.bottom, self.top].enumerated() {
            lifted.clipView.frame = layout[index].clip
            lifted.info.contentView.frame = layout[index].content
        }
        self.updateBottomCutOut(clipSize: layout[0].clip.size, card: layout[0].card)
    }

    /// The bottom clip's mask: the clip less the top card's shape. Fixed while the clip rides the card, so it is set,
    /// without animation, only when the screens' size changes (it then fits the new size, as the clips' keyframes do).
    private func updateBottomCutOut(clipSize: CGSize, card: CGRect?) {
        guard let cutOut = self.bottomCutOut, let radii = self.topCardCornerRadii else {
            return
        }
        // Outside the card's case (the top screen to the bottom one's left) nothing is cut: the whole clip shows.
        let card = card ?? CGRect(x: clipSize.width, y: 0.0, width: 0.0, height: 0.0)
        if let geometry = self.bottomCutOutGeometry, geometry.clipSize == clipSize, geometry.card == card {
            return
        }
        self.bottomCutOutGeometry = (clipSize, card)
        let path = CGMutablePath()
        path.addRect(CGRect(origin: CGPoint(), size: clipSize))
        if !card.isEmpty {
            path.addPath(navigationBarTransitionCardPath(card, radii: radii))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cutOut.frame = CGRect(origin: CGPoint(), size: clipSize)
        cutOut.path = path
        CATransaction.commit()
    }

    private func apply(fraction: CGFloat) {
        self.fraction = fraction
        self.applyLiftedLayout(self.liftedLayout(topScreen: self.top.screenFrame, bottomScreen: self.bottom.screenFrame))
        self.bottom.source?.updateTransition(role: .bottom, fraction: fraction, transition: .immediate)
        self.top.source?.updateTransition(role: .top, fraction: fraction, transition: .immediate)
        self.renderer.update(size: self.bounds.size, fraction: fraction, bottomFrame: self.bottom.frame, topFrame: self.top.frame, transition: .immediate)
    }

    /// The bar the transition ended on, holding its own glass while the renderer's glass finishes above it.
    private weak var lingeringSource: NavigationBarTransitionSource?
    private(set) var isLingering = false
    /// Called once a linger ends (the glass settled, the bar was touched or changed, or it was ended from outside).
    var lingerEnded: (() -> Void)?
    /// Run when the linger ends, right after the bar takes its glass back (an expansion hands over what the lingering
    /// glass leaves out); also if the layer goes without ending its linger.
    private var lingerHandovers: [() -> Void] = []

    func addLingerHandover(_ handover: @escaping () -> Void) {
        self.lingerHandovers.append(handover)
    }

    deinit {
        let handovers = self.lingerHandovers
        if !handovers.isEmpty {
            let run = {
                handovers.forEach { $0() }
            }
            if Thread.isMainThread {
                run()
            } else {
                DispatchQueue.main.async(execute: run)
            }
        }
    }

    /// Ends the transition's bar part: both contents go back to their bars. UIKit's capsules run on their own clock and
    /// outlive the screens' transition, so when `lingering` is allowed and the renderer's glass is still animating, the
    /// glass stays above the bar the transition ended on until it settles, that bar holding its own glass hidden
    /// meanwhile; returns true then, and the layer removes itself when the linger ends.
    func putBack(lingering: Bool) -> Bool {
        // Where the transition ends: its timeline's last sample while it runs on the render server.
        let fraction = self.timeline?.fractions.last ?? self.fraction
        let destination = fraction >= 0.5 ? self.top : self.bottom
        guard lingering, self.renderer.isGlassAnimating, let source = destination.source else {
            self.putBack()
            return false
        }
        // Hold first, so that the bar's own glass never shows in between.
        guard source.holdGlass(true, interrupted: { [weak self] in
            self?.endLingering()
        }, titlePillMoved: { [weak self] in
            self?.followLingeringBar()
        }) else {
            self.putBack()
            return false
        }
        self.lingeringSource = source
        self.isLingering = true
        self.putBackContents()
        // A bar that lays itself out while put back (the chat-list header applies the scroll it held) can find its
        // content changed and interrupt the hold it was just given; the linger then ended before it began.
        guard self.isLingering else {
            return false
        }
        self.renderer.backdropView.removeFromSuperview()
        self.renderer.glassSettled = { [weak self] in
            self?.endLingering()
        }
        // A safety net: the glass settles well within this.
        let lingerCap = NavigationAnimationClock(hostView: self.view)
        lingerCap.ended = { [weak self] in
            self?.endLingering()
        }
        self.lingerCap = lingerCap
        let _ = lingerCap.start(duration: 1.5, continuing: false)
        return true
    }

    /// The bar the glass lingers above moved its title pill (the chat header re-centred once the push has ended): the
    /// glass re-reads both bars at the transition's end, so that its capsules head for the pill's new place on their
    /// springs, and it settles where the bar draws the pill rather than snapping sideways at the hand-over.
    private func followLingeringBar() {
        guard self.isLingering else {
            return
        }
        // A bar gone leaves the renderer nothing to read: hand over. After a pop that is the usual case (the popped screen
        // is released when the pop completes), so there a moved pill hands over rather than being followed.
        guard self.bottom.source != nil, self.top.source != nil else {
            self.endLingering()
            return
        }
        self.renderer.update(size: self.bounds.size, fraction: self.fraction, bottomFrame: self.bottom.frame, topFrame: self.top.frame, transition: .immediate)
    }

    /// The renderer's glass hands over to the bar it lingered above.
    func endLingering() {
        guard self.isLingering else {
            return
        }
        self.isLingering = false
        self.lingerCap?.stop()
        self.lingerCap = nil
        self.renderer.glassSettled = nil
        self.renderer.rowView.removeFromSuperview()
        self.renderer.end()
        let source = self.lingeringSource
        self.lingeringSource = nil
        let _ = source?.holdGlass(false, interrupted: nil, titlePillMoved: nil)
        let handovers = self.lingerHandovers
        self.lingerHandovers = []
        handovers.forEach { $0() }
        self.removeFromSupernode()
        let lingerEnded = self.lingerEnded
        self.lingerEnded = nil
        lingerEnded?()
    }

    /// Whether the glass lingers above `source`'s bar.
    func isLingering(above source: NavigationBarTransitionSource?) -> Bool {
        guard self.isLingering, let source, let lingeringSource = self.lingeringSource else {
            return false
        }
        return source === lingeringSource
    }

    /// Ends the roles and returns both contents to their bars, before the transition's completion runs.
    func putBack() {
        self.putBackContents()
        self.renderer.backdropView.removeFromSuperview()
        self.renderer.rowView.removeFromSuperview()
        self.renderer.end()
    }

    private func putBackContents() {
        self.timeline = nil
        for lifted in [self.bottom, self.top] {
            lifted.clipView.removeFromSuperview()
            guard let source = lifted.source else {
                lifted.info.contentView.removeFromSuperview()
                continue
            }
            source.transitionContentFrameUpdated = nil
            source.updateTransition(role: nil, fraction: 0.0, transition: .immediate)
            source.putBack()
        }
    }
}

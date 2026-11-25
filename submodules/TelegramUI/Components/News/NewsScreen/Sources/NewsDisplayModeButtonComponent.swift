import Foundation
import UIKit
import Display
import ComponentFlow
import LottieComponent
import NavigationBarComponent
import TelegramUIPreferences
import NewsFeedSupport

/// The header's switch between Compact and Expanded posts, where the "…" button was (the tab bar item's long press
/// still shows the "…" menu). It shows what a tap does, as its VoiceOver label says: the arrows point outward (Expand)
/// in Compact and inward (Collapse) in Expanded. A change of mode plays the animation into the new one once:
/// `anim_expandtocollapse` (outward to inward) into Expanded, `anim_collapsetoexpand` (inward to outward) into Compact.
/// A mode rests on the last frame of the animation into it, which is the first frame of the animation out of it, so
/// each change starts where the previous one ended.
///
/// A bar button's content (`NavigationBarComponent.Button.Content.custom`): the bar owns its taps, highlight and glass,
/// and the arrows take the bar's button colour, as the "…" animation did (`MoreHeaderButton`).
final class NewsDisplayModeButtonComponent: Component {
    typealias EnvironmentType = NavigationButtonEnvironment

    let displayMode: NewsFeedDisplayMode
    /// Whether a change of `displayMode` plays its animation; otherwise the arrows switch at once (Reduce Motion, a
    /// mode read from the settings).
    let animatesChange: Bool

    init(displayMode: NewsFeedDisplayMode, animatesChange: Bool) {
        self.displayMode = displayMode
        self.animatesChange = animatesChange
    }

    static func ==(lhs: NewsDisplayModeButtonComponent, rhs: NewsDisplayModeButtonComponent) -> Bool {
        if lhs.displayMode != rhs.displayMode {
            return false
        }
        if lhs.animatesChange != rhs.animatesChange {
            return false
        }
        return true
    }

    /// The animation that leads into `mode`; it ends on the arrows of the action a tap then takes.
    static func animationName(into mode: NewsFeedDisplayMode) -> String {
        return newsDisplayModeAnimationName(intoExpanded: mode == .expanded)
    }

    final class View: UIView {
        /// Both animations, loaded once: the one into the mode on screen shows (resting on its last frame, or playing),
        /// the other waits hidden. Swapping one view's content instead would load the new animation a turn later and
        /// show the old one's frame meanwhile.
        private let intoCompact = ComponentView<Empty>()
        private let intoExpanded = ComponentView<Empty>()
        private var displayMode: NewsFeedDisplayMode?
        /// The frame each animation drew last and the frame it rests on, for a change turned back mid-animation.
        private var drawnFrames: [NewsFeedDisplayMode: Int] = [:]
        private var lastFrames: [NewsFeedDisplayMode: Int] = [:]

        override init(frame: CGRect) {
            super.init(frame: frame)
            // Taps and highlight belong to the bar's button.
            self.isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        private func animationView(into mode: NewsFeedDisplayMode) -> LottieComponent.View? {
            switch mode {
            case .compact:
                return self.intoCompact.view as? LottieComponent.View
            case .expanded:
                return self.intoExpanded.view as? LottieComponent.View
            }
        }

        private func frameDrawn(_ frame: Int, into mode: NewsFeedDisplayMode) {
            self.drawnFrames[mode] = frame
            // An animation draws its last frame first, resting on it once loaded (`startingPosition: .end`).
            self.lastFrames[mode] = max(self.lastFrames[mode] ?? 0, frame)
        }

        func update(component: NewsDisplayModeButtonComponent, availableSize: CGSize, environment: Environment<NavigationButtonEnvironment>) -> CGSize {
            let theme = environment[NavigationButtonEnvironment.self].value.theme
            // The "…" button's cell and the size its animation was drawn at.
            let size = CGSize(width: 44.0, height: availableSize.height)
            let animationSize = CGSize(width: 30.0, height: 30.0)
            let animationFrame = CGRect(origin: CGPoint(x: floor((size.width - animationSize.width) / 2.0), y: floor((size.height - animationSize.height) / 2.0)), size: animationSize)

            for (mode, componentView) in [(NewsFeedDisplayMode.compact, self.intoCompact), (NewsFeedDisplayMode.expanded, self.intoExpanded)] {
                let _ = componentView.update(
                    transition: .immediate,
                    component: AnyComponent(LottieComponent(
                        content: LottieComponent.AppBundleContent(name: NewsDisplayModeButtonComponent.animationName(into: mode)),
                        color: theme.buttonColor,
                        startingPosition: .end
                    )),
                    environment: {},
                    containerSize: animationSize
                )
                if let view = componentView.view as? LottieComponent.View {
                    if view.superview == nil {
                        view.onFrameUpdate = { [weak self] frame in
                            self?.frameDrawn(frame, into: mode)
                        }
                        self.addSubview(view)
                    }
                    view.frame = animationFrame
                }
            }

            let previousMode = self.displayMode
            let mode = component.displayMode
            self.displayMode = mode
            let otherMode: NewsFeedDisplayMode = mode == .expanded ? .compact : .expanded
            guard let shownView = self.animationView(into: mode), let hiddenView = self.animationView(into: otherMode) else {
                return size
            }
            // By alpha, not `isHidden`: a hidden layer is ordered out of the render tree, and a `LottieComponent` that
            // was then takes itself for off screen and defers its `playOnce()` to the next commit.
            shownView.alpha = 1.0
            hiddenView.alpha = 0.0

            if let previousMode, previousMode != mode {
                // The animation into the previous mode was on screen, at rest or still playing.
                let wasPlaying = hiddenView.isPlaying
                let reachedFrame = self.drawnFrames[otherMode]
                hiddenView.stop(at: .end)
                // Off screen (the tab bar's menu switches the mode from any tab) the arrows switch at once: a play
                // would wait for the screen and start when News next appears.
                if component.animatesChange && self.window != nil {
                    shownView.playOnce()
                    if wasPlaying, let reachedFrame, let otherLastFrame = self.lastFrames[otherMode], let lastFrame = self.lastFrames[mode], let startFrame = newsDisplayModeReverseStartFrame(reachedFrame: reachedFrame, reachedLastFrame: otherLastFrame, lastFrame: lastFrame) {
                        // Turned back mid-animation: the two are each other's reverse, so the new one starts as far
                        // from its end as the old one had come from its start.
                        shownView.setFrameIndex(index: startFrame)
                    }
                } else {
                    shownView.stop(at: .end)
                }
            }

            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<NavigationButtonEnvironment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, environment: environment)
    }
}

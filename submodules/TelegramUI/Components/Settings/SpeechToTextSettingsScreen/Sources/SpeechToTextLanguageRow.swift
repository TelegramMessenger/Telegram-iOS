import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import TelegramPresentationData
import AppBundle
import ChatInputDictationEngine

/// The glyph before a language row's size: the designer's arrow (not downloaded, paused, an update: a tap downloads) or
/// pause sign (downloading: a tap pauses), 12 by 20 points (the designer's patch of 2026-11-25).
enum SpeechToTextRowGlyph {
    case download
    case pause

    /// In `color`.
    static func image(_ glyph: SpeechToTextRowGlyph, color: UIColor) -> UIImage? {
        switch glyph {
        case .download:
            return speechToTextTintedImage(UIImage(bundleImageName: "Settings/Dictation/Download"), color: color)
        case .pause:
            return speechToTextTintedImage(UIImage(bundleImageName: "Settings/Dictation/Pause"), color: color)
        }
    }
}

/// A downloading language row's progress: a line along the row's bottom edge, from its text's left edge.
final class SpeechToTextProgressLineComponent: Component {
    let progress: CGFloat
    let color: UIColor
    let sideInset: CGFloat

    init(progress: CGFloat, color: UIColor, sideInset: CGFloat) {
        self.progress = progress
        self.color = color
        self.sideInset = sideInset
    }

    static func ==(lhs: SpeechToTextProgressLineComponent, rhs: SpeechToTextProgressLineComponent) -> Bool {
        return lhs.progress == rhs.progress && lhs.color.isEqual(rhs.color) && lhs.sideInset == rhs.sideInset
    }

    final class View: UIView {
        private let line = SimpleLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.layer.addSublayer(self.line)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: SpeechToTextProgressLineComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let thickness: CGFloat = 2.0
            let fullWidth = max(0.0, availableSize.width - component.sideInset * 2.0)
            let width = floor(fullWidth * max(0.0, min(1.0, component.progress)))
            self.line.backgroundColor = component.color.cgColor
            self.line.cornerRadius = thickness * 0.5
            transition.setFrame(layer: self.line, frame: CGRect(x: component.sideInset, y: availableSize.height - thickness, width: width, height: thickness))
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// A language row's title: the language (with an up-down chevron where its model writes it in several ways: a tap on
/// them opens the choice, `nameAction`), and under it its model's state, a glyph and a text ("↓ 32,6 MB",
/// "⏸ 0 B / 32,6 MB", "32,6 MB": a tap on them downloads or pauses, `statusAction`). The designer's row of 2026-11-25;
/// a tap elsewhere is the row's.
///
/// The state's text changes width inside the screen's animated updates. A stack (`VStack`, `HStack`) animates its
/// children's bounds, which draws the new text into the old width and widens it over the animation: the text is
/// squeezed or stretched for its first frames (the user, 2026-11-24). So each text here is anchored at its top-left
/// corner, gets its bounds at once and animates only its position (AGENTS.md, "Animated text: anchor it, never animate
/// its size").
final class SpeechToTextLanguageTitleComponent: Component {
    let title: NSAttributedString
    let chevron: UIImage?
    let glyph: UIImage?
    let status: NSAttributedString
    /// The name and its chevron were tapped (where the language has variants): the menu comes out of the view given.
    let nameAction: ((UIView) -> Void)?
    /// The state's glyph and text were tapped.
    let statusAction: (() -> Void)?

    init(title: NSAttributedString, chevron: UIImage?, glyph: UIImage?, status: NSAttributedString, nameAction: ((UIView) -> Void)?, statusAction: (() -> Void)?) {
        self.title = title
        self.chevron = chevron
        self.glyph = glyph
        self.status = status
        self.nameAction = nameAction
        self.statusAction = statusAction
    }

    static func ==(lhs: SpeechToTextLanguageTitleComponent, rhs: SpeechToTextLanguageTitleComponent) -> Bool {
        return lhs.title.isEqual(rhs.title) && lhs.chevron === rhs.chevron && lhs.glyph === rhs.glyph && lhs.status.isEqual(rhs.status) && (lhs.nameAction == nil) == (rhs.nameAction == nil) && (lhs.statusAction == nil) == (rhs.statusAction == nil)
    }

    final class View: UIView {
        private let title = ComponentView<Empty>()
        private let status = ComponentView<Empty>()
        private let glyphView = UIImageView()
        private let chevronView = UIImageView()
        /// Over the name and its chevron, and over the state: their taps are theirs, not the row's.
        private let nameButton = HighlightTrackingButton()
        private let statusButton = HighlightTrackingButton()
        private var component: SpeechToTextLanguageTitleComponent?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.glyphView.alpha = 0.0
            self.addSubview(self.glyphView)
            self.chevronView.alpha = 0.0
            self.addSubview(self.chevronView)
            self.addSubview(self.nameButton)
            self.addSubview(self.statusButton)
            self.nameButton.addTarget(self, action: #selector(self.namePressed), for: .touchUpInside)
            self.statusButton.addTarget(self, action: #selector(self.statusPressed), for: .touchUpInside)
            self.nameButton.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                let alpha: CGFloat = highlighted ? 0.5 : 1.0
                self.title.view?.alpha = alpha
                self.chevronView.alpha = self.component?.chevron == nil ? 0.0 : alpha
            }
            self.statusButton.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                let alpha: CGFloat = highlighted ? 0.5 : 1.0
                self.status.view?.alpha = alpha
                self.glyphView.alpha = self.component?.glyph == nil ? 0.0 : alpha
            }
        }

        /// Only the name's and the state's buttons take touches (the row gives its title them,
        /// `ListActionItemComponent.titleIsInteractive`); anywhere else the touch is the row's.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            for button in [self.nameButton, self.statusButton] where !button.isHidden && button.frame.contains(point) {
                return button
            }
            return nil
        }

        @objc private func namePressed() {
            self.component?.nameAction?(self.nameButton)
        }

        @objc private func statusPressed() {
            self.component?.statusAction?()
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        /// Places a text view by the anchor-point technique: anchored at its top-left corner, so a new size takes the
        /// bounds at once and grows to the right and down, while only the position animates.
        private func place(_ view: UIView, frame: CGRect, transition: ComponentTransition) {
            if view.superview == nil {
                view.layer.anchorPoint = CGPoint()
                self.addSubview(view)
                view.bounds = CGRect(origin: CGPoint(), size: frame.size)
                view.layer.position = frame.origin
                return
            }
            view.bounds = CGRect(origin: CGPoint(), size: frame.size)
            transition.setPosition(view: view, position: frame.origin)
        }

        func update(component: SpeechToTextLanguageTitleComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component
            let chevronSize = component.chevron?.size ?? CGSize()
            let chevronSpacing: CGFloat = 5.0
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(component.title), maximumNumberOfLines: 1)),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - (component.chevron == nil ? 0.0 : chevronSpacing + chevronSize.width)), height: availableSize.height)
            )

            let glyphSpacing: CGFloat = 4.0
            let glyphSize = component.glyph?.size ?? CGSize()
            let statusX = component.glyph == nil ? 0.0 : glyphSize.width + glyphSpacing
            let statusSize = self.status.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(component.status), maximumNumberOfLines: 1)),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - statusX), height: availableSize.height)
            )

            let lineY = titleSize.height + 3.0
            let lineHeight = max(glyphSize.height, statusSize.height)

            if let titleView = self.title.view {
                titleView.isUserInteractionEnabled = false
                self.place(titleView, frame: CGRect(origin: CGPoint(), size: titleSize), transition: transition)
            }
            // The chevron after the name, after a space (the designer's 5 points); it follows the name's width.
            if let chevron = component.chevron {
                self.chevronView.image = chevron
                transition.setFrame(view: self.chevronView, frame: CGRect(origin: CGPoint(x: titleSize.width + chevronSpacing, y: floorToScreenPixels((titleSize.height - chevronSize.height) * 0.5)), size: chevronSize))
            }
            transition.setAlpha(view: self.chevronView, alpha: component.chevron == nil ? 0.0 : 1.0)
            let nameWidth = titleSize.width + (component.chevron == nil ? 0.0 : chevronSpacing + chevronSize.width)
            self.nameButton.isHidden = component.nameAction == nil
            self.nameButton.frame = CGRect(x: -8.0, y: -8.0, width: nameWidth + 16.0, height: titleSize.height + 11.0)
            self.nameButton.accessibilityElementsHidden = true
            if let statusView = self.status.view {
                statusView.isUserInteractionEnabled = false
                self.place(statusView, frame: CGRect(origin: CGPoint(x: statusX, y: lineY + floor((lineHeight - statusSize.height) * 0.5)), size: statusSize), transition: transition)
            }

            // The glyph keeps its size (↓ and ⏸ are drawn alike): it fades in and out where it stands.
            if let glyph = component.glyph {
                self.glyphView.image = glyph
                self.glyphView.frame = CGRect(origin: CGPoint(x: 0.0, y: lineY + floor((lineHeight - glyphSize.height) * 0.5)), size: glyphSize)
            }
            transition.setAlpha(view: self.glyphView, alpha: component.glyph == nil ? 0.0 : 1.0)
            self.statusButton.isHidden = component.statusAction == nil
            self.statusButton.frame = CGRect(x: -8.0, y: lineY - 3.0, width: statusX + statusSize.width + 16.0, height: lineHeight + 11.0)
            self.statusButton.accessibilityElementsHidden = true

            return CGSize(width: max(nameWidth, statusX + statusSize.width), height: lineY + lineHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

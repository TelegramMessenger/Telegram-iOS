import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import AppBundle
import GlassBackgroundComponent
import LottieComponent
import ContextUI
import ProfileModel

/// The header's row of glass circles (F §2.6): 54 pt circles, today's icon for each key, its label in lowercase 6 pt
/// under the circle. Each circle has a glass container of its own: the chat's expansion fades and scales each button
/// on its own, and a glass shape inside a shared container ignores its own alpha. A button's column (its circle and
/// label) is a context source: a tap performs it, a long press opens its menu (More, Voice Chat, and Mute while unmuted).
final class ProfileActionButtonsView: UIView {
    private final class ButtonView {
        let source: ContextControllerSourceView
        let container: GlassBackgroundContainerView
        let glass: GlassBackgroundView
        /// The static icons, drawn white and tinted, so a colour change animates (`ProfileTintImageView`).
        let iconView: ProfileTintImageView
        var iconImageName: String?
        var animatedIcon: ComponentView<Empty>?
        let label: ProfileTintText
        var kind: ProfileButtonKind?
        var iconColor: UIColor?
        /// The glass's tint: the one asked for, and the one shown, which differs while `glassFade` steps toward it.
        var glassTint: GlassBackgroundView.TintColor?
        var shownGlassTint: GlassBackgroundView.TintColor?
        var glassFade: ProfileGlassFade?

        init() {
            self.source = ContextControllerSourceView()
            self.container = GlassBackgroundContainerView()
            self.glass = GlassBackgroundView()
            self.iconView = ProfileTintImageView()
            self.iconView.centersImage = true
            self.label = ProfileTintText()
            self.container.contentView.addSubview(self.glass)
            self.glass.contentView.addSubview(self.iconView)
            self.source.addSubview(self.container)
            self.source.addSubview(self.label)
            // The button's menus (More, Mute, Voice Chat, Live Stream) morph out of its glass, which holds the icon
            // (`docs/context-menu-liquid-morph.md`): the glass is the menus' reference view, never its wrapper, which
            // would leave the glass behind. The column's press scale stays off, as the legacy action row's and the bar
            // pills' do: a long press would hand the morph a scaled source.
            self.glass.morphsIntoContextMenu = true
            self.source.animateScale = false
            // The label takes no touches, so a tap on it lands on the column, whose layer renders nothing: such a view
            // gets no real touches on iOS 26/27 (root CLAUDE.md, "iOS 26/27 windows and touch delivery").
            self.source.layer.contents = ProfileActionButtonsView.transparentContents
            self.source.isAccessibilityElement = true
            self.source.accessibilityTraits = .button
        }
    }

    var onTap: ((ProfileButtonKind, UIView) -> Void)?
    var onLongPress: ((ProfileButtonKind, UIView, ContextGesture) -> Void)?
    /// The button whose menu is open: the others dim, as today's header does.
    private var highlightedKind: ProfileButtonKind?

    /// The icon's box inside the circle, as today's button (`PeerInfoHeaderButtonNode`).
    private static let iconBoxSize = CGSize(width: 40.0, height: 40.0)
    /// The label's width: the prototype's per-item column (Actions.swift:5-7).
    /// The label's line height (Actions.swift:31).
    static let labelHeight: CGFloat = 13.0
    private static let transparentContents: CGImage? = generateImage(CGSize(width: 1.0, height: 1.0), opaque: false, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
    })?.cgImage

    private var buttons: [ButtonView] = []

    /// Each button's glass container, in order: what the expansion lends as its appearing views.
    var buttonViews: [UIView] {
        return self.buttons.map { $0.container }
    }

    /// Each button's label, in order: drawn beside its glass, so it appears with it.
    var labelViews: [UIView] {
        return self.buttons.map { $0.label }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `frames` are the circles in this view's coordinates; `tint(frame)` the glass tint for one, nil for untinted.
    func update(kinds: [ProfileButtonKind], frames: [CGRect], columnWidth: CGFloat, labelCenterY: CGFloat, ink: UIColor, tint: (CGRect) -> UIColor?, isDark: Bool, strings: PresentationStrings, size: CGSize, transition: ComponentTransition) {
        while self.buttons.count > kinds.count {
            let button = self.buttons.removeLast()
            button.source.removeFromSuperview()
        }
        while self.buttons.count < kinds.count {
            let button = ButtonView()
            self.addSubview(button.source)
            button.source.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
            button.source.activated = { [weak self, weak button] gesture, _ in
                guard let self, let button, let kind = button.kind else {
                    gesture.cancel()
                    return
                }
                self.onLongPress?(kind, button.glass, gesture)
            }
            self.buttons.append(button)
        }

        for (index, kind) in kinds.enumerated() {
            guard index < frames.count else {
                break
            }
            let button = self.buttons[index]
            let frame = frames[index]

            let tintColor: GlassBackgroundView.TintColor
            if let color = tint(frame) {
                tintColor = GlassBackgroundView.TintColor(kind: .custom(style: .default, color: color))
            } else {
                tintColor = GlassBackgroundView.TintColor(kind: .untinted)
            }
            // The column: the circle and its label, `columnWidth` wide (the layout's: narrower when the circles are closer),
            // centred on the circle.
            let labelBottom = labelCenterY + ProfileActionButtonsView.labelHeight / 2.0
            let columnFrame = CGRect(x: frame.midX - columnWidth / 2.0, y: frame.minY, width: columnWidth, height: max(frame.height, labelBottom - frame.minY))
            transition.setFrame(view: button.source, frame: columnFrame)
            let circleFrame = frame.offsetBy(dx: -columnFrame.minX, dy: -columnFrame.minY)
            transition.setFrame(view: button.container, frame: circleFrame)
            button.container.update(size: frame.size, isDark: isDark, transition: transition)
            transition.setFrame(view: button.glass, frame: CGRect(origin: CGPoint(), size: frame.size))
            self.updateGlass(button: button, size: frame.size, tint: tintColor, isDark: isDark, transition: transition)

            if button.kind != kind || button.iconColor != ink {
                let plays = profileButtonIconPlays(from: button.kind, to: kind)
                button.kind = kind
                button.iconColor = ink
                self.updateIcon(button: button, kind: kind, color: ink, plays: plays, transition: transition)
            }
            let iconFrame = CGRect(origin: CGPoint(x: floor((frame.width - ProfileActionButtonsView.iconBoxSize.width) / 2.0), y: floor((frame.height - ProfileActionButtonsView.iconBoxSize.height) / 2.0)), size: ProfileActionButtonsView.iconBoxSize)
            button.iconView.frame = iconFrame
            if let animatedIconView = button.animatedIcon?.view {
                animatedIconView.frame = iconFrame
            }

            // The label's colour animates as a property (`ProfileTintText`): the look switch changes the ink while the
            // buttons show (the header's colour leaving under the collapse, the photo opening).
            let labelText = NSAttributedString(string: ProfileActionButtonsView.title(kind: kind, strings: strings).lowercased(), attributes: [
                .font: Font.regular(11.0),
                .foregroundColor: ink
            ])
            button.label.update(text: labelText, color: ink, transition: transition, maxWidth: columnWidth, alignment: .center)
            let labelSize = ProfileTintText.labelSize(labelText, width: columnWidth)
            transition.setFrame(view: button.label, frame: CGRect(x: frame.midX - labelSize.width / 2.0, y: labelCenterY - labelSize.height / 2.0, width: labelSize.width, height: labelSize.height).offsetBy(dx: -columnFrame.minX, dy: -columnFrame.minY))

            button.source.isGestureEnabled = ProfileActionButtonsView.hasMenuOnLongPress(kind)
            button.source.accessibilityLabel = ProfileActionButtonsView.title(kind: kind, strings: strings)
            // Only while a menu is open: the chat's expansion holds these views' opacity, which a reset would undo.
            if self.highlightedKind != nil {
                self.applyHighlight(button: button, animated: false)
            }
        }
    }

    /// Long press opens a menu for More, Voice Chat, and Mute while unmuted (today's `PeerInfoHeaderButtonNode`,
    /// `:170-174`).
    private static func hasMenuOnLongPress(_ kind: ProfileButtonKind) -> Bool {
        switch kind {
        case .more, .voiceChat, .liveStream:
            return true
        case let .mute(isMuted):
            return !isMuted
        default:
            return false
        }
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let button = self.buttons.first(where: { $0.source === recognizer.view }), let kind = button.kind else {
            return
        }
        self.onTap?(kind, button.glass)
    }

    /// Dims every button but `kind` (nil: none), as today while a button's menu is open.
    func setHighlighted(_ kind: ProfileButtonKind?) {
        guard self.highlightedKind != kind else {
            return
        }
        self.highlightedKind = kind
        for button in self.buttons {
            self.applyHighlight(button: button, animated: true)
        }
    }

    private func applyHighlight(button: ButtonView, animated: Bool) {
        let alpha: CGFloat = self.highlightedKind == nil || button.kind == self.highlightedKind ? 1.0 : 0.3
        let views: [UIView] = [button.iconView, button.label] + (button.animatedIcon?.view.flatMap { [$0] } ?? [])
        let transition: ComponentTransition = animated ? .easeInOut(duration: 0.2) : .immediate
        for view in views {
            transition.setAlpha(view: view, alpha: alpha)
        }
    }

    /// The glass's tint. UIKit's glass shows an animated tint change at once (`ProfileGlassFade`), so on the native glass an
    /// animated change is stepped by hand from the tint shown, as the tab strip's; the size follows the layout's transition.
    private func updateGlass(button: ButtonView, size: CGSize, tint: GlassBackgroundView.TintColor, isDark: Bool, transition: ComponentTransition) {
        let cornerRadius = size.height / 2.0
        if button.glassTint != tint {
            let from = button.shownGlassTint
            button.glassTint = tint
            button.glassFade?.cancel()
            button.glassFade = nil
            if let from, case let .curve(duration, _) = transition.animation, profileGlassIsNative() {
                button.glassFade = ProfileGlassFade(duration: duration, step: { [weak button] fraction in
                    guard let button else {
                        return
                    }
                    let shown = GlassBackgroundView.TintColor.blended(from: from, to: tint, fraction: fraction, isDark: isDark)
                    button.shownGlassTint = shown
                    button.glass.update(size: button.glass.bounds.size, cornerRadius: button.glass.bounds.height / 2.0, isDark: isDark, tintColor: shown, transition: .immediate)
                }, completion: { [weak button] in
                    button?.glassFade = nil
                })
            } else {
                button.shownGlassTint = tint
            }
        }
        // While a fade runs, the tint it shows: the layout's transition moves only the size.
        button.glass.update(size: size, cornerRadius: cornerRadius, isDark: isDark, tintColor: button.shownGlassTint ?? tint, transition: transition)
    }

    /// `plays`: the animated icon plays once from its start (`profileButtonIconPlays`); otherwise it shows its last frame.
    /// `transition` animates a colour change.
    private func updateIcon(button: ButtonView, kind: ProfileButtonKind, color: UIColor, plays: Bool, transition: ComponentTransition) {
        let imageName: String?
        let animationName: String?
        switch kind {
        case .message, .discussion:
            // Today's Discuss uses the message icon (`PeerInfoHeaderNode.swift:2368-2370`).
            imageName = "Peer Info/ButtonMessage"
            animationName = nil
        case .call:
            imageName = "Peer Info/ButtonCall"
            animationName = nil
        case .videoCall:
            imageName = "Peer Info/ButtonVideo"
            animationName = nil
        case .search:
            imageName = "Peer Info/ButtonSearch"
            animationName = nil
        case .addContact:
            imageName = "Peer Info/ButtonAddMember"
            animationName = nil
        case .stop:
            imageName = "Peer Info/ButtonStop"
            animationName = nil
        case .leave:
            // Today's (`PeerInfoHeaderButtonNode.swift:236-237`).
            imageName = nil
            animationName = "anim_profileleave"
        case .voiceChat, .liveStream:
            imageName = nil
            animationName = "anim_profilevc"
        case let .mute(isMuted):
            // Today's icons: a muted chat shows the unmute glyph (`anim_profilemute`), as `PeerInfoHeaderButtonNode`.
            imageName = nil
            animationName = isMuted ? "anim_profilemute" : "anim_profileunmute"
        case .more:
            imageName = nil
            animationName = "anim_profilemore"
        }

        if let imageName, let image = ProfileActionButtonsView.whiteIcon(name: imageName) {
            button.iconView.isHidden = false
            // A new icon takes its colour at once; the same icon's colour animates.
            let iconTransition: ComponentTransition = button.iconImageName == imageName ? transition : .immediate
            button.iconImageName = imageName
            button.iconView.update(image: image, color: color, overlay: nil, transition: iconTransition)
        } else {
            button.iconView.isHidden = true
            button.iconImageName = nil
        }

        if let animationName {
            let animatedIcon: ComponentView<Empty>
            if let current = button.animatedIcon {
                animatedIcon = current
                // The colour animates on the view's layer (its multiply colour, from the colour shown), before the
                // update below sets the same colour at once: the Lottie view's own animated tint change showed the new
                // colour at once (recorded, 2026-11-26). A new view takes its first colour at once.
                if let view = animatedIcon.view {
                    transition.setTintColor(layer: view.layer, color: color)
                }
            } else {
                animatedIcon = ComponentView()
                button.animatedIcon = animatedIcon
            }
            let _ = animatedIcon.update(
                transition: .immediate,
                component: AnyComponent(LottieComponent(
                    content: LottieComponent.AppBundleContent(name: animationName),
                    color: color,
                    startingPosition: plays ? .begin : .end
                )),
                environment: {},
                containerSize: ProfileActionButtonsView.iconBoxSize
            )
            if let view = animatedIcon.view, view.superview == nil {
                button.glass.contentView.addSubview(view)
            }
            // The new state's animation is loaded by now (an app bundle animation loads at once on the main queue), so
            // it plays from its start, as today's.
            if plays, let view = animatedIcon.view as? LottieComponent.View {
                view.playOnce()
            }
        } else if let animatedIcon = button.animatedIcon {
            animatedIcon.view?.removeFromSuperview()
            button.animatedIcon = nil
        }
    }

    private static var whiteIcons: [String: UIImage] = [:]

    /// A bundle icon drawn white, to be tinted (`ProfileTintImageView`).
    private static func whiteIcon(name: String) -> UIImage? {
        if let image = ProfileActionButtonsView.whiteIcons[name] {
            return image
        }
        guard let image = generateTintedImage(image: UIImage(bundleImageName: name), color: .white) else {
            return nil
        }
        ProfileActionButtonsView.whiteIcons[name] = image
        return image
    }

    private static func title(kind: ProfileButtonKind, strings: PresentationStrings) -> String {
        switch kind {
        case .message:
            return strings.PeerInfo_ButtonMessage
        case .call:
            return strings.PeerInfo_ButtonCall
        case .videoCall:
            return strings.PeerInfo_ButtonVideoCall
        case .voiceChat:
            return strings.PeerInfo_ButtonVoiceChat
        case .liveStream:
            return strings.PeerInfo_ButtonLiveStream
        case .discussion:
            return strings.PeerInfo_ButtonDiscuss
        case let .mute(isMuted):
            return isMuted ? strings.PeerInfo_ButtonUnmute : strings.PeerInfo_ButtonMute
        case .search:
            return strings.PeerInfo_ButtonSearch
        case .more:
            return strings.PeerInfo_ButtonMore
        case .addContact:
            return strings.PeerInfo_ButtonAddMember
        case .stop:
            return strings.PeerInfo_ButtonStop
        case .leave:
            return strings.PeerInfo_ButtonLeave
        }
    }
}

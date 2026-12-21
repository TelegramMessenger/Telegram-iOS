import Foundation
import UIKit
import CallKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramPresentationData
import MultilineTextComponent
import BalancedTextComponent
import ButtonComponent
import ScreenCaptureDetection

// The Telegram Notifications chat (777000) holds the login codes. While the screen is being recorded or mirrored, or a
// call is in progress (a scammer on the phone asking the user to "read out the code"), opening the chat opens
// `ChatSecurityAlertScreen` instead (`navigateToChatControllerImpl`), and a chat already open is covered by this
// component (`ChatControllerImpl.updateSecurityAlertOverlay`) until neither holds.

private final class SystemCallObserver: NSObject, CXCallObserverDelegate {
    private let observer = CXCallObserver()
    private let update: (Bool) -> Void

    init(update: @escaping (Bool) -> Void) {
        self.update = update
        super.init()
        self.observer.setDelegate(self, queue: DispatchQueue.main)
        update(self.hasActiveCall)
    }

    private var hasActiveCall: Bool {
        return self.observer.calls.contains(where: { !$0.hasEnded })
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        self.update(self.hasActiveCall)
    }
}

// Any call the system knows of: cellular, Telegram's own through CallKit, and other VoIP apps that report to CallKit.
public func systemCallActive() -> Signal<Bool, NoError> {
    return Signal { subscriber in
        let observer = SystemCallObserver(update: { value in
            subscriber.putNext(value)
        })
        return ActionDisposable {
            Queue.mainQueue().async {
                let _ = observer
            }
        }
    }
    |> runOn(Queue.mainQueue())
    |> distinctUntilChanged
}

// True while the security code chat has to be hidden. `appCallActive` covers Telegram calls made without CallKit
// (where its integration is off).
public func chatSecurityAlertRequired(appCallActive: Signal<Bool, NoError>) -> Signal<Bool, NoError> {
    return combineLatest(queue: Queue.mainQueue(), screenRecordingActive(), systemCallActive(), appCallActive)
    |> map { isRecording, isSystemCall, isAppCall -> Bool in
        return isRecording || isSystemCall || isAppCall
    }
    |> distinctUntilChanged
}

private func generateSecurityAlertIcon() -> UIImage? {
    let pointSize: CGFloat = 84.0
    let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
    guard let shieldImage = UIImage(systemName: "exclamationmark.shield.fill", withConfiguration: configuration)?.withTintColor(.black, renderingMode: .alwaysOriginal), let backingImage = UIImage(systemName: "shield.fill", withConfiguration: configuration)?.withTintColor(.white, renderingMode: .alwaysOriginal) else {
        return nil
    }
    let size = shieldImage.size
    return generateImage(size, contextGenerator: { size, context in
        let bounds = CGRect(origin: .zero, size: size)
        context.clear(bounds)
        // generateImage's context is bottom-up; UIImage.draw and the gradient below are written top-down.
        context.translateBy(x: 0.0, y: size.height)
        context.scaleBy(x: 1.0, y: -1.0)

        UIGraphicsPushContext(context)
        defer {
            UIGraphicsPopContext()
        }

        // White under the exclamation mark, kept inside the shield's outline so that it never fringes its edge.
        let backingRect = bounds.insetBy(dx: size.width * 0.12, dy: size.height * 0.12)
        backingImage.draw(in: backingRect)

        // The gradient shield, drawn into its own layer and cut to the symbol's shape.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        shieldImage.draw(in: bounds)
        context.setBlendMode(.sourceIn)
        let colors = [UIColor(rgb: 0xff9500).cgColor, UIColor(rgb: 0xff3b30).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: [])
        }
        context.endTransparencyLayer()
    }, opaque: false, scale: nil)
}

public final class ChatSecurityAlertOverlayComponent: Component {
    public let theme: PresentationTheme
    public let strings: PresentationStrings
    public let insets: UIEdgeInsets
    public let goBack: () -> Void

    public init(theme: PresentationTheme, strings: PresentationStrings, insets: UIEdgeInsets, goBack: @escaping () -> Void) {
        self.theme = theme
        self.strings = strings
        self.insets = insets
        self.goBack = goBack
    }

    public static func ==(lhs: ChatSecurityAlertOverlayComponent, rhs: ChatSecurityAlertOverlayComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.insets != rhs.insets {
            return false
        }
        return true
    }

    public final class View: UIView {
        private let blurView: UIVisualEffectView
        private let iconView: UIImageView
        private let title = ComponentView<Empty>()
        private let paragraphs: [ComponentView<Empty>] = (0 ..< 4).map { _ in ComponentView<Empty>() }
        private let button = ComponentView<Empty>()

        private var component: ChatSecurityAlertOverlayComponent?
        private var isDark: Bool?

        override public init(frame: CGRect) {
            self.blurView = UIVisualEffectView(effect: nil)
            self.iconView = UIImageView()
            self.iconView.image = generateSecurityAlertIcon()

            super.init(frame: frame)

            self.addSubview(self.blurView)
            self.addSubview(self.iconView)
            self.accessibilityViewIsModal = true
        }

        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: ChatSecurityAlertOverlayComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component

            let theme = component.theme
            let strings = component.strings

            let isDark = theme.overallDarkAppearance
            if self.isDark != isDark {
                self.isDark = isDark
                self.blurView.effect = UIBlurEffect(style: isDark ? .dark : .light)
            }
            transition.setFrame(view: self.blurView, frame: CGRect(origin: .zero, size: availableSize))

            let sideInset: CGFloat = 32.0 + max(component.insets.left, component.insets.right)
            let textWidth = availableSize.width - sideInset * 2.0
            let textColor = theme.list.itemPrimaryTextColor

            let buttonSideInset: CGFloat = 30.0 + max(component.insets.left, component.insets.right)
            let buttonHeight: CGFloat = 52.0
            let buttonSize = self.button.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8)
                    ),
                    content: AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: strings.Chat_SecurityAlert_GoBack, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor))
                    ))),
                    isEnabled: true,
                    displaysProgress: false,
                    action: { [weak self] in
                        self?.component?.goBack()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - buttonSideInset * 2.0, height: buttonHeight)
            )
            // As far from the bottom edge as from the side ones.
            let buttonBottomInset = buttonSideInset
            let buttonFrame = CGRect(origin: CGPoint(x: buttonSideInset, y: availableSize.height - buttonBottomInset - buttonSize.height), size: buttonSize)
            if let buttonView = self.button.view {
                if buttonView.superview == nil {
                    self.addSubview(buttonView)
                }
                transition.setFrame(view: buttonView, frame: buttonFrame)
            }

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: strings.Chat_SecurityAlert_Title, font: Font.bold(28.0), textColor: textColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 1000.0)
            )

            let paragraphTexts: [(String, UIFont, Bool)] = [
                (strings.Chat_SecurityAlert_Hidden, Font.regular(16.0), true),
                (strings.Chat_SecurityAlert_Contains, Font.regular(16.0), false),
                (strings.Chat_SecurityAlert_Warning, Font.regular(16.0), false),
                (strings.Chat_SecurityAlert_NeverShare, Font.semibold(16.0), false)
            ]
            var paragraphSizes: [CGSize] = []
            for (i, (text, font, balanced)) in paragraphTexts.enumerated() {
                let attributedText = NSAttributedString(string: text, font: font, textColor: textColor)
                let paragraphComponent: AnyComponent<Empty>
                if balanced {
                    paragraphComponent = AnyComponent(BalancedTextComponent(
                        text: .plain(attributedText),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.1
                    ))
                } else {
                    paragraphComponent = AnyComponent(MultilineTextComponent(
                        text: .plain(attributedText),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.1
                    ))
                }
                paragraphSizes.append(self.paragraphs[i].update(
                    transition: .immediate,
                    component: paragraphComponent,
                    environment: {},
                    containerSize: CGSize(width: textWidth, height: 1000.0)
                ))
            }

            let iconSize = self.iconView.image?.size ?? CGSize(width: 80.0, height: 96.0)
            let iconSpacing: CGFloat = 22.0
            let titleSpacing: CGFloat = 20.0
            let paragraphSpacing: CGFloat = 18.0

            var contentHeight = iconSize.height + iconSpacing + titleSize.height + titleSpacing
            for (i, size) in paragraphSizes.enumerated() {
                if i != 0 {
                    contentHeight += paragraphSpacing
                }
                contentHeight += size.height
            }

            // Centered in the space above the button, never under the status bar.
            let topLimit = component.insets.top + 16.0
            let bottomLimit = buttonFrame.minY - 16.0
            var contentY = floor(topLimit + (bottomLimit - topLimit - contentHeight) * 0.5)
            contentY = max(topLimit, contentY)

            transition.setFrame(view: self.iconView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - iconSize.width) * 0.5), y: contentY), size: iconSize))
            contentY += iconSize.height + iconSpacing

            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - titleSize.width) * 0.5), y: contentY), size: titleSize))
            }
            contentY += titleSize.height + titleSpacing

            for (i, size) in paragraphSizes.enumerated() {
                if i != 0 {
                    contentY += paragraphSpacing
                }
                if let paragraphView = self.paragraphs[i].view {
                    if paragraphView.superview == nil {
                        self.addSubview(paragraphView)
                    }
                    transition.setFrame(view: paragraphView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - size.width) * 0.5), y: contentY), size: size))
                }
                contentY += size.height
            }

            return availableSize
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

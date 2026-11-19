import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import EmojiStatusComponent
import AppBundle

/// A provider's icon, as the settings icons (`renderSettingsIcon`): a rounded square in the provider's color with its
/// custom emoji (`icon_emoji_id`) in white on it, or the title's first letter without one.
public final class AgentProviderIconComponent: Component {
    let context: AccountContext
    let theme: PresentationTheme
    let provider: EngineAgentProvider
    let size: CGFloat

    public init(context: AccountContext, theme: PresentationTheme, provider: EngineAgentProvider, size: CGFloat = 30.0) {
        self.context = context
        self.theme = theme
        self.provider = provider
        self.size = size
    }

    public static func ==(lhs: AgentProviderIconComponent, rhs: AgentProviderIconComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.provider != rhs.provider {
            return false
        }
        if lhs.size != rhs.size {
            return false
        }
        return true
    }

    /// The providers' brand colors; any other provider is gray.
    static func backgroundColor(providerId: String) -> UIColor {
        switch providerId.lowercased() {
        case "anthropic", "claude":
            return UIColor(rgb: 0xd97757)
        case "openai", "chatgpt":
            return UIColor(rgb: 0x1c1c1e)
        case "openrouter":
            return UIColor(rgb: 0x6467f2)
        case "google", "gemini":
            return UIColor(rgb: 0x4285f4)
        case "xai", "grok":
            return UIColor(rgb: 0x2c2c2e)
        case "deepseek":
            return UIColor(rgb: 0x4d6bfe)
        case "mistral":
            return UIColor(rgb: 0xfa520f)
        default:
            return UIColor(rgb: 0x8e8e93)
        }
    }

    public final class View: UIView {
        private var emoji: ComponentView<Empty>?
        private let backgroundView: UIImageView
        private let letterView: ImmediateTextView
        private var backgroundKey: (color: UInt32, size: CGFloat)?

        override init(frame: CGRect) {
            self.backgroundView = UIImageView()
            self.letterView = ImmediateTextView()

            super.init(frame: frame)

            self.addSubview(self.backgroundView)
            self.addSubview(self.letterView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: AgentProviderIconComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let size = CGSize(width: component.size, height: component.size)

            let backgroundColor = AgentProviderIconComponent.backgroundColor(providerId: component.provider.id)
            let colorKey = backgroundColor.argb
            if self.backgroundKey?.color != colorKey || self.backgroundKey?.size != component.size {
                self.backgroundKey = (colorKey, component.size)
                self.backgroundView.image = generateAgentProviderIconBackground(color: backgroundColor, size: size)
            }
            self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)

            if let iconEmojiId = component.provider.iconEmojiId {
                self.letterView.isHidden = true

                // The logo takes about two thirds of the square, as a settings icon's glyph.
                let emojiSize = CGSize(width: floor(component.size * 0.68), height: floor(component.size * 0.68))
                let emoji: ComponentView<Empty>
                if let current = self.emoji {
                    emoji = current
                } else {
                    emoji = ComponentView()
                    self.emoji = emoji
                }
                let emojiResultSize = emoji.update(
                    transition: .immediate,
                    component: AnyComponent(EmojiStatusComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        content: .animation(content: .customEmoji(fileId: iconEmojiId), size: emojiSize, placeholderColor: UIColor(white: 1.0, alpha: 0.3), themeColor: .white, loopMode: .count(0)),
                        isVisibleForAnimations: false,
                        action: nil
                    )),
                    environment: {},
                    containerSize: emojiSize
                )
                if let emojiView = emoji.view {
                    if emojiView.superview == nil {
                        self.addSubview(emojiView)
                    }
                    emojiView.frame = CGRect(origin: CGPoint(x: floor((size.width - emojiResultSize.width) * 0.5), y: floor((size.height - emojiResultSize.height) * 0.5)), size: emojiResultSize)
                }
            } else {
                if let emoji = self.emoji {
                    self.emoji = nil
                    emoji.view?.removeFromSuperview()
                }
                self.letterView.isHidden = false
                let letter = component.provider.title.first.flatMap { String($0).uppercased() } ?? ""
                self.letterView.attributedText = NSAttributedString(string: letter, font: Font.semibold(floor(component.size * 0.5)), textColor: .white)
                let letterSize = self.letterView.updateLayout(size)
                self.letterView.frame = CGRect(origin: CGPoint(x: floor((size.width - letterSize.width) * 0.5), y: floor((size.height - letterSize.height) * 0.5)), size: letterSize)
            }

            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

private let agentProviderIconGradientImage = UIImage(bundleImageName: "Item List/Icons/Gradient")
private let agentProviderIconBackdropImage = UIImage(bundleImageName: "Item List/Icons/Backdrop")

/// The settings icons' square (`renderSettingsIcon`) without a glyph: the color, lit by their gradient and backdrop,
/// with corners of 8 pt at 30 pt.
private func generateAgentProviderIconBackground(color: UIColor, size: CGSize) -> UIImage? {
    return generateImage(size, contextGenerator: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)

        context.addPath(UIBezierPath(roundedRect: bounds, cornerRadius: size.width * 8.0 / 30.0).cgPath)
        context.clip()

        context.setFillColor(color.cgColor)
        context.fill(bounds)

        if let cgImage = agentProviderIconGradientImage?.cgImage {
            context.setBlendMode(.plusLighter)
            context.draw(cgImage, in: bounds)
        }
        if let cgImage = agentProviderIconBackdropImage?.cgImage {
            context.setBlendMode(.overlay)
            context.draw(cgImage, in: bounds)
        }
        context.setBlendMode(.normal)
    })
}

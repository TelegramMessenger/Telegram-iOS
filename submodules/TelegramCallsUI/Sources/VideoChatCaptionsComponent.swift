import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import GlassBackgroundComponent
import TelegramPresentationData

private let glassColor = UIColor(rgb: 0x25272e, alpha: 0.72)

/// The caption area of the group call screen: streamed caption text or one status line, on the glass background the
/// in-call message rows use. At most `maxVisibleLines` lines show; the newest text stays at the bottom and older lines
/// leave through the top under a short fade. Never given `.hidden`: the screen removes it instead.
final class VideoChatCaptionsComponent: Component {
    static let font = Font.regular(16.0)
    static let maxVisibleLines: Int = 3
    static let fadeHeight: CGFloat = 12.0
    static let insets = UIEdgeInsets(top: 8.0, left: 14.0, bottom: 8.0, right: 14.0)
    static let minHeight: CGFloat = 36.0
    static let settledAlpha: CGFloat = 1.0
    static let volatileAlpha: CGFloat = 0.6
    static let statusAlpha: CGFloat = 0.8

    /// The height of `maxVisibleLines` lines as the text lays them out.
    static let maxVisibleHeight: CGFloat = {
        let lines = Array(repeating: "A", count: VideoChatCaptionsComponent.maxVisibleLines).joined(separator: "\n")
        let (layout, _) = TextNode.asyncLayout(nil)(TextNodeLayoutArguments(
            attributedString: NSAttributedString(string: lines, attributes: [.font: VideoChatCaptionsComponent.font]),
            maximumNumberOfLines: 0,
            truncationType: .end,
            constrainedSize: CGSize(width: 1000.0, height: 1000.0),
            lineSpacing: 0.0
        ))
        return ceil(layout.size.height)
    }()

    let state: CaptionsDisplayState
    let theme: PresentationTheme
    /// The status line's language; nil (tests: `PresentationStrings` needs the app bundle) gives the English text.
    let strings: PresentationStrings?

    init(state: CaptionsDisplayState, theme: PresentationTheme, strings: PresentationStrings?) {
        self.state = state
        self.theme = theme
        self.strings = strings
    }

    static func ==(lhs: VideoChatCaptionsComponent, rhs: VideoChatCaptionsComponent) -> Bool {
        if lhs.state != rhs.state {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        return true
    }

    static func statusText(_ status: CaptionStatus, strings: PresentationStrings?) -> String {
        switch status {
        case let .downloading(percent):
            if let percent {
                let value = "\(percent)%"
                return strings?.VoiceChat_LiveCaptionsDownloadingPercent(value).string ?? "Downloading speech model… \(value)"
            }
            return strings?.VoiceChat_LiveCaptionsDownloading ?? "Downloading speech model…"
        case .unavailable:
            return strings?.VoiceChat_LiveCaptionsUnavailable ?? "Live captions are unavailable"
        }
    }

    /// Paragraphs one per line, settled text at full strength and the volatile tail dimmed; a status line dimmed.
    static func attributedText(_ state: CaptionsDisplayState, strings: PresentationStrings? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString()
        switch state {
        case .hidden:
            break
        case let .status(status):
            result.append(NSAttributedString(string: VideoChatCaptionsComponent.statusText(status, strings: strings), attributes: [
                .font: VideoChatCaptionsComponent.font,
                .foregroundColor: UIColor(white: 1.0, alpha: VideoChatCaptionsComponent.statusAlpha)
            ]))
        case let .bubbles(bubbles):
            let paragraphs = bubbles.map { (settled: $0.settled, volatile: $0.volatile) }
            let settledAttributes: [NSAttributedString.Key: Any] = [.font: VideoChatCaptionsComponent.font, .foregroundColor: UIColor(white: 1.0, alpha: VideoChatCaptionsComponent.settledAlpha)]
            let volatileAttributes: [NSAttributedString.Key: Any] = [.font: VideoChatCaptionsComponent.font, .foregroundColor: UIColor(white: 1.0, alpha: VideoChatCaptionsComponent.volatileAlpha)]
            for paragraph in paragraphs {
                if paragraph.settled.isEmpty && paragraph.volatile.isEmpty {
                    continue
                }
                if result.length != 0 {
                    result.append(NSAttributedString(string: "\n", attributes: settledAttributes))
                }
                result.append(NSAttributedString(string: paragraph.settled, attributes: settledAttributes))
                if !paragraph.volatile.isEmpty {
                    let separator = paragraph.settled.isEmpty ? "" : " "
                    result.append(NSAttributedString(string: separator + paragraph.volatile, attributes: volatileAttributes))
                }
            }
        }
        return result
    }

    /// The caption's alignment, for every line: right when the newest paragraph with a letter in it (the one being
    /// spoken) starts with a right-to-left letter, as a label aligns a paragraph. Not `.natural`: the text view judges
    /// each line by its first visual run, so a Persian line ending in a number or a Latin word would be drawn at the
    /// left edge, and a streamed caption would jump between the edges as its words arrive.
    static func horizontalAlignment(for text: String) -> NSTextAlignment {
        for paragraph in text.split(separator: "\n").reversed() {
            for scalar in paragraph.unicodeScalars {
                if VideoChatCaptionsComponent.isRightToLeft(scalar) {
                    return .right
                }
                if scalar.properties.isAlphabetic {
                    return .left
                }
            }
        }
        return .left
    }

    /// Hebrew, Arabic (Persian's script) and the other right-to-left scripts' blocks.
    private static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590 ... 0x08FF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFF, 0x10800 ... 0x10FFF, 0x1E800 ... 0x1EFFF:
            return true
        default:
            return false
        }
    }

    struct Layout: Equatable {
        var size: CGSize
        /// The text area, in the component.
        var clipFrame: CGRect
        /// The whole text, in the text area and as wide: the newest line at its bottom, older ones above it, past the
        /// top.
        var textFrame: CGRect
        /// More than `maxVisibleLines` lines: the top fades.
        var isClipped: Bool
    }

    static func textWidth(availableWidth: CGFloat) -> CGFloat {
        return max(1.0, availableWidth - VideoChatCaptionsComponent.insets.left - VideoChatCaptionsComponent.insets.right)
    }

    /// The block for text measured at `textWidth(availableWidth:)` as `textSize`.
    static func layout(availableWidth: CGFloat, textSize: CGSize) -> Layout {
        let insets = VideoChatCaptionsComponent.insets
        let textWidth = VideoChatCaptionsComponent.textWidth(availableWidth: availableWidth)
        let fullHeight = ceil(textSize.height)
        let maxHeight = VideoChatCaptionsComponent.maxVisibleHeight
        let visibleHeight = min(fullHeight, maxHeight)
        let size = CGSize(width: availableWidth, height: max(VideoChatCaptionsComponent.minHeight, visibleHeight + insets.top + insets.bottom))
        let clipFrame = CGRect(x: insets.left, y: floor((size.height - visibleHeight) * 0.5), width: textWidth, height: visibleHeight)
        // As wide as the text area, not the widest line: the text view right-aligns a right-to-left caption's lines
        // (`horizontalAlignment(for:)`) to its own right edge.
        let textFrame = CGRect(x: 0.0, y: visibleHeight - fullHeight, width: textWidth, height: fullHeight)
        return Layout(size: size, clipFrame: clipFrame, textFrame: textFrame, isClipped: fullHeight > maxHeight + 0.5)
    }

    final class View: UIView {
        private let background: GlassBackgroundView
        private let clipView: UIView
        private let text = ComponentView<Empty>()
        private let fadeMask: CAGradientLayer

        override init(frame: CGRect) {
            self.background = GlassBackgroundView()
            self.clipView = UIView()
            self.clipView.clipsToBounds = true
            self.fadeMask = CAGradientLayer()
            self.fadeMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
            self.fadeMask.startPoint = CGPoint(x: 0.5, y: 0.0)
            self.fadeMask.endPoint = CGPoint(x: 0.5, y: 1.0)

            super.init(frame: frame)

            self.isUserInteractionEnabled = false
            self.addSubview(self.background)
            self.addSubview(self.clipView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: VideoChatCaptionsComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let attributedText = VideoChatCaptionsComponent.attributedText(component.state, strings: component.strings)
            let textSize = self.text.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(attributedText),
                    horizontalAlignment: VideoChatCaptionsComponent.horizontalAlignment(for: attributedText.string),
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: VideoChatCaptionsComponent.textWidth(availableWidth: availableSize.width), height: 100000.0)
            )
            let layout = VideoChatCaptionsComponent.layout(availableWidth: availableSize.width, textSize: textSize)
            let size = layout.size

            transition.setFrame(view: self.clipView, frame: layout.clipFrame)
            if let textView = self.text.view {
                if textView.superview == nil {
                    self.clipView.addSubview(textView)
                }
                // The newest text stays at the bottom; older lines leave through the top.
                textView.frame = layout.textFrame
            }

            if layout.isClipped {
                self.fadeMask.frame = CGRect(origin: CGPoint(), size: layout.clipFrame.size)
                self.fadeMask.locations = [0.0, NSNumber(value: Double(min(1.0, VideoChatCaptionsComponent.fadeHeight / max(1.0, layout.clipFrame.height))))]
                self.clipView.layer.mask = self.fadeMask
            } else {
                self.clipView.layer.mask = nil
            }

            self.background.update(size: size, cornerRadius: 18.0, isDark: true, tintColor: .init(kind: .custom(style: .default, color: glassColor)), transition: transition)
            transition.setFrame(view: self.background, frame: CGRect(origin: CGPoint(), size: size))

            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

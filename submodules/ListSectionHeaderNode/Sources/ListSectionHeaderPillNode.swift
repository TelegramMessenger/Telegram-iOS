import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ComponentFlow
import GlassBackgroundComponent

/// A sticky section header drawn as the chat's date: the title centred on a compact glass pill, the list scrolling
/// visibly around and behind it (the shared media month header, #318). The metrics and material are the chat date
/// header's parked island (`ChatMessageDateContentNode` in ChatMessageDateHeader.swift).
public final class ListSectionHeaderPillNode: ASDisplayNode {
    // ChatMessageDateContentNode.update: `chatDateSize`, `chatDateInset`, and the glass island 6 x 3 pt outside them.
    private static let backgroundHeight: CGFloat = 22.0
    private static let backgroundInset: CGFloat = 6.0
    private static let glassOutset = CGSize(width: 6.0, height: 3.0)
    private static let sideMargin: CGFloat = 8.0

    /// The chat date header's title font.
    public static func titleFont(baseFontSize: CGFloat) -> UIFont {
        return Font.medium(min(18.0, floor(baseFontSize * 13.0 / 17.0)))
    }

    /// The glass pill for a title of `labelSize`, centred in `size` between the insets.
    public static func pillFrame(labelSize: CGSize, size: CGSize, leftInset: CGFloat, rightInset: CGFloat) -> CGRect {
        let backgroundSize = CGSize(width: labelSize.width + backgroundInset * 2.0, height: backgroundHeight)
        let backgroundFrame = CGRect(origin: CGPoint(x: leftInset + floorToScreenPixels((size.width - leftInset - rightInset - backgroundSize.width) / 2.0), y: (size.height - backgroundHeight) / 2.0), size: backgroundSize)
        return backgroundFrame.insetBy(dx: -glassOutset.width, dy: -glassOutset.height)
    }

    private let label: ImmediateTextNode
    private let glassView: GlassBackgroundView
    private var theme: PresentationTheme
    private var titleFont: UIFont

    private var validLayout: (size: CGSize, leftInset: CGFloat, rightInset: CGFloat)?

    public var title: String? {
        didSet {
            self.updateLabel()
            self.label.accessibilityLabel = self.title
            if let (size, leftInset, rightInset) = self.validLayout {
                self.updateLayout(size: size, leftInset: leftInset, rightInset: rightInset)
            }
        }
    }

    public init(theme: PresentationTheme, baseFontSize: CGFloat) {
        self.theme = theme
        self.titleFont = ListSectionHeaderPillNode.titleFont(baseFontSize: baseFontSize)

        self.label = ImmediateTextNode()
        self.label.isUserInteractionEnabled = false
        self.label.isAccessibilityElement = true
        self.label.accessibilityTraits = .header
        self.label.displaysAsynchronously = false
        self.label.maximumNumberOfLines = 1

        self.glassView = GlassBackgroundView(frame: CGRect())
        self.glassView.isUserInteractionEnabled = false

        super.init()

        self.view.addSubview(self.glassView)
        self.addSubnode(self.label)
    }

    public func updateTheme(theme: PresentationTheme) {
        if self.theme !== theme {
            self.theme = theme
            self.updateLabel()
            if let (size, leftInset, rightInset) = self.validLayout {
                self.updateLayout(size: size, leftInset: leftInset, rightInset: rightInset)
            }
        }
    }

    /// The chat's text size changed: the title follows it, as the chat's date does.
    public func updateBaseFontSize(_ baseFontSize: CGFloat) {
        let titleFont = ListSectionHeaderPillNode.titleFont(baseFontSize: baseFontSize)
        if titleFont.pointSize != self.titleFont.pointSize {
            self.titleFont = titleFont
            self.updateLabel()
            if let (size, leftInset, rightInset) = self.validLayout {
                self.updateLayout(size: size, leftInset: leftInset, rightInset: rightInset)
            }
        }
    }

    private func updateLabel() {
        // The parked chat date's colour: the primary text colour on glass.
        self.label.attributedText = NSAttributedString(string: self.title ?? "", font: self.titleFont, textColor: self.theme.list.itemPrimaryTextColor)
    }

    public func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat) {
        self.validLayout = (size, leftInset, rightInset)

        let chromeWidth = (ListSectionHeaderPillNode.backgroundInset + ListSectionHeaderPillNode.glassOutset.width) * 2.0
        let labelMaxWidth = max(0.0, size.width - leftInset - rightInset - ListSectionHeaderPillNode.sideMargin * 2.0 - chromeWidth)
        let labelSize = self.label.updateLayout(CGSize(width: labelMaxWidth, height: size.height))

        let pillFrame = ListSectionHeaderPillNode.pillFrame(labelSize: labelSize, size: size, leftInset: leftInset, rightInset: rightInset)
        self.glassView.frame = pillFrame
        self.glassView.update(size: pillFrame.size, cornerRadius: pillFrame.height * 0.5, isDark: self.theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: .immediate)

        self.label.frame = CGRect(origin: CGPoint(x: pillFrame.minX + floorToScreenPixels((pillFrame.width - labelSize.width) / 2.0), y: pillFrame.minY + floorToScreenPixels((pillFrame.height - labelSize.height) / 2.0)), size: labelSize)
    }
}

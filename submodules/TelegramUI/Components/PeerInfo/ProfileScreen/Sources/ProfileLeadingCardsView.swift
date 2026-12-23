import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramCore
import AccountContext
import AvatarNode
import AppBundle

/// A card before the info card (report I §7), in the info card's style: the unofficial-client warning, or the calls
/// list a profile opened from Recent Calls shows. Neither has actions.
final class ProfileLeadingCardView: UIView {
    struct CallLine: Equatable {
        var time: String
        var kind: String
    }

    enum Content: Equatable {
        /// Today's `InfoListItem` `.compact`: a 15 pt destructive circle with "!" and the text.
        case unofficialWarning(text: String)
        /// Today's `ItemListCallListItem`: the earliest call's date, then one line per call, its kind at +75 pt.
        case calls(title: String, lines: [CallLine])
        /// Today's `PeerInfoScreenCommunityItem`: the community's 30 pt avatar, its title in the list font and its chat
        /// count, a disclosure arrow; 58 pt. A tap opens the community.
        case community(title: String, subtitle: String?, peer: EnginePeer, fontSize: CGFloat)
    }

    struct Colors: Equatable {
        var text: UIColor
        var destructive: UIColor
        var label: UIColor
        var highlight: UIColor
    }

    private static let inset: CGFloat = 16.0
    private static let warningIconSize: CGFloat = 15.0
    private static let callKindOffset: CGFloat = 75.0

    /// The card's colour down its height, animating on the look switch (`ProfileCardFill`).
    private let fill = ProfileCardFill()
    private let iconView = UIImageView()
    private let textLabel = ProfileTintText()
    private var lineViews: [(time: ProfileTintText, kind: ProfileTintText)] = []
    private var content: Content?
    private var iconColor: UIColor?
    /// The community's avatar and its shadow, the arrow, the press highlight.
    private var avatarNode: AvatarNode?
    private let avatarShadowView = ProfileTintImageView()
    private let subtitleLabel = ProfileTintText()
    private let arrowView = ProfileTintImageView()
    /// The community's shadow, white, to tint.
    private static let shadowImage: UIImage? = UIImage(bundleImageName: "Components/CommunityShadow").flatMap { generateTintedImage(image: $0, color: .white) }
    private let highlightView = UIView()
    /// For the community's avatar.
    var context: AccountContext?
    var theme: PresentationTheme?
    /// A tappable card (the community) was tapped.
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.addSublayer(self.fill.layer)
        self.fill.layer.cornerCurve = .continuous
        self.fill.layer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.fill.layer.masksToBounds = true
        self.highlightView.alpha = 0.0
        self.highlightView.isUserInteractionEnabled = false
        self.highlightView.layer.cornerCurve = .continuous
        self.highlightView.layer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.addSubview(self.highlightView)
        self.addSubview(self.iconView)
        self.addSubview(self.textLabel)
        self.subtitleLabel.isHidden = true
        self.addSubview(self.subtitleLabel)
        self.avatarShadowView.isHidden = true
        self.addSubview(self.avatarShadowView)
        self.arrowView.isHidden = true
        self.addSubview(self.arrowView)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .staticText
        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
    }

    private var isTappable: Bool {
        if case .community = self.content {
            return true
        }
        return false
    }

    @objc private func tapped() {
        if self.isTappable {
            self.onTap?()
        }
    }

    private func setHighlighted(_ isHighlighted: Bool) {
        guard self.isTappable else {
            return
        }
        if isHighlighted {
            self.highlightView.layer.removeAllAnimations()
            self.highlightView.alpha = 1.0
        } else if self.highlightView.alpha != 0.0 {
            self.highlightView.alpha = 0.0
            self.highlightView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        self.setHighlighted(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        self.setHighlighted(false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        self.setHighlighted(false)
    }

    /// Hides what only the community draws.
    private func resetCommunity() {
        self.avatarNode?.view.isHidden = true
        self.avatarShadowView.isHidden = true
        self.subtitleLabel.isHidden = true
        self.arrowView.isHidden = true
        self.accessibilityValue = nil
        self.accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func warningIcon(color: UIColor) -> UIImage? {
        let size = CGSize(width: ProfileLeadingCardView.warningIconSize, height: ProfileLeadingCardView.warningIconSize)
        return generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))
            UIGraphicsPushContext(context)
            let text = NSAttributedString(string: "!", attributes: [.font: Font.bold(11.0), .foregroundColor: UIColor.white])
            let textSize = text.size()
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2.0, y: (size.height - textSize.height) / 2.0))
            UIGraphicsPopContext()
        })
    }

    /// Lays the card out for `width` and returns its height. Its colours animate through `transition` (the look switch).
    func measure(content: Content, width: CGFloat, colors: Colors, transition: ComponentTransition) -> CGFloat {
        self.content = content
        let inset = ProfileLeadingCardView.inset
        (self.highlightView.backgroundColor == nil ? .immediate : transition).setBackgroundColor(view: self.highlightView, color: colors.highlight)
        if case .community = content {
        } else {
            self.resetCommunity()
        }
        switch content {
        case let .community(title, subtitle, peer, fontSize):
            return self.measureCommunity(title: title, subtitle: subtitle, peer: peer, fontSize: fontSize, width: width, colors: colors, transition: transition)
        case let .unofficialWarning(text):
            self.iconView.isHidden = false
            if self.iconColor != colors.destructive {
                self.iconColor = colors.destructive
                self.iconView.image = ProfileLeadingCardView.warningIcon(color: colors.destructive)
            }
            let warningText = NSAttributedString(string: text, attributes: [.font: Font.regular(15.0), .foregroundColor: colors.text])
            let textX = inset + ProfileLeadingCardView.warningIconSize + 10.0
            let textWidth = max(1.0, width - textX - inset)
            self.textLabel.update(text: warningText, color: colors.text, transition: transition, maxWidth: textWidth, maximumNumberOfLines: 0)
            let textSize = self.textLabel.drawnLabelSize
            self.iconView.frame = CGRect(x: inset, y: 15.0, width: ProfileLeadingCardView.warningIconSize, height: ProfileLeadingCardView.warningIconSize)
            self.textLabel.frame = CGRect(x: textX, y: 13.0, width: ceil(textSize.width), height: ceil(textSize.height))
            for line in self.lineViews {
                line.time.removeFromSuperview()
                line.kind.removeFromSuperview()
            }
            self.lineViews = []
            self.accessibilityLabel = text
            return max(ProfileLeadingCardView.warningIconSize + 30.0, ceil(textSize.height) + 26.0)
        case let .calls(title, lines):
            self.iconView.isHidden = true
            let titleText = NSAttributedString(string: title, attributes: [.font: Font.regular(15.0), .foregroundColor: colors.text])
            let titleWidth = max(1.0, width - inset * 2.0)
            self.textLabel.update(text: titleText, color: colors.text, transition: transition, maxWidth: titleWidth, maximumNumberOfLines: 0)
            let titleSize = self.textLabel.drawnLabelSize
            self.textLabel.frame = CGRect(x: inset, y: 12.0, width: ceil(titleSize.width), height: ceil(titleSize.height))
            while self.lineViews.count > lines.count {
                let line = self.lineViews.removeLast()
                line.time.removeFromSuperview()
                line.kind.removeFromSuperview()
            }
            while self.lineViews.count < lines.count {
                let line = (time: ProfileTintText(), kind: ProfileTintText())
                self.addSubview(line.time)
                self.addSubview(line.kind)
                self.lineViews.append(line)
            }
            var y = self.textLabel.frame.maxY + 10.0
            var accessibilityText = title + ". "
            for (index, line) in lines.enumerated() {
                let views = self.lineViews[index]
                let timeText = NSAttributedString(string: line.time, attributes: [.font: Font.regular(14.0), .foregroundColor: colors.text])
                let kindText = NSAttributedString(string: line.kind, attributes: [.font: Font.medium(14.0), .foregroundColor: colors.text])
                let kindWidth = max(1.0, width - inset * 2.0 - ProfileLeadingCardView.callKindOffset)
                views.time.update(text: timeText, color: colors.text, transition: transition, maxWidth: ProfileLeadingCardView.callKindOffset)
                views.kind.update(text: kindText, color: colors.text, transition: transition, maxWidth: kindWidth)
                let timeSize = ProfileTintText.labelSize(timeText, width: ProfileLeadingCardView.callKindOffset)
                let kindSize = ProfileTintText.labelSize(kindText, width: kindWidth)
                views.time.frame = CGRect(x: inset, y: y, width: ceil(timeSize.width), height: ceil(timeSize.height))
                views.kind.frame = CGRect(x: inset + ProfileLeadingCardView.callKindOffset, y: y, width: ceil(kindSize.width), height: ceil(kindSize.height))
                y += ceil(max(timeSize.height, kindSize.height))
                if index != lines.count - 1 {
                    y += 12.0
                }
                accessibilityText += "\(line.time) - \(line.kind).\n"
            }
            self.accessibilityLabel = accessibilityText
            return y + 14.0
        }
    }

    private func measureCommunity(title: String, subtitle: String?, peer: EnginePeer, fontSize: CGFloat, width: CGFloat, colors: Colors, transition: ComponentTransition) -> CGFloat {
        let height: CGFloat = 58.0
        let inset = ProfileLeadingCardView.inset
        let avatarSize: CGFloat = 30.0
        self.iconView.isHidden = true
        for line in self.lineViews {
            line.time.removeFromSuperview()
            line.kind.removeFromSuperview()
        }
        self.lineViews = []

        let avatarNode = self.avatarNode ?? {
            let node = AvatarNode(font: avatarPlaceholderFont(size: 18.0))
            node.view.isUserInteractionEnabled = false
            self.addSubview(node.view)
            self.avatarNode = node
            return node
        }()
        avatarNode.view.isHidden = false
        if let context = self.context, let theme = self.theme {
            avatarNode.setPeer(context: context, theme: theme, peer: peer, clipStyle: .roundedRect, displayDimensions: CGSize(width: avatarSize, height: avatarSize))
        }
        let avatarFrame = CGRect(x: inset, y: floor((height - avatarSize) / 2.0), width: avatarSize, height: avatarSize)
        avatarNode.frame = avatarFrame
        if let shadowImage = ProfileLeadingCardView.shadowImage {
            self.avatarShadowView.isHidden = false
            self.avatarShadowView.update(image: shadowImage, color: colors.label, overlay: nil, transition: transition)
            let aspectRatio = shadowImage.size.width / max(1.0, shadowImage.size.height)
            let shadowSize = CGSize(width: floor(avatarSize * aspectRatio * 0.98), height: avatarSize)
            self.avatarShadowView.frame = CGRect(x: avatarFrame.midX - shadowSize.width / 2.0 - 5.0 + UIScreenPixel, y: avatarFrame.midY - shadowSize.height / 2.0, width: shadowSize.width, height: shadowSize.height)
            self.insertSubview(self.avatarShadowView, belowSubview: avatarNode.view)
        }

        let arrowImage = self.theme.flatMap { PresentationResourcesItemList.disclosureArrowImage($0) }.flatMap { generateTintedImage(image: $0, color: .white) }
        if let arrowImage {
            self.arrowView.update(image: arrowImage, color: colors.label, overlay: nil, transition: transition)
        }
        self.arrowView.isHidden = arrowImage == nil
        let arrowSize = arrowImage?.size ?? CGSize()
        self.arrowView.frame = CGRect(x: width - inset - arrowSize.width, y: floor((height - arrowSize.height) / 2.0), width: arrowSize.width, height: arrowSize.height)

        let textX = inset + avatarSize + 12.0
        let textWidth = max(1.0, width - textX - inset - arrowSize.width - 12.0)
        let titleText = NSAttributedString(string: title, attributes: [.font: Font.regular(fontSize), .foregroundColor: colors.text])
        self.textLabel.update(text: titleText, color: colors.text, transition: transition, maxWidth: textWidth)
        let titleSize = ProfileTintText.labelSize(titleText, width: textWidth)
        self.subtitleLabel.isHidden = subtitle == nil
        let subtitleText = NSAttributedString(string: subtitle ?? "", attributes: [.font: Font.regular(13.0), .foregroundColor: colors.label])
        self.subtitleLabel.update(text: subtitleText, color: colors.label, transition: transition, maxWidth: textWidth)
        let subtitleSize = subtitle == nil ? CGSize() : ProfileTintText.labelSize(subtitleText, width: textWidth)
        let textHeight = subtitle == nil ? ceil(titleSize.height) : ceil(titleSize.height) + ceil(subtitleSize.height) + 2.0
        let textTop = floor((height - textHeight) / 2.0)
        self.textLabel.frame = CGRect(x: textX, y: textTop, width: min(textWidth, ceil(titleSize.width)), height: ceil(titleSize.height))
        self.subtitleLabel.frame = CGRect(x: textX, y: textTop + ceil(titleSize.height) + 1.0, width: min(textWidth, ceil(subtitleSize.width)), height: ceil(subtitleSize.height))

        self.accessibilityLabel = title
        self.accessibilityValue = subtitle
        self.accessibilityTraits = .button
        return height
    }

    /// `background(y)` is the card's colour at `y` in this card's coordinates; a change animates through `transition`.
    func update(size: CGSize, background: (CGFloat) -> UIColor, transition: ComponentTransition) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.fill.layer.frame = CGRect(origin: CGPoint(), size: size)
        self.highlightView.frame = CGRect(origin: CGPoint(), size: size)
        CATransaction.commit()
        self.updateBackground(background, transition: transition)
    }

    /// Re-samples the card's colour only (slice 2a: the card moves over the screen-fixed gradient as the page scrolls); a
    /// scroll's re-sample (immediate) re-aims a running switch (`ProfileCardFill`).
    func updateBackground(_ background: (CGFloat) -> UIColor, transition: ComponentTransition = .immediate, writer: ProfileMotionWriter? = nil) {
        let height = self.fill.layer.bounds.height
        let sampleCount = 4
        var colors: [UIColor] = []
        var locations: [NSNumber] = []
        for i in 0 ..< sampleCount {
            let fraction = CGFloat(i) / CGFloat(sampleCount - 1)
            colors.append(background(fraction * height))
            locations.append(NSNumber(value: Double(fraction)))
        }
        self.fill.update(colors: colors, locations: locations, transition: transition, writer: writer)
    }
}

import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import AgentConnectScreen
import MultilineTextWithEntitiesComponent
import BirthdayPickerScreen
import ProfileModel

/// A bot's rows drawn by views of their own (slice 4a), in today's metrics on the card: a 30 pt icon at x 16, the text
/// at x 61 (`ProfileInfoRowView.wideIconTextX`).

/// A web app permission (today's `PeerInfoScreenSwitchItem`): the icon, the title (17 pt, as today's), the switch 15 pt
/// from the right. The row takes no tap; the switch takes it (a tap flips it; it does not drag).
final class ProfileSwitchRowContent: ProfileInfoRowCustomContent {
    struct State: Equatable {
        var icon: UIImage?
        var title: String
        var isOn: Bool
        var titleColor: UIColor
        var frameColor: UIColor
        var contentColor: UIColor
        /// Today's VoiceOver: "On"/"Off" and "Double Tap To Toggle" (`VoiceOver_Common_*`).
        var accessibilityOn: String
        var accessibilityOff: String
        var accessibilityHint: String
        /// A locked switch: a tap explains the lock (`onLockedTap`) and never flips it.
        var isLocked: Bool = false
        /// Its lock (today's `TextLockIcon` in the secondary colour, over the switch's thumb).
        var lockIcon: UIImage? = nil
    }

    var state: State?
    /// The switch was flipped to the value.
    var onToggle: ((Bool) -> Void)?
    /// A locked switch was tapped.
    var onLockedTap: (() -> Void)?

    private let iconView = UIImageView()
    private let titleLabel = ProfileTintText()
    private let switchView = UISwitch()
    private let lockView = UIImageView()
    private var didLayOut = false

    override init() {
        super.init()
        self.switchView.isUserInteractionEnabled = false
        for view in [self.iconView, self.titleLabel, self.switchView, self.lockView] as [UIView] {
            self.view.addSubview(view)
        }
    }

    /// As today's switch item: its state as On or Off, a button whose activation flips it.
    override var accessibilityValue: String? {
        guard let state = self.state else {
            return nil
        }
        return state.isOn ? state.accessibilityOn : state.accessibilityOff
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        return .button
    }

    override var accessibilityHint: String? {
        return self.state?.accessibilityHint
    }

    override func accessibilityActivate() -> Bool {
        self.toggle()
        return true
    }

    override func control(at point: CGPoint) -> (() -> Void)? {
        guard self.switchView.frame.insetBy(dx: -8.0, dy: -8.0).contains(point) else {
            return nil
        }
        return { [weak self] in
            self?.toggle()
        }
    }

    private func toggle() {
        if self.state?.isLocked == true {
            self.onLockedTap?()
            return
        }
        let value = !self.switchView.isOn
        self.switchView.setOn(value, animated: true)
        self.onToggle?(value)
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        let font = Font.regular(17.0)
        let height = profileActionRowHeight(lineHeight: font.lineHeight, defaultLineHeight: font.lineHeight)

        self.switchView.tintColor = state.frameColor
        self.switchView.onTintColor = state.contentColor
        if self.switchView.isOn != state.isOn {
            self.switchView.setOn(state.isOn, animated: self.didLayOut)
        }
        self.switchView.sizeToFit()
        let switchSize = self.switchView.bounds.size
        self.switchView.frame = CGRect(x: width - switchSize.width - 15.0, y: floor((height - switchSize.height) / 2.0), width: switchSize.width, height: switchSize.height)
        // Today's lock: 16 pt into the switch, 8 pt down (`PeerInfoScreenSwitchItem.swift:213-214`).
        self.lockView.image = state.isLocked ? state.lockIcon : nil
        self.lockView.isHidden = !state.isLocked
        if state.isLocked, let lockIcon = state.lockIcon {
            self.lockView.frame = CGRect(origin: CGPoint(x: self.switchView.frame.minX + 16.0 - UIScreenPixel, y: self.switchView.frame.minY + 8.0), size: lockIcon.size)
        }

        self.iconView.image = state.icon
        if let icon = state.icon {
            self.iconView.frame = CGRect(x: ProfileInfoCardView.horizontalInset, y: floorToScreenPixels((height - icon.size.height) / 2.0), width: icon.size.width, height: icon.size.height)
        }
        let titleText = NSAttributedString(string: state.title, font: font, textColor: state.titleColor)
        let titleX = state.icon == nil ? ProfileInfoCardView.horizontalInset : ProfileInfoRowView.wideIconTextX
        let titleWidth = max(1.0, width - titleX - 56.0)
        self.titleLabel.update(text: titleText, color: state.titleColor, transition: transition, maxWidth: titleWidth)
        let titleSize = ProfileTintText.labelSize(titleText, width: titleWidth)
        self.titleLabel.frame = CGRect(x: titleX, y: floor((height - ceil(titleSize.height)) / 2.0), width: min(titleWidth, ceil(titleSize.width)), height: ceil(titleSize.height))
        self.didLayOut = true
        return height
    }
}

/// A settings row with an arrow (today's `PeerInfoScreenDisclosureItem`): the icon, the title, a value before the arrow
/// (plain, a badge as the affiliate program's commission, or an attributed amount with its custom emoji as the
/// balances'), the arrow 7 pt from the right edge. Bot Settings, the balances, the affiliate program and, in edit mode,
/// Username (slice 4b, Decision 4).
final class ProfileDisclosureRowContent: ProfileInfoRowCustomContent {
    enum Value: Equatable {
        case none
        /// Today's `.text`: the list font, the secondary colour.
        case text(String)
        /// Today's `.labelBadge`: medium 12 on the check colour, radius 5.
        case badge(String)
        /// Today's `.attributedText`, drawn with its custom emoji (a balance's TON or Stars mark).
        case attributed(NSAttributedString)
        /// Today's `.image`: an image at the value's place (Appearance's colours, slice 5c).
        case image(UIImage)
        /// Today's `.badge`: a round badge in a colour, regular 15 (Member Requests' count, slice 5c).
        case roundBadge(String, UIColor)
    }

    struct State: Equatable {
        var icon: UIImage?
        var title: String
        var value: Value
        var fontSize: CGFloat
        var titleColor: UIColor
        var valueColor: UIColor
        var badgeColor: UIColor
        var badgeTextColor: UIColor
        var arrow: UIImage?
        /// Today's `additionalBadgeIcon`: an image 6 pt after the title (Appearance's boost level, slice 5c).
        var titleIcon: UIImage? = nil
        /// Today's `additionalBadgeLabel` and `.titleBadge`: a pill 10 pt after the title, medium 11 in the check colours'
        /// foreground on its colour, radius 5 (Settings' Money and new bot apps: "NEW").
        var titleBadge: TitleBadge? = nil
        /// What VoiceOver reads for the value instead of its text (today's `labelAccessibilityText`: "!" as attention).
        var valueAccessibilityText: String? = nil
    }

    struct TitleBadge: Equatable {
        var text: String
        var color: UIColor
    }

    var state: State?
    var context: AccountContext?
    var theme: PresentationTheme?

    private let iconView = UIImageView()
    private let titleLabel = ProfileTintText()
    private let valueLabel = ProfileTintText()
    private let attributedValue = ComponentView<Empty>()
    private let badgeBackground = UIImageView()
    private let badgeLabel = ProfileTintText()
    private let arrowView = UIImageView()
    private var badgeImageColor: UIColor?
    private let valueImageView = UIImageView()
    private let titleIconView = UIImageView()
    private var roundBadgeColor: UIColor?
    private let titleBadgeBackground = UIImageView()
    private let titleBadgeLabel = ProfileTintText()
    private var titleBadgeColor: UIColor?

    override init() {
        super.init()
        for view in [self.iconView, self.titleLabel, self.valueLabel, self.badgeBackground, self.badgeLabel, self.arrowView, self.valueImageView, self.titleIconView, self.titleBadgeBackground, self.titleBadgeLabel] as [UIView] {
            self.view.addSubview(view)
        }
    }

    override var accessibilityValue: String? {
        guard let state = self.state else {
            return nil
        }
        var values: [String] = []
        if let valueAccessibilityText = state.valueAccessibilityText {
            values.append(valueAccessibilityText)
        } else {
            switch state.value {
            case .none, .image:
                break
            case let .text(text), let .badge(text), let .roundBadge(text, _):
                values.append(text)
            case let .attributed(text):
                values.append(text.string.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces))
            }
        }
        // Today's: the title's pill is read too ("NEW", `additionalBadgeLabel`).
        if let titleBadge = state.titleBadge, !titleBadge.text.isEmpty {
            values.append(titleBadge.text)
        }
        let joined = values.filter { !$0.isEmpty }.joined(separator: ", ")
        return joined.isEmpty ? nil : joined
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        let font = Font.regular(state.fontSize)
        let height = profileActionRowHeight(lineHeight: font.lineHeight, defaultLineHeight: Font.regular(17.0).lineHeight)

        self.iconView.image = state.icon
        if let icon = state.icon {
            self.iconView.frame = CGRect(x: ProfileInfoCardView.horizontalInset, y: floorToScreenPixels((height - icon.size.height) / 2.0), width: icon.size.width, height: icon.size.height)
        }

        // Today's arrow box: 7 pt from the right edge; a value ends 34 pt from it (16 + the arrow's 18), a badge 4 pt
        // before the arrow's box.
        self.arrowView.image = state.arrow
        var arrowMinX = width - 7.0
        if let arrow = state.arrow {
            let arrowFrame = CGRect(x: width - 7.0 - arrow.size.width, y: floor((height - arrow.size.height) / 2.0), width: arrow.size.width, height: arrow.size.height)
            self.arrowView.frame = arrowFrame
            arrowMinX = arrowFrame.minX
        }
        let valueMaxX = width - ProfileInfoCardView.horizontalInset - 18.0

        let titleText = NSAttributedString(string: state.title, font: font, textColor: state.titleColor)
        let titleSize = ProfileTintText.labelSize(titleText, width: width)
        let titleX = state.icon == nil ? ProfileInfoCardView.horizontalInset : ProfileInfoRowView.wideIconTextX
        let titleIconWidth = state.titleIcon.map { $0.size.width + 6.0 } ?? 0.0
        let titleBadgeWidth = state.titleBadge.map { ceil(ProfileTintText.labelSize(NSAttributedString(string: $0.text, font: Font.medium(11.0), textColor: state.badgeTextColor), width: width).width) + 14.0 } ?? 0.0
        let titleInsets = titleX + titleIconWidth + titleBadgeWidth + 8.0

        var valueMinX = valueMaxX
        self.valueLabel.isHidden = true
        self.badgeBackground.isHidden = true
        self.badgeLabel.isHidden = true
        self.attributedValue.view?.isHidden = true
        self.valueImageView.isHidden = true
        switch state.value {
        case .none:
            break
        case let .image(image):
            // Today's: at the value's right edge, centred on the title.
            self.valueImageView.isHidden = false
            self.valueImageView.image = image
            let frame = CGRect(x: valueMaxX - image.size.width, y: floorToScreenPixels((height - image.size.height) / 2.0), width: image.size.width, height: image.size.height)
            self.valueImageView.frame = frame
            valueMinX = frame.minX
        case let .roundBadge(text, color):
            // Today's `.badge`: at least 20 pt round, the text regular 15 in the check colours' foreground.
            self.badgeBackground.isHidden = false
            self.badgeLabel.isHidden = false
            let badgeText = NSAttributedString(string: text, font: Font.regular(15.0), textColor: state.badgeTextColor)
            self.badgeLabel.update(text: badgeText, color: state.badgeTextColor, transition: transition)
            let textSize = ProfileTintText.labelSize(badgeText, width: width)
            let textWidth = ceil(textSize.width)
            let textHeight = ceil(textSize.height)
            let diameter: CGFloat = 20.0
            let badgeWidth = max(diameter, textWidth + 10.0)
            let badgeFrame = CGRect(x: valueMaxX - badgeWidth, y: floorToScreenPixels((height - diameter) / 2.0), width: badgeWidth, height: diameter)
            if self.roundBadgeColor != color || self.badgeImageColor != nil {
                self.roundBadgeColor = color
                self.badgeImageColor = nil
                self.badgeBackground.image = generateStretchableFilledCircleImage(diameter: diameter, color: color)
            }
            self.badgeBackground.frame = badgeFrame
            self.badgeLabel.frame = CGRect(x: badgeFrame.midX - textWidth / 2.0, y: badgeFrame.midY - textHeight / 2.0, width: textWidth, height: textHeight)
            valueMinX = badgeFrame.minX
        case let .text(text):
            self.valueLabel.isHidden = false
            let valueText = NSAttributedString(string: text, font: font, textColor: state.valueColor)
            // Leave room for the title, sharing the space equally when both strings are long.
            let availableWidth = valueMaxX - titleInsets
            let valueWidth = max(1.0, floor(availableWidth - min(titleSize.width, availableWidth * 0.5)))
            self.valueLabel.update(text: valueText, color: state.valueColor, transition: transition, maxWidth: valueWidth)
            let size = ProfileTintText.labelSize(valueText, width: valueWidth)
            let frame = CGRect(x: valueMaxX - ceil(size.width), y: floor((height - ceil(size.height)) / 2.0), width: ceil(size.width), height: ceil(size.height))
            self.valueLabel.frame = frame
            valueMinX = frame.minX
        case let .badge(text):
            self.badgeBackground.isHidden = false
            self.badgeLabel.isHidden = false
            let badgeText = NSAttributedString(string: text, font: Font.medium(12.0), textColor: state.badgeTextColor)
            self.badgeLabel.update(text: badgeText, color: state.badgeTextColor, transition: transition)
            let textSize = ProfileTintText.labelSize(badgeText, width: width)
            let textWidth = ceil(textSize.width)
            let textHeight = ceil(textSize.height)
            let badgeWidth = max(20.0, textWidth + 8.0)
            let badgeHeight = textHeight + 4.0 - UIScreenPixel * 2.0
            let badgeFrame = CGRect(x: arrowMinX - 4.0 - badgeWidth, y: floor((height - badgeHeight) / 2.0), width: badgeWidth, height: badgeHeight)
            if self.badgeImageColor != state.badgeColor {
                self.badgeImageColor = state.badgeColor
                self.roundBadgeColor = nil
                self.badgeBackground.image = generateFilledRoundedRectImage(size: CGSize(width: 16.0, height: 16.0), cornerRadius: 5.0, color: state.badgeColor)?.stretchableImage(withLeftCapWidth: 6, topCapHeight: 6)
            }
            self.badgeBackground.frame = badgeFrame
            self.badgeLabel.frame = CGRect(x: badgeFrame.midX - textWidth / 2.0, y: badgeFrame.midY - textHeight / 2.0, width: textWidth, height: textHeight)
            valueMinX = badgeFrame.minX
        case let .attributed(text):
            if let context = self.context, let theme = self.theme {
                // One colour (a balance with its marks, the birthday), its own, tinted: it animates on the look switch.
                let ownColor = text.length == 0 ? nil : text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
                let size = self.attributedValue.update(
                    transition: transition,
                    component: AnyComponent(MultilineTextWithEntitiesComponent(
                        context: context,
                        animationCache: context.animationCache,
                        animationRenderer: context.animationRenderer,
                        placeholderColor: theme.list.mediaPlaceholderColor,
                        text: .plain(text),
                        maximumNumberOfLines: 1,
                        displaysAsynchronously: false,
                        tintColors: [ownColor ?? state.valueColor]
                    )),
                    environment: {},
                    containerSize: CGSize(width: max(1.0, width * 0.5), height: height)
                )
                if let view = self.attributedValue.view {
                    if view.superview == nil {
                        view.isUserInteractionEnabled = false
                        self.view.addSubview(view)
                    }
                    view.isHidden = false
                    let frame = CGRect(x: valueMaxX - size.width, y: floor((height - size.height) / 2.0), width: size.width, height: size.height)
                    view.frame = frame
                    valueMinX = frame.minX
                }
            }
        }

        let titleWidth = max(1.0, valueMinX - titleInsets)
        self.titleLabel.update(text: titleText, color: state.titleColor, transition: transition, maxWidth: titleWidth)
        let titleFrame = CGRect(x: titleX, y: floor((height - ceil(titleSize.height)) / 2.0), width: min(titleWidth, ceil(titleSize.width)), height: ceil(titleSize.height))
        self.titleLabel.frame = titleFrame
        // Today's `additionalBadgeIcon`: 6 pt after the title, centred 1 pt low.
        self.titleIconView.image = state.titleIcon
        self.titleIconView.isHidden = state.titleIcon == nil
        if let titleIcon = state.titleIcon {
            self.titleIconView.frame = CGRect(x: titleFrame.maxX + 6.0, y: floor((height - titleIcon.size.height) / 2.0) + 1.0, width: titleIcon.size.width, height: titleIcon.size.height)
        }
        // Today's title badge: its text 10 pt after the title, 1 pt low; the pill 4 pt around it, 2 pt (less a pixel)
        // above and below.
        self.titleBadgeBackground.isHidden = state.titleBadge == nil
        self.titleBadgeLabel.isHidden = state.titleBadge == nil
        if let titleBadge = state.titleBadge {
            let badgeText = NSAttributedString(string: titleBadge.text, font: Font.medium(11.0), textColor: state.badgeTextColor)
            self.titleBadgeLabel.update(text: badgeText, color: state.badgeTextColor, transition: transition)
            let textSize = ProfileTintText.labelSize(badgeText, width: width)
            let textFrame = CGRect(x: titleFrame.maxX + 10.0, y: floor((height - ceil(textSize.height)) / 2.0) + 1.0, width: ceil(textSize.width), height: ceil(textSize.height))
            self.titleBadgeLabel.frame = textFrame
            if self.titleBadgeColor != titleBadge.color {
                self.titleBadgeColor = titleBadge.color
                self.titleBadgeBackground.image = generateFilledRoundedRectImage(size: CGSize(width: 16.0, height: 16.0), cornerRadius: 5.0, color: titleBadge.color)?.stretchableImage(withLeftCapWidth: 6, topCapHeight: 6)
            }
            self.titleBadgeBackground.frame = textFrame.insetBy(dx: -4.0, dy: -2.0 + UIScreenPixel)
        }
        return height
    }
}

/// An agent's connected provider (today's `PeerInfoScreenAgentProviderItem`): the provider's icon (its brand square
/// with its emoji, else its initial), the title over the vendor, a check when it is the active one. 60 pt.
final class ProfileAgentProviderRowContent: ProfileInfoRowCustomContent {
    struct State: Equatable {
        var providerId: String
        var title: String
        var vendor: String
        var iconFileId: Int64?
        var isActive: Bool
        var fontSize: CGFloat
        var titleColor: UIColor
        var vendorColor: UIColor
        /// The check, white, drawn in `checkColor`.
        var check: UIImage?
        var checkColor: UIColor = .white
    }

    var state: State?
    var context: AccountContext?
    var theme: PresentationTheme?

    private let icon = ComponentView<Empty>()
    private let titleLabel = ProfileTintText()
    private let vendorLabel = ProfileTintText()
    private let checkView = ProfileTintImageView()

    static let height: CGFloat = 60.0

    override init() {
        super.init()
        for view in [self.titleLabel, self.vendorLabel, self.checkView] as [UIView] {
            self.view.addSubview(view)
        }
    }

    override var accessibilityValue: String? {
        guard let state = self.state else {
            return nil
        }
        return state.vendor.isEmpty ? nil : state.vendor
    }

    /// The active provider is selected, as today's row (`[.button, .selected]`).
    override var accessibilityTraits: UIAccessibilityTraits {
        return self.state?.isActive == true ? .selected : []
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state, let context = self.context, let theme = self.theme else {
            return 0.0
        }
        let height = ProfileAgentProviderRowContent.height
        let iconSize = self.icon.update(
            transition: .immediate,
            component: AnyComponent(AgentProviderIconComponent(
                context: context,
                theme: theme,
                provider: EngineAgentProvider(id: state.providerId, title: state.title, vendor: state.vendor, keyUrl: "", modelsSearchable: false, iconEmojiId: state.iconFileId),
                size: ProfileInfoRowView.wideIconColumn
            )),
            environment: {},
            containerSize: CGSize(width: ProfileInfoRowView.wideIconColumn, height: ProfileInfoRowView.wideIconColumn)
        )
        if let iconView = self.icon.view {
            if iconView.superview == nil {
                iconView.isUserInteractionEnabled = false
                self.view.addSubview(iconView)
            }
            iconView.frame = CGRect(origin: CGPoint(x: ProfileInfoCardView.horizontalInset, y: floorToScreenPixels((height - iconSize.height) / 2.0)), size: iconSize)
        }

        if let check = state.check {
            self.checkView.update(image: check, color: state.checkColor, overlay: nil, transition: transition)
        }
        self.checkView.isHidden = !state.isActive
        var rightInset = ProfileInfoCardView.horizontalInset
        if let check = state.check {
            self.checkView.frame = CGRect(x: width - ProfileInfoCardView.horizontalInset - check.size.width, y: floor((height - check.size.height) / 2.0), width: check.size.width, height: check.size.height)
            if state.isActive {
                rightInset += check.size.width + 12.0
            }
        }

        let textX = ProfileInfoRowView.wideIconTextX
        let textWidth = max(1.0, width - textX - rightInset)
        let titleText = NSAttributedString(string: state.title, font: Font.regular(state.fontSize), textColor: state.titleColor)
        let vendorText = NSAttributedString(string: state.vendor, font: Font.regular(floor(state.fontSize * 15.0 / 17.0)), textColor: state.vendorColor)
        self.titleLabel.update(text: titleText, color: state.titleColor, transition: transition, maxWidth: textWidth)
        self.vendorLabel.update(text: vendorText, color: state.vendorColor, transition: transition, maxWidth: textWidth)
        let titleSize = ProfileTintText.labelSize(titleText, width: textWidth)
        let vendorSize = state.vendor.isEmpty ? CGSize() : ProfileTintText.labelSize(vendorText, width: textWidth)
        let blockHeight = ceil(titleSize.height) + (state.vendor.isEmpty ? 0.0 : 1.0 + ceil(vendorSize.height))
        let titleY = floor((height - blockHeight) / 2.0)
        self.titleLabel.frame = CGRect(x: textX, y: titleY, width: min(textWidth, ceil(titleSize.width)), height: ceil(titleSize.height))
        self.vendorLabel.isHidden = state.vendor.isEmpty
        self.vendorLabel.frame = CGRect(x: textX, y: titleY + ceil(titleSize.height) + 1.0, width: min(textWidth, ceil(vendorSize.width)), height: ceil(vendorSize.height))
        return height
    }
}

/// My Profile's birthday picker in edit mode (slice 7b, today's `PeerInfoScreenBirthdatePickerItem`): the wheels, 226 pt,
/// 16 pt in from both sides; every change is the session's draft.
final class ProfileBirthdayPickerRowContent: ProfileInfoRowCustomContent {
    struct State {
        var theme: PresentationTheme
        var strings: PresentationStrings
        var value: TelegramBirthday
        /// The card's text colour (white over a coloured look); nil: the theme's.
        var textColor: UIColor? = nil
    }

    var state: State?
    var onValue: ((TelegramBirthday) -> Void)?
    private let picker = ComponentView<Empty>()

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        let height: CGFloat = 226.0
        let pickerSize = self.picker.update(
            transition: .immediate,
            component: AnyComponent(BirthdayPickerComponent(
                theme: state.textColor.map { BirthdayPickerComponent.Theme(presentationTheme: state.theme, textColor: $0) } ?? BirthdayPickerComponent.Theme(presentationTheme: state.theme),
                strings: state.strings,
                value: state.value,
                valueUpdated: { [weak self] value in
                    self?.onValue?(value)
                }
            )),
            environment: {},
            containerSize: CGSize(width: max(1.0, width - 32.0), height: height)
        )
        if let pickerView = self.picker.view {
            if pickerView.superview == nil {
                self.view.addSubview(pickerView)
            }
            pickerView.frame = CGRect(origin: CGPoint(x: 16.0, y: 0.0), size: pickerSize)
        }
        return height
    }

    override func control(at point: CGPoint) -> (() -> Void)? {
        return nil
    }

    override var takesTouches: Bool {
        return true
    }
}

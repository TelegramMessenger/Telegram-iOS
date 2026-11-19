import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import ProfileModel

/// A contact's name in edit mode (slice 3a, Decision 2): a card of two fields where the name sits, as wide as the info
/// card. Each field is today's `PeerInfoHeaderSingleLineTextFieldNode` in v2's card: the list font, 15 pt above and
/// below its line, the text at 16 pt, the clear button while focused with text, a 16 pt-inset separator between them.
final class ProfileEditFieldsView: UIView, UITextFieldDelegate {
    /// The drafts after every change.
    var onChange: ((_ first: String, _ last: String) -> Void)?
    /// A field took the focus.
    var onFocus: ((UIView) -> Void)?

    private let backgroundLayer = CAGradientLayer()
    private let firstField = UITextField()
    private let lastField = UITextField()
    private let firstClear = UIButton(type: .custom)
    private let lastClear = UIButton(type: .custom)
    private let separator = UIView()
    private var rowHeight: CGFloat = 52.0
    /// An own bot's card: its name alone (slice 4b).
    private var isBot = false
    private var theme: PresentationTheme?
    private var clearColor: UIColor?

    static let clearButtonWidth: CGFloat = 38.0
    static let verticalInset: CGFloat = 15.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.addSublayer(self.backgroundLayer)
        self.backgroundLayer.cornerCurve = .continuous
        self.backgroundLayer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.backgroundLayer.masksToBounds = true
        self.addSubview(self.separator)
        for (field, clear) in [(self.firstField, self.firstClear), (self.lastField, self.lastClear)] {
            field.delegate = self
            field.autocapitalizationType = .words
            field.autocorrectionType = .no
            field.addTarget(self, action: #selector(self.textChanged), for: .editingChanged)
            self.addSubview(field)
            clear.isHidden = true
            clear.isAccessibilityElement = false
            clear.addTarget(self, action: #selector(self.clearPressed(_:)), for: .touchUpInside)
            self.addSubview(clear)
        }
        self.firstField.returnKeyType = .next
        self.lastField.returnKeyType = .done
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The first name's row, in this view's coordinates.
    var firstFieldFrame: CGRect {
        return CGRect(x: 0.0, y: 0.0, width: self.bounds.width, height: self.rowHeight)
    }

    /// The field holding the focus, if any.
    var focusedField: UIView? {
        if self.firstField.isFirstResponder {
            return self.firstField
        } else if self.lastField.isFirstResponder {
            return self.lastField
        }
        return nil
    }

    /// Lays the card out `width` wide and returns its height. A name is written into its field only when it differs
    /// from the field's text (the drafts come back here on every layout).
    /// `isBot`: one field, an own bot's name (`UserInfo_BotNamePlaceholder`, slice 4b), or with `singlePlaceholder` a
    /// group's title (`GroupInfo_GroupNamePlaceholder`, slice 5c).
    func update(firstName: String, lastName: String, theme: PresentationTheme, strings: PresentationStrings, fontSize: CGFloat, colors: ProfileInfoCardView.Colors, placeholderColor: UIColor, background: (CGFloat) -> UIColor, isEnabled: Bool, isBot: Bool = false, singlePlaceholder: String? = nil, width: CGFloat, transition: ComponentTransition) -> CGFloat {
        let font = Font.regular(fontSize)
        let rowHeight = ceil(font.lineHeight) + ProfileEditFieldsView.verticalInset * 2.0
        self.rowHeight = rowHeight
        if self.theme !== theme || self.clearColor != placeholderColor {
            self.theme = theme
            self.clearColor = placeholderColor
            let icon = generateTintedImage(image: PresentationResourcesItemList.itemListClearInputIcon(theme), color: placeholderColor)
            self.firstClear.setImage(icon, for: .normal)
            self.lastClear.setImage(icon, for: .normal)
        }
        // An own bot's card has its name alone: the last name is neither shown nor reachable (final review I2).
        self.isBot = isBot
        let hasLast = profileEditNameFields(isBot: isBot).contains(.last)
        self.lastField.isHidden = !hasLast
        self.lastField.isEnabled = hasLast
        if !hasLast {
            self.lastClear.isHidden = true
        }
        self.separator.isHidden = !hasLast
        self.firstField.returnKeyType = profileEditNameReturn(from: .first, isBot: isBot) != nil ? .next : .done
        for (field, text, placeholder) in [(self.firstField, firstName, singlePlaceholder ?? (isBot ? strings.UserInfo_BotNamePlaceholder : strings.UserInfo_FirstNamePlaceholder)), (self.lastField, lastName, strings.UserInfo_LastNamePlaceholder)] {
            field.font = font
            field.textColor = colors.value
            field.tintColor = colors.accentAction
            field.keyboardAppearance = theme.rootController.keyboardColor.keyboardAppearance
            let attributedPlaceholder = NSAttributedString(string: placeholder, font: font, textColor: placeholderColor)
            if field.attributedPlaceholder.map({ !$0.isEqual(to: attributedPlaceholder) }) ?? true {
                field.attributedPlaceholder = attributedPlaceholder
            }
            // Named by its placeholder ("First Name"), which hides once there is text (today's).
            field.accessibilityLabel = placeholder
            if (field.text ?? "") != text {
                field.text = text
            }
            field.isUserInteractionEnabled = isEnabled
            field.alpha = isEnabled ? 1.0 : 0.6
        }
        for clear in [self.firstClear, self.lastClear] {
            clear.accessibilityLabel = strings.WebSearch_RecentSectionClear
            clear.accessibilityTraits = .button
        }
        self.updateClearButtons()

        let height = rowHeight * (isBot ? 1.0 : 2.0)
        let size = CGSize(width: width, height: height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.backgroundLayer.frame = CGRect(origin: CGPoint(), size: size)
        CATransaction.commit()
        self.updateBackground(background)

        let inset = ProfileInfoCardView.horizontalInset
        let fieldWidth = max(1.0, width - inset - ProfileEditFieldsView.clearButtonWidth)
        let fieldHeight: CGFloat = 40.0
        for (index, (field, clear)) in [(self.firstField, self.firstClear), (self.lastField, self.lastClear)].enumerated() {
            let rowMinY = CGFloat(index) * rowHeight
            transition.setFrame(view: field, frame: CGRect(x: inset, y: rowMinY + floor((rowHeight - fieldHeight) / 2.0), width: fieldWidth, height: fieldHeight))
            transition.setFrame(view: clear, frame: CGRect(x: width - ProfileEditFieldsView.clearButtonWidth, y: rowMinY, width: ProfileEditFieldsView.clearButtonWidth, height: rowHeight))
        }
        self.separator.backgroundColor = colors.separator
        transition.setFrame(view: self.separator, frame: CGRect(x: inset, y: rowHeight - ProfileInfoCardView.separatorHeight, width: width - inset * 2.0, height: ProfileInfoCardView.separatorHeight))
        return height
    }

    /// Re-samples the card's colour over the screen-fixed gradient (`background(y)`: the colour at `y` in the card).
    func updateBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter? = nil) {
        profileApplyCardBackground(self.backgroundLayer, background, writer: writer)
    }

    /// Both names empty on Done (today's `shakeTextForKey(.firstName)`).
    func shakeFirstName() {
        self.firstField.layer.addShakeAnimation()
    }

    func focus() {
        self.firstField.becomeFirstResponder()
    }

    override var accessibilityElements: [Any]? {
        get {
            var elements: [Any] = [self.firstField]
            if !self.firstClear.isHidden {
                elements.append(self.firstClear)
            }
            if profileEditNameFields(isBot: self.isBot).contains(.last) {
                elements.append(self.lastField)
                if !self.lastClear.isHidden {
                    elements.append(self.lastClear)
                }
            }
            return elements
        } set(value) {
        }
    }

    private func updateClearButtons() {
        for (field, clear) in [(self.firstField, self.firstClear), (self.lastField, self.lastClear)] {
            let isHidden = !field.isFirstResponder || (field.text ?? "").isEmpty
            clear.isHidden = isHidden
            clear.isAccessibilityElement = !isHidden
        }
    }

    private func reportChange() {
        self.onChange?(self.firstField.text ?? "", self.lastField.text ?? "")
    }

    @objc private func textChanged() {
        self.updateClearButtons()
        self.reportChange()
    }

    @objc private func clearPressed(_ sender: UIButton) {
        let field = sender === self.firstClear ? self.firstField : self.lastField
        field.text = ""
        self.updateClearButtons()
        self.reportChange()
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        self.updateClearButtons()
        self.onFocus?(textField)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        self.updateClearButtons()
    }

    /// Return on the first name moves on to the last; on the last, and on a bot's name, it ends editing.
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let field: ProfileEditNameField = textField === self.firstField ? .first : .last
        if profileEditNameReturn(from: field, isBot: self.isBot) == .last {
            self.lastField.becomeFirstResponder()
        } else {
            textField.resignFirstResponder()
        }
        return false
    }
}

/// A card's colour sampled down its height (the info card's eight stops), without implicit animations.
func profileApplyCardBackground(_ layer: CAGradientLayer, _ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter? = nil) {
    if let writer, !writer.isApplying {
        // A bake records the colours at its vertex; a tick of a baked motion writes nothing.
        let height = layer.bounds.height
        writer.colors(layer, (0 ..< 8).map { background(CGFloat($0) / 7.0 * height).cgColor })
        return
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let height = layer.bounds.height
    let sampleCount = 8
    var colors: [CGColor] = []
    var locations: [NSNumber] = []
    for i in 0 ..< sampleCount {
        let fraction = CGFloat(i) / CGFloat(sampleCount - 1)
        colors.append(background(fraction * height).cgColor)
        locations.append(NSNumber(value: Double(fraction)))
    }
    layer.colors = colors
    layer.locations = locations
    CATransaction.commit()
}

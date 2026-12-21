import Foundation
import UIKit
import Display
import ComponentFlow
import AppBundle
import TelegramCore
import TelegramPresentationData
import AccountContext
import BundleIconComponent
import GlassBackgroundComponent
import GlassBarButtonComponent
import EmojiStatusComponent
import GiftMarketModel

/// Gift Market's search field (mockups 8–10). Inactive, it sits under the header and shows the applied query with a
/// "Clear" pill; active, it takes the header row with a close button beside it. The text field persists, so the text
/// typed survives layout passes; the screen owns the query and when it applies.
final class GiftMarketSearchFieldComponent: Component {
    let theme: PresentationTheme
    let placeholder: String
    let clearTitle: String
    let isActive: Bool
    let appliedQuery: String?
    let activate: () -> Void
    let textChanged: (String) -> Void
    let submit: () -> Void
    let close: () -> Void
    let clear: () -> Void

    init(
        theme: PresentationTheme,
        placeholder: String,
        clearTitle: String,
        isActive: Bool,
        appliedQuery: String?,
        activate: @escaping () -> Void,
        textChanged: @escaping (String) -> Void,
        submit: @escaping () -> Void,
        close: @escaping () -> Void,
        clear: @escaping () -> Void
    ) {
        self.theme = theme
        self.placeholder = placeholder
        self.clearTitle = clearTitle
        self.isActive = isActive
        self.appliedQuery = appliedQuery
        self.activate = activate
        self.textChanged = textChanged
        self.submit = submit
        self.close = close
        self.clear = clear
    }

    static func ==(lhs: GiftMarketSearchFieldComponent, rhs: GiftMarketSearchFieldComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.placeholder != rhs.placeholder || lhs.clearTitle != rhs.clearTitle {
            return false
        }
        if lhs.isActive != rhs.isActive || lhs.appliedQuery != rhs.appliedQuery {
            return false
        }
        return true
    }

    final class View: UIView, UITextFieldDelegate {
        private var component: GiftMarketSearchFieldComponent?

        private let backgroundView = GlassBackgroundView()
        private let searchIconView: UIImageView
        private let textField = UITextField()
        private let textClearButton = HighlightableButton()
        private let textClearIconView: UIImageView
        private let clearPill = ComponentView<Empty>()
        private let closeButton = ComponentView<Empty>()

        override init(frame: CGRect) {
            self.searchIconView = UIImageView(image: UIImage(bundleImageName: "Components/Search Bar/Loupe")?.withRenderingMode(.alwaysTemplate))
            self.textClearIconView = UIImageView(image: UIImage(bundleImageName: "Components/Search Bar/Clear")?.withRenderingMode(.alwaysTemplate))

            super.init(frame: frame)

            self.addSubview(self.backgroundView)
            self.addSubview(self.searchIconView)
            self.addSubview(self.textField)
            self.addSubview(self.textClearButton)
            self.textClearButton.addSubview(self.textClearIconView)

            self.textField.delegate = self
            self.textField.font = Font.regular(17.0)
            self.textField.returnKeyType = .search
            self.textField.autocorrectionType = .no
            self.textField.autocapitalizationType = .none
            self.textField.addTarget(self, action: #selector(self.textFieldChanged), for: .editingChanged)
            self.textClearButton.addTarget(self, action: #selector(self.textClearPressed), for: .touchUpInside)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        var text: String {
            return self.textField.text ?? ""
        }

        /// A Recent text entry tapped: it goes into the field as if typed.
        func setText(_ text: String) {
            self.textField.text = text
            self.updateTextClear()
            self.component?.textChanged(text)
        }

        func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
            if let component = self.component, !component.isActive {
                component.activate()
            }
            return true
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            self.component?.submit()
            return false
        }

        @objc private func textFieldChanged() {
            self.updateTextClear()
            self.component?.textChanged(self.text)
        }

        @objc private func textClearPressed() {
            self.setText("")
        }

        private func updateTextClear() {
            self.textClearButton.isHidden = !(self.component?.isActive ?? false) || self.text.isEmpty
        }

        func update(component: GiftMarketSearchFieldComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let previousComponent = self.component
            self.component = component

            let theme = component.theme
            let isDark = theme.overallDarkAppearance
            let fieldHeight: CGFloat = 44.0
            let buttonSpacing: CGFloat = 8.0
            let size = CGSize(width: availableSize.width, height: fieldHeight)

            if previousComponent?.theme !== theme {
                self.searchIconView.tintColor = theme.rootController.navigationSearchBar.inputIconColor
                self.textClearIconView.tintColor = theme.rootController.navigationSearchBar.inputClearButtonColor
                self.textField.textColor = theme.list.itemPrimaryTextColor
                self.textField.keyboardAppearance = isDark ? .dark : .light
                self.textField.tintColor = theme.list.itemAccentColor
            }
            if previousComponent?.placeholder != component.placeholder || previousComponent?.theme !== theme {
                self.textField.attributedPlaceholder = NSAttributedString(string: component.placeholder, font: Font.regular(17.0), textColor: theme.rootController.navigationSearchBar.inputPlaceholderTextColor)
            }

            if !component.isActive {
                // Search ended or a query was applied elsewhere: the field shows what filters the grid.
                if self.textField.isFirstResponder {
                    self.textField.resignFirstResponder()
                }
                let appliedText = component.appliedQuery ?? ""
                if self.text != appliedText {
                    self.textField.text = appliedText
                }
            } else if previousComponent?.isActive == false, !self.textField.isFirstResponder {
                self.textField.becomeFirstResponder()
            }
            self.updateTextClear()

            var fieldWidth = size.width
            if component.isActive {
                let closeSize = self.closeButton.update(
                    transition: .immediate,
                    component: AnyComponent(GlassBarButtonComponent(
                        size: CGSize(width: fieldHeight, height: fieldHeight),
                        backgroundColor: nil,
                        isDark: isDark,
                        state: .glass,
                        component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(
                            name: "Navigation/Close",
                            tintColor: theme.rootController.navigationBar.glassBarButtonForegroundColor
                        ))),
                        action: { [weak self] _ in
                            self?.component?.close()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: fieldHeight, height: fieldHeight)
                )
                fieldWidth = size.width - closeSize.width - buttonSpacing
                let closeFrame = CGRect(origin: CGPoint(x: size.width - closeSize.width, y: 0.0), size: closeSize)
                if let closeView = self.closeButton.view {
                    if closeView.superview == nil {
                        self.addSubview(closeView)
                        closeView.frame = closeFrame
                        transition.animateAlpha(view: closeView, from: 0.0, to: 1.0)
                        transition.animateScale(view: closeView, from: 0.01, to: 1.0)
                    }
                    transition.setFrame(view: closeView, frame: closeFrame)
                    transition.setAlpha(view: closeView, alpha: 1.0)
                }
            } else if let closeView = self.closeButton.view, closeView.superview != nil {
                transition.setAlpha(view: closeView, alpha: 0.0, completion: { [weak closeView] finished in
                    if finished {
                        closeView?.removeFromSuperview()
                    }
                })
            }

            let backgroundFrame = CGRect(origin: .zero, size: CGSize(width: fieldWidth, height: fieldHeight))
            transition.setFrame(view: self.backgroundView, frame: backgroundFrame)
            self.backgroundView.update(size: backgroundFrame.size, cornerRadius: fieldHeight * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)

            let iconSize = self.searchIconView.image?.size ?? CGSize(width: 20.0, height: 20.0)
            let iconFrame = CGRect(origin: CGPoint(x: 14.0, y: floor((fieldHeight - iconSize.height) * 0.5)), size: iconSize)
            transition.setFrame(view: self.searchIconView, frame: iconFrame)

            // "Clear" stands in the inactive field while a query is applied (mockup 8).
            let showsClearPill = !component.isActive && !(component.appliedQuery ?? "").isEmpty
            var textRightInset: CGFloat = 8.0 + 30.0
            if showsClearPill {
                let pillSize = self.clearPill.update(
                    transition: .immediate,
                    component: AnyComponent(Button(
                        content: AnyComponent(GiftMarketPillLabel(title: component.clearTitle, theme: theme)),
                        action: { [weak self] in
                            self?.component?.clear()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: 200.0, height: fieldHeight)
                )
                let pillFrame = CGRect(origin: CGPoint(x: backgroundFrame.maxX - 6.0 - pillSize.width, y: floor((fieldHeight - pillSize.height) * 0.5)), size: pillSize)
                if let pillView = self.clearPill.view {
                    if pillView.superview == nil {
                        self.addSubview(pillView)
                        pillView.frame = pillFrame
                    }
                    transition.setFrame(view: pillView, frame: pillFrame)
                    transition.setAlpha(view: pillView, alpha: 1.0)
                }
                textRightInset = pillSize.width + 12.0
            } else if let pillView = self.clearPill.view {
                transition.setAlpha(view: pillView, alpha: 0.0)
            }
            self.clearPill.view?.isUserInteractionEnabled = showsClearPill

            let textX = iconFrame.maxX + 6.0
            transition.setFrame(view: self.textField, frame: CGRect(origin: CGPoint(x: textX, y: 0.0), size: CGSize(width: max(1.0, backgroundFrame.maxX - textX - textRightInset), height: fieldHeight)))

            if let image = self.textClearIconView.image {
                let clearSize = image.size
                let clearFrame = CGRect(origin: CGPoint(x: backgroundFrame.maxX - 10.0 - clearSize.width, y: floor((fieldHeight - clearSize.height) * 0.5)), size: clearSize)
                let buttonFrame = clearFrame.insetBy(dx: -8.0, dy: -8.0)
                transition.setFrame(view: self.textClearButton, frame: buttonFrame)
                self.textClearIconView.frame = clearFrame.offsetBy(dx: -buttonFrame.minX, dy: -buttonFrame.minY)
            }

            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The field's "Clear" pill.
private final class GiftMarketPillLabel: Component {
    let title: String
    let theme: PresentationTheme

    init(title: String, theme: PresentationTheme) {
        self.title = title
        self.theme = theme
    }

    static func ==(lhs: GiftMarketPillLabel, rhs: GiftMarketPillLabel) -> Bool {
        return lhs.title == rhs.title && lhs.theme === rhs.theme
    }

    final class View: UIView {
        private let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.label)
            self.clipsToBounds = true
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: GiftMarketPillLabel, availableSize: CGSize) -> CGSize {
            self.label.attributedText = NSAttributedString(string: component.title, font: Font.medium(15.0), textColor: component.theme.list.itemPrimaryTextColor)
            let labelSize = self.label.sizeThatFits(availableSize)
            let size = CGSize(width: ceil(labelSize.width) + 28.0, height: 32.0)
            self.label.frame = CGRect(origin: CGPoint(x: 14.0, y: floor((size.height - labelSize.height) * 0.5)), size: labelSize)
            self.backgroundColor = component.theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.07)
            self.layer.cornerRadius = size.height * 0.5
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize)
    }
}

/// The "Recent" card under the chips while searching (mockups 9, 10): collection chips (sticker and title) and text
/// chips, in rows.
final class GiftMarketRecentPanelComponent: Component {
    enum Item: Equatable {
        case collection(id: Int64, title: String, file: TelegramMediaFile)
        case text(String)

        var key: String {
            switch self {
            case let .collection(id, _, _):
                return "c\(id)"
            case let .text(text):
                return "t\(text)"
            }
        }

        static func ==(lhs: Item, rhs: Item) -> Bool {
            switch (lhs, rhs) {
            case let (.collection(lId, lTitle, lFile), .collection(rId, rTitle, rFile)):
                return lId == rId && lTitle == rTitle && lFile.fileId == rFile.fileId
            case let (.text(l), .text(r)):
                return l == r
            default:
                return false
            }
        }
    }

    let context: AccountContext
    let theme: PresentationTheme
    let title: String
    let items: [Item]
    let action: (Item) -> Void

    init(context: AccountContext, theme: PresentationTheme, title: String, items: [Item], action: @escaping (Item) -> Void) {
        self.context = context
        self.theme = theme
        self.title = title
        self.items = items
        self.action = action
    }

    static func ==(lhs: GiftMarketRecentPanelComponent, rhs: GiftMarketRecentPanelComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.title == rhs.title && lhs.items == rhs.items
    }

    private final class ChipView: UIView {
        let backgroundView = UIView()
        let label = UILabel()
        let icon = ComponentView<Empty>()
        var action: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.backgroundView)
            self.addSubview(self.label)
            self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func tapped() {
            self.action?()
        }
    }

    final class View: UIView {
        /// Solid, as in the mockups: the grid under it would make glass chips hard to read.
        private let backgroundView = UIView()
        private let titleLabel = UILabel()
        private var chips: [String: ChipView] = [:]

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.backgroundView)
            self.addSubview(self.titleLabel)
            self.backgroundView.layer.cornerRadius = 24.0
            self.backgroundView.layer.shadowOpacity = 0.08
            self.backgroundView.layer.shadowRadius = 16.0
            self.backgroundView.layer.shadowOffset = CGSize(width: 0.0, height: 4.0)
            self.backgroundView.layer.shadowColor = UIColor.black.cgColor
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: GiftMarketRecentPanelComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let theme = component.theme
            let sideInset: CGFloat = 16.0
            let chipHeight: CGFloat = 32.0
            let chipSpacing: CGFloat = 8.0
            let iconSize: CGFloat = 24.0

            self.titleLabel.attributedText = NSAttributedString(string: component.title, font: Font.medium(15.0), textColor: theme.list.itemSecondaryTextColor)
            let titleSize = self.titleLabel.sizeThatFits(CGSize(width: availableSize.width - sideInset * 2.0, height: 100.0))
            self.titleLabel.frame = CGRect(origin: CGPoint(x: sideInset, y: 14.0), size: titleSize)

            var x = sideInset
            var y = 14.0 + titleSize.height + 10.0
            var validKeys = Set<String>()
            for item in component.items {
                let key = item.key
                validKeys.insert(key)
                let chip: ChipView
                if let current = self.chips[key] {
                    chip = current
                } else {
                    chip = ChipView()
                    self.chips[key] = chip
                    self.addSubview(chip)
                }
                chip.action = { [weak self] in
                    self?.component?.action(item)
                }

                let text: String
                var leftInset: CGFloat = 14.0
                switch item {
                case let .collection(_, title, file):
                    text = title
                    let _ = chip.icon.update(
                        transition: .immediate,
                        component: AnyComponent(EmojiStatusComponent(
                            context: component.context,
                            animationCache: component.context.animationCache,
                            animationRenderer: component.context.animationRenderer,
                            content: .animation(
                                content: .file(file: file),
                                size: CGSize(width: iconSize, height: iconSize),
                                placeholderColor: theme.list.mediaPlaceholderColor,
                                themeColor: nil,
                                loopMode: .count(0)
                            ),
                            size: CGSize(width: iconSize, height: iconSize),
                            isVisibleForAnimations: false,
                            action: nil
                        )),
                        environment: {},
                        containerSize: CGSize(width: iconSize, height: iconSize)
                    )
                    if let iconView = chip.icon.view {
                        if iconView.superview == nil {
                            iconView.isUserInteractionEnabled = false
                            chip.addSubview(iconView)
                        }
                        iconView.frame = CGRect(origin: CGPoint(x: 5.0, y: floor((chipHeight - iconSize) * 0.5)), size: CGSize(width: iconSize, height: iconSize))
                    }
                    leftInset = 5.0 + iconSize + 6.0
                case let .text(value):
                    text = value
                }
                chip.label.attributedText = NSAttributedString(string: text, font: Font.regular(17.0), textColor: theme.list.itemPrimaryTextColor)
                chip.label.lineBreakMode = .byTruncatingTail
                let maxLabelWidth = availableSize.width - sideInset * 2.0 - leftInset - 14.0
                let labelSize = chip.label.sizeThatFits(CGSize(width: maxLabelWidth, height: chipHeight))
                let labelWidth = min(maxLabelWidth, ceil(labelSize.width))
                let chipSize = CGSize(width: leftInset + labelWidth + 14.0, height: chipHeight)
                if x > sideInset, x + chipSize.width > availableSize.width - sideInset {
                    x = sideInset
                    y += chipHeight + chipSpacing
                }
                chip.frame = CGRect(origin: CGPoint(x: x, y: y), size: chipSize)
                chip.backgroundView.frame = CGRect(origin: .zero, size: chipSize)
                chip.backgroundView.backgroundColor = theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.06)
                chip.backgroundView.layer.cornerRadius = chipHeight * 0.5
                chip.label.frame = CGRect(origin: CGPoint(x: leftInset, y: floor((chipHeight - labelSize.height) * 0.5)), size: CGSize(width: labelWidth, height: labelSize.height))
                x += chipSize.width + chipSpacing
            }
            for (key, chip) in self.chips where !validKeys.contains(key) {
                chip.removeFromSuperview()
                self.chips.removeValue(forKey: key)
            }

            let size = CGSize(width: availableSize.width, height: y + chipHeight + 16.0)
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: .zero, size: size))
            self.backgroundView.backgroundColor = theme.list.itemBlocksBackgroundColor
            return size
        }

        private var component: GiftMarketRecentPanelComponent?

        fileprivate func setComponent(_ component: GiftMarketRecentPanelComponent) {
            self.component = component
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        view.setComponent(self)
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

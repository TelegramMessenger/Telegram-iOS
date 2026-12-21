import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import ViewControllerComponent
import AccountContext
import MultilineTextComponent
import BundleIconComponent
import ButtonComponent
import PlainButtonComponent
import CheckComponent
import TextFieldComponent
import EmojiStatusComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import UndoUI
import GiftMarketModel
import MultilineTextWithEntitiesComponent
import TextFormat

/// One selectable row of the filter sheet: an attribute (model, backdrop, symbol) or a collection.
public struct GiftFilterSheetRow: Equatable {
    public enum Icon: Equatable {
        case sticker(TelegramMediaFile)
        case backdrop(center: UInt32, edge: UInt32)
        case pattern(TelegramMediaFile)
        /// A bundle image tinted with the primary text color.
        case bundleImage(String)

        public static func ==(lhs: Icon, rhs: Icon) -> Bool {
            switch lhs {
            case let .sticker(lhsFile):
                if case let .sticker(rhsFile) = rhs {
                    return lhsFile.fileId == rhsFile.fileId
                }
                return false
            case let .backdrop(lhsCenter, lhsEdge):
                if case let .backdrop(rhsCenter, rhsEdge) = rhs {
                    return lhsCenter == rhsCenter && lhsEdge == rhsEdge
                }
                return false
            case let .pattern(lhsFile):
                if case let .pattern(rhsFile) = rhs {
                    return lhsFile.fileId == rhsFile.fileId
                }
                return false
            case let .bundleImage(lhsName):
                if case let .bundleImage(rhsName) = rhs {
                    return lhsName == rhsName
                }
                return false
            }
        }
    }

    public let id: AnyHashable
    public let icon: Icon
    public let title: String
    /// `nil` hides the badge (the market across several collections reports no rarity).
    public let rarity: StarGift.UniqueGift.Attribute.Rarity?
    public let isNew: Bool
    public let onSaleCount: Int32?
    /// A formatted Gram amount shown on the right after the Gram glyph (a collection's floor price).
    public let tonPrice: String?
    /// A crafted model: the "select all crafted models" row selects these.
    public let isCrafted: Bool
    /// Shown under the title in place of the on-sale count.
    public let subtitle: String?

    public init(id: AnyHashable, icon: Icon, title: String, rarity: StarGift.UniqueGift.Attribute.Rarity?, isNew: Bool, onSaleCount: Int32?, tonPrice: String? = nil, isCrafted: Bool = false, subtitle: String? = nil) {
        self.id = id
        self.icon = icon
        self.title = title
        self.rarity = rarity
        self.isNew = isNew
        self.onSaleCount = onSaleCount
        self.tonPrice = tonPrice
        self.isCrafted = isCrafted
        self.subtitle = subtitle
    }
}

public enum GiftFilterSheetSelection: Equatable {
    case attributes(GiftMarketAttributeSelection<AnyHashable>)
    case collections(GiftMarketCollectionSelection)

    var isDefault: Bool {
        switch self {
        case let .attributes(selection):
            return selection.isEmpty
        case let .collections(selection):
            return selection.isAll
        }
    }

    func isSelected(_ id: AnyHashable) -> Bool {
        switch self {
        case let .attributes(selection):
            return selection.isSelected(id)
        case let .collections(selection):
            if let id = id.base as? Int64 {
                return selection.isSelected(id)
            }
            return false
        }
    }

    /// Returns `false` when the collection limit refused the change.
    mutating func toggle(_ id: AnyHashable) -> Bool {
        switch self {
        case var .attributes(selection):
            selection.toggle(id)
            self = .attributes(selection)
            return true
        case var .collections(selection):
            guard let id = id.base as? Int64 else {
                return true
            }
            let result = selection.toggle(id)
            self = .collections(selection)
            return result == .applied
        }
    }

    mutating func reset() {
        switch self {
        case var .attributes(selection):
            selection.reset()
            self = .attributes(selection)
        case var .collections(selection):
            selection.reset()
            self = .collections(selection)
        }
    }

    var limit: Int? {
        if case let .collections(selection) = self {
            return selection.limit
        }
        return nil
    }
}

private func formatPercentage(_ value: Float) -> String {
    return String(format: "%0.1f", value).replacingOccurrences(of: ".0", with: "").replacingOccurrences(of: ",0", with: "") + "%"
}

func giftFilterSheetRarityText(_ rarity: StarGift.UniqueGift.Attribute.Rarity, strings: PresentationStrings) -> (String, UIColor?) {
    switch rarity {
    case let .permille(value):
        if value == 0 {
            return ("<\(formatPercentage(0.1))", nil)
        } else {
            return (formatPercentage(Float(value) * 0.1), nil)
        }
    case .epic:
        return (strings.Gift_Attribute_Epic, UIColor(rgb: 0xaf52de))
    case .legendary:
        return (strings.Gift_Attribute_Legendary, UIColor(rgb: 0xd57e32))
    case .rare:
        return (strings.Gift_Attribute_Rare, UIColor(rgb: 0x25a3b9))
    case .uncommon:
        return (strings.Gift_Attribute_Uncommon, UIColor(rgb: 0x22b447))
    }
}

private final class GiftFilterSheetRowComponent: Component {
    let context: AccountContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let dateTimeFormat: PresentationDateTimeFormat
    let row: GiftFilterSheetRow
    let isSelected: Bool
    let hasSeparator: Bool
    let action: () -> Void

    init(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat, row: GiftFilterSheetRow, isSelected: Bool, hasSeparator: Bool, action: @escaping () -> Void) {
        self.context = context
        self.theme = theme
        self.strings = strings
        self.dateTimeFormat = dateTimeFormat
        self.row = row
        self.isSelected = isSelected
        self.hasSeparator = hasSeparator
        self.action = action
    }

    static func ==(lhs: GiftFilterSheetRowComponent, rhs: GiftFilterSheetRowComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.strings === rhs.strings && lhs.row == rhs.row && lhs.isSelected == rhs.isSelected && lhs.hasSeparator == rhs.hasSeparator
    }

    static let height: CGFloat = 64.0

    final class View: UIView {
        private let check = ComponentView<Empty>()
        private let icon = ComponentView<Empty>()
        private let backdropLayer = CAGradientLayer()
        private let title = ComponentView<Empty>()
        private let badge = ComponentView<Empty>()
        private let badgeBackground = SimpleLayer()
        private let subtitle = ComponentView<Empty>()
        private let price = ComponentView<Empty>()
        private let separator = SimpleLayer()

        private var component: GiftFilterSheetRowComponent?

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.backdropLayer.type = .radial
            self.backdropLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
            self.backdropLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
            self.backdropLayer.masksToBounds = true
            self.layer.addSublayer(self.backdropLayer)
            self.layer.addSublayer(self.badgeBackground)
            self.layer.addSublayer(self.separator)

            self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func tapped() {
            self.component?.action()
        }

        func update(component: GiftFilterSheetRowComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let previousComponent = self.component
            self.component = component
            let theme = component.theme
            let size = CGSize(width: availableSize.width, height: GiftFilterSheetRowComponent.height)

            let checkTheme = CheckComponent.Theme(
                backgroundColor: theme.list.itemCheckColors.fillColor,
                strokeColor: theme.list.itemCheckColors.foregroundColor,
                borderColor: theme.list.itemCheckColors.strokeColor,
                overlayBorder: false,
                hasInset: false,
                hasShadow: false
            )
            let checkSize = self.check.update(
                transition: previousComponent == nil ? .immediate : .easeInOut(duration: 0.2),
                component: AnyComponent(CheckComponent(theme: checkTheme, size: CGSize(width: 22.0, height: 22.0), selected: component.isSelected)),
                environment: {},
                containerSize: CGSize(width: 22.0, height: 22.0)
            )
            if let checkView = self.check.view {
                if checkView.superview == nil {
                    checkView.isUserInteractionEnabled = false
                    self.addSubview(checkView)
                }
                checkView.frame = CGRect(origin: CGPoint(x: 18.0, y: floorToScreenPixels((size.height - checkSize.height) / 2.0)), size: checkSize)
            }

            let iconFrame = CGRect(origin: CGPoint(x: 56.0, y: floorToScreenPixels((size.height - 40.0) / 2.0)), size: CGSize(width: 40.0, height: 40.0))
            switch component.row.icon {
            case let .bundleImage(name):
                self.backdropLayer.isHidden = true
                let iconSize = self.icon.update(
                    transition: .immediate,
                    component: AnyComponent(BundleIconComponent(name: name, tintColor: theme.list.itemPrimaryTextColor, maxSize: CGSize(width: 40.0, height: 40.0))),
                    environment: {},
                    containerSize: iconFrame.size
                )
                if let iconView = self.icon.view {
                    if iconView.superview == nil {
                        iconView.isUserInteractionEnabled = false
                        self.addSubview(iconView)
                    }
                    iconView.isHidden = false
                    iconView.frame = CGRect(origin: CGPoint(x: iconFrame.midX - iconSize.width / 2.0, y: iconFrame.midY - iconSize.height / 2.0), size: iconSize)
                }
            case let .backdrop(center, edge):
                self.backdropLayer.isHidden = false
                self.backdropLayer.colors = [UIColor(rgb: center).cgColor, UIColor(rgb: edge).cgColor]
                self.backdropLayer.frame = iconFrame
                self.backdropLayer.cornerRadius = iconFrame.width / 2.0
                self.icon.view?.isHidden = true
            case let .sticker(file), let .pattern(file):
                self.backdropLayer.isHidden = true
                let isPattern: Bool
                if case .pattern = component.row.icon {
                    isPattern = true
                } else {
                    isPattern = false
                }
                let iconSize = self.icon.update(
                    transition: .immediate,
                    component: AnyComponent(EmojiStatusComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        content: .animation(
                            content: .file(file: file),
                            size: CGSize(width: 40.0, height: 40.0),
                            placeholderColor: theme.list.mediaPlaceholderColor,
                            themeColor: isPattern ? theme.list.itemPrimaryTextColor : nil,
                            loopMode: .count(0)
                        ),
                        size: CGSize(width: isPattern ? 32.0 : 40.0, height: isPattern ? 32.0 : 40.0),
                        isVisibleForAnimations: false,
                        action: nil
                    )),
                    environment: {},
                    containerSize: iconFrame.size
                )
                if let iconView = self.icon.view {
                    if iconView.superview == nil {
                        iconView.isUserInteractionEnabled = false
                        self.addSubview(iconView)
                    }
                    iconView.isHidden = false
                    iconView.frame = CGRect(origin: CGPoint(x: iconFrame.midX - iconSize.width / 2.0, y: iconFrame.midY - iconSize.height / 2.0), size: iconSize)
                }
            }

            let textX: CGFloat = 112.0
            let rightInset: CGFloat = 16.0
            let subtitleText: String?
            if let subtitle = component.row.subtitle {
                subtitleText = subtitle
            } else if let onSaleCount = component.row.onSaleCount {
                subtitleText = component.strings.Gift_Store_Sheet_OnSale(onSaleCount)
            } else {
                subtitleText = nil
            }
            let hasSubtitle = subtitleText != nil

            var badgeText: String?
            var badgeColor = theme.list.itemAccentColor
            if component.row.isNew {
                badgeText = component.strings.Settings_New
            } else if let rarity = component.row.rarity {
                let (text, color) = giftFilterSheetRarityText(rarity, strings: component.strings)
                badgeText = text
                if let color {
                    badgeColor = color
                }
            }

            var badgeSize = CGSize()
            if let badgeText {
                badgeSize = self.badge.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: badgeText, font: Font.medium(12.0), textColor: badgeColor)))),
                    environment: {},
                    containerSize: CGSize(width: 120.0, height: 20.0)
                )
            }
            let badgeInsets = UIEdgeInsets(top: 3.0, left: 6.0, bottom: 3.0, right: 6.0)
            let badgeFullWidth = badgeText != nil ? badgeSize.width + badgeInsets.left + badgeInsets.right + 6.0 : 0.0

            var priceFullWidth: CGFloat = 0.0
            if let tonPrice = component.row.tonPrice {
                let priceText = NSMutableAttributedString(string: "💎\(tonPrice)", font: Font.regular(17.0), textColor: theme.list.itemPrimaryTextColor)
                let glyphRange = (priceText.string as NSString).range(of: "💎")
                priceText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: false)), range: glyphRange)
                priceText.addAttribute(.baselineOffset, value: 1.0, range: glyphRange)
                let priceSize = self.price.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextWithEntitiesComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        placeholderColor: theme.list.mediaPlaceholderColor,
                        text: .plain(priceText),
                        horizontalAlignment: .right,
                        maximumNumberOfLines: 1,
                        displaysAsynchronously: false
                    )),
                    environment: {},
                    containerSize: CGSize(width: 140.0, height: 30.0)
                )
                if let priceView = self.price.view {
                    if priceView.superview == nil {
                        priceView.isUserInteractionEnabled = false
                        self.addSubview(priceView)
                    }
                    priceView.isHidden = false
                    priceView.frame = CGRect(origin: CGPoint(x: size.width - rightInset - priceSize.width, y: floorToScreenPixels((size.height - priceSize.height) / 2.0)), size: priceSize)
                }
                priceFullWidth = priceSize.width + 8.0
            } else {
                self.price.view?.isHidden = true
            }

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.row.title, font: Font.regular(17.0), textColor: theme.list.itemPrimaryTextColor)), maximumNumberOfLines: 1)),
                environment: {},
                containerSize: CGSize(width: max(1.0, size.width - textX - rightInset - badgeFullWidth - priceFullWidth), height: 30.0)
            )
            let titleY = hasSubtitle ? 11.0 : floorToScreenPixels((size.height - titleSize.height) / 2.0)
            let titleFrame = CGRect(origin: CGPoint(x: textX, y: titleY), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    titleView.isUserInteractionEnabled = false
                    self.addSubview(titleView)
                }
                titleView.frame = titleFrame
            }

            if badgeText != nil, let badgeView = self.badge.view {
                if badgeView.superview == nil {
                    badgeView.isUserInteractionEnabled = false
                    self.addSubview(badgeView)
                }
                badgeView.isHidden = false
                let backgroundFrame = CGRect(origin: CGPoint(x: titleFrame.maxX + 6.0, y: titleFrame.midY - (badgeSize.height + badgeInsets.top + badgeInsets.bottom) / 2.0), size: CGSize(width: badgeSize.width + badgeInsets.left + badgeInsets.right, height: badgeSize.height + badgeInsets.top + badgeInsets.bottom))
                badgeView.frame = CGRect(origin: CGPoint(x: backgroundFrame.minX + badgeInsets.left, y: backgroundFrame.minY + badgeInsets.top), size: badgeSize)
                self.badgeBackground.isHidden = false
                self.badgeBackground.frame = backgroundFrame
                self.badgeBackground.cornerRadius = backgroundFrame.height / 2.0
                self.badgeBackground.backgroundColor = badgeColor.withMultipliedAlpha(0.1).cgColor
            } else {
                self.badge.view?.isHidden = true
                self.badgeBackground.isHidden = true
            }

            if let subtitleText {
                let subtitleSize = self.subtitle.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: subtitleText, font: Font.regular(15.0), textColor: theme.list.itemSecondaryTextColor)), maximumNumberOfLines: 1)),
                    environment: {},
                    containerSize: CGSize(width: max(1.0, size.width - textX - rightInset - priceFullWidth), height: 30.0)
                )
                if let subtitleView = self.subtitle.view {
                    if subtitleView.superview == nil {
                        subtitleView.isUserInteractionEnabled = false
                        self.addSubview(subtitleView)
                    }
                    subtitleView.isHidden = false
                    subtitleView.frame = CGRect(origin: CGPoint(x: textX, y: titleFrame.maxY + 1.0), size: subtitleSize)
                }
            } else {
                self.subtitle.view?.isHidden = true
            }

            self.separator.backgroundColor = theme.list.itemPlainSeparatorColor.cgColor
            self.separator.isHidden = !component.hasSeparator
            self.separator.frame = CGRect(origin: CGPoint(x: textX, y: size.height - UIScreenPixel), size: CGSize(width: size.width - textX, height: UIScreenPixel))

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

private final class GiftFilterSheetPillComponent: Component {
    let theme: PresentationTheme
    let icon: AnyComponent<Empty>
    let title: String

    init(theme: PresentationTheme, icon: AnyComponent<Empty>, title: String) {
        self.theme = theme
        self.icon = icon
        self.title = title
    }

    static func ==(lhs: GiftFilterSheetPillComponent, rhs: GiftFilterSheetPillComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.icon == rhs.icon && lhs.title == rhs.title
    }

    final class View: UIView {
        private let icon = ComponentView<Empty>()
        private let title = ComponentView<Empty>()

        func update(component: GiftFilterSheetPillComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let iconSize = self.icon.update(transition: .immediate, component: component.icon, environment: {}, containerSize: CGSize(width: 22.0, height: 22.0))
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.title, font: Font.medium(15.0), textColor: component.theme.list.itemPrimaryTextColor)))),
                environment: {},
                containerSize: availableSize
            )
            let height: CGFloat = 40.0
            let size = CGSize(width: 14.0 + iconSize.width + 6.0 + titleSize.width + 16.0, height: height)
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    iconView.isUserInteractionEnabled = false
                    self.addSubview(iconView)
                }
                iconView.frame = CGRect(origin: CGPoint(x: 14.0, y: floorToScreenPixels((height - iconSize.height) / 2.0)), size: iconSize)
            }
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    titleView.isUserInteractionEnabled = false
                    self.addSubview(titleView)
                }
                titleView.frame = CGRect(origin: CGPoint(x: 14.0 + iconSize.width + 6.0, y: floorToScreenPixels((height - titleSize.height) / 2.0)), size: titleSize)
            }
            self.backgroundColor = component.theme.list.itemModalBlocksBackgroundColor
            self.layer.cornerRadius = height / 2.0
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

final class GiftFilterSheetContent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let rows: [GiftFilterSheetRow]
    let externalState: GiftFilterSheetExternalState
    let boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>
    let limitReached: (Int) -> Void

    init(context: AccountContext, rows: [GiftFilterSheetRow], externalState: GiftFilterSheetExternalState, boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>, limitReached: @escaping (Int) -> Void) {
        self.context = context
        self.rows = rows
        self.externalState = externalState
        self.boundsUpdated = boundsUpdated
        self.limitReached = limitReached
    }

    static func ==(lhs: GiftFilterSheetContent, rhs: GiftFilterSheetContent) -> Bool {
        return lhs.context === rhs.context && lhs.rows == rhs.rows && lhs.externalState === rhs.externalState
    }

    final class View: UIView {
        private let searchBackground = SimpleLayer()
        private let searchIcon = ComponentView<Empty>()
        private let searchField = ComponentView<Empty>()
        private let searchFieldState = TextFieldComponent.ExternalState()
        private let searchPlaceholder = ComponentView<Empty>()
        private let searchClear = ComponentView<Empty>()

        private let resetPill = ComponentView<Empty>()
        private let selectAllPill = ComponentView<Empty>()

        private let listBackground = SimpleLayer()
        private var rowViews: [AnyHashable: ComponentView<Empty>] = [:]

        private var component: GiftFilterSheetContent?
        private var environment: EnvironmentType?
        private weak var state: EmptyComponentState?
        private var currentBounds: CGRect?
        private var listFrame = CGRect()
        private var visibleRows: [GiftFilterSheetRow] = []

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.layer.addSublayer(self.searchBackground)
            self.layer.addSublayer(self.listBackground)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func toggle(_ id: AnyHashable) {
            guard let component = self.component else {
                return
            }
            if !component.externalState.selection.toggle(id), let limit = component.externalState.selection.limit {
                component.limitReached(limit)
            }
            self.state?.updated(transition: .easeInOut(duration: 0.2))
        }

        private static let craftedRowId = AnyHashable("selectAllCrafted")

        private var craftedIds: [AnyHashable] {
            return self.component?.rows.filter(\.isCrafted).map(\.id) ?? []
        }

        private func areAllCraftedSelected() -> Bool {
            guard let component = self.component else {
                return false
            }
            let ids = self.craftedIds
            return !ids.isEmpty && ids.allSatisfy { component.externalState.selection.isSelected($0) }
        }

        /// Selects every crafted model, or clears them all when they all are selected already.
        private func toggleCrafted() {
            guard let component = self.component else {
                return
            }
            let allSelected = self.areAllCraftedSelected()
            for id in self.craftedIds where component.externalState.selection.isSelected(id) == allSelected {
                let _ = component.externalState.selection.toggle(id)
            }
            self.state?.updated(transition: .easeInOut(duration: 0.2))
        }

        private func updateRows(transition: ComponentTransition) {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            let visibleBounds = (self.currentBounds ?? CGRect(origin: .zero, size: CGSize(width: self.bounds.width, height: 1000.0))).insetBy(dx: 0.0, dy: -200.0)

            var validIds = Set<AnyHashable>()
            for (index, row) in self.visibleRows.enumerated() {
                let rowFrame = CGRect(origin: CGPoint(x: self.listFrame.minX, y: self.listFrame.minY + CGFloat(index) * GiftFilterSheetRowComponent.height), size: CGSize(width: self.listFrame.width, height: GiftFilterSheetRowComponent.height))
                guard rowFrame.intersects(visibleBounds) else {
                    continue
                }
                validIds.insert(row.id)

                var rowTransition = transition
                let rowView: ComponentView<Empty>
                if let current = self.rowViews[row.id] {
                    rowView = current
                } else {
                    rowTransition = .immediate
                    rowView = ComponentView()
                    self.rowViews[row.id] = rowView
                }
                let id = row.id
                let isCraftedRow = id == View.craftedRowId
                let _ = rowView.update(
                    transition: rowTransition,
                    component: AnyComponent(GiftFilterSheetRowComponent(
                        context: component.context,
                        theme: environment.theme,
                        strings: environment.strings,
                        dateTimeFormat: environment.dateTimeFormat,
                        row: row,
                        isSelected: isCraftedRow ? self.areAllCraftedSelected() : component.externalState.selection.isSelected(row.id),
                        hasSeparator: index != self.visibleRows.count - 1,
                        action: { [weak self] in
                            if isCraftedRow {
                                self?.toggleCrafted()
                            } else {
                                self?.toggle(id)
                            }
                        }
                    )),
                    environment: {},
                    containerSize: rowFrame.size
                )
                if let view = rowView.view {
                    if view.superview == nil {
                        self.addSubview(view)
                    }
                    rowTransition.setFrame(view: view, frame: rowFrame)
                }
            }
            for (id, rowView) in self.rowViews where !validIds.contains(id) {
                rowView.view?.removeFromSuperview()
                self.rowViews.removeValue(forKey: id)
            }
        }

        func update(component: GiftFilterSheetContent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let environment = environment[EnvironmentType.self].value
            if self.component == nil {
                component.boundsUpdated.connect { [weak self] update in
                    guard let self else {
                        return
                    }
                    self.currentBounds = update.bounds
                    self.updateRows(transition: .immediate)
                }
            }
            self.component = component
            self.environment = environment
            self.state = state
            let theme = environment.theme
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left

            var contentHeight: CGFloat = 76.0

            // Search field
            let searchFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: CGSize(width: availableSize.width - sideInset * 2.0, height: 44.0))
            self.searchBackground.backgroundColor = theme.rootController.navigationSearchBar.inputFillColor.cgColor
            self.searchBackground.cornerRadius = searchFrame.height / 2.0
            self.searchBackground.frame = searchFrame

            let searchIconSize = self.searchIcon.update(
                transition: .immediate,
                component: AnyComponent(BundleIconComponent(name: "Components/Search Bar/Loupe", tintColor: theme.rootController.navigationSearchBar.inputIconColor)),
                environment: {},
                containerSize: CGSize(width: 24.0, height: 24.0)
            )
            if let view = self.searchIcon.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                view.frame = CGRect(origin: CGPoint(x: searchFrame.minX + 14.0, y: searchFrame.midY - searchIconSize.height / 2.0), size: searchIconSize)
            }

            // TextFieldComponent starts its text 8pt past its left inset (2pt): the field sits 10pt left of where the
            // text and the placeholder start, so the cursor stands where the placeholder's first letter does.
            let fieldInset: CGFloat = 34.0
            self.searchField.parentState = state
            let searchFieldSize = self.searchField.update(
                transition: .immediate,
                component: AnyComponent(TextFieldComponent(
                    context: component.context,
                    theme: theme,
                    strings: environment.strings,
                    externalState: self.searchFieldState,
                    fontSize: 17.0,
                    textColor: theme.rootController.navigationSearchBar.inputTextColor,
                    accentColor: theme.list.itemAccentColor,
                    insets: UIEdgeInsets(top: 8.0, left: 2.0, bottom: 8.0, right: 2.0),
                    hideKeyboard: false,
                    customInputView: nil,
                    resetText: nil,
                    isOneLineWhenUnfocused: false,
                    emptyLineHandling: .notAllowed,
                    formatMenuAvailability: .none,
                    returnKeyType: .search,
                    lockedFormatAction: {},
                    present: { _ in },
                    paste: { _ in },
                    returnKeyAction: nil,
                    backspaceKeyAction: nil
                )),
                environment: {},
                containerSize: CGSize(width: searchFrame.width - fieldInset - 40.0, height: searchFrame.height)
            )
            let searchFieldFrame = CGRect(origin: CGPoint(x: searchFrame.minX + fieldInset, y: searchFrame.midY - searchFieldSize.height / 2.0), size: searchFieldSize)
            if let view = self.searchField.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                view.frame = searchFieldFrame
            }

            let placeholderSize = self.searchPlaceholder.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: environment.strings.Gift_Store_Search, font: Font.regular(17.0), textColor: theme.rootController.navigationSearchBar.inputPlaceholderTextColor)))),
                environment: {},
                containerSize: searchFrame.size
            )
            if let view = self.searchPlaceholder.view {
                if view.superview == nil {
                    view.isUserInteractionEnabled = false
                    self.addSubview(view)
                }
                view.frame = CGRect(origin: CGPoint(x: searchFieldFrame.minX + 10.0, y: searchFrame.midY - placeholderSize.height / 2.0), size: placeholderSize)
                view.isHidden = self.searchFieldState.hasText
            }

            let clearSize = self.searchClear.update(
                transition: .immediate,
                component: AnyComponent(Button(
                    content: AnyComponent(BundleIconComponent(name: "Components/Search Bar/Clear", tintColor: theme.rootController.navigationSearchBar.inputIconColor, maxSize: CGSize(width: 24.0, height: 24.0))),
                    action: { [weak self] in
                        if let fieldView = self?.searchField.view as? TextFieldComponent.View {
                            fieldView.updateText(NSAttributedString(), selectionRange: 0 ..< 0)
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: 30.0, height: 30.0)
            )
            if let view = self.searchClear.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                view.frame = CGRect(origin: CGPoint(x: searchFrame.maxX - clearSize.width - 10.0, y: searchFrame.midY - clearSize.height / 2.0), size: clearSize)
                view.isHidden = !self.searchFieldState.hasText
            }
            contentHeight += searchFrame.height + 16.0

            // Pills
            let isDefault = component.externalState.selection.isDefault
            let checkTheme = CheckComponent.Theme(
                backgroundColor: theme.list.itemPrimaryTextColor,
                strokeColor: theme.list.itemModalBlocksBackgroundColor,
                borderColor: theme.list.itemPrimaryTextColor,
                overlayBorder: false,
                hasInset: false,
                hasShadow: false
            )
            var pills: [(ComponentView<Empty>, CGSize)] = []
            if !isDefault {
                let resetSize = self.resetPill.update(
                    transition: .immediate,
                    component: AnyComponent(PlainButtonComponent(
                        content: AnyComponent(GiftFilterSheetPillComponent(
                            theme: theme,
                            icon: AnyComponent(BundleIconComponent(name: "Media Editor/Undo", tintColor: theme.list.itemPrimaryTextColor, maxSize: CGSize(width: 20.0, height: 20.0))),
                            title: environment.strings.Gift_Store_Sheet_Reset
                        )),
                        action: { [weak self] in
                            guard let self, let component = self.component else {
                                return
                            }
                            component.externalState.selection.reset()
                            self.state?.updated(transition: .easeInOut(duration: 0.2))
                        },
                        animateScale: false
                    )),
                    environment: {},
                    containerSize: CGSize(width: 200.0, height: 40.0)
                )
                pills.append((self.resetPill, resetSize))
            } else {
                self.resetPill.view?.removeFromSuperview()
            }
            let selectAllSize = self.selectAllPill.update(
                transition: .immediate,
                component: AnyComponent(PlainButtonComponent(
                    content: AnyComponent(GiftFilterSheetPillComponent(
                        theme: theme,
                        icon: AnyComponent(CheckComponent(theme: checkTheme, size: CGSize(width: 20.0, height: 20.0), selected: isDefault)),
                        title: environment.strings.Gift_Store_SelectAll
                    )),
                    action: { [weak self] in
                        guard let self, let component = self.component else {
                            return
                        }
                        component.externalState.selection.reset()
                        self.state?.updated(transition: .easeInOut(duration: 0.2))
                    },
                    animateScale: false
                )),
                environment: {},
                containerSize: CGSize(width: 200.0, height: 40.0)
            )
            pills.append((self.selectAllPill, selectAllSize))

            let pillSpacing: CGFloat = 10.0
            let pillsWidth = pills.reduce(0.0, { $0 + $1.1.width }) + pillSpacing * CGFloat(pills.count - 1)
            var pillX = floorToScreenPixels((availableSize.width - pillsWidth) / 2.0)
            for (pill, size) in pills {
                if let view = pill.view {
                    if view.superview == nil {
                        self.addSubview(view)
                    }
                    view.frame = CGRect(origin: CGPoint(x: pillX, y: contentHeight), size: size)
                }
                pillX += size.width + pillSpacing
            }
            contentHeight += 40.0 + 16.0

            // List
            let query = self.searchFieldState.text.string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if query.isEmpty {
                self.visibleRows = component.rows
                let craftedCount = component.rows.filter(\.isCrafted).count
                if craftedCount > 0 {
                    self.visibleRows.insert(GiftFilterSheetRow(
                        id: View.craftedRowId,
                        icon: .bundleImage("Premium/Craft/Anvil"),
                        title: environment.strings.Gift_Store_Sheet_SelectAllCrafted,
                        rarity: nil,
                        isNew: false,
                        onSaleCount: nil,
                        subtitle: environment.strings.Gift_Store_Sheet_CraftedModels(Int32(craftedCount))
                    ), at: 0)
                }
            } else {
                self.visibleRows = component.rows.filter { $0.title.lowercased().contains(query) }
            }
            self.listFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: CGSize(width: availableSize.width - sideInset * 2.0, height: CGFloat(self.visibleRows.count) * GiftFilterSheetRowComponent.height))
            self.listBackground.backgroundColor = theme.list.itemModalBlocksBackgroundColor.cgColor
            self.listBackground.cornerRadius = 26.0
            self.listBackground.frame = self.listFrame
            self.listBackground.isHidden = self.visibleRows.isEmpty
            self.updateRows(transition: transition)
            contentHeight += self.listFrame.height

            contentHeight += 52.0 + 30.0 + max(environment.safeInsets.bottom, 16.0)

            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The sheet's local edits: applied only by "Show Results".
final class GiftFilterSheetExternalState {
    var selection: GiftFilterSheetSelection

    init(selection: GiftFilterSheetSelection) {
        self.selection = selection
    }
}

private final class GiftFilterSheetContainerComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let title: String
    let rows: [GiftFilterSheetRow]
    let externalState: GiftFilterSheetExternalState
    let initialSelection: GiftFilterSheetSelection
    let apply: (GiftFilterSheetSelection) -> Void

    init(context: AccountContext, title: String, rows: [GiftFilterSheetRow], externalState: GiftFilterSheetExternalState, initialSelection: GiftFilterSheetSelection, apply: @escaping (GiftFilterSheetSelection) -> Void) {
        self.context = context
        self.title = title
        self.rows = rows
        self.externalState = externalState
        self.initialSelection = initialSelection
        self.apply = apply
    }

    static func ==(lhs: GiftFilterSheetContainerComponent, rhs: GiftFilterSheetContainerComponent) -> Bool {
        return lhs.context === rhs.context && lhs.title == rhs.title && lhs.rows == rhs.rows && lhs.externalState === rhs.externalState
    }

    static var body: Body {
        let sheet = Child(ResizableSheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)
        let boundsUpdated = ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>()

        return { context in
            let component = context.component
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller
            let theme = environment.theme

            let dismiss: (Bool) -> Void = { animated in
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }

            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(GiftFilterSheetContent(
                        context: component.context,
                        rows: component.rows,
                        externalState: component.externalState,
                        boundsUpdated: boundsUpdated,
                        limitReached: { limit in
                            guard let controller = controller() else {
                                return
                            }
                            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                            controller.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Gift_Market_CollectionsLimit(Int32(limit)), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                        }
                    )),
                    titleItem: AnyComponent(
                        MultilineTextComponent(text: .plain(NSAttributedString(string: component.title, font: Font.semibold(17.0), textColor: theme.actionSheet.primaryTextColor)))
                    ),
                    leftItem: AnyComponent(
                        GlassBarButtonComponent(
                            size: CGSize(width: 44.0, height: 44.0),
                            backgroundColor: nil,
                            isDark: theme.overallDarkAppearance,
                            state: .glass,
                            component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                                BundleIconComponent(name: "Navigation/Close", tintColor: theme.chat.inputPanel.panelControlColor)
                            )),
                            action: { _ in
                                dismiss(true)
                            }
                        )
                    ),
                    rightItem: nil,
                    bottomItem: AnyComponent(
                        ButtonComponent(
                            background: ButtonComponent.Background(
                                style: .glass,
                                color: theme.list.itemCheckColors.fillColor,
                                foreground: theme.list.itemCheckColors.foregroundColor,
                                pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                            ),
                            content: AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(
                                Text(text: environment.strings.Gift_Store_Sheet_ShowResults, font: Font.semibold(17.0), color: theme.list.itemCheckColors.foregroundColor)
                            )),
                            action: {
                                let selection = component.externalState.selection
                                if selection != component.initialSelection {
                                    component.apply(selection)
                                }
                                dismiss(true)
                            }
                        )
                    ),
                    backgroundColor: .color(theme.list.modalBlocksBackgroundColor),
                    isFullscreen: false,
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environment.statusBarHeight,
                        safeInsets: environment.safeInsets,
                        inputHeight: environment.inputHeight,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        screenSize: context.availableSize,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            dismiss(animated)
                        },
                        boundsUpdated: boundsUpdated
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )
            return context.availableSize
        }
    }
}

/// Picks models, backdrops, symbols or collections. Edits stay local until "Show Results"; the close button
/// discards them.
public final class GiftFilterSheetScreen: ViewControllerComponentContainer {
    public init(context: AccountContext, title: String, rows: [GiftFilterSheetRow], selection: GiftFilterSheetSelection, apply: @escaping (GiftFilterSheetSelection) -> Void) {
        super.init(
            context: context,
            component: GiftFilterSheetContainerComponent(
                context: context,
                title: title,
                rows: rows,
                externalState: GiftFilterSheetExternalState(selection: selection),
                initialSelection: selection,
                apply: apply
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )
        self.navigationPresentation = .flatModal
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

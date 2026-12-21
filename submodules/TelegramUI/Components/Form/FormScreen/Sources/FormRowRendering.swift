import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramUIPreferences
import MultilineTextComponent
import ListActionItemComponent
import ListItemSliderSelectorComponent

/// The list's text size for a row title or value. The same table as ItemListUI's `itemListBaseFontSize`, kept here
/// because the form screen must not depend on ItemListUI, which goes away when the last ItemList screen is ported.
func formBaseFontSize(_ fontSize: PresentationFontSize) -> CGFloat {
    switch fontSize {
    case .extraSmall:
        return 14.0
    case .small:
        return 15.0
    case .medium:
        return 16.0
    case .regular:
        return 17.0
    case .large:
        return 19.0
    case .extraLarge:
        return 23.0
    case .extraLargeX2:
        return 26.0
    }
}

/// The text size of section headers and footers (ItemListUI's `itemListBaseHeaderFontSize`).
func formHeaderFontSize(_ fontSize: PresentationFontSize) -> CGFloat {
    return floor(formBaseFontSize(fontSize) * 13.0 / 17.0)
}

/// One tinted image per icon and colour, so a row drawn again compares equal and keeps its views (`Image` compares
/// images by identity). Keyed weakly by the icon (by identity) and by the colour (by equality).
private let formTintedIcons = NSMapTable<UIImage, NSMapTable<UIColor, UIImage>>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

func formTintedIcon(_ icon: UIImage, color: UIColor) -> UIImage {
    let byColor: NSMapTable<UIColor, UIImage>
    if let current = formTintedIcons.object(forKey: icon) {
        byColor = current
    } else {
        byColor = NSMapTable<UIColor, UIImage>(keyOptions: .weakMemory, valueOptions: .strongMemory)
        formTintedIcons.setObject(byColor, forKey: icon)
    }
    if let tinted = byColor.object(forKey: color) {
        return tinted
    }
    let tinted = generateTintedImage(image: icon, color: color) ?? icon
    byColor.setObject(tinted, forKey: color)
    return tinted
}

/// ItemList faded a disabled switch row under the card's colour at 60%; what shows of the icon is this much.
let formDisabledIconAlpha: CGFloat = 0.4

/// One faded copy per icon (a disabled switch row's), so a row drawn again compares equal and keeps its views.
private let formFadedIcons = NSMapTable<UIImage, UIImage>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

func formFadedIcon(_ icon: UIImage) -> UIImage {
    if let faded = formFadedIcons.object(forKey: icon) {
        return faded
    }
    let format = UIGraphicsImageRendererFormat()
    format.scale = icon.scale
    format.opaque = false
    let faded = UIGraphicsImageRenderer(size: icon.size, format: format).image { _ in
        icon.draw(at: CGPoint(), blendMode: .normal, alpha: formDisabledIconAlpha)
    }
    formFadedIcons.setObject(faded, forKey: icon)
    return faded
}

/// Every row kind is drawn here, and only here, so a change to how rows look reaches every form screen at once.
///
/// A tap sends `.tap` and a switch `.toggle`, never calling the kind's own closures: the components compare equal
/// without their closures, so a row keeps the component it was first drawn with while only its closures change. The
/// list binds `event` to the row and runs the latest content's closures (`FormListView`).
func formRowComponent(_ kind: FormRowKind, theme: PresentationTheme, fontSize: PresentationFontSize, event: @escaping (FormBlockEvent) -> Void) -> AnyComponent<Empty> {
    let font = Font.regular(formBaseFontSize(fontSize))
    switch kind {
    case let .disclosure(disclosure):
        var leftIcon: ListActionItemComponent.LeftIcon?
        if let icon = disclosure.icon {
            leftIcon = .custom(AnyComponentWithIdentity(id: 0, component: AnyComponent(Image(image: icon, size: icon.size))), false)
        }
        // The value is drawn by the title component, which shares the width between the two as ItemList did; the
        // component's own value slot would be laid out over a long title. It ends where that slot's value ended.
        // A detail keeps the default alignment: the icon is centred in the row's first 60 pt, so on a taller row it stays
        // near the title (ItemList did that beside a multiline detail and centred it otherwise; the components' look).
        let accessibilityValue = [disclosure.value, disclosure.detail].filter { !$0.isEmpty }.joined(separator: ", ")
        // A badge is ItemList's `titleBadge` in the check colours, read after the title.
        let badge = disclosure.titleBadge.flatMap { text in
            return FormTitleComponent.Badge(text: text, textColor: theme.list.itemCheckColors.foregroundColor, fillColor: theme.list.itemCheckColors.fillColor)
        }
        let accessibilityLabel = disclosure.titleBadge.flatMap { "\(disclosure.title), \($0)" } ?? disclosure.title
        // A disabled row keeps its arrow and its row action (so it still reads as a button), greys its title and shows no
        // highlight; the list ignores its taps (ItemList's `enabled: false`).
        return AnyComponent(ListActionItemComponent(
            theme: theme,
            style: .glass,
            title: AnyComponent(FormTitleComponent(text: disclosure.title, font: font, color: disclosure.isEnabled ? theme.list.itemPrimaryTextColor : theme.list.itemDisabledTextColor, icon: disclosure.titleIcon, value: disclosure.value, valueColor: theme.list.itemSecondaryTextColor, detail: disclosure.detail, detailFont: Font.regular(floor(formBaseFontSize(fontSize) * 15.0 / 17.0)), detailColor: theme.list.itemSecondaryTextColor, badge: badge)),
            leftIcon: leftIcon,
            accessory: disclosure.action == nil ? nil : .arrow,
            action: disclosure.action == nil ? nil : { _ in
                event(.tap)
            },
            highlighting: disclosure.isEnabled ? .default : .disabled,
            accessibility: ComponentAccessibility(label: accessibilityLabel, value: accessibilityValue.isEmpty ? nil : accessibilityValue, traits: disclosure.isEnabled ? [] : .notEnabled)
        ))
    case let .action(formAction):
        let color: UIColor
        switch formAction.style {
        case .generic:
            color = theme.list.itemAccentColor
        case .destructive:
            color = theme.list.itemDestructiveColor
        case .disabled:
            color = theme.list.itemDisabledTextColor
        }
        // An icon sits in the form's icon slot; a disabled action's is tinted once per icon and colour.
        var leftIcon: ListActionItemComponent.LeftIcon?
        if let icon = formAction.icon {
            let image = formAction.style == .disabled ? formTintedIcon(icon, color: theme.list.itemDisabledTextColor) : icon
            leftIcon = .custom(AnyComponentWithIdentity(id: 0, component: AnyComponent(Image(image: image, size: icon.size))), false)
        }
        // Unguarded for `.disabled`, as ItemList's `selected()`: only the colour and the highlight differ.
        return AnyComponent(ListActionItemComponent(
            theme: theme,
            style: .glass,
            title: AnyComponent(FormTitleComponent(text: formAction.title, font: font, color: color, icon: nil)),
            leftIcon: leftIcon,
            accessory: nil,
            action: { _ in
                event(.tap)
            },
            highlighting: formAction.style == .disabled ? .disabled : .default,
            accessibility: ComponentAccessibility(label: formAction.title, traits: formAction.style == .disabled ? .notEnabled : [])
        ))
    case let .checkbox(checkbox):
        // The check is an empty image while unchecked, so the title stays at 62 either way; it is centred in the whole
        // row, which grows with the text size.
        return AnyComponent(ListActionItemComponent(
            theme: theme,
            style: .glass,
            title: AnyComponent(FormTitleComponent(text: checkbox.title, font: font, color: theme.list.itemPrimaryTextColor, icon: nil)),
            verticalAlignment: .middle,
            leftIcon: .custom(AnyComponentWithIdentity(id: "check", component: AnyComponent(Image(image: checkbox.isChecked ? PresentationResourcesItemList.checkIconImage(theme) : nil, size: CGSize(width: 12.0, height: 10.0)))), false),
            accessory: nil,
            action: { _ in
                event(.tap)
            },
            accessibility: ComponentAccessibility(label: checkbox.title, traits: checkbox.isChecked ? .selected : [])
        ))
    case let .toggle(toggle):
        // The value and traits are the component's switch defaults: VoiceOver reads "switch button, on".
        //
        // A `.regular` switch flips on a touch; its row does something only when the screen gives it an action, or, while
        // disabled, `activatedWhileDisabled` (the component then sends a touch on the switch to the row). A switch that
        // asks first never flips on a touch: the whole row is the target, and the list calls `updated(!isOn)`. A disabled
        // asking or locked switch's row does nothing.
        let accessory: ListActionItemComponent.Toggle
        let hasRowAction: Bool
        switch toggle.mode {
        case .regular:
            accessory = ListActionItemComponent.Toggle(style: .regular, isOn: toggle.isOn, isInteractive: true, isEnabled: toggle.isEnabled, action: { isOn in
                event(.toggle(isOn))
            })
            hasRowAction = toggle.isEnabled ? toggle.action != nil : toggle.activatedWhileDisabled != nil
        case .asksFirst:
            accessory = ListActionItemComponent.Toggle(style: .regular, isOn: toggle.isOn, isInteractive: false, isEnabled: toggle.isEnabled)
            hasRowAction = toggle.isEnabled
        case .locked:
            // The component's own lock (the new look wins over ItemList's lock icon); VoiceOver reads the row as a
            // button with no on/off, as the component reads its lock style.
            accessory = ListActionItemComponent.Toggle(style: .lock, isOn: toggle.isOn, isInteractive: false, isEnabled: toggle.isEnabled)
            hasRowAction = toggle.isEnabled
        }
        // A subtitle is one accent line under the title (ItemList's switch `text` in the accent colour); otherwise a detail
        // is secondary text on as many lines as it needs (ItemList's switch `text`). Either is read after the title.
        //
        // A disabled row reads as disabled as a whole, as a disabled disclosure or action does (ItemList faded the whole
        // row): the title and a subtitle in the disabled colour, the icon faded; a detail keeps its secondary colour.
        let underTitle: String
        let underTitleColor: UIColor
        let underTitleLines: Int
        if let subtitle = toggle.subtitle, !subtitle.isEmpty {
            underTitle = subtitle
            underTitleColor = toggle.isEnabled ? theme.list.itemAccentColor : theme.list.itemDisabledTextColor
            underTitleLines = 1
        } else {
            underTitle = toggle.detail ?? ""
            underTitleColor = theme.list.itemSecondaryTextColor
            underTitleLines = 0
        }
        var leftIcon: ListActionItemComponent.LeftIcon?
        if let icon = toggle.icon {
            let image = toggle.isEnabled ? icon : formFadedIcon(icon)
            leftIcon = .custom(AnyComponentWithIdentity(id: 0, component: AnyComponent(Image(image: image, size: icon.size))), false)
        }
        return AnyComponent(ListActionItemComponent(
            theme: theme,
            style: .glass,
            title: AnyComponent(FormTitleComponent(text: toggle.title, font: font, color: toggle.isEnabled ? theme.list.itemPrimaryTextColor : theme.list.itemDisabledTextColor, icon: nil, detail: underTitle, detailFont: Font.regular(floor(formBaseFontSize(fontSize) * 14.0 / 17.0)), detailColor: underTitleColor, detailMaximumNumberOfLines: underTitleLines)),
            leftIcon: leftIcon,
            accessory: .toggle(accessory),
            action: hasRowAction ? { _ in
                event(.tap)
            } : nil,
            highlighting: toggle.isEnabled ? .default : .disabled,
            accessibility: ComponentAccessibility(label: underTitle.isEmpty ? toggle.title : "\(toggle.title), \(underTitle)")
        ))
    case let .info(info):
        return AnyComponent(FormInfoComponent(info: info, theme: theme, fontSize: fontSize, closePressed: {
            event(.close)
        }))
    case let .slider(slider):
        // A native slider (iOS 26; the legacy one before it), which keeps a drag that starts on its thumb; its value
        // reports through `event`, so the list runs the latest content's `updated`.
        let content: ListItemSliderSelectorComponent.Content
        switch slider.content {
        case let .stops(labels, selectedIndex, markPositions):
            content = .discrete(ListItemSliderSelectorComponent.Discrete(
                values: labels,
                markPositions: markPositions,
                selectedIndex: max(0, min(selectedIndex, labels.count - 1)),
                title: slider.title,
                selectedIndexUpdated: { index in
                    event(.slider(.stop(index)))
                }
            ))
        case let .continuous(position, lowerBoundLabel, upperBoundLabel):
            content = .continuous(ListItemSliderSelectorComponent.Continuous(
                value: position,
                lowerBoundTitle: lowerBoundLabel,
                upperBoundTitle: upperBoundLabel,
                title: slider.title ?? "",
                valueUpdated: { position in
                    event(.slider(.position(position)))
                }
            ))
        }
        return AnyComponent(ListItemSliderSelectorComponent(
            theme: theme,
            content: content,
            preferNative: true,
            isEnabled: slider.isEnabled,
            accessibilityLabel: slider.accessibilityLabel
        ))
    case let .custom(component):
        return component
    }
}

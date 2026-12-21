import XCTest
import UIKit
import ComponentFlow
import TelegramPresentationData
import ListActionItemComponent
@testable import FormScreen

/// How a row kind is drawn (`formRowComponent`): action rows (ItemList's `ItemListActionItem`) and value rows (a
/// disclosure without an action, ItemList's `disclosureStyle: .none, action: nil`).
final class FormRowRenderingTests: XCTestCase {
    private let theme = defaultPresentationTheme

    private func item(_ kind: FormRowKind) -> ListActionItemComponent {
        return formRowComponent(kind, theme: self.theme, fontSize: .regular, event: { _ in }).wrapped as! ListActionItemComponent
    }

    private func titleColor(_ item: ListActionItemComponent) -> UIColor {
        return (item.title.wrapped as! FormTitleComponent).color
    }

    private func action(_ style: FormAction.Style) -> FormRowKind {
        return .action(FormAction(title: "Delete Downloaded", style: style, action: {}))
    }

    func test_anActionRowColoursItsTitleByStyle() {
        XCTAssertEqual(self.titleColor(self.item(self.action(.generic))), self.theme.list.itemAccentColor)
        XCTAssertEqual(self.titleColor(self.item(self.action(.destructive))), self.theme.list.itemDestructiveColor)
        XCTAssertEqual(self.titleColor(self.item(self.action(.disabled))), self.theme.list.itemDisabledTextColor)
    }

    func test_anActionRowHasNoArrow() {
        for style in [FormAction.Style.generic, .destructive, .disabled] {
            XCTAssertNil(self.item(self.action(style)).accessory, "\(style)")
        }
    }

    func test_aDisabledActionRowDoesNotHighlight() {
        XCTAssertEqual(self.item(self.action(.disabled)).highlighting, .disabled)
        XCTAssertEqual(self.item(self.action(.generic)).highlighting, .default)
        XCTAssertEqual(self.item(self.action(.destructive)).highlighting, .default)
    }

    func test_aValueRowWithoutActionHasNoArrowAndNoAction() {
        let item = self.item(.disclosure(FormDisclosure(title: "tinylid v9", value: "3.9 MB, downloaded", icon: nil, titleIcon: nil, action: nil)))
        XCTAssertNil(item.accessory)
        XCTAssertNil(item.action)
    }

    /// ItemList's `ItemListCheckboxItem` in its `.left` style: the check at the row's leading edge, shown only when the
    /// row is checked, centred on the row at every text size.
    func test_aCheckboxShowsTheCheckOnlyWhenChecked() {
        for isChecked in [true, false] {
            let item = self.item(.checkbox(FormCheckbox(title: "Visible", isChecked: isChecked, action: {})))
            guard case let .custom(icon, allowsInteraction)? = item.leftIcon else {
                return XCTFail("no custom left icon")
            }
            XCTAssertFalse(allowsInteraction)
            XCTAssertEqual(icon.id, AnyHashable("check"))
            let image = (icon.component.wrapped as! Image).image
            if isChecked {
                XCTAssertNotNil(image)
            } else {
                XCTAssertNil(image)
            }
            XCTAssertEqual(item.verticalAlignment, .middle)
            XCTAssertNil(item.accessory)
        }
    }

    /// A row that gains or loses its action must be redrawn (an arrow and a button, or neither), so equality sees it;
    /// two actions still compare equal, as the list runs the latest content's closure.
    private func toggle(of item: ListActionItemComponent) -> ListActionItemComponent.Toggle? {
        guard case let .toggle(toggle)? = item.accessory else {
            return nil
        }
        return toggle
    }

    private func switchRow(_ mode: FormToggle.Mode, isEnabled: Bool = true) -> FormRowKind {
        return .toggle(FormToggle(title: "Suggest Frequent Contacts", isOn: true, isEnabled: isEnabled, mode: mode, updated: { _ in }))
    }

    /// ItemList's `enableInteractiveChanges: false`: the switch never flips on a touch, and the row asks instead.
    func test_anAskingSwitchIsNotInteractiveAndItsRowIsTheTarget() {
        let item = self.item(self.switchRow(.asksFirst))
        let toggle = self.toggle(of: item)
        XCTAssertEqual(toggle?.isInteractive, false)
        XCTAssertEqual(toggle?.style, ListActionItemComponent.ToggleStyle.regular)
        XCTAssertNotNil(item.action)
    }

    func test_aDisabledAskingSwitchHasNoRowAction() {
        let item = self.item(self.switchRow(.asksFirst, isEnabled: false))
        XCTAssertNil(item.action)
        XCTAssertEqual(self.toggle(of: item)?.isEnabled, false)
    }

    func test_aRegularSwitchKeepsItsSwitchAndHasNoRowAction() {
        let item = self.item(self.switchRow(.regular))
        XCTAssertEqual(self.toggle(of: item)?.isInteractive, true)
        XCTAssertNil(item.action)
    }

    func test_toggleEqualityIgnoresClosuresButNotModeOrPresence() {
        func make(_ mode: FormToggle.Mode, action: (() -> Void)?) -> FormToggle {
            return FormToggle(title: "t", isOn: true, isEnabled: true, mode: mode, updated: { _ in }, action: action)
        }
        XCTAssertNotEqual(make(.regular, action: nil), make(.asksFirst, action: nil))
        XCTAssertNotEqual(make(.regular, action: nil), make(.regular, action: {}))
        XCTAssertEqual(make(.regular, action: {}), make(.regular, action: { _ = 1 }))
    }

    /// Archive's Automatically Archive for an account that may not set it: the component's lock, and the row reports.
    func test_aLockedSwitchUsesTheLockStyle() {
        let item = self.item(self.switchRow(.locked))
        let toggle = self.toggle(of: item)
        XCTAssertEqual(toggle?.style, ListActionItemComponent.ToggleStyle.lock)
        XCTAssertEqual(toggle?.isInteractive, false)
        XCTAssertNotNil(item.action)
    }

    /// Reactions' categories: the audience under the title, in the accent colour, on one line.
    func test_aSwitchSubtitleIsAnAccentLine() {
        let item = self.item(.toggle(FormToggle(title: "Reactions", isOn: true, isEnabled: true, subtitle: "From My Contacts", updated: { _ in }, action: {})))
        let title = item.title.wrapped as! FormTitleComponent
        XCTAssertEqual(title.detail, "From My Contacts")
        XCTAssertEqual(title.detailColor, self.theme.list.itemAccentColor)
        XCTAssertEqual(title.detailMaximumNumberOfLines, 1)
        XCTAssertEqual(title.detailFont?.pointSize, floor(formBaseFontSize(.regular) * 14.0 / 17.0))
        XCTAssertEqual(item.accessibility?.label, "Reactions, From My Contacts")
    }

    // MARK: - A switch's icon, detail and disabled tap (slice 3b)

    /// Power Saving's rows: a 30 pt settings icon in the form's icon slot.
    func test_aSwitchsIconIsItsLeftIcon() {
        let icon = self.makeIcon()
        let item = self.item(.toggle(FormToggle(title: "Autoplay Videos", isOn: true, isEnabled: true, icon: icon, updated: { _ in })))
        XCTAssertTrue(self.leftIconImage(item) === icon)
    }

    /// Power Saving's rows explain themselves under the title: secondary colour, as many lines as they need.
    func test_aSwitchDetailIsSecondaryAndUnlimited() {
        let detail = "Autoplay and loop videos and video messages in chats."
        let item = self.item(.toggle(FormToggle(title: "Autoplay Videos", isOn: true, isEnabled: true, detail: detail, updated: { _ in })))
        let title = item.title.wrapped as! FormTitleComponent
        XCTAssertEqual(title.detail, detail)
        XCTAssertEqual(title.detailColor, self.theme.list.itemSecondaryTextColor)
        XCTAssertEqual(title.detailMaximumNumberOfLines, 0)
        XCTAssertEqual(title.detailFont?.pointSize, floor(formBaseFontSize(.regular) * 14.0 / 17.0))
        XCTAssertEqual(item.accessibility?.label, "Autoplay Videos, \(detail)")

        // A subtitle wins: one accent line, as without a detail.
        let both = self.item(.toggle(FormToggle(title: "Reactions", isOn: true, isEnabled: true, subtitle: "From My Contacts", detail: detail, updated: { _ in })))
        let bothTitle = both.title.wrapped as! FormTitleComponent
        XCTAssertEqual(bothTitle.detail, "From My Contacts")
        XCTAssertEqual(bothTitle.detailColor, self.theme.list.itemAccentColor)
        XCTAssertEqual(bothTitle.detailMaximumNumberOfLines, 1)
    }

    /// Power Saving's rows while the battery threshold keeps the mode on: dimmed, no highlight, and the row tells why.
    func test_aDisabledSwitchWithATapActionHasARowActionAndNoHighlight() {
        let item = self.item(.toggle(FormToggle(title: "Autoplay Videos", isOn: true, isEnabled: false, updated: { _ in }, activatedWhileDisabled: {})))
        XCTAssertNotNil(item.action)
        XCTAssertEqual(item.highlighting, .disabled)
        XCTAssertEqual(self.toggle(of: item)?.isEnabled, false)

        let silent = self.item(.toggle(FormToggle(title: "Autoplay Videos", isOn: true, isEnabled: false, updated: { _ in })))
        XCTAssertNil(silent.action)
    }

    func test_switchEqualitySeesIconDetailAndTheDisabledTap() {
        let icon = self.makeIcon()
        func make(icon: UIImage? = nil, detail: String? = nil, disabledTap: (() -> Void)? = nil) -> FormToggle {
            return FormToggle(title: "t", isOn: true, isEnabled: false, icon: icon, detail: detail, updated: { _ in }, activatedWhileDisabled: disabledTap)
        }
        XCTAssertEqual(make(icon: icon), make(icon: icon))
        XCTAssertNotEqual(make(icon: icon), make(icon: self.makeIcon()))
        XCTAssertNotEqual(make(), make(detail: "d"))
        XCTAssertNotEqual(make(), make(disabledTap: {}))
        XCTAssertEqual(make(disabledTap: {}), make(disabledTap: { _ = 1 }))
    }

    func test_aDisclosureThatGainsAnActionIsNotEqual() {
        let valueRow = FormDisclosure(title: "Row", value: "v", icon: nil, titleIcon: nil, action: nil)
        let opening = FormDisclosure(title: "Row", value: "v", icon: nil, titleIcon: nil, action: {})
        let openingToo = FormDisclosure(title: "Row", value: "v", icon: nil, titleIcon: nil, action: {})
        XCTAssertNotEqual(valueRow, opening)
        XCTAssertEqual(opening, openingToo)
    }

    /// A disabled switch row reads as disabled as a whole, as a disabled disclosure or action does (ItemList faded the
    /// whole row): the title and an accent subtitle in the disabled colour, the icon faded (one copy per icon, so the
    /// row stays equal across updates); a detail keeps its secondary colour.
    func test_aDisabledSwitchRowGreysItsTitleSubtitleAndIcon() {
        let icon = self.makeIcon()
        let detail = "Autoplay and loop videos and video messages in chats."
        let kind = FormRowKind.toggle(FormToggle(title: "Autoplay Videos", isOn: false, isEnabled: false, icon: icon, detail: detail, updated: { _ in }, activatedWhileDisabled: {}))
        let first = self.item(kind)
        let second = self.item(kind)
        XCTAssertEqual(self.titleColor(first), self.theme.list.itemDisabledTextColor)
        XCTAssertEqual((first.title.wrapped as! FormTitleComponent).detailColor, self.theme.list.itemSecondaryTextColor)
        guard let firstImage = self.leftIconImage(first), let secondImage = self.leftIconImage(second) else {
            return XCTFail("a disabled switch has no icon")
        }
        XCTAssertFalse(firstImage === icon)
        XCTAssertTrue(firstImage === secondImage)
        XCTAssertTrue(first == second)
        XCTAssertEqual(firstImage.size, icon.size)
        XCTAssertEqual(self.centreAlpha(firstImage), 0.4, accuracy: 0.02)

        let subtitled = self.item(.toggle(FormToggle(title: "Reactions", isOn: false, isEnabled: false, subtitle: "From My Contacts", updated: { _ in })))
        XCTAssertEqual((subtitled.title.wrapped as! FormTitleComponent).detailColor, self.theme.list.itemDisabledTextColor)

        let enabled = self.item(.toggle(FormToggle(title: "Autoplay Videos", isOn: true, isEnabled: true, icon: icon, detail: detail, updated: { _ in })))
        XCTAssertEqual(self.titleColor(enabled), self.theme.list.itemPrimaryTextColor)
        XCTAssertTrue(self.leftIconImage(enabled) === icon)
    }

    private func centreAlpha(_ image: UIImage) -> CGFloat {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        UIGraphicsPushContext(context)
        image.draw(in: CGRect(x: -image.size.width / 2.0 + 0.5, y: -image.size.height / 2.0 + 0.5, width: image.size.width, height: image.size.height))
        UIGraphicsPopContext()
        return CGFloat(pixel[3]) / 255.0
    }

    /// ItemList's disclosure with `enabled: false` (Auto-Download's media types while it is off): the disabled title
    /// colour, the arrow kept, no highlight, read as a dimmed button.
    func test_aDisabledDisclosureIsGreyWithItsArrowAndNoHighlight() {
        func disclosure(_ isEnabled: Bool) -> FormDisclosure {
            return FormDisclosure(title: "Photos", value: "", detail: "On for all chats", icon: nil, titleIcon: nil, isEnabled: isEnabled, action: {})
        }
        let item = self.item(.disclosure(disclosure(false)))
        XCTAssertEqual(self.titleColor(item), self.theme.list.itemDisabledTextColor)
        guard case .arrow? = item.accessory else {
            return XCTFail("the arrow is gone")
        }
        XCTAssertEqual(item.highlighting, .disabled)
        XCTAssertTrue(item.accessibility?.traits.contains(.notEnabled) ?? false)
        XCTAssertNotNil(item.action)

        let enabled = self.item(.disclosure(disclosure(true)))
        XCTAssertEqual(self.titleColor(enabled), self.theme.list.itemPrimaryTextColor)
        XCTAssertEqual(enabled.highlighting, .default)
        XCTAssertFalse(enabled.accessibility?.traits.contains(.notEnabled) ?? false)

        XCTAssertNotEqual(disclosure(false), disclosure(true))
    }

    private func makeIcon() -> UIImage {
        return UIGraphicsImageRenderer(size: CGSize(width: 30.0, height: 30.0)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 30.0, height: 30.0))
        }
    }

    private func leftIconImage(_ item: ListActionItemComponent) -> UIImage? {
        guard case let .custom(icon, _)? = item.leftIcon else {
            return nil
        }
        return (icon.component.wrapped as? Image)?.image
    }

    /// Data and Storage's reset row has an icon, in the form's icon slot.
    func test_anActionsIconIsItsLeftIcon() {
        let icon = self.makeIcon()
        let item = self.item(.action(FormAction(title: "Reset Auto-Download Settings", style: .generic, icon: icon, action: {})))
        XCTAssertTrue(self.leftIconImage(item) === icon)
    }

    /// A disabled action's icon is tinted by the form, once per icon and colour: a row drawn again compares equal and
    /// keeps its views (`Image` compares images by identity).
    func test_aDisabledActionsIconIsTintedOnce() {
        let icon = self.makeIcon()
        let kind = FormRowKind.action(FormAction(title: "Reset Auto-Download Settings", style: .disabled, icon: icon, action: {}))
        let first = self.item(kind)
        let second = self.item(kind)
        guard let firstImage = self.leftIconImage(first), let secondImage = self.leftIconImage(second) else {
            return XCTFail("a disabled action has no icon")
        }
        XCTAssertFalse(firstImage === icon)
        XCTAssertTrue(firstImage === secondImage)
        XCTAssertTrue(first == second)
    }

    func test_actionEqualitySeesItsIcon() {
        let a = FormAction(title: "Reset", style: .generic, icon: self.makeIcon(), action: {})
        let b = FormAction(title: "Reset", style: .generic, icon: self.makeIcon(), action: {})
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a, FormAction(title: "Reset", style: .generic, icon: a.icon, action: { _ = 1 }))
    }

    /// A close that keeps its label keeps the card as it is, whatever its action; a close that comes or goes, or is
    /// renamed, redraws it.
    func test_infoEqualitySeesTheCloseButNotItsAction() {
        let a = FormInfo(title: "Turn ON Notifications", text: "Text", close: FormInfo.Close(accessibilityLabel: "Close", action: {}))
        let b = FormInfo(title: "Turn ON Notifications", text: "Text", close: FormInfo.Close(accessibilityLabel: "Close", action: { _ = 1 }))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, FormInfo(title: "Turn ON Notifications", text: "Text", close: nil))
        XCTAssertNotEqual(a, FormInfo(title: "Turn ON Notifications", text: "Text", close: FormInfo.Close(accessibilityLabel: "Dismiss", action: {})))
    }
}

import XCTest
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramUIPreferences
import ListActionItemComponent
import FormLayout
@testable import FormScreen

/// One header, row or footer of a form, with its slice of the card: corners and separator by position, spacing,
/// the components' glass insets, and what VoiceOver reads.
final class FormBlockComponentTests: XCTestCase {
    private let width: CGFloat = 393.0
    private let sideInsets = UIEdgeInsets(top: 0.0, left: 16.0, bottom: 0.0, right: 16.0)
    private let icon: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 30.0, height: 30.0)).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0.0, y: 0.0, width: 30.0, height: 30.0))
    }

    private func disclosure(_ title: String = "Blocked Users", value: String = "3", icon: UIImage? = nil) -> FormRow {
        return FormRow(id: AnyHashable("r"), tag: nil, kind: .disclosure(FormDisclosure(title: title, value: value, icon: icon, titleIcon: nil, action: {})))
    }

    private func component(_ content: FormBlockComponent.Content, spacingAbove: CGFloat = 0.0, spacingBelow: CGFloat = 0.0, fontSize: PresentationFontSize = .regular) -> FormBlockComponent {
        return FormBlockComponent(
            content: content,
            spacingAbove: spacingAbove,
            spacingBelow: spacingBelow,
            sideInsets: self.sideInsets,
            theme: defaultPresentationTheme,
            fontSize: fontSize,
            highlightChanged: { _ in },
            event: { _ in }
        )
    }

    private func render(_ host: ComponentView<Empty>, _ component: FormBlockComponent) -> (FormBlockComponent.View, CGSize) {
        let size = host.update(transition: .immediate, component: AnyComponent(component), environment: {}, containerSize: CGSize(width: self.width, height: 10000.0))
        let view = host.view as! FormBlockComponent.View
        view.frame = CGRect(origin: CGPoint(), size: size)
        view.layoutIfNeeded()
        return (view, size)
    }

    private func render(_ content: FormBlockComponent.Content, spacingAbove: CGFloat = 0.0, spacingBelow: CGFloat = 0.0, fontSize: PresentationFontSize = .regular) -> (ComponentView<Empty>, FormBlockComponent.View, CGSize) {
        let host = ComponentView<Empty>()
        let (view, size) = self.render(host, self.component(content, spacingAbove: spacingAbove, spacingBelow: spacingBelow, fontSize: fontSize))
        return (host, view, size)
    }

    func test_cardCornersFollowPosition() {
        let (h1, single, _) = self.render(.row(self.disclosure(), .single))
        XCTAssertEqual(single.cardView.layer.cornerRadius, 26.0)
        XCTAssertEqual(single.cardView.layer.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner])

        let (h2, top, _) = self.render(.row(self.disclosure(), .top))
        XCTAssertEqual(top.cardView.layer.cornerRadius, 26.0)
        XCTAssertEqual(top.cardView.layer.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner])

        let (h3, bottom, _) = self.render(.row(self.disclosure(), .bottom))
        XCTAssertEqual(bottom.cardView.layer.cornerRadius, 26.0)
        XCTAssertEqual(bottom.cardView.layer.maskedCorners, [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])

        let (h4, middle, _) = self.render(.row(self.disclosure(), .middle))
        XCTAssertEqual(middle.cardView.layer.cornerRadius, 0.0)
        withExtendedLifetime([h1, h2, h3, h4]) {}
    }

    func test_separatorOnlyAboveAnotherRow() {
        for position in [FormCardPosition.top, .middle] {
            let (host, view, _) = self.render(.row(self.disclosure(), position))
            let card = view.cardView.bounds
            XCTAssertFalse(view.separatorLayer.isHidden, "\(position)")
            XCTAssertEqual(view.separatorLayer.frame.maxX, card.width - 16.0, accuracy: 0.001, "\(position)")
            XCTAssertEqual(view.separatorLayer.frame.height, UIScreenPixel, "\(position)")
            XCTAssertEqual(view.separatorLayer.frame.maxY, card.height, accuracy: 0.001, "\(position)")
            withExtendedLifetime(host) {}
        }
        for position in [FormCardPosition.bottom, .single] {
            let (host, view, _) = self.render(.row(self.disclosure(), position))
            XCTAssertTrue(view.separatorLayer.isHidden, "\(position)")
            withExtendedLifetime(host) {}
        }
    }

    func test_separatorInsetFollowsLeadingIcon() {
        // ListActionItemComponent's glass values: text after a leading icon at 62, without one at 16.
        let (h1, withIcon, _) = self.render(.row(self.disclosure(icon: self.icon), .top))
        XCTAssertEqual(withIcon.separatorLayer.frame.minX, 62.0, accuracy: 0.001)
        let (h2, withoutIcon, _) = self.render(.row(self.disclosure(), .top))
        XCTAssertEqual(withoutIcon.separatorLayer.frame.minX, 16.0, accuracy: 0.001)
        withExtendedLifetime([h1, h2]) {}
    }

    func test_blockHeightIncludesSpacing() {
        let (host, view, size) = self.render(.row(self.disclosure(), .single), spacingAbove: 7.0, spacingBelow: 35.0)
        XCTAssertGreaterThanOrEqual(view.cardView.bounds.height, 52.0)
        XCTAssertEqual(size.height, 7.0 + view.cardView.bounds.height + 35.0, accuracy: 0.001)
        XCTAssertEqual(view.cardView.frame, CGRect(x: 16.0, y: 7.0, width: self.width - 32.0, height: view.cardView.bounds.height))
        withExtendedLifetime(host) {}
    }

    func test_textBlocksInsetBy16() {
        let (host, view, size) = self.render(.header("PRIVACY"), spacingAbove: 31.0)
        guard let textView = view.textView else {
            XCTFail("no text view")
            return
        }
        XCTAssertEqual(textView.frame.minX, 32.0, accuracy: 0.001)
        XCTAssertEqual(textView.frame.minY, 31.0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(textView.frame.maxX, self.width - 32.0 + 0.001)
        XCTAssertEqual(size.height, 31.0 + textView.frame.height, accuracy: 0.001)
        withExtendedLifetime(host) {}
    }

    /// A string at `font` whose one-line width lies in `range`, built from wide and then narrow glyphs.
    private func text(width range: ClosedRange<CGFloat>, font: UIFont) -> (String, CGFloat) {
        func measure(_ string: String) -> CGFloat {
            return ceil(NSAttributedString(string: string, attributes: [.font: font]).size().width)
        }
        var string = "A"
        for glyph in ["W", "a", "i"] {
            while measure(string + glyph) <= range.upperBound {
                string += glyph
            }
        }
        let width = measure(string)
        XCTAssertTrue(range.contains(width), "no string fits \(range): \(width)")
        return (string, width)
    }

    /// ItemList's header text is laid out in the list's width less its side insets and 20 (`ItemListSectionHeaderItem`),
    /// so a header that fits there must not be cut here. The card is 361 wide: room for 341, not 329.
    func test_headerTakesItemListsWidth() {
        let cardWidth = self.width - self.sideInsets.left - self.sideInsets.right
        let (header, naturalWidth) = self.text(width: (cardWidth - 31.0) ... (cardWidth - 21.0), font: Font.regular(13.0))
        let (host, view, _) = self.render(.header(header))
        guard let textView = view.textView else {
            XCTFail("no text view")
            return
        }
        XCTAssertGreaterThanOrEqual(textView.frame.width, naturalWidth - 0.5)
        withExtendedLifetime(host) {}
    }

    /// ItemList's footer text is laid out in the list's width less its side insets and 30 (`ItemListTextItem`), so a
    /// footer line that fits there must not wrap here.
    func test_footerTakesItemListsWidth() {
        let cardWidth = self.width - self.sideInsets.left - self.sideInsets.right
        let (footer, _) = self.text(width: (cardWidth - 31.5) ... (cardWidth - 30.0), font: Font.regular(13.0))
        let (oneLineHost, oneLineView, _) = self.render(.footer(.plain("A"), hasLinkAction: false))
        let (host, view, _) = self.render(.footer(.plain(footer), hasLinkAction: false))
        guard let oneLine = oneLineView.textView, let textView = view.textView else {
            XCTFail("no text view")
            return
        }
        XCTAssertEqual(textView.frame.height, oneLine.frame.height, accuracy: 0.5)
        withExtendedLifetime((host, oneLineHost)) {}
    }

    func test_disclosureAccessibility() {
        let (host, view, _) = self.render(.row(self.disclosure(), .single))
        guard let rowView = view.rowView else {
            XCTFail("no row view")
            return
        }
        XCTAssertEqual(rowView.accessibilityLabel, "Blocked Users")
        XCTAssertEqual(rowView.accessibilityValue, "3")
        XCTAssertTrue(rowView.accessibilityTraits.contains(.button))
        withExtendedLifetime(host) {}
    }

    private func titleTextFrame(_ view: FormBlockComponent.View) -> CGRect? {
        func find(_ view: UIView) -> FormTitleComponent.View? {
            if let view = view as? FormTitleComponent.View {
                return view
            }
            for subview in view.subviews {
                if let result = find(subview) {
                    return result
                }
            }
            return nil
        }
        guard let rowView = view.rowView, let titleView = find(rowView), let textView = titleView.subviews.first else {
            return nil
        }
        return textView.convert(textView.bounds, to: view)
    }

    /// Where a row's value ends: the card's right edge less the arrow's 30 (`ListActionItemComponent`).
    private var valueMaxX: CGFloat {
        return self.width - self.sideInsets.right - 30.0
    }

    /// ItemList lays a row's title out first and gives the value what is left, 10 pt after the title
    /// (`itemListDisclosureLabelConstrainedWidth`): at large text sizes the value shortens, the title is never covered.
    func test_longTitleLeavesTheValueWhatIsLeft() {
        let (host, view, _) = self.render(.row(self.disclosure(String(repeating: "W", count: 14), value: "Nobody (+1)"), .single))
        guard let titleFrame = self.titleTextFrame(view), let valueView = view.valueView else {
            XCTFail("no title or value")
            return
        }
        let valueFrame = valueView.convert(valueView.bounds, to: view)
        XCTAssertGreaterThanOrEqual(valueFrame.minX, titleFrame.maxX + 10.0 - 0.5)
        XCTAssertEqual(valueFrame.maxX, self.valueMaxX, accuracy: 0.5)
        withExtendedLifetime(host) {}
    }

    func test_shortTitleKeepsTheWholeValueAtTheSameEnd() {
        let (host, view, _) = self.render(.row(self.disclosure("Blocked Users", value: "Nobody (+1)"), .single))
        guard let titleFrame = self.titleTextFrame(view), let valueView = view.valueView else {
            XCTFail("no title or value")
            return
        }
        let valueFrame = valueView.convert(valueView.bounds, to: view)
        let naturalWidth = ceil(NSAttributedString(string: "Nobody (+1)", attributes: [.font: Font.regular(17.0)]).size().width)
        XCTAssertEqual(valueFrame.width, naturalWidth, accuracy: 1.0)
        XCTAssertEqual(valueFrame.maxX, self.valueMaxX, accuracy: 0.5)
        XCTAssertGreaterThan(valueFrame.minX, titleFrame.maxX + 10.0)
        withExtendedLifetime(host) {}
    }

    /// With no room left after the title, ItemList shows no value.
    func test_titleFillingTheRowDropsTheValue() {
        let (host, view, _) = self.render(.row(self.disclosure(String(repeating: "W", count: 40), value: "On"), .single))
        XCTAssertNil(view.valueView)
        if let titleFrame = self.titleTextFrame(view) {
            XCTAssertLessThanOrEqual(titleFrame.maxX, self.valueMaxX + 0.5)
        } else {
            XCTFail("no title")
        }
        withExtendedLifetime(host) {}
    }

    func test_emptyValueHasNoAccessibilityValue() {
        let (host, view, _) = self.render(.row(self.disclosure(value: ""), .single))
        XCTAssertNil(view.rowView?.accessibilityValue)
        XCTAssertNil(view.valueView)
        withExtendedLifetime(host) {}
    }

    func test_toggleAccessibilityLabel() {
        let row = FormRow(id: AnyHashable("t"), tag: nil, kind: .toggle(FormToggle(title: "Archive and Mute", isOn: true, isEnabled: true, updated: { _ in })))
        let (host, view, _) = self.render(.row(row, .single))
        XCTAssertEqual(view.rowView?.accessibilityLabel, "Archive and Mute")
        withExtendedLifetime(host) {}
    }

    func test_headerAccessibility() {
        let (host, view, _) = self.render(.header("PRIVACY"))
        XCTAssertTrue(view.isAccessibilityElement)
        XCTAssertEqual(view.accessibilityLabel, "PRIVACY")
        XCTAssertEqual(view.accessibilityTraits, [.staticText, .header])
        withExtendedLifetime(host) {}
    }

    func test_footerAccessibility() {
        let (host, view, _) = self.render(.footer(.markdown("You can **restrict** this."), hasLinkAction: false))
        XCTAssertTrue(view.isAccessibilityElement)
        XCTAssertEqual(view.accessibilityLabel, "You can restrict this.")
        XCTAssertEqual(view.accessibilityTraits, .staticText)
        withExtendedLifetime(host) {}
    }

    func test_highlightAndSeparatorStateSurviveUpdate() {
        let host = ComponentView<Empty>()
        let (view, _) = self.render(host, self.component(.row(self.disclosure(value: "3"), .top)))
        view.setHighlightShown(true, transition: .immediate)
        view.setSeparatorHidden(true, transition: .immediate)
        let (updated, _) = self.render(host, self.component(.row(self.disclosure(value: "4"), .top)))
        XCTAssertTrue(updated === view)
        XCTAssertTrue(updated.isHighlightShown)
        XCTAssertEqual(updated.separatorLayer.opacity, 0.0)
    }

    func test_focusFlashUsesTheSearchColourAndPressTheHighlightColour() {
        // ItemList flashes a focused row in itemSearchHighlightColor and highlights a pressed one in
        // itemHighlightedBackgroundColor (ItemListDisclosureItem.swift:646-647).
        let (host, view, _) = self.render(.row(self.disclosure(), .single))
        view.setHighlightShown(true, style: .focus, transition: .immediate)
        XCTAssertEqual(view.highlightLayer.backgroundColor, defaultPresentationTheme.list.itemSearchHighlightColor.cgColor)
        view.setHighlightShown(true, style: .press, transition: .immediate)
        XCTAssertEqual(view.highlightLayer.backgroundColor, defaultPresentationTheme.list.itemHighlightedBackgroundColor.cgColor)
        withExtendedLifetime(host) {}
    }

    /// One block view can show rows of different components: a row id whose kind changes, or a view CoreList moves to
    /// another row. A component's view is only ever updated by its own component type.
    func test_aRowOfAnotherComponentTypeReplacesTheRowView() {
        let host = ComponentView<Empty>()
        let (view, _) = self.render(host, self.component(.row(self.disclosure(), .single)))
        let disclosureView = view.rowView

        let custom = FormRow(id: AnyHashable("r"), tag: nil, kind: .custom(AnyComponent(Rectangle(color: .red, height: 44.0))))
        let (customView, size) = self.render(host, self.component(.row(custom, .single)))
        XCTAssertFalse(customView.rowView === disclosureView)
        XCTAssertEqual(size.height, 44.0, accuracy: 0.001)
        XCTAssertNil(disclosureView?.superview)

        let (backView, _) = self.render(host, self.component(.row(self.disclosure(), .single)))
        XCTAssertNotNil(backView.valueView)
        withExtendedLifetime(host) {}
    }

    func test_equalityIgnoresClosures() {
        let a = FormDisclosure(title: "A", value: "1", icon: nil, titleIcon: nil, action: {})
        let b = FormDisclosure(title: "A", value: "1", icon: nil, titleIcon: nil, action: { print("other") })
        let c = FormDisclosure(title: "A", value: "2", icon: nil, titleIcon: nil, action: {})
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        let t1 = FormToggle(title: "T", isOn: true, isEnabled: true, updated: { _ in })
        let t2 = FormToggle(title: "T", isOn: true, isEnabled: true, updated: { _ in print("other") })
        XCTAssertEqual(t1, t2)
        XCTAssertNotEqual(t1, FormToggle(title: "T", isOn: false, isEnabled: true, updated: { _ in }))
    }

    // MARK: - Checkbox rows (ItemList's `ItemListCheckboxItem`, `.left` style)

    private func checkbox(_ isChecked: Bool) -> FormRow {
        return FormRow(id: AnyHashable("c"), tag: nil, kind: .checkbox(FormCheckbox(title: "Visible", isChecked: isChecked, action: {})))
    }

    private func views(in view: UIView, sized size: CGSize) -> [UIView] {
        var result: [UIView] = []
        if view.bounds.size == size {
            result.append(view)
        }
        for subview in view.subviews {
            result.append(contentsOf: self.views(in: subview, sized: size))
        }
        return result
    }

    /// The title starts where an icon row's does, checked or not: the check's column is kept empty when unchecked.
    func test_aCheckboxKeepsItsTitleAt62() {
        for isChecked in [true, false] {
            let (_, view, _) = self.render(.row(self.checkbox(isChecked), .single))
            guard let frame = self.titleTextFrame(view) else {
                return XCTFail("no title")
            }
            XCTAssertEqual(frame.minX, self.sideInsets.left + 62.0, accuracy: 0.5, "checked: \(isChecked)")
        }
    }

    func test_aCheckboxSeparatorStartsAt62() {
        let (_, view, _) = self.render(.row(self.checkbox(true), .top))
        XCTAssertEqual(view.separatorLayer.frame.minX, 62.0, accuracy: 0.5)
    }

    func test_aCheckboxCentresItsCheckAtTheLargestTextSize() {
        let (_, view, _) = self.render(.row(self.checkbox(true), .single), fontSize: .extraLargeX2)
        guard let rowView = view.rowView, let check = self.views(in: rowView, sized: CGSize(width: 12.0, height: 10.0)).first else {
            return XCTFail("no 12 x 10 check")
        }
        let checkFrame = check.convert(check.bounds, to: view)
        XCTAssertEqual(checkFrame.midY, view.cardView.frame.midY, accuracy: 1.0)
    }

    func test_aCheckedCheckboxReadsSelected() {
        let (_, checked, _) = self.render(.row(self.checkbox(true), .single))
        guard let checkedRow = checked.rowView else {
            return XCTFail("no row")
        }
        XCTAssertTrue(checkedRow.accessibilityTraits.contains(.selected))
        XCTAssertTrue(checkedRow.accessibilityTraits.contains(.button))

        let (_, unchecked, _) = self.render(.row(self.checkbox(false), .single))
        guard let uncheckedRow = unchecked.rowView else {
            return XCTFail("no row")
        }
        XCTAssertFalse(uncheckedRow.accessibilityTraits.contains(.selected))
    }

    // MARK: - Detail text (ItemList's `.multilineDetailText` label: Log Out options)

    private let longDetail = String(repeating: "Log in to a second account. ", count: 8)

    private func detailed(_ detail: String, value: String = "", icon: UIImage? = nil) -> FormRow {
        return FormRow(id: AnyHashable("r"), tag: nil, kind: .disclosure(FormDisclosure(title: "Add another account", value: value, detail: detail, icon: icon, titleIcon: nil, action: {})))
    }

    private func titleComponentView(_ view: FormBlockComponent.View) -> FormTitleComponent.View? {
        func find(_ view: UIView) -> FormTitleComponent.View? {
            if let view = view as? FormTitleComponent.View {
                return view
            }
            for subview in view.subviews {
                if let result = find(subview) {
                    return result
                }
            }
            return nil
        }
        return view.rowView.flatMap(find)
    }

    func test_aDetailLiesUnderTheTitleOnAsManyLinesAsItNeeds() {
        for fontSize in [PresentationFontSize.regular, .extraLargeX2] {
            let (h1, view, size) = self.render(.row(self.detailed(self.longDetail), .single), fontSize: fontSize)
            let (h2, _, plainSize) = self.render(.row(self.detailed(""), .single), fontSize: fontSize)
            guard let titleComponentView = self.titleComponentView(view), let titleView = titleComponentView.subviews.first, let detailView = titleComponentView.detailView else {
                XCTFail("no title or detail at \(fontSize)")
                continue
            }
            XCTAssertEqual(detailView.frame.minY, titleView.frame.maxY + 2.0, accuracy: 0.5, "\(fontSize)")
            let detailFont = Font.regular(floor(formBaseFontSize(fontSize) * 15.0 / 17.0))
            XCTAssertGreaterThan(detailView.frame.height, detailFont.lineHeight * 1.5, "\(fontSize)")
            XCTAssertGreaterThan(size.height, plainSize.height, "\(fontSize)")
            withExtendedLifetime((h1, h2)) {}
        }
    }

    /// Power Saving's rows at the largest text size: the detail wraps under the title, the row grows with it, and it
    /// stays clear of the switch.
    func test_aSwitchDetailWrapsAndGrowsTheRow() {
        let icon = UIGraphicsImageRenderer(size: CGSize(width: 30.0, height: 30.0)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 30.0, height: 30.0))
        }
        let detail = String(String(repeating: "Autoplay and loop videos. ", count: 8).prefix(200))
        func row(_ detail: String?) -> FormRow {
            return FormRow(id: AnyHashable("r"), tag: nil, kind: .toggle(FormToggle(title: "Autoplay Videos", isOn: true, isEnabled: true, icon: icon, detail: detail, updated: { _ in })))
        }
        func firstSwitch(_ view: UIView) -> UISwitch? {
            if let view = view as? UISwitch {
                return view
            }
            for subview in view.subviews {
                if let result = firstSwitch(subview) {
                    return result
                }
            }
            return nil
        }
        let (h1, view, size) = self.render(.row(row(detail), .single), fontSize: .extraLargeX2)
        let (h2, _, plainSize) = self.render(.row(row(nil), .single), fontSize: .extraLargeX2)
        guard let rowView = view.rowView, let detailView = self.titleComponentView(view)?.detailView, let switchView = firstSwitch(rowView) else {
            return XCTFail("no detail or switch")
        }
        let lineHeight = Font.regular(floor(formBaseFontSize(.extraLargeX2) * 14.0 / 17.0)).lineHeight
        XCTAssertGreaterThan(size.height - plainSize.height, 2.0 * lineHeight)
        XCTAssertLessThanOrEqual(detailView.convert(detailView.bounds, to: rowView).maxX, switchView.convert(switchView.bounds, to: rowView).minX)
        withExtendedLifetime((h1, h2)) {}
    }

    /// Notifications' categories: beside a detail the value is centred on the row, on the arrow's line (the arrow is
    /// centred in the row, `ListActionItemComponent`), as the old screens' value was, not on the title's line.
    func test_aValueBesideADetailIsCentredOnTheRow() {
        for fontSize in [PresentationFontSize.regular, .extraLargeX2] {
            let row = FormRow(id: AnyHashable("r"), tag: nil, kind: .disclosure(FormDisclosure(title: "Private Chats", value: "On", detail: "18 exceptions", icon: nil, titleIcon: nil, action: {})))
            let (host, view, _) = self.render(.row(row, .single), fontSize: fontSize)
            guard let rowView = view.rowView, let valueView = view.valueView else {
                XCTFail("no row or value at \(fontSize)")
                continue
            }
            let valueFrame = valueView.convert(valueView.bounds, to: rowView)
            XCTAssertEqual(valueFrame.midY, rowView.bounds.midY, accuracy: 1.0, "\(fontSize)")
            withExtendedLifetime(host) {}
        }
    }

    /// The old item narrowed its subtitle by the value's width: a long detail wraps short of the value, never under it.
    func test_aDetailStopsShortOfTheValue() {
        let (host, view, _) = self.render(.row(self.detailed(self.longDetail, value: "On"), .single))
        guard let titleComponentView = self.titleComponentView(view), let detailView = titleComponentView.detailView, let valueView = view.valueView else {
            return XCTFail("no detail or value")
        }
        let detailFrame = detailView.convert(detailView.bounds, to: view)
        let valueFrame = valueView.convert(valueView.bounds, to: view)
        XCTAssertLessThanOrEqual(detailFrame.maxX, valueFrame.minX - 10.0 + 0.5)
        withExtendedLifetime(host) {}
    }

    func test_aDetailIsReadAsTheValue() {
        let (host, view, _) = self.render(.row(self.detailed("Log in to a second account."), .single))
        XCTAssertEqual(view.rowView?.accessibilityValue, "Log in to a second account.")
        withExtendedLifetime(host) {}
    }

    /// Ledger ruling (Task 1): ItemList keeps a detail row's icon level with the title, 14 pt below the row's top in the
    /// Log Out rows; the component's default alignment centres it in the first 60 pt (15).
    func test_aDetailRowKeepsItsIconLevelWithTheTitle() {
        let (host, view, _) = self.render(.row(self.detailed(self.longDetail, icon: self.icon), .single))
        guard let rowView = view.rowView, let iconView = self.views(in: rowView, sized: CGSize(width: 30.0, height: 30.0)).first else {
            return XCTFail("no 30 x 30 icon")
        }
        XCTAssertGreaterThan(view.cardView.frame.height, 60.0)
        let iconFrame = iconView.convert(iconView.bounds, to: view)
        XCTAssertEqual(iconFrame.minY - view.cardView.frame.minY, 15.0, accuracy: 1.0)
        withExtendedLifetime(host) {}
    }

    /// Notifications' footer link is `[iOS Settings]()`: its target is empty, and it is still a link, for the tap and
    /// for VoiceOver alike (both look links up here).
    func test_anEmptyLinkTargetIsStillALink() {
        func targets(_ hasLinkAction: Bool) -> [String: String?] {
            let text = formFooterText(.markdown("Turn it on in [iOS Settings]()."), hasLinkAction: hasLinkAction, theme: defaultPresentationTheme, fontSize: .regular)
            var result: [String: String?] = [:]
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: []) { attributes, range, _ in
                result.updateValue(formFooterLinkTarget(attributes), forKey: (text.string as NSString).substring(with: range))
            }
            return result
        }
        let linked = targets(true)
        XCTAssertEqual(linked["iOS Settings"], .some(""))
        XCTAssertEqual(linked["Turn it on in "], .some(nil))
        let plain = targets(false)
        XCTAssertFalse(plain.isEmpty)
        for (run, target) in plain {
            XCTAssertNil(target, "\(run) is a link without a link action")
        }
    }

    private func badged(_ title: String) -> FormRow {
        return FormRow(id: AnyHashable("r"), tag: nil, kind: .disclosure(FormDisclosure(title: title, value: "", icon: nil, titleIcon: nil, titleBadge: "NEW", action: {})))
    }

    /// Data and Storage's "Transcription NEW": the pill 5 pt after the title, 5 pt of padding at the sides and 2 above and
    /// below, centred on the title's line, read after the title.
    func test_aTitleBadgeFollowsTheTitle() {
        let (host, view, _) = self.render(.row(self.badged("Transcription"), .single))
        guard let titleComponentView = self.titleComponentView(view), let titleView = titleComponentView.subviews.first, let badgeView = titleComponentView.badgeView, let badgeText = badgeView.subviews.first else {
            return XCTFail("no title or badge")
        }
        XCTAssertEqual(badgeView.frame.minX, titleView.frame.maxX + 5.0, accuracy: 0.001)
        XCTAssertEqual(badgeView.frame.height, badgeText.frame.height + 4.0, accuracy: 0.001)
        XCTAssertEqual(badgeView.frame.width, badgeText.frame.width + 10.0, accuracy: 0.001)
        XCTAssertEqual(badgeText.frame.minX, 5.0, accuracy: 0.001)
        XCTAssertEqual(badgeText.frame.minY, 2.0, accuracy: 0.001)
        XCTAssertEqual(badgeView.frame.midY, titleView.frame.midY, accuracy: 0.5)
        XCTAssertEqual(view.rowView?.accessibilityLabel, "Transcription, NEW")
        withExtendedLifetime(host) {}
    }

    /// At the largest text size a long title gives up the badge's room and truncates; the badge stays whole, in the row.
    func test_aLongTitleTruncatesBeforeItsBadge() {
        let title = String(String(repeating: "Transcription ", count: 9).prefix(120))
        let (host, view, _) = self.render(.row(self.badged(title), .single), fontSize: .extraLargeX2)
        guard let rowView = view.rowView, let titleComponentView = self.titleComponentView(view), let titleView = titleComponentView.subviews.first, let badgeView = titleComponentView.badgeView, let badgeText = badgeView.subviews.first else {
            return XCTFail("no title or badge")
        }
        XCTAssertLessThanOrEqual(badgeView.frame.maxX, titleComponentView.bounds.width + 0.001)
        XCTAssertLessThanOrEqual(badgeView.convert(badgeView.bounds, to: rowView).maxX, rowView.bounds.width - 16.0 + 0.001)
        XCTAssertEqual(badgeView.frame.width, badgeText.frame.width + 10.0, accuracy: 0.001)
        let unconstrained = NSAttributedString(string: title, attributes: [.font: Font.regular(formBaseFontSize(.extraLargeX2))]).size().width
        XCTAssertLessThan(titleView.frame.width, unconstrained)
        XCTAssertEqual(badgeView.frame.minX, titleView.frame.maxX + 5.0, accuracy: 0.001)
        withExtendedLifetime(host) {}
    }

    /// A card 370 wide: the block is 402 with the 16 pt side insets.
    private func renderInfo(_ info: FormInfo) -> (ComponentView<Empty>, FormBlockComponent.View, FormInfoComponent.View?) {
        let host = ComponentView<Empty>()
        let row = FormRow(id: AnyHashable("info"), tag: nil, kind: .info(info))
        let size = host.update(transition: .immediate, component: AnyComponent(self.component(.row(row, .single))), environment: {}, containerSize: CGSize(width: 402.0, height: 10000.0))
        let view = host.view as! FormBlockComponent.View
        view.frame = CGRect(origin: CGPoint(), size: size)
        view.layoutIfNeeded()
        return (host, view, view.rowView as? FormInfoComponent.View)
    }

    private let longInfoText = String(repeating: "Don't miss important messages from your friends and coworkers. ", count: 3)

    /// Notifications' permission warning, as ItemList's `ItemListInfoItem` drew it in a glass card.
    func test_anInfoRowLaysOutAsItemListsCard() {
        let (host, view, infoView) = self.renderInfo(FormInfo(title: "Turn ON Notifications", text: self.longInfoText, close: FormInfo.Close(accessibilityLabel: "Close", action: {})))
        guard let infoView, let titleView = infoView.titleView, let textView = infoView.textView, let closeButton = infoView.closeButton else {
            return XCTFail("no info card")
        }
        XCTAssertEqual(infoView.badgeView.frame, CGRect(x: 16.0, y: 19.0, width: 22.0, height: 22.0))
        XCTAssertEqual(titleView.frame.origin, CGPoint(x: 46.0, y: 20.0))
        XCTAssertEqual(textView.frame.minX, 16.0, accuracy: 0.001)
        XCTAssertEqual(textView.frame.minY, titleView.frame.maxY + 9.0, accuracy: 0.001)
        // The text's room is the card less 16 on each side: a long text fills nearly all of it, never more.
        XCTAssertLessThanOrEqual(textView.frame.width, 338.0 + 0.001)
        XCTAssertGreaterThan(textView.frame.width, 300.0)
        XCTAssertEqual(view.cardView.frame.width, 370.0, accuracy: 0.001)
        XCTAssertEqual(view.cardView.frame.height, textView.frame.maxY + 17.0, accuracy: 0.001)
        XCTAssertEqual(closeButton.frame, CGRect(x: 328.0, y: 14.0, width: 32.0, height: 32.0))
        withExtendedLifetime(host) {}
    }

    /// ItemList ran a long title under the close button; the form's stops short of it.
    func test_anInfoTitleStopsShortOfTheClose() {
        let title = String(repeating: "Notifications ", count: 15)
        let (h1, _, closable) = self.renderInfo(FormInfo(title: title, text: "Text", close: FormInfo.Close(accessibilityLabel: "Close", action: {})))
        let (h2, _, plain) = self.renderInfo(FormInfo(title: title, text: "Text", close: nil))
        guard let closableTitle = closable?.titleView, let plainTitle = plain?.titleView else {
            return XCTFail("no info card")
        }
        XCTAssertLessThanOrEqual(closableTitle.frame.maxX, 328.0 + 0.001)
        XCTAssertLessThanOrEqual(plainTitle.frame.maxX, 354.0 + 0.001)
        XCTAssertGreaterThan(plainTitle.frame.maxX, 328.0)
        withExtendedLifetime((h1, h2)) {}
    }
}

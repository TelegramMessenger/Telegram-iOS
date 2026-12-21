import XCTest
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import CoreList
import CoreListComponentHost
import FormLayout
@testable import FormScreen

/// From a screen's sections to CoreList items: one item per header, row and footer, each carrying what its look depends
/// on (its position in the card, the theme), so a neighbour's insertion or a theme change re-applies it.
final class FormListItemsTests: XCTestCase {
    private func row(_ id: String, tag: String? = nil, value: String = "") -> FormRow {
        return FormRow(id: AnyHashable(id), tag: tag.flatMap(AnyHashable.init), kind: .disclosure(FormDisclosure(title: id, value: value, icon: nil, titleIcon: nil, action: {})))
    }

    private func items(_ sections: [FormSection], theme: PresentationTheme = defaultPresentationTheme) -> FormListItems {
        return formListItems(sections: sections, theme: theme, fontSize: .regular, sideInsets: UIEdgeInsets(top: 0.0, left: 16.0, bottom: 0.0, right: 16.0), pixel: 1.0 / 3.0, highlightChanged: { _, _ in }, event: { _, _ in })
    }

    func test_formSectionsGroupsEntries() {
        let entries: [(String, FormElement)] = [
            ("s0", .header("H")),
            ("s0", .row(self.row("a"))),
            ("s0", .footer(.plain("F"))),
            ("s1", .row(self.row("b"))),
        ]
        let sections = formSections(entries, section: { AnyHashable($0.0) }, element: { $0.1 })
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].id, AnyHashable("s0"))
        XCTAssertEqual(sections[0].header, "H")
        XCTAssertEqual(sections[0].rows.map(\.id), [AnyHashable("a")])
        XCTAssertEqual(sections[0].footer, .plain("F"))
        XCTAssertEqual(sections[1].id, AnyHashable("s1"))
        XCTAssertNil(sections[1].header)
        XCTAssertEqual(sections[1].rows.map(\.id), [AnyHashable("b")])
        XCTAssertNil(sections[1].footer)
    }

    /// ItemList crashed on a repeated stable id in every build (Debug Settings in 65cf2589c7). The form reports it and
    /// keeps the first row, so CoreList never gets one identity twice.
    func test_aRepeatedRowIdIsReportedAndLeftOut() {
        func titled(_ id: String, _ title: String) -> FormRow {
            return FormRow(id: AnyHashable(id), tag: nil, kind: .disclosure(FormDisclosure(title: title, value: "", icon: nil, titleIcon: nil, action: {})))
        }
        let entries: [FormElement] = [
            .row(titled("a", "first")),
            .row(titled("b", "b")),
            .row(titled("a", "second")),
        ]
        var reported: [AnyHashable] = []
        let sections = formSections(entries, section: { _ in AnyHashable("s") }, element: { $0 }, onDuplicateRowId: { reported.append($0) })
        XCTAssertEqual(reported, [AnyHashable("a")])
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].rows.map(\.id), [AnyHashable("a"), AnyHashable("b")])
        guard case let .disclosure(kept) = sections[0].rows[0].kind else {
            return XCTFail("the kept row is not the first one")
        }
        XCTAssertEqual(kept.title, "first")
    }

    func test_aFooterLinkActionReachesItsSection() {
        let entries: [FormElement] = [
            .row(self.row("r")),
            .footer(.markdown("x [y]()"), linkAction: { _ in }),
        ]
        let sections = formSections(entries, section: { _ in AnyHashable("s") }, element: { $0 })
        XCTAssertEqual(sections.count, 1)
        XCTAssertNotNil(sections[0].footerLinkAction)
        XCTAssertEqual(sections[0].footer, .markdown("x [y]()"))
    }

    /// A section that gains a link action draws its footer differently (its links take taps); what the action does is
    /// not compared, so a new closure each emission leaves the footer as it is.
    func test_sectionEqualitySeesWhetherAFooterHasALinkAction() {
        let with = FormSection(id: AnyHashable("s"), header: nil, footer: .markdown("[a]()"), rows: [], footerLinkAction: { _ in })
        let without = FormSection(id: AnyHashable("s"), header: nil, footer: .markdown("[a]()"), rows: [])
        XCTAssertNotEqual(with, without)
        let other = FormSection(id: AnyHashable("s"), header: nil, footer: .markdown("[a]()"), rows: [], footerLinkAction: { _ in print("other") })
        XCTAssertEqual(with, other)
    }

    func test_itemsHaveOneBlockPerElement() {
        let result = self.items([
            FormSection(id: AnyHashable("s0"), header: "H", footer: .plain("F"), rows: [self.row("a"), self.row("b")]),
            FormSection(id: AnyHashable("s1"), header: nil, footer: nil, rows: [self.row("c")]),
        ])
        XCTAssertEqual(result.identities, [
            .header(section: AnyHashable("s0")),
            .row(id: AnyHashable("a")),
            .row(id: AnyHashable("b")),
            .footer(section: AnyHashable("s0")),
            .row(id: AnyHashable("c")),
        ])
        XCTAssertEqual(result.items.count, 5)
        XCTAssertEqual(result.items.map(\.identity), result.identities.map { AnyHashable($0) })
        XCTAssertEqual(result.positions[1], .top)
        XCTAssertEqual(result.positions[2], .bottom)
        XCTAssertEqual(result.positions[4], .single)
        XCTAssertNil(result.positions[0])
    }

    func test_neighbourInsertionChangesItem() {
        let before = self.items([FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: [self.row("a"), self.row("b")])])
        let after = self.items([FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: [self.row("a"), self.row("b"), self.row("c")])])
        XCTAssertTrue(before.items[0].isEqual(to: after.items[0]))
        XCTAssertFalse(before.items[1].isEqual(to: after.items[1]))
    }

    func test_unchangedContentGivesEqualItems() {
        let sections = { [FormSection(id: AnyHashable("s"), header: "H", footer: .markdown("**F**"), rows: [self.row("a", value: "1"), self.row("b")])] }
        let first = self.items(sections())
        let second = self.items(sections())
        XCTAssertEqual(first.items.count, second.items.count)
        for (lhs, rhs) in zip(first.items, second.items) {
            XCTAssertTrue(lhs.isEqual(to: rhs))
        }
    }

    func test_themeChangeChangesItems() {
        let sections = [FormSection(id: AnyHashable("s"), header: "H", footer: .plain("F"), rows: [self.row("a")])]
        let day = self.items(sections, theme: defaultPresentationTheme)
        let night = self.items(sections, theme: defaultDarkPresentationTheme)
        for (lhs, rhs) in zip(day.items, night.items) {
            XCTAssertFalse(lhs.isEqual(to: rhs))
        }
    }

    func test_tagLookup() {
        let result = self.items([FormSection(id: AnyHashable("s"), header: "H", footer: nil, rows: [self.row("a"), self.row("b", tag: "t")])])
        XCTAssertEqual(result.rowIndexByTag[AnyHashable("t")], 2)
        XCTAssertEqual(result.rowIndexById[AnyHashable("a")], 1)
    }

    private func layout(size: CGSize, safeInsets: UIEdgeInsets = UIEdgeInsets(), corners: ContainerViewLayoutCorners = .none, deviceMetrics: DeviceMetrics = .iPhoneDuo) -> ContainerViewLayout {
        return ContainerViewLayout(size: size, metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil), deviceMetrics: deviceMetrics, intrinsicInsets: UIEdgeInsets(), safeInsets: safeInsets, reservedCorners: corners, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    func test_sideInsets() {
        let phone = formListSideInsets(layout: self.layout(size: CGSize(width: 393.0, height: 852.0)))
        XCTAssertEqual(phone.left, 16.0)
        XCTAssertEqual(phone.right, 16.0)

        // iPhone Duo's cover screen in portrait: the camera block makes a side strip on the right.
        let duo = formListSideInsets(layout: self.layout(size: CGSize(width: 466.0, height: 678.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 34.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 170.0), bottomLeft: nil, bottomRight: nil)))
        XCTAssertEqual(duo.left, 16.0)
        XCTAssertEqual(duo.right, 100.0)

        // A notched phone in landscape: the width cap clears the notch, no strip.
        let landscape = formListSideInsets(layout: self.layout(size: CGSize(width: 874.0, height: 402.0), safeInsets: UIEdgeInsets(top: 0.0, left: 62.0, bottom: 21.0, right: 62.0)))
        XCTAssertEqual(landscape.left, 100.0)
        XCTAssertEqual(landscape.right, 100.0)

        let narrow = formListSideInsets(layout: self.layout(size: CGSize(width: 300.0, height: 568.0)))
        XCTAssertEqual(narrow.left, 0.0)
        XCTAssertEqual(narrow.right, 0.0)
    }
}

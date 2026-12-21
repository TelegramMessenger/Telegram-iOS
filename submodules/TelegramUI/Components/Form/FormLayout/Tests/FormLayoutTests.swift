import XCTest
import CoreGraphics
@testable import FormLayout

/// The form screen's layout rules: ItemList's glass rhythm between sections, the ComponentFlow components' gaps inside a
/// section (header → card 7, card → footer 8 − 1 px), positions in the card, and `ItemListControllerNode`'s width cap.
final class FormLayoutTests: XCTestCase {
    private let pixel: CGFloat = 1.0 / 3.0

    func test_headerRowsFooterThenCardThenSection() {
        let p = formPlacements([
            FormSectionShape(hasHeader: true, rowCount: 2, hasFooter: true),
            FormSectionShape(hasHeader: false, rowCount: 1, hasFooter: false),
            FormSectionShape(hasHeader: true, rowCount: 1, hasFooter: true),
        ], pixel: self.pixel)
        XCTAssertEqual(p.map(\.kind), [
            .header, .row(index: 0, position: .top), .row(index: 1, position: .bottom), .footer,
            .row(index: 0, position: .single),
            .header, .row(index: 0, position: .single), .footer,
        ])
        XCTAssertEqual(p.map(\.spacingAbove), [31.0, 7.0, 0.0, 8.0 - self.pixel, 23.0 + self.pixel, 35.0, 7.0, 8.0 - self.pixel])
        XCTAssertEqual(p.map(\.spacingBelow), [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 42.0])
        XCTAssertEqual(p.map(\.section), [0, 0, 0, 0, 1, 2, 2, 2])
    }

    func test_cardOnlyStartsAt24AndEndsAt35() {
        let p = formPlacements([FormSectionShape(hasHeader: false, rowCount: 3, hasFooter: false)], pixel: self.pixel)
        XCTAssertEqual(p.map(\.kind), [
            .row(index: 0, position: .top), .row(index: 1, position: .middle), .row(index: 2, position: .bottom),
        ])
        XCTAssertEqual(p.map(\.spacingAbove), [24.0, 0.0, 0.0])
        XCTAssertEqual(p.map(\.spacingBelow), [0.0, 0.0, 35.0])
    }

    func test_positionsFollowRowCount() {
        func positions(_ count: Int) -> [FormCardPosition] {
            return formPlacements([FormSectionShape(hasHeader: false, rowCount: count, hasFooter: false)], pixel: self.pixel).compactMap { placement in
                if case let .row(_, position) = placement.kind {
                    return position
                }
                return nil
            }
        }
        XCTAssertEqual(positions(1), [.single])
        XCTAssertEqual(positions(2), [.top, .bottom])
        XCTAssertEqual(positions(3), [.top, .middle, .bottom])
        XCTAssertEqual(positions(4), [.top, .middle, .middle, .bottom])
    }

    func test_emptySectionIsSkipped() {
        let p = formPlacements([
            FormSectionShape(hasHeader: true, rowCount: 1, hasFooter: true),
            FormSectionShape(hasHeader: false, rowCount: 0, hasFooter: false),
            FormSectionShape(hasHeader: false, rowCount: 1, hasFooter: false),
        ], pixel: self.pixel)
        XCTAssertEqual(p.count, 4)
        XCTAssertEqual(p[3].section, 2)
        XCTAssertEqual(p[3].kind, .row(index: 0, position: .single))
        XCTAssertEqual(p[3].spacingAbove, 23.0 + self.pixel)
        XCTAssertEqual(p[3].spacingBelow, 35.0)
    }

    /// ItemList spaces a section below a footer with its reduced inset (the footer's 7 + 16 + 1 px), and a header 42 below
    /// it (the footer's 7 + the header's 28 + 7).
    func test_afterAFooterACardOrFooterTakesTheReducedInsetAndAHeader42() {
        let p = formPlacements([
            FormSectionShape(hasHeader: false, rowCount: 1, hasFooter: true),
            FormSectionShape(hasHeader: false, rowCount: 1, hasFooter: true),
            FormSectionShape(hasHeader: false, rowCount: 0, hasFooter: true),
            FormSectionShape(hasHeader: true, rowCount: 1, hasFooter: false),
        ], pixel: self.pixel)
        XCTAssertEqual(p.map(\.kind), [
            .row(index: 0, position: .single), .footer,
            .row(index: 0, position: .single), .footer,
            .footer,
            .header, .row(index: 0, position: .single),
        ])
        XCTAssertEqual(p.map(\.spacingAbove), [24.0, 8.0 - self.pixel, 23.0 + self.pixel, 8.0 - self.pixel, 30.0 + self.pixel, 42.0, 7.0])
    }

    func test_headerOnlySectionIsText() {
        let p = formPlacements([
            FormSectionShape(hasHeader: true, rowCount: 0, hasFooter: false),
            FormSectionShape(hasHeader: false, rowCount: 1, hasFooter: false),
        ], pixel: self.pixel)
        XCTAssertEqual(p.map(\.kind), [.header, .row(index: 0, position: .single)])
        XCTAssertEqual(p.map(\.spacingAbove), [31.0, 42.0])
    }

    func test_headerAndFooterWithoutRows() {
        let p = formPlacements([FormSectionShape(hasHeader: true, rowCount: 0, hasFooter: true)], pixel: self.pixel)
        XCTAssertEqual(p.map(\.kind), [.header, .footer])
        XCTAssertEqual(p.map(\.spacingAbove), [31.0, 7.0])
        XCTAssertEqual(p.map(\.spacingBelow), [0.0, 42.0])
    }

    func test_baseMargin() {
        XCTAssertEqual(formListBaseMargin(width: 319.0), 0.0)
        XCTAssertEqual(formListBaseMargin(width: 320.0), 16.0)
        XCTAssertEqual(formListBaseMargin(width: 393.0), 16.0)
        XCTAssertEqual(formListBaseMargin(width: 708.0), 17.0)
        XCTAssertEqual(formListBaseMargin(width: 874.0), 100.0)
        XCTAssertEqual(formListBaseMargin(width: 1024.0), 175.0)
    }

    func test_sectionRunsGroupConsecutiveElements() {
        let elements: [(String, FormElementRole, String)] = [
            ("a", .header, "ah"), ("a", .row, "a1"), ("a", .row, "a2"), ("a", .footer, "af"),
            ("b", .row, "b1"),
            ("c", .header, "ch"), ("c", .row, "c1"),
        ]
        let runs = formSectionRuns(elements, section: { $0.0 }, role: { $0.1 })
        XCTAssertEqual(runs.map(\.section), ["a", "b", "c"])
        XCTAssertEqual(runs.map { $0.header?.2 }, ["ah", nil, "ch"])
        XCTAssertEqual(runs.map { $0.rows.map(\.2) }, [["a1", "a2"], ["b1"], ["c1"]])
        XCTAssertEqual(runs.map { $0.footer?.2 }, ["af", nil, nil])
    }
}

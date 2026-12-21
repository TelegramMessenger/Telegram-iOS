import XCTest
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import CoreList
import CoreListComponentHost
import FormLayout
import ListActionItemComponent
import MultilineTextComponent
@testable import FormScreen

/// The form list on CoreList: a focus request scrolls its row into view (bottom-aligned, as ItemList's
/// `ensureItemNodeVisible`) and flashes it once; a highlighted row hides the separators beside it; an open menu dims the
/// row's value; scroll to top returns to the first row.
final class FormListViewTests: XCTestCase {
    private let size = CGSize(width: 393.0, height: 600.0)
    private let insets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 34.0, right: 0.0)
    private let sideInsets = UIEdgeInsets(top: 0.0, left: 16.0, bottom: 0.0, right: 16.0)

    private func sections(_ indices: [Int], tagged: Int = 25) -> [FormSection] {
        return [FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: indices.map { index in
            return FormRow(
                id: AnyHashable("r\(index)"),
                tag: index == tagged ? AnyHashable("t") : nil,
                kind: .disclosure(FormDisclosure(title: "r\(index)", value: "v", icon: nil, titleIcon: nil, action: {}))
            )
        })]
    }

    private func makeList() -> FormListView {
        let list = FormListView(frame: CGRect(origin: CGPoint(), size: self.size))
        list.focusScrollTransition = .immediate
        list.scrollToTopTransition = .immediate
        return list
    }

    private func update(_ list: FormListView, _ sections: [FormSection]) {
        list.update(sections: sections, theme: defaultPresentationTheme, fontSize: .regular, size: self.size, insets: self.insets, sideInsets: self.sideInsets, transition: .immediate)
    }

    /// A content change as a screen that animates its changes applies it (`formContentTransition`'s spring).
    private func updateAnimated(_ list: FormListView, _ sections: [FormSection]) {
        list.update(sections: sections, theme: defaultPresentationTheme, fontSize: .regular, size: self.size, insets: self.insets, sideInsets: self.sideInsets, transition: .spring(duration: 0.4))
    }

    /// The CoreList item view holding a block: CoreList animates the item view's layer, not the block inside it.
    private func itemView(_ list: FormListView, _ block: UIView) -> UIView? {
        return list.coreList.loadedItemEntries.first(where: { ($0.view as? CoreListComponentItemView)?.componentView === block })?.view
    }

    private func animationKeys(_ list: FormListView, _ block: UIView) -> [String] {
        return self.itemView(list, block)?.layer.animationKeys() ?? []
    }

    private func frame(_ list: FormListView, _ view: UIView) -> CGRect {
        return list.coreList.presentedFrame(of: view)
    }

    private func wait(_ seconds: TimeInterval) {
        let expectation = self.expectation(description: "time passes")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: seconds + 2.0)
    }

    func test_focusScrollsTheRowIntoView() {
        let list = self.makeList()
        list.pendingFocusTag = AnyHashable("t")
        self.update(list, self.sections(Array(0 ..< 30)))
        guard let block = list.blockView(tag: AnyHashable("t")) else {
            XCTFail("the focused row is not loaded")
            return
        }
        let frame = self.frame(list, block)
        XCTAssertGreaterThanOrEqual(frame.minY, self.insets.top - 0.001)
        XCTAssertLessThanOrEqual(frame.maxY, self.size.height - self.insets.bottom + 0.001)
        // Bottom-aligned, as ItemList's ensureItemNodeVisible.
        XCTAssertEqual(frame.maxY, self.size.height - self.insets.bottom, accuracy: 0.5)
        XCTAssertTrue(block.isHighlightShown)
        XCTAssertNil(list.pendingFocusTag)
    }

    /// ItemList applied a focus that came with the first content in that first layout, so a screen opened from Settings
    /// search arrives already scrolled; only a row that turns up later scrolls with an animation.
    func test_focusWithTheFirstContentScrollsWithoutAnimation() {
        let list = FormListView(frame: CGRect(origin: CGPoint(), size: self.size))
        list.pendingFocusTag = AnyHashable("t")
        self.update(list, self.sections(Array(0 ..< 30)))
        guard let block = list.blockView(tag: AnyHashable("t")) else {
            XCTFail("the focused row is not loaded")
            return
        }
        XCTAssertEqual(self.frame(list, block).maxY, self.size.height - self.insets.bottom, accuracy: 0.5)
        XCTAssertTrue(block.isHighlightShown)
    }

    func test_focusWaitsForTheRowThenFlashesOnce() {
        let list = self.makeList()
        list.pendingFocusTag = AnyHashable("t")
        self.update(list, self.sections(Array(0 ..< 25)))
        XCTAssertEqual(list.pendingFocusTag, AnyHashable("t"))
        for (_, view) in list.coreList.loadedItemEntries {
            XCTAssertFalse(((view as? CoreListComponentItemView)?.componentView as? FormBlockComponent.View)?.isHighlightShown ?? false)
        }

        self.update(list, self.sections(Array(0 ..< 30)))
        XCTAssertNil(list.pendingFocusTag)
        XCTAssertTrue(list.blockView(tag: AnyHashable("t"))?.isHighlightShown ?? false)

        self.wait(1.6)
        XCTAssertFalse(list.blockView(tag: AnyHashable("t"))?.isHighlightShown ?? true)

        self.update(list, self.sections(Array(0 ..< 30)))
        XCTAssertFalse(list.blockView(tag: AnyHashable("t"))?.isHighlightShown ?? true)
    }

    func test_focusOnAVisibleRowDoesNotScroll() {
        let list = self.makeList()
        list.pendingFocusTag = AnyHashable("t")
        self.update(list, self.sections(Array(0 ..< 30), tagged: 1))
        guard let first = list.blockView(at: 0) else {
            XCTFail("the first row is not loaded")
            return
        }
        // The first block carries the 24 pt above the card, so it starts at the top inset.
        XCTAssertEqual(self.frame(list, first).minY, self.insets.top, accuracy: 0.001)
        XCTAssertTrue(list.blockView(at: 1)?.isHighlightShown ?? false)
    }

    func test_highlightHidesAdjacentSeparators() {
        let list = self.makeList()
        self.update(list, self.sections([0, 1, 2]))
        guard let a = list.blockView(at: 0), let b = list.blockView(at: 1), let c = list.blockView(at: 2) else {
            XCTFail("rows not loaded")
            return
        }
        XCTAssertFalse(a.separatorLayer.isHidden)
        XCTAssertFalse(b.separatorLayer.isHidden)
        XCTAssertTrue(c.separatorLayer.isHidden)

        list.setRowHighlighted(index: 1, isHighlighted: true, transition: .immediate)
        XCTAssertTrue(b.isHighlightShown)
        XCTAssertEqual(a.separatorLayer.opacity, 0.0)
        XCTAssertEqual(b.separatorLayer.opacity, 0.0)

        list.setRowHighlighted(index: 1, isHighlighted: false, transition: .immediate)
        XCTAssertFalse(b.isHighlightShown)
        XCTAssertEqual(a.separatorLayer.opacity, 1.0)
        XCTAssertEqual(b.separatorLayer.opacity, 1.0)
    }

    func test_contextMenuDimsTheValue() {
        let list = self.makeList()
        self.update(list, self.sections(Array(0 ..< 30), tagged: 2))
        guard let valueView = list.rowValueView(tag: AnyHashable("t")) else {
            XCTFail("no value view")
            return
        }
        list.setRowHasContextMenu(tag: AnyHashable("t"), true)
        XCTAssertEqual(valueView.alpha, 0.5)
        list.setRowHasContextMenu(tag: AnyHashable("t"), false)
        XCTAssertEqual(valueView.alpha, 1.0)
    }

    /// A row's closures capture data its text does not show (Two-Step Verification's access configuration, the login
    /// email's pattern). Content equal in everything but its closures leaves the row's views as they were, so a tap must
    /// still run the closures of the latest content, as ItemList's rebuilt item did.
    func test_aRowRunsTheClosuresOfTheLatestContent() {
        let list = self.makeList()
        var calls: [String] = []
        func content(_ name: String) -> [FormSection] {
            return [FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: [
                FormRow(id: AnyHashable("d"), tag: AnyHashable("d"), kind: .disclosure(FormDisclosure(title: "Two-Step Verification", value: "Off", icon: nil, titleIcon: nil, action: {
                    calls.append("open \(name)")
                }))),
                FormRow(id: AnyHashable("t"), tag: AnyHashable("t"), kind: .toggle(FormToggle(title: "Archive and Mute", isOn: false, isEnabled: true, updated: { value in
                    calls.append("toggle \(name) \(value)")
                })))
            ])]
        }
        self.update(list, content("first"))
        self.update(list, content("latest"))
        guard let disclosure = list.blockView(tag: AnyHashable("d"))?.rowView, let toggle = list.blockView(tag: AnyHashable("t"))?.rowView else {
            XCTFail("the rows are not loaded")
            return
        }
        XCTAssertTrue(disclosure.accessibilityActivate())
        XCTAssertTrue(toggle.accessibilityActivate())
        XCTAssertEqual(calls, ["open latest", "toggle latest true"])
    }

    /// When a long title leaves no room for the value, the value is not drawn; a menu that opens from it must still open,
    /// from the row, and dimming dims nothing else.
    func test_aRowWhoseValueIsDroppedStillAnchorsItsMenu() {
        let list = self.makeList()
        let row = FormRow(id: AnyHashable("r"), tag: AnyHashable("t"), kind: .disclosure(FormDisclosure(title: String(repeating: "W", count: 40), value: "18 months", icon: nil, titleIcon: nil, action: {})))
        self.update(list, [FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: [row])])
        guard let block = list.blockView(tag: AnyHashable("t")), let rowView = block.rowView else {
            XCTFail("the row is not loaded")
            return
        }
        XCTAssertNil(block.valueView)
        XCTAssertTrue(list.rowValueView(tag: AnyHashable("t")) === rowView)
        list.setRowHasContextMenu(tag: AnyHashable("t"), true)
        XCTAssertEqual(rowView.alpha, 1.0)
        list.setRowHasContextMenu(tag: AnyHashable("t"), false)
    }

    func test_scrollToTopReturnsToTheFirstRow() {
        let list = self.makeList()
        list.pendingFocusTag = AnyHashable("t")
        self.update(list, self.sections(Array(0 ..< 30)))
        if let first = list.blockView(at: 0) {
            XCTAssertLessThan(self.frame(list, first).minY, self.insets.top - 100.0)
        }

        list.scrollToTop()
        guard let first = list.blockView(at: 0) else {
            XCTFail("the first row is not loaded after scrolling to the top")
            return
        }
        XCTAssertEqual(self.frame(list, first).minY, self.insets.top, accuracy: 0.001)
    }

    // MARK: - Animated content updates (ItemList's `animateChanges`)

    /// A screen's first content is there when it appears, as ItemList's first transition: nothing fades or slides in.
    func test_theFirstContentAppliesAtOnceWhateverTheTransition() {
        let list = self.makeList()
        self.updateAnimated(list, self.sections([0, 1, 2, 3]))
        var loaded = 0
        for (_, view) in list.coreList.loadedItemEntries {
            loaded += 1
            XCTAssertEqual(view.layer.animationKeys() ?? [], [], "a row of the first content animated")
        }
        XCTAssertEqual(loaded, 4)
    }

    func test_anAnimatedPassFadesInAnInsertedRowAndSlidesTheRowsBelow() {
        let list = self.makeList()
        self.update(list, self.sections([0, 1, 2]))
        self.updateAnimated(list, self.sections([0, 9, 1, 2]))
        guard let inserted = list.blockView(at: 1), let below = list.blockView(at: 2) else {
            return XCTFail("rows not loaded")
        }
        XCTAssertTrue(self.animationKeys(list, inserted).contains(where: { $0.contains("opacity") }), "the inserted row does not fade in")
        XCTAssertTrue(self.animationKeys(list, below).contains(where: { $0.contains("position") }), "the row below does not slide")
        XCTAssertEqual(list.coreList.settledFrame(of: below).minY, list.coreList.settledFrame(of: inserted).maxY, accuracy: 0.001)
    }

    func test_anAnimatedPassSlidesTheRowsBelowARemovedRowUp() {
        let list = self.makeList()
        self.update(list, self.sections([0, 1, 2]))
        self.updateAnimated(list, self.sections([0, 2]))
        guard let first = list.blockView(at: 0), let below = list.blockView(at: 1) else {
            return XCTFail("rows not loaded")
        }
        XCTAssertTrue(self.animationKeys(list, below).contains(where: { $0.contains("position") }), "the row below does not slide up")
        XCTAssertEqual(list.coreList.settledFrame(of: below).minY, list.coreList.settledFrame(of: first).maxY, accuracy: 0.001)
    }

    func test_twoQuickAnimatedPassesSettleOnTheLatestContent() {
        let list = self.makeList()
        self.update(list, self.sections([0, 1, 2]))
        let settled = (0 ..< 3).compactMap { list.blockView(at: $0).map { list.coreList.settledFrame(of: $0) } }
        XCTAssertEqual(settled.count, 3)

        self.updateAnimated(list, self.sections([0, 1, 2, 3, 4]))
        self.updateAnimated(list, self.sections([0, 1, 2]))

        // Departing rows fade out as ghosts outside the loaded items: `test_rowsThatLeaveMidAnimationLeaveNoGhosts`.
        var loadedBlocks = 0
        for (_, view) in list.coreList.loadedItemEntries {
            if (view as? CoreListComponentItemView)?.componentView is FormBlockComponent.View {
                loadedBlocks += 1
            }
        }
        XCTAssertEqual(loadedBlocks, 3)
        for index in 0 ..< 3 {
            guard let block = list.blockView(at: index) else {
                return XCTFail("row \(index) not loaded")
            }
            XCTAssertEqual(list.coreList.settledFrame(of: block), settled[index])
        }
    }

    /// Rows inserted and removed again before the first pass ends fade out as ghosts (CoreList's exit copies, outside
    /// the loaded items), and every ghost is gone once the fade ends: the list's whole view tree holds the latest
    /// content's rows only.
    func test_rowsThatLeaveMidAnimationLeaveNoGhosts() {
        func blocksInTree(_ view: UIView) -> Int {
            return (view is FormBlockComponent.View ? 1 : 0) + view.subviews.reduce(0, { $0 + blocksInTree($1) })
        }
        let list = self.makeList()
        self.update(list, self.sections([0, 1, 2]))
        XCTAssertEqual(blocksInTree(list), 3)

        self.updateAnimated(list, self.sections([0, 1, 2, 3, 4]))
        // Partway through the inserted rows' fade-in, as a quick second toggle on a screen.
        self.wait(0.15)
        self.updateAnimated(list, self.sections([0, 1, 2]))
        // The walk sees the ghosts while they fade, so a ghost left behind would be counted below.
        XCTAssertGreaterThan(blocksInTree(list), 3)

        self.wait(1.5)
        XCTAssertEqual(blocksInTree(list), 3)
    }

    /// Text changes size at once; only its position may move (root CLAUDE.md: never animate a text view's size).
    func test_anAnimatedPassNeverAnimatesATextsSize() {
        let list = self.makeList()
        func content(header: String, title: String, footer: String, detail: String) -> [FormSection] {
            return [FormSection(id: AnyHashable("s"), header: header, footer: .plain(footer), rows: [
                FormRow(id: AnyHashable("r"), tag: nil, kind: .disclosure(FormDisclosure(title: title, value: "v", icon: nil, titleIcon: nil, action: {}))),
                FormRow(id: AnyHashable("d"), tag: nil, kind: .disclosure(FormDisclosure(title: "Detail", value: "", detail: detail, icon: nil, titleIcon: nil, action: {})))
            ])]
        }
        self.update(list, content(header: "H", title: "Row", footer: "short", detail: "One line."))
        self.updateAnimated(list, content(header: "A LONGER HEADER", title: "A longer row title", footer: "A footer long enough to take three lines in a card of this width, so its text view grows from one line to three in this pass.", detail: "A detail long enough to take three lines under its title in a card of this width, so its text view grows in this pass."))

        var texts = 0
        func walk(_ view: UIView) {
            // `reflecting`: the nested `MultilineTextComponent.View` describes itself as just "View".
            if String(reflecting: type(of: view)).contains("MultilineTextComponent") {
                texts += 1
                let keys = view.layer.animationKeys() ?? []
                XCTAssertFalse(keys.contains(where: { $0.contains("bounds") }), "a text's size animated: \(keys)")
            }
            for subview in view.subviews {
                walk(subview)
            }
        }
        for (_, view) in list.coreList.loadedItemEntries {
            walk(view)
        }
        XCTAssertGreaterThanOrEqual(texts, 5)
    }

    func test_aRowThatStopsBeingTheLastOfItsCardShowsItsSeparatorAtOnce() {
        let list = self.makeList()
        self.update(list, self.sections([0, 1]))
        self.updateAnimated(list, self.sections([0, 1, 2]))
        guard let block = list.blockView(at: 1) else {
            return XCTFail("row not loaded")
        }
        XCTAssertFalse(block.separatorLayer.isHidden)
        XCTAssertFalse(block.cardView.layer.maskedCorners.contains(.layerMinXMaxYCorner))
        XCTAssertFalse(block.cardView.layer.maskedCorners.contains(.layerMaxXMaxYCorner))
    }

    // MARK: - Action and value rows

    private func titleView(in view: UIView) -> FormTitleComponent.View? {
        if let view = view as? FormTitleComponent.View {
            return view
        }
        for subview in view.subviews {
            if let found = self.titleView(in: subview) {
                return found
            }
        }
        return nil
    }

    private func single(_ id: String, _ kind: FormRowKind) -> [FormSection] {
        return [FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: [FormRow(id: AnyHashable(id), tag: AnyHashable(id), kind: kind)])]
    }

    /// A screen can turn a row into another kind under the same id (ItemList rebuilt the item); the row must not keep
    /// drawing the old kind.
    func test_aRowThatChangesKindUnderItsIdRedrawsAsTheNewKind() {
        let list = self.makeList()
        self.update(list, self.single("x", .disclosure(FormDisclosure(title: "Row", value: "v", icon: nil, titleIcon: nil, action: {}))))
        guard let disclosureRow = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        // The probe finds the disclosure's arrow, so its absence below means the arrow is gone.
        XCTAssertTrue(self.hasDisclosureArrow(disclosureRow))

        self.update(list, self.single("x", .action(FormAction(title: "Row", style: .destructive, action: {}))))
        guard let block = list.blockView(tag: AnyHashable("x")), let rowView = block.rowView, let title = self.titleView(in: rowView) else {
            return XCTFail("the row is not loaded")
        }
        // The same view, redrawn: a fresh view would have no arrow anyway.
        XCTAssertTrue(rowView === disclosureRow)
        XCTAssertEqual(title.component?.color, defaultPresentationTheme.list.itemDestructiveColor)
        XCTAssertTrue(rowView.accessibilityTraits.contains(.button))
        XCTAssertFalse(self.hasDisclosureArrow(rowView))
    }

    /// Whether a row shows the disclosure arrow: `ListActionItemComponent`'s private `arrowView`, read by reflection
    /// (its image comes from the app bundle, which a test process lacks, so the image cannot identify it).
    private func hasDisclosureArrow(_ view: UIView) -> Bool {
        if view is ListActionItemComponent.View {
            for child in Mirror(reflecting: view).children where child.label == "arrowView" {
                if let arrowView = child.value as? UIImageView, arrowView.superview != nil, !arrowView.isHidden {
                    return true
                }
            }
        }
        return view.subviews.contains(where: { self.hasDisclosureArrow($0) })
    }

    /// ItemList's disabled action item still called its action on a tap (`ItemListActionItem.selected()`); only its
    /// colour and highlight told it apart.
    func test_aDisabledActionRowStillRunsItsAction() {
        let list = self.makeList()
        var calls = 0
        self.update(list, self.single("a", .action(FormAction(title: "Disabled Action", style: .disabled, action: {
            calls += 1
        }))))
        guard let rowView = list.blockView(tag: AnyHashable("a"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        XCTAssertTrue(rowView.accessibilityActivate())
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(rowView.accessibilityTraits.contains(.notEnabled))
    }

    func test_aValueRowIsNotAButton() {
        let list = self.makeList()
        self.update(list, self.single("v", .disclosure(FormDisclosure(title: "tinylid v9", value: "3.9 MB, downloaded", icon: nil, titleIcon: nil, action: nil))))
        guard let rowView = list.blockView(tag: AnyHashable("v"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        XCTAssertFalse(rowView.accessibilityTraits.contains(.button))
        XCTAssertEqual(rowView.accessibilityValue, "3.9 MB, downloaded")
        XCTAssertFalse(rowView.accessibilityActivate())
    }

    func test_everyTappableKindRunsTheClosuresOfTheLatestContent() {
        let list = self.makeList()
        var calls: [String] = []
        func content(_ name: String) -> [FormSection] {
            return [FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: [
                FormRow(id: AnyHashable("d"), tag: AnyHashable("d"), kind: .disclosure(FormDisclosure(title: "Open", value: "", icon: nil, titleIcon: nil, action: {
                    calls.append("open \(name)")
                }))),
                FormRow(id: AnyHashable("a"), tag: AnyHashable("a"), kind: .action(FormAction(title: "Act", style: .generic, action: {
                    calls.append("act \(name)")
                }))),
                FormRow(id: AnyHashable("t"), tag: AnyHashable("t"), kind: .toggle(FormToggle(title: "Switch", isOn: false, isEnabled: true, updated: { value in
                    calls.append("toggle \(name) \(value)")
                }))),
                FormRow(id: AnyHashable("c"), tag: AnyHashable("c"), kind: .checkbox(FormCheckbox(title: "Check", isChecked: false, action: {
                    calls.append("check \(name)")
                })))
            ])]
        }
        self.update(list, content("first"))
        self.update(list, content("latest"))
        for tag in ["d", "a", "t", "c"] {
            guard let rowView = list.blockView(tag: AnyHashable(tag))?.rowView else {
                return XCTFail("row \(tag) is not loaded")
            }
            XCTAssertTrue(rowView.accessibilityActivate())
        }
        XCTAssertEqual(calls, ["open latest", "act latest", "toggle latest true", "check latest"])
    }

    func test_aRowRemovedWhileHighlightedIsNotHighlightedWhenItReturns() {
        let list = self.makeList()
        self.update(list, self.sections([0, 1, 2], tagged: 1))
        list.setRowHighlighted(index: 1, isHighlighted: true, transition: .immediate)
        self.update(list, self.sections([0, 2], tagged: 1))
        self.update(list, self.sections([0, 1, 2], tagged: 1))
        guard let block = list.blockView(tag: AnyHashable("t")) else {
            return XCTFail("the row did not return")
        }
        XCTAssertFalse(block.isHighlightShown)
    }

    /// What a menu over the whole row opens from (Crash Logs' report rows): the row's view, whether or not it has a value.
    func test_rowViewIsTheWholeRow() {
        let list = self.makeList()
        self.update(list, self.single("t", .disclosure(FormDisclosure(title: "Report", value: "", icon: nil, titleIcon: nil, action: {}))))
        guard let rowView = list.rowView(tag: AnyHashable("t")) else {
            return XCTFail("no row view for a row without a value")
        }
        XCTAssertTrue(rowView === list.blockView(tag: AnyHashable("t"))?.rowView)
        XCTAssertEqual(rowView.bounds.width, self.size.width - self.sideInsets.left - self.sideInsets.right, accuracy: 0.5)
        XCTAssertNil(list.rowView(tag: AnyHashable("missing")))
    }

    // MARK: - Switches that ask first (slice 2b)

    private func firstSubview<T: UIView>(of type: T.Type, in view: UIView) -> T? {
        for subview in view.subviews {
            if let found = subview as? T {
                return found
            }
            if let found = self.firstSubview(of: type, in: subview) {
                return found
            }
        }
        return nil
    }

    /// A tap on the row: the touch-up of the component's own button, which runs the row's action when it has one. The
    /// test process has no application to route `sendActions(for:)` through, so the button's touch-up targets are
    /// performed directly, as UIKit would.
    private func tapRow(_ rowView: UIView) {
        guard let button = self.firstSubview(of: HighlightTrackingButton.self, in: rowView) else {
            return XCTFail("the row has no button")
        }
        var performed = 0
        for target in button.allTargets {
            guard let object = target.base as? NSObject else {
                continue
            }
            for action in button.actions(forTarget: object, forControlEvent: .touchUpInside) ?? [] {
                object.perform(Selector(action))
                performed += 1
            }
        }
        XCTAssertGreaterThan(performed, 0, "the row's button has no touch-up action")
    }

    private func switchRow(_ id: String, isOn: Bool, isEnabled: Bool = true, mode: FormToggle.Mode, updated: @escaping (Bool) -> Void) -> [FormSection] {
        return self.single(id, .toggle(FormToggle(title: "Suggest Frequent Contacts", isOn: isOn, isEnabled: isEnabled, mode: mode, updated: updated)))
    }

    func test_anAskingSwitchRowAsksWithTheOppositeValue() {
        let list = self.makeList()
        var calls: [Bool] = []
        self.update(list, self.switchRow("x", isOn: true, mode: .asksFirst, updated: { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        XCTAssertEqual(calls, [false])
        XCTAssertEqual(self.firstSubview(of: UISwitch.self, in: rowView)?.isUserInteractionEnabled, false)
    }

    func test_anAskingSwitchActivatesItsRowWithVoiceOver() {
        let list = self.makeList()
        var calls: [Bool] = []
        self.update(list, self.switchRow("x", isOn: true, mode: .asksFirst, updated: { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        XCTAssertTrue(rowView.accessibilityActivate())
        XCTAssertEqual(calls, [false])
        XCTAssertFalse(rowView.accessibilityTraits.contains(.notEnabled))
        if #available(iOS 17.0, *) {
            XCTAssertTrue(rowView.accessibilityTraits.contains(.toggleButton))
            XCTAssertEqual(rowView.accessibilityValue, "1")
        }
    }

    /// Passcode Lock's wallet rows while protection is unavailable: their action would start a biometric prompt.
    func test_aDisabledAskingSwitchDoesNothing() {
        let list = self.makeList()
        var calls: [Bool] = []
        self.update(list, self.switchRow("x", isOn: true, isEnabled: false, mode: .asksFirst, updated: { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        XCTAssertFalse(rowView.accessibilityActivate())
        XCTAssertEqual(calls, [])
        XCTAssertTrue(rowView.accessibilityTraits.contains(.notEnabled))
    }

    /// Data Settings' Suggest Frequent Contacts: interactive while off, asking once on.
    func test_aSwitchThatStartsAskingStopsTakingTouches() {
        let list = self.makeList()
        var calls: [Bool] = []
        self.update(list, self.switchRow("x", isOn: false, mode: .regular, updated: { calls.append($0) }))
        self.update(list, self.switchRow("x", isOn: true, mode: .asksFirst, updated: { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView, let switchView = self.firstSubview(of: UISwitch.self, in: rowView) else {
            return XCTFail("the row is not loaded")
        }
        XCTAssertFalse(switchView.isUserInteractionEnabled)
        self.tapRow(rowView)
        XCTAssertEqual(calls, [false])

        self.update(list, self.switchRow("x", isOn: false, mode: .regular, updated: { calls.append($0) }))
        XCTAssertTrue(switchView.isUserInteractionEnabled)
        self.tapRow(rowView)
        XCTAssertEqual(calls, [false])
    }

    /// ComposePollScreen's switch: not interactive and no row action. The component's one change for the asking switch
    /// must leave it read as dimmed and not activatable.
    func test_aNonInteractiveSwitchWithoutRowActionStillReadsDimmed() {
        let list = self.makeList()
        let component = AnyComponent(ListActionItemComponent(
            theme: defaultPresentationTheme,
            style: .glass,
            title: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: "Anonymous Voting")))),
            accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: true, isInteractive: false)),
            action: nil
        ))
        self.update(list, self.single("c", .custom(component)))
        guard let rowView = list.blockView(tag: AnyHashable("c"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        XCTAssertTrue(rowView.accessibilityTraits.contains(.notEnabled))
        XCTAssertFalse(rowView.accessibilityActivate())
    }

    func test_askingSwitchesRunTheClosuresOfTheLatestContent() {
        let list = self.makeList()
        var calls: [String] = []
        func content(_ name: String) -> [FormSection] {
            return self.switchRow("x", isOn: true, mode: .asksFirst, updated: { calls.append("\(name) \($0)") })
        }
        self.update(list, content("first"))
        self.update(list, content("latest"))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        XCTAssertEqual(calls, ["latest false"])
    }

    // MARK: - Locked switches (slice 2b)

    private func lockedRow(_ id: String, calls: @escaping (String) -> Void) -> [FormSection] {
        return self.single(id, .toggle(FormToggle(title: "Automatically Archive", isOn: false, isEnabled: true, mode: .locked, updated: { value in
            calls("updated \(value)")
        }, activatedWhileLocked: {
            calls("locked")
        })))
    }

    func test_aLockedSwitchRowRunsItsLockedAction() {
        let list = self.makeList()
        var calls: [String] = []
        self.update(list, self.lockedRow("x", calls: { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        XCTAssertEqual(calls, ["locked"])
    }

    func test_aLockedSwitchActivatesWithVoiceOver() {
        let list = self.makeList()
        var calls: [String] = []
        self.update(list, self.lockedRow("x", calls: { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        XCTAssertTrue(rowView.accessibilityActivate())
        XCTAssertEqual(calls, ["locked"])
        XCTAssertFalse(rowView.accessibilityTraits.contains(.notEnabled))
    }

    // MARK: - A switch's subtitle, row action and menu (slice 2b)

    private func categoryRow(_ id: String, subtitle: String?, calls: @escaping (String) -> Void = { _ in }) -> [FormSection] {
        return self.single(id, .toggle(FormToggle(title: "Reactions to my Messages", isOn: subtitle != nil, isEnabled: true, subtitle: subtitle, updated: { value in
            calls("updated \(value)")
        }, action: {
            calls("action")
        })))
    }

    /// Reactions' categories: a tap on the row opens the audience menu; the switch still flips, and VoiceOver flips it.
    func test_aSwitchRowWithAnActionRunsItOnARowTapAndFlipsOnVoiceOver() {
        let list = self.makeList()
        var calls: [String] = []
        self.update(list, self.categoryRow("x", subtitle: nil, calls: { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        XCTAssertEqual(calls, ["action"])
        XCTAssertTrue(rowView.accessibilityActivate())
        XCTAssertEqual(calls, ["action", "updated true"])
        XCTAssertEqual(self.firstSubview(of: UISwitch.self, in: rowView)?.isUserInteractionEnabled, true)
    }

    func test_aSwitchRowsMenuAnchorIsItsSubtitleOrItsSwitch() {
        let list = self.makeList()
        self.update(list, self.categoryRow("x", subtitle: "From Everyone"))
        guard let rowView = list.rowView(tag: AnyHashable("x")), let titleView = self.titleView(in: rowView), let detailView = titleView.detailView else {
            return XCTFail("the row or its subtitle is not loaded")
        }
        XCTAssertTrue(list.rowValueView(tag: AnyHashable("x")) === detailView)

        self.update(list, self.categoryRow("x", subtitle: nil))
        XCTAssertTrue(list.rowValueView(tag: AnyHashable("x")) is UISwitch)
    }

    func test_contextMenuDimsASwitchRowsAnchor() {
        for subtitle in ["From Everyone", nil] as [String?] {
            let list = self.makeList()
            self.update(list, self.categoryRow("x", subtitle: subtitle))
            guard let anchor = list.rowValueView(tag: AnyHashable("x")), anchor !== list.rowView(tag: AnyHashable("x")) else {
                XCTFail("no anchor for subtitle \(String(describing: subtitle))")
                continue
            }
            list.setRowHasContextMenu(tag: AnyHashable("x"), true)
            XCTAssertEqual(anchor.alpha, 0.5, "subtitle \(String(describing: subtitle))")
            list.setRowHasContextMenu(tag: AnyHashable("x"), false)
        }
    }

    /// One row, then a footer: the footer is block 1.
    private func footerSection(_ footer: FormText, linkAction: ((String) -> Void)?) -> [FormSection] {
        return [FormSection(id: AnyHashable("s"), header: nil, footer: footer, rows: [
            FormRow(id: AnyHashable("r"), tag: nil, kind: .disclosure(FormDisclosure(title: "Names on Lock Screen", value: "", icon: nil, titleIcon: nil, action: {})))
        ], footerLinkAction: linkAction)]
    }

    /// What a touch on `run` does: the footer text's tap handler with that run's attributes, as ImmediateTextView's
    /// recognizer calls it (the test process delivers no touches). False when the text takes no taps: the recognizer
    /// exists only while the text has a highlight action, so a text without one takes none, whatever its tap handler.
    private func tapText(in block: FormBlockComponent.View, at run: String) -> Bool {
        guard let textView = block.textView as? ImmediateTextView, let text = textView.attributedText, textView.highlightAttributeAction != nil, let tap = textView.tapAttributeAction else {
            return false
        }
        let range = (text.string as NSString).range(of: run)
        guard range.location != NSNotFound else {
            return false
        }
        tap(text.attributes(at: range.location, effectiveRange: nil), range.location)
        return true
    }

    /// Notifications' footer link is `[iOS Settings]()`, an empty target: it is still a link, a touch on it and
    /// VoiceOver's activation both open it (a touch beside it does nothing), and a footer equal but for its action runs
    /// the latest content's action.
    func test_aFooterLinkWithAnEmptyTargetRunsTheLatestAction() {
        let list = self.makeList()
        var calls: [String] = []
        let text = FormText.markdown("Turn it on in [iOS Settings]().")
        self.update(list, self.footerSection(text, linkAction: { calls.append("A:\($0)") }))
        guard let footer = list.blockView(at: 1) else {
            return XCTFail("the footer is not loaded")
        }
        XCTAssertTrue(footer.accessibilityTraits.contains(.link))
        XCTAssertTrue(self.tapText(in: footer, at: "Turn it on in "))
        XCTAssertEqual(calls, [])
        XCTAssertTrue(self.tapText(in: footer, at: "iOS Settings"))
        XCTAssertEqual(calls, ["A:"])
        XCTAssertTrue(footer.accessibilityActivate())
        XCTAssertEqual(calls, ["A:", "A:"])

        self.update(list, self.footerSection(text, linkAction: { calls.append("B:\($0)") }))
        guard let latest = list.blockView(at: 1) else {
            return XCTFail("the footer is not loaded")
        }
        XCTAssertTrue(self.tapText(in: latest, at: "iOS Settings"))
        XCTAssertTrue(latest.accessibilityActivate())
        XCTAssertEqual(calls, ["A:", "A:", "B:", "B:"])
    }

    func test_aFooterLinkPassesItsTarget() {
        let list = self.makeList()
        var targets: [String] = []
        self.update(list, self.footerSection(.markdown("See [the docs](https://example.org)."), linkAction: { targets.append($0) }))
        guard let footer = list.blockView(at: 1) else {
            return XCTFail("the footer is not loaded")
        }
        XCTAssertTrue(footer.accessibilityActivate())
        XCTAssertEqual(targets, ["https://example.org"])
    }

    /// A translation without the brackets has no link (Notifications' footer is markdown with an action either way), and a
    /// footer without an action takes no taps: each reads as plain text and activating it runs nothing, and a touch on
    /// the bracket-less one runs nothing either.
    func test_aFooterWithoutALinkIsNotALink() {
        let list = self.makeList()
        var calls = 0
        self.update(list, self.footerSection(.plain("No link here"), linkAction: { _ in calls += 1 }))
        guard let plain = list.blockView(at: 1) else {
            return XCTFail("the footer is not loaded")
        }
        XCTAssertTrue(plain.accessibilityTraits.contains(.staticText))
        XCTAssertFalse(plain.accessibilityTraits.contains(.link))
        XCTAssertFalse(plain.accessibilityActivate())
        XCTAssertEqual(calls, 0)

        let bracketless = self.makeList()
        self.update(bracketless, self.footerSection(.markdown("Turn it on in iOS Settings."), linkAction: { _ in calls += 1 }))
        guard let unbracketed = bracketless.blockView(at: 1) else {
            return XCTFail("the footer is not loaded")
        }
        XCTAssertTrue(unbracketed.accessibilityTraits.contains(.staticText))
        XCTAssertFalse(unbracketed.accessibilityTraits.contains(.link))
        XCTAssertFalse(unbracketed.accessibilityActivate())
        XCTAssertFalse(self.tapText(in: unbracketed, at: "iOS Settings"))
        XCTAssertEqual(calls, 0)

        let other = self.makeList()
        self.update(other, self.footerSection(.markdown("Open [iOS Settings]()."), linkAction: nil))
        guard let unlinked = other.blockView(at: 1) else {
            return XCTFail("the footer is not loaded")
        }
        XCTAssertFalse(unlinked.accessibilityTraits.contains(.link))
        XCTAssertFalse(unlinked.accessibilityActivate())
    }

    private func infoRow(close: FormInfo.Close?) -> [FormSection] {
        return self.single("info", .info(FormInfo(title: "Title", text: "Text", close: close)))
    }

    private func performTouchUp(_ button: UIButton) {
        var performed = 0
        for target in button.allTargets {
            guard let object = target.base as? NSObject else {
                continue
            }
            for action in button.actions(forTarget: object, forControlEvent: .touchUpInside) ?? [] {
                object.perform(Selector(action))
                performed += 1
            }
        }
        XCTAssertGreaterThan(performed, 0, "the button has no touch-up action")
    }

    /// Notifications' card has a close only while the warning is not suppressed: the button comes and goes with it under
    /// one row id, and a tap runs the latest content's close.
    func test_anInfoRowsCloseFollowsTheLatestContent() {
        let list = self.makeList()
        var calls: [String] = []
        self.update(list, self.infoRow(close: FormInfo.Close(accessibilityLabel: "Close", action: { calls.append("A") })))
        guard let first = list.blockView(tag: AnyHashable("info"))?.rowView as? FormInfoComponent.View, let firstClose = first.closeButton else {
            return XCTFail("no close button")
        }
        self.performTouchUp(firstClose)
        XCTAssertEqual(calls, ["A"])

        self.update(list, self.infoRow(close: FormInfo.Close(accessibilityLabel: "Close", action: { calls.append("B") })))
        guard let second = list.blockView(tag: AnyHashable("info"))?.rowView as? FormInfoComponent.View, let secondClose = second.closeButton else {
            return XCTFail("no close button")
        }
        self.performTouchUp(secondClose)
        XCTAssertEqual(calls, ["A", "B"])

        self.update(list, self.infoRow(close: nil))
        guard let third = list.blockView(tag: AnyHashable("info"))?.rowView as? FormInfoComponent.View else {
            return XCTFail("no info card")
        }
        XCTAssertNil(third.closeButton)
        // Neither read nor touched once it is gone.
        XCTAssertNil(secondClose.superview)
        XCTAssertEqual(calls, ["A", "B"])
    }

    /// VoiceOver reads the card as one text, then its close, and a touch on the close finds the close (Simulator A: with an
    /// explicit element list whose text covered the card, VoiceOver's hit test over the X found the text). As
    /// ItemList's card: a text area over the whole card, under the close button in the view stack, and no explicit
    /// element list, so UIKit hit-tests by the view stack and reads in the order of the frames.
    func test_anInfoRowReadsAsTextThenItsClose() {
        let list = self.makeList()
        self.update(list, self.infoRow(close: FormInfo.Close(accessibilityLabel: "Close", action: {})))
        guard let infoView = list.blockView(tag: AnyHashable("info"))?.rowView as? FormInfoComponent.View, let close = infoView.closeButton, let titleView = infoView.titleView, let textView = infoView.textView else {
            return XCTFail("no info card")
        }
        let area = infoView.textAccessibilityView
        XCTAssertNil(infoView.accessibilityElements)
        XCTAssertTrue(area.isAccessibilityElement)
        XCTAssertEqual(area.accessibilityLabel, "Title\nText")
        XCTAssertEqual(area.accessibilityTraits, .staticText)
        XCTAssertEqual(area.frame, infoView.bounds)
        XCTAssertLessThan(area.frame.minY, close.frame.minY)
        XCTAssertEqual(close.accessibilityLabel, "Close")
        XCTAssertTrue(close.accessibilityTraits.contains(.button))

        // The view stack, bottom to top: the texts, the text area, the close.
        let subviews = infoView.subviews
        guard let areaIndex = subviews.firstIndex(of: area), let closeIndex = subviews.firstIndex(of: close), let titleIndex = subviews.firstIndex(of: titleView), let textIndex = subviews.firstIndex(of: textView) else {
            return XCTFail("the card's views are not its subviews")
        }
        XCTAssertLessThan(titleIndex, areaIndex)
        XCTAssertLessThan(textIndex, areaIndex)
        XCTAssertLessThan(areaIndex, closeIndex)
        // The texts are read only through the area.
        XCTAssertTrue(titleView.accessibilityElementsHidden)
        XCTAssertTrue(textView.accessibilityElementsHidden)
    }

    /// The card takes no tap and shows no highlight: its only press target is the close button.
    func test_anInfoRowTakesNoTap() {
        let list = self.makeList()
        self.update(list, self.infoRow(close: FormInfo.Close(accessibilityLabel: "Close", action: {})))
        guard let rowView = list.blockView(tag: AnyHashable("info"))?.rowView else {
            return XCTFail("no info card")
        }
        XCTAssertNil(self.firstSubview(of: HighlightTrackingButton.self, in: rowView))
        XCTAssertFalse(rowView.accessibilityActivate())
    }

    // MARK: - A disabled switch that reports taps (slice 3b)

    private func disabledSwitchRow(reportsTaps: Bool, _ calls: @escaping (String) -> Void) -> [FormSection] {
        return self.single("x", .toggle(FormToggle(title: "Autoplay Videos", isOn: true, isEnabled: false, updated: { _ in calls("updated") }, activatedWhileDisabled: reportsTaps ? { calls("tooltip") } : nil)))
    }

    /// Power Saving's rows while the battery threshold keeps the mode on: dimmed, and a tap anywhere on the row, the
    /// switch included, tells why (ItemList's `activatedWhileDisabled`).
    func test_aDisabledSwitchReportsTapsWhileDisabled() {
        let list = self.makeList()
        var calls: [String] = []
        self.update(list, self.disabledSwitchRow(reportsTaps: true, { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView, let switchView = self.firstSubview(of: UISwitch.self, in: rowView), let button = self.firstSubview(of: HighlightTrackingButton.self, in: rowView) else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        XCTAssertEqual(calls, ["tooltip"])

        // A touch on the switch reaches the row's button.
        let switchCenter = switchView.convert(CGPoint(x: switchView.bounds.midX, y: switchView.bounds.midY), to: rowView)
        let hit = rowView.hitTest(switchCenter, with: nil)
        XCTAssertFalse(hit === switchView)
        XCTAssertTrue(hit.map { $0 === button || $0.isDescendant(of: button) } ?? false, "hit \(String(describing: hit))")

        XCTAssertTrue(rowView.accessibilityActivate())
        XCTAssertEqual(calls, ["tooltip", "tooltip"])
        XCTAssertTrue(rowView.accessibilityTraits.contains(.notEnabled))
    }

    /// The same disabled switch without the closure (Passcode Lock's wallet rows): nothing happens.
    func test_aDisabledSwitchWithoutTheTapDoesNothing() {
        let list = self.makeList()
        var calls: [String] = []
        self.update(list, self.disabledSwitchRow(reportsTaps: false, { calls.append($0) }))
        guard let rowView = list.blockView(tag: AnyHashable("x"))?.rowView else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        XCTAssertFalse(rowView.accessibilityActivate())
        XCTAssertEqual(calls, [])
    }

    // MARK: - A disabled disclosure (slice 3b)

    /// Auto-Download's media types while it is off: a tap and VoiceOver's activation do nothing, and the row reads as a
    /// dimmed button; turned on in place, the same row opens again.
    func test_aDisabledDisclosureIgnoresTapsUntilEnabled() {
        let list = self.makeList()
        var calls = 0
        func content(_ isEnabled: Bool) -> [FormSection] {
            return self.single("p", .disclosure(FormDisclosure(title: "Photos", value: "", detail: "On for all chats", icon: nil, titleIcon: nil, isEnabled: isEnabled, action: {
                calls += 1
            })))
        }
        self.update(list, content(false))
        guard let blockView = list.blockView(tag: AnyHashable("p")), let rowView = blockView.rowView else {
            return XCTFail("the row is not loaded")
        }
        self.tapRow(rowView)
        let _ = rowView.accessibilityActivate()
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(rowView.accessibilityTraits, [.button, .notEnabled])

        self.update(list, content(true))
        XCTAssertTrue(list.blockView(tag: AnyHashable("p")) === blockView)
        XCTAssertTrue(blockView.rowView === rowView)
        self.tapRow(rowView)
        XCTAssertEqual(calls, 1)
    }
}

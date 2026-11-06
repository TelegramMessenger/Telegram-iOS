import XCTest
@testable import CoreListDemo

/// A row that grows a lot in one animated pass (a streamed reply's last chunk) pushes the rows after it out of the
/// loaded window, and they are carried until their position animation ends. A run they all belong to has left the
/// loaded window too: its header is carried with them, as one piece with the row under it, rather than dropped in the
/// frame of the pass while its rows are still on screen.
final class CrossingAttachmentCarryTests: XCTestCase {
    private let viewport = CGSize(width: 390, height: 600)
    private let preloadMargin: CGFloat = 200

    /// A header at the top of its run, as the top edge places it while the run's first row is on screen.
    func testAHeaderLeavesWithTheRowsAGrowingRowPushesOut() throws {
        let fixture = VirtualListFixture(viewport: viewport,
                                         items: items(firstHeight: 50, edge: .top),
                                         preloadMargin: preloadMargin)
        let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
        let headerY = try XCTUnwrap(fixture.listView.attachmentScreenY(serial: header.serial))
        let rowY = try XCTUnwrap(fixture.renderedY(identity: 1))

        fixture.apply(items(firstHeight: 2000, edge: .top), duration: 4)

        XCTAssertFalse(fixture.loadedIndices.contains(1))
        XCTAssertTrue(header.view.isDescendant(of: fixture.listView))
        XCTAssertEqual(try XCTUnwrap(fixture.listView.crossingAttachmentScreenY(serial: header.serial)),
                       headerY, accuracy: 1)

        fixture.advance(by: 2)
        let midwayHeaderY = try XCTUnwrap(fixture.listView.crossingAttachmentScreenY(serial: header.serial))
        let midwayRowY = try XCTUnwrap(fixture.renderedY(identity: 1))
        XCTAssertGreaterThan(midwayHeaderY, headerY + 100)
        XCTAssertEqual(midwayHeaderY - midwayRowY, headerY - rowY, accuracy: 1)

        fixture.advance(by: 3)
        XCTAssertFalse(header.view.isDescendant(of: fixture.listView))
        XCTAssertNil(fixture.listView.crossingAttachmentScreenY(serial: header.serial))
        XCTAssertTrue(fixture.crossingCarryIdentities.isEmpty)
    }

    /// The chat's shape: a floating header held at the screen's edge by its run (in the rotated chat, a day's date at
    /// the top of the screen) leaves with the row under it.
    func testAFloatingHeaderHeldAtTheEdgeLeavesWithTheRowUnderIt() throws {
        let fixture = VirtualListFixture(viewport: viewport,
                                         items: items(firstHeight: 50, edge: .bottom),
                                         preloadMargin: preloadMargin)
        let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
        let headerY = try XCTUnwrap(fixture.listView.attachmentScreenY(serial: header.serial))
        XCTAssertEqual(headerY, viewport.height - 30, accuracy: 1e-6)
        // The row the header lies over.
        let rowUnder = 11
        let rowY = try XCTUnwrap(fixture.renderedY(identity: rowUnder))
        XCTAssertEqual(rowY, 550, accuracy: 1e-6)

        fixture.apply(items(firstHeight: 2000, edge: .bottom), duration: 4)

        XCTAssertTrue(header.view.isDescendant(of: fixture.listView))
        XCTAssertEqual(try XCTUnwrap(fixture.listView.crossingAttachmentScreenY(serial: header.serial)),
                       headerY, accuracy: 1)

        fixture.advance(by: 2)
        let midwayHeaderY = try XCTUnwrap(fixture.listView.crossingAttachmentScreenY(serial: header.serial))
        let midwayRowY = try XCTUnwrap(fixture.renderedY(identity: rowUnder))
        XCTAssertGreaterThan(midwayHeaderY, headerY + 100)
        XCTAssertEqual(midwayHeaderY - midwayRowY, headerY - rowY, accuracy: 1)

        fixture.advance(by: 3)
        XCTAssertFalse(header.view.isDescendant(of: fixture.listView))
        XCTAssertTrue(fixture.crossingCarryIdentities.isEmpty)
    }

    /// What reaches the render server: the carried header is drawn above the carried rows and gets the same additive
    /// slide as the row under it, so the two cannot drift apart on screen.
    func testTheCarriedHeaderGetsTheSameCoreAnimationSlideAsItsRow() throws {
        let fixture = VirtualListFixture(viewport: viewport,
                                         items: items(firstHeight: 50, edge: .bottom),
                                         preloadMargin: preloadMargin,
                                         emitsCA: true)
        let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
        let rowView = try XCTUnwrap(fixture.view(identity: 11))

        fixture.apply(items(firstHeight: 2000, edge: .bottom), duration: 0.4)

        XCTAssertTrue(fixture.crossingCarryViews.contains { $0 === rowView })
        let headerLayer = header.view.layer
        let rowLayer = rowView.layer
        XCTAssertEqual(headerLayer.position.y - rowLayer.position.y, 20, accuracy: 1e-6)
        let key = "CoreListAnimation.positionY"
        let headerSlide = try XCTUnwrap(headerLayer.animation(forKey: key) as? CABasicAnimation)
        let rowSlide = try XCTUnwrap(rowLayer.animation(forKey: key) as? CABasicAnimation)
        XCTAssertTrue(headerSlide.isAdditive)
        XCTAssertEqual(headerSlide.keyPath, rowSlide.keyPath)
        XCTAssertEqual(try XCTUnwrap(headerSlide.fromValue as? NSNumber).doubleValue,
                       try XCTUnwrap(rowSlide.fromValue as? NSNumber).doubleValue, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(headerSlide.toValue as? NSNumber).doubleValue,
                       try XCTUnwrap(rowSlide.toValue as? NSNumber).doubleValue, accuracy: 1e-6)
        XCTAssertEqual(headerSlide.duration, rowSlide.duration, accuracy: 1e-9)
        XCTAssertEqual(headerSlide.timingFunction, rowSlide.timingFunction)
        // Above the rows it leaves with.
        let headerOverlay = try XCTUnwrap(header.view.superview)
        let rowOverlay = try XCTUnwrap(rowView.superview)
        let overlays = try XCTUnwrap(headerOverlay.superview).subviews
        XCTAssertGreaterThan(try XCTUnwrap(overlays.firstIndex(of: headerOverlay)),
                             try XCTUnwrap(overlays.firstIndex(of: rowOverlay)))
    }

    /// Pushed out during a fling: the header held at the edge had the flight's keyframe, which keeps it there as the
    /// content moves. Carried, it moves with its row instead, from where it is drawn: the keyframe goes.
    func testACarriedHeaderDropsTheFlightKeyframe() throws {
        let fixture = VirtualListFixture(viewport: viewport,
                                         items: items(firstHeight: 50, edge: .bottom),
                                         preloadMargin: preloadMargin,
                                         emitsCA: true)
        let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
        let live = fixture.listView.engine.offset
        fixture.listView.activeScrollFlight = ScrollFlight(
            trajectory: Trajectory(samples: (0...50).map { i in
                .init(t: 0.5 * Double(i) / 50, offset: live + 200 * CGFloat(i) / 50, velocity: 0)
            }),
            beginTime: 0)
        fixture.listView.renderAttachments()
        XCTAssertNotNil(header.view.layer.animation(forKey: CoreVirtualListView.attachmentFlightKey),
                        "precondition: the held header rides the flight")

        fixture.apply(items(firstHeight: 2000, edge: .bottom), duration: 0.4)

        XCTAssertNotNil(fixture.listView.crossingAttachmentScreenY(serial: header.serial))
        XCTAssertNil(header.view.layer.animation(forKey: CoreVirtualListView.attachmentFlightKey))
        XCTAssertNotNil(header.view.layer.animation(forKey: "CoreListAnimation.positionY"))
    }

    /// The reverse: a row that shrinks a lot pulls a run into the window from past its edge. Its header slides in with
    /// the row under it rather than waiting at its place for its rows to arrive.
    func testAHeaderSlidesInWithTheRowsAShrinkingRowPullsIn() throws {
        for edge in [CoreListAttachmentEdge.top, .bottom] {
            let fixture = VirtualListFixture(viewport: viewport,
                                             items: items(firstHeight: 2000, edge: edge),
                                             preloadMargin: preloadMargin)
            XCTAssertNil(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })

            fixture.apply(items(firstHeight: 50, edge: edge), duration: 4)

            let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
            let settledHeaderY = try XCTUnwrap(fixture.listView.attachmentScreenY(serial: header.serial))
            // The row it lies over once settled: the run's first row for a top header, the one at the screen's
            // bottom edge for a header held there.
            let rowUnder = edge == .top ? 1 : 11
            let settledRowY = try XCTUnwrap(fixture.settledScreenY(identity: rowUnder))
            func presentedHeaderY() -> CGFloat {
                settledHeaderY + (fixture.animationController.positionOffset(
                    owner: .attachment(header.serial), at: fixture.animationController.now()) ?? 0)
            }
            XCTAssertEqual(presentedHeaderY() - (try XCTUnwrap(fixture.renderedY(identity: rowUnder))),
                           settledHeaderY - settledRowY, accuracy: 1, "\(edge) header at the start")
            XCTAssertGreaterThan(presentedHeaderY(), viewport.height + 1000, "\(edge) header at the start")
            fixture.advance(by: 2)
            XCTAssertEqual(presentedHeaderY() - (try XCTUnwrap(fixture.renderedY(identity: rowUnder))),
                           settledHeaderY - settledRowY, accuracy: 1, "\(edge) header midway")
            fixture.advance(by: 3)
            XCTAssertEqual(presentedHeaderY(), settledHeaderY, accuracy: 1e-6, "\(edge) header at rest")
        }
    }

    /// Rows pushed out and carried come back into the window before their move ends (the row that grew shrinks
    /// again). Their run's attachment is the window's again, and it goes on from where the carried one is drawn.
    func testACarriedHeaderWhoseRowsComeBackGoesOnFromWhereItIs() throws {
        for edge in [CoreListAttachmentEdge.top, .bottom] {
            let fixture = VirtualListFixture(viewport: viewport,
                                             items: items(firstHeight: 50, edge: edge),
                                             preloadMargin: preloadMargin)
            let carried = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
            fixture.apply(items(firstHeight: 2000, edge: edge), duration: 4)
            fixture.advance(by: 1)
            let carriedY = try XCTUnwrap(fixture.listView.crossingAttachmentScreenY(serial: carried.serial))

            fixture.apply(items(firstHeight: 50, edge: edge), duration: 4)

            XCTAssertNil(fixture.listView.crossingAttachmentScreenY(serial: carried.serial))
            let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
            XCTAssertTrue(header.view.isDescendant(of: fixture.listView))
            let settledY = try XCTUnwrap(fixture.listView.attachmentScreenY(serial: header.serial))
            func presentedY() -> CGFloat {
                let now = fixture.animationController.now()
                return settledY - fixture.animationController.viewportOffset(at: now)
                    + (fixture.animationController.positionOffset(owner: .attachment(header.serial), at: now) ?? 0)
            }
            XCTAssertEqual(presentedY(), carriedY, accuracy: 1, "\(edge) header when its rows come back")
            XCTAssertEqual(try XCTUnwrap(fixture.opacity(identity: 1) ?? 1), 1, accuracy: 1e-6)
            fixture.advance(by: 5)
            XCTAssertEqual(presentedY(), settledY, accuracy: 1e-6, "\(edge) header at rest")
        }
    }

    /// A scroll brings part of a carried run back into the window before its rows' move ends. The run has its
    /// attachment in the window again: it goes on from where the carried one is drawn, which leaves (no second date).
    func testACarriedHeaderWhoseRunAScrollBringsBackMovesOnFromWhereItIs() throws {
        for edge in [CoreListAttachmentEdge.top, .bottom] {
            let fixture = VirtualListFixture(viewport: viewport,
                                             items: items(firstHeight: 50, edge: edge),
                                             preloadMargin: preloadMargin)
            let carried = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
            fixture.apply(items(firstHeight: 2000, edge: edge), duration: 4)
            fixture.advance(by: 1)
            // Scrolled in steps, as a drag goes: each step's window declares the edge the next one may reach.
            var carriedY: CGFloat?
            var scrolled: CGFloat = 0
            for step in 1...30 {
                guard let y = fixture.listView.crossingAttachmentScreenY(serial: carried.serial) else { break }
                carriedY = y
                let offsetBefore = fixture.listView.engine.offset
                fixture.scroll(to: CGFloat(step) * 100)
                scrolled = fixture.listView.engine.offset - offsetBefore
            }
            let carriedYBeforeTheStep = try XCTUnwrap(carriedY)
            XCTAssertNil(fixture.listView.crossingAttachmentScreenY(serial: carried.serial), "\(edge): one date")
            XCTAssertFalse(carried.view.isDescendant(of: fixture.listView), "\(edge): one date")
            let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
            func presentedY() -> CGFloat? {
                guard let settledY = fixture.listView.attachmentScreenY(serial: header.serial) else { return nil }
                let now = fixture.animationController.now()
                return settledY - fixture.animationController.viewportOffset(at: now)
                    + (fixture.animationController.positionOffset(owner: .attachment(header.serial), at: now) ?? 0)
            }
            XCTAssertEqual(try XCTUnwrap(presentedY()), carriedYBeforeTheStep - scrolled, accuracy: 1, "\(edge) when back")
            fixture.advance(by: 5)
            XCTAssertEqual(try XCTUnwrap(presentedY()),
                           try XCTUnwrap(fixture.listView.attachmentScreenY(serial: header.serial)),
                           accuracy: 1e-6, "\(edge) at rest")
        }
    }

    /// A row growing on every frame, faster than a pass's animation, as a stream does. The header is never dropped
    /// while it is on screen, and none outlives the stream.
    func testAHeaderSurvivesARowGrowingEveryFrame() throws {
        let fixture = VirtualListFixture(viewport: viewport,
                                         items: items(firstHeight: 50, edge: .bottom),
                                         preloadMargin: preloadMargin)
        let header = try XCTUnwrap(fixture.activeWindow.attachments.first { $0.key == AnyHashable("date1") })
        var height: CGFloat = 50
        var sawCarry = false
        for pass in 0..<30 {
            let wasOnScreen: Bool = {
                let y = fixture.listView.attachmentScreenY(serial: header.serial)
                    ?? fixture.listView.crossingAttachmentScreenY(serial: header.serial)
                guard let y, header.view.isDescendant(of: fixture.listView) else { return false }
                return y < viewport.height && y + 30 > 0
            }()
            height += 100
            fixture.apply(items(firstHeight: height, edge: .bottom), duration: 0.3)
            if wasOnScreen {
                XCTAssertTrue(header.view.isDescendant(of: fixture.listView), "header vanished in pass \(pass)")
            }
            sawCarry = sawCarry || fixture.listView.crossingAttachmentScreenY(serial: header.serial) != nil
            fixture.advance(by: 0.05)
        }
        XCTAssertTrue(sawCarry)
        fixture.advance(by: 1)
        XCTAssertNil(fixture.listView.crossingAttachmentScreenY(serial: header.serial))
        XCTAssertFalse(header.view.isDescendant(of: fixture.listView))
        XCTAssertTrue(fixture.crossingCarryIdentities.isEmpty)
    }

    /// Row 0 is its own run ("date0"), as a streamed reply on a new day; rows 1... are the day before ("date1").
    private func items(firstHeight: CGFloat, edge: CoreListAttachmentEdge) -> [CoreListItem] {
        (0..<40).map { id in
            GrowingAttachedItem(id: id,
                                height: id == 0 ? firstHeight : 50,
                                attachedItems: [
                                    (id == 0 ? "date0" : "date1"): FixedHeightAttachment(
                                        label: id == 0 ? "today" : "yesterday",
                                        height: 30,
                                        placement: .overlay,
                                        edge: edge,
                                        isFloating: true)
                                ])
        }
    }

    /// A row that publishes attachments and changes height in place (reconciled, not replaced).
    private final class GrowingAttachedItem: CoreListItem {
        let id: Int
        let height: CGFloat
        let attachedItems: [AnyHashable: CoreListAttachedItem]

        var identity: AnyHashable { id }

        init(id: Int, height: CGFloat, attachedItems: [AnyHashable: CoreListAttachedItem]) {
            self.id = id
            self.height = height
            self.attachedItems = attachedItems
        }

        func view() -> UIView & CoreListItemView {
            let view = ContentResizableItemView()
            apply(to: view, transition: .immediate)
            return view
        }

        func isEqual(to other: CoreListItem) -> Bool {
            guard let other = other as? GrowingAttachedItem else { return false }
            return id == other.id && height == other.height
        }

        func apply(to view: UIView & CoreListItemView, transition: CoreListTransition) {
            (view as? ContentResizableItemView)?.applyContent(height)
        }
    }
}

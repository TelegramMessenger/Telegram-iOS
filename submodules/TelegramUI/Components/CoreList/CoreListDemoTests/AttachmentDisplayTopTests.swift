import XCTest
import UIKit
@testable import CoreListDemo

/// `CoreListAttachmentDisplayTop.followsFirstRow` (News's header, whose bottom edge folds with the list): a top
/// attachment's display anchor is `max(minimum, row 0's top)` while row 0 is in the window, `minimum` otherwise, in the
/// solve at rest and in the flight tracks composed from the same map (an anchor floor in frame space).
final class AttachmentDisplayTopTests: XCTestCase {
    private let topInset: CGFloat = 150.0
    private let minimum: CGFloat = 96.0

    private func groupedItems(count: Int = 60, groupSize: Int = 5, placement: CoreListAttachmentPlacement = .overlay) -> [CoreListItem] {
        (0 ..< count).map { index in
            let group = index / groupSize
            return AttachedItem(id: index, height: 50,
                                attachedItems: ["date\(group)": FixedHeightAttachment(
                                    label: "group\(group)", height: 30,
                                    placement: placement, edge: .top, isFloating: true)])
        }
    }

    private func ramp(from: CGFloat, to: CGFloat, steps: Int = 60) -> Trajectory {
        Trajectory(samples: (0 ... steps).map { i in
            let phase = CGFloat(i) / CGFloat(steps)
            return .init(t: 0.6 * Double(phase), offset: from + (to - from) * phase, velocity: 0)
        })
    }

    private func flooredMap(floor: CGFloat? = 200.0) -> AttachmentOffsetMap {
        AttachmentOffsetMap(bandTop: 0, bandBottom: 1000, height: 30, anchor: 100, contentBase: 0,
                            edge: .top, isFloating: true, anchorFloor: floor)
    }

    func testAFloorHoldsTheAnchorAtTheFirstRow() {
        let map = self.flooredMap()
        XCTAssertEqual(map.y(atOffset: 0), 200, accuracy: 1e-9, "100 + 0 is under the floor")
        XCTAssertEqual(map.y(atOffset: 150), 250, accuracy: 1e-9, "100 + 150 is above it")
    }

    func testAFlightsTrackFollowsTheFloor() {
        let map = self.flooredMap()
        let trajectory = self.ramp(from: 0, to: 300)
        let composed = map.composedKeyframe(trajectory: trajectory)
        let settled = map.y(atOffset: 300)
        XCTAssertEqual(composed.values.count, trajectory.samples.count)
        for (value, sample) in zip(composed.values, trajectory.samples) {
            XCTAssertEqual(value, map.y(atOffset: sample.offset) - settled, accuracy: 1e-9)
        }
        XCTAssertEqual(composed.values.first ?? .nan, 200 - settled, accuracy: 1e-9, "non-vacuity: the flight starts on the floor")
    }

    func testTheBreakpointsAccountForTheFloor() {
        let map = self.flooredMap()
        XCTAssertEqual(map.lowBreakpoint ?? .nan, 100, accuracy: 1e-9, "the anchor leaves the floor at 100")
        XCTAssertEqual(map.y(atOffset: 99), 200, accuracy: 1e-9)
        XCTAssertEqual(map.y(atOffset: 101), 201, accuracy: 1e-9)
        XCTAssertEqual(self.flooredMap(floor: nil).lowBreakpoint ?? .nan, -100, accuracy: 1e-9, "no floor: as before")
    }

    // MARK: The list

    private func makeFixture(placement: CoreListAttachmentPlacement = .overlay, emitsCA: Bool = false) -> VirtualListFixture {
        let fixture = VirtualListFixture(viewport: CGSize(width: 390, height: 800), items: self.groupedItems(placement: placement), emitsCA: emitsCA)
        fixture.listView.applyChanges(newInsets: UIEdgeInsets(top: self.topInset, left: 0, bottom: 0, right: 0), transition: .immediate)
        return fixture
    }

    /// The attachment of the run holding row `index`, in the list's coordinates (by default the first run's).
    private func topAttachmentFrame(_ fixture: VirtualListFixture, runOfRow index: Int = 0) -> CGRect? {
        guard let attachment = fixture.activeWindow.attachments.first(where: { $0.memberRange.contains(index) }) else {
            return nil
        }
        return fixture.listView.convert(attachment.view.bounds, from: attachment.view)
    }

    func testFollowsFirstRow_sticksAtTheFirstRowBelowTheMinimum() {
        let fixture = self.makeFixture()
        fixture.listView.updateAttachmentDisplayTop(.followsFirstRow(minimum: self.minimum))
        let rest = fixture.listView.engine.offset
        fixture.scroll(to: rest + 20)
        let rowTop = fixture.screenY(forIndex: 0) ?? .nan
        XCTAssertEqual(rowTop, self.topInset - 20, accuracy: 0.5, "precondition: row 0's top")
        XCTAssertEqual(self.topAttachmentFrame(fixture)?.minY ?? .nan, rowTop, accuracy: 0.5)
    }

    func testFollowsFirstRow_sticksAtTheMinimumAboveIt() {
        let fixture = self.makeFixture()
        fixture.listView.updateAttachmentDisplayTop(.followsFirstRow(minimum: self.minimum))
        let rest = fixture.listView.engine.offset
        fixture.scroll(to: rest + 120)
        XCTAssertLessThan(fixture.screenY(forIndex: 0) ?? .nan, self.minimum, "precondition: row 0 is above the minimum")
        XCTAssertEqual(self.topAttachmentFrame(fixture)?.minY ?? .nan, self.minimum, accuracy: 0.5)
    }

    func testFollowsFirstRow_withRowZeroUnloaded_sticksAtTheMinimum() {
        let fixture = self.makeFixture()
        fixture.listView.updateAttachmentDisplayTop(.followsFirstRow(minimum: self.minimum))
        let rest = fixture.listView.engine.offset
        // Deep enough that row 0 unloads, then row 23 (run 4, rows 20-24) placed across the minimum's line, measured (a
        // scroll this far re-bases the engine's coordinates).
        fixture.scroll(to: rest + 1220)
        if let row23 = fixture.screenY(forIndex: 23) {
            fixture.scroll(to: fixture.listView.engine.offset + row23 - (self.minimum - 25.0))
        }
        XCTAssertNil(fixture.screenY(forIndex: 0), "precondition: row 0 is not loaded")
        let row23 = fixture.screenY(forIndex: 23) ?? .nan
        XCTAssertEqual(row23, self.minimum - 25.0, accuracy: 0.5, "precondition: row 23 is across the minimum's line")
        XCTAssertEqual(self.topAttachmentFrame(fixture, runOfRow: 23)?.minY ?? .nan, self.minimum, accuracy: 0.5)
    }

    func testInsets_isTodaysSolve() {
        let reference = self.makeFixture()
        let fixture = self.makeFixture()
        fixture.listView.updateAttachmentDisplayTop(.followsFirstRow(minimum: self.minimum))
        fixture.listView.updateAttachmentDisplayTop(.insets)
        for fixture in [reference, fixture] {
            fixture.scroll(to: fixture.listView.engine.offset + 40)
        }
        let expected = self.topAttachmentFrame(reference)
        XCTAssertNotNil(expected)
        XCTAssertEqual(self.topAttachmentFrame(fixture)?.minY ?? .nan, expected?.minY ?? .nan, accuracy: 1e-6)
        XCTAssertEqual(expected?.minY ?? .nan, self.topInset, accuracy: 0.5, "non-vacuity: .insets sticks at the inset")
    }

    // MARK: Reserved space, and what the floor amounts to

    /// A first run whose attachment reserves its space above row 0 keeps it there: the floor is the content's top (row
    /// 0's reserved space included), not row 0's own top, which would push the attachment down over the row.
    func testFollowsFirstRow_keepsAReservedAttachmentInItsSlot() {
        let fixture = self.makeFixture(placement: .reservesSpace)
        fixture.listView.updateAttachmentDisplayTop(.followsFirstRow(minimum: self.minimum))
        fixture.scroll(to: fixture.listView.engine.offset + 10)
        let rowTop = fixture.screenY(forIndex: 0) ?? .nan
        XCTAssertGreaterThan(rowTop - 30.0, self.minimum, "precondition: the slot is below the minimum")
        XCTAssertEqual(self.topAttachmentFrame(fixture)?.minY ?? .nan, rowTop - 30.0, accuracy: 0.5)
    }

    /// The attachments' frames of two lists, matched by the first row of their runs.
    private func attachmentFrames(_ fixture: VirtualListFixture) -> [Int: CGRect] {
        var result: [Int: CGRect] = [:]
        for attachment in fixture.activeWindow.attachments {
            result[attachment.memberRange.lowerBound] = fixture.listView.convert(attachment.view.bounds, from: attachment.view)
        }
        return result
    }

    private func fixedTopFixture(placement: CoreListAttachmentPlacement, emitsCA: Bool = false) -> VirtualListFixture {
        let fixture = self.makeFixture(placement: placement, emitsCA: emitsCA)
        fixture.listView.updateAttachmentDisplayInsets(UIEdgeInsets(top: self.minimum, left: 0, bottom: 0, right: 0))
        return fixture
    }

    /// Every run's band starts at or below the content's top, so the floor never binds: following the first row places
    /// every attachment where a display top fixed at the minimum does, in the riding range, the fold and deep in the
    /// list, for overlaid and reserving attachments alike.
    func testFollowsFirstRow_placesAttachmentsAsAFixedDisplayTopAtTheMinimum() {
        for placement in [CoreListAttachmentPlacement.overlay, .reservesSpace] {
            let riding = self.makeFixture(placement: placement)
            riding.listView.updateAttachmentDisplayTop(.followsFirstRow(minimum: self.minimum))
            let fixed = self.fixedTopFixture(placement: placement)
            let rest = riding.listView.engine.offset
            XCTAssertEqual(fixed.listView.engine.offset, rest, accuracy: 1e-6)
            var stuck = 0
            for delta: CGFloat in [10.0, 40.0, 75.0, 120.0, 300.0, 1220.0] {
                riding.scroll(to: rest + delta)
                fixed.scroll(to: rest + delta)
                let ridingFrames = self.attachmentFrames(riding)
                let fixedFrames = self.attachmentFrames(fixed)
                XCTAssertFalse(ridingFrames.isEmpty)
                XCTAssertEqual(Set(ridingFrames.keys), Set(fixedFrames.keys), "\(placement) +\(delta)")
                for (run, frame) in ridingFrames {
                    XCTAssertEqual(frame.minY, fixedFrames[run]?.minY ?? .nan, accuracy: 1e-6, "\(placement) +\(delta) run \(run)")
                    if abs(frame.minY - self.minimum) < 0.5 {
                        stuck += 1
                    }
                }
            }
            XCTAssertGreaterThan(stuck, 0, "non-vacuity: \(placement) attachments stuck at the minimum")
        }
    }

    /// A flight's tracks, and a re-emitted one's (a re-bake, a brake), are the same as under the fixed display top.
    func testFollowsFirstRow_flightTracksAreAFixedDisplayTopsAtTheMinimum() {
        for placement in [CoreListAttachmentPlacement.overlay, .reservesSpace] {
            let riding = self.makeFixture(placement: placement, emitsCA: true)
            riding.listView.updateAttachmentDisplayTop(.followsFirstRow(minimum: self.minimum))
            let fixed = self.fixedTopFixture(placement: placement, emitsCA: true)
            let live = riding.listView.engine.offset
            var tracked = 0
            for trajectory in [self.ramp(from: live, to: live + 300), self.ramp(from: live, to: live + 140, steps: 30)] {
                for fixture in [riding, fixed] {
                    fixture.listView.activeScrollFlight = ScrollFlight(trajectory: trajectory, beginTime: 0)
                    fixture.listView.renderAttachments()
                }
                var fixedTracks: [Int: [Double]] = [:]
                for attachment in fixed.activeWindow.attachments {
                    let animation = attachment.view.layer.animation(forKey: CoreVirtualListView.attachmentFlightKey) as? CAKeyframeAnimation
                    fixedTracks[attachment.memberRange.lowerBound] = (animation?.values as? [NSNumber])?.map(\.doubleValue) ?? []
                }
                for attachment in riding.activeWindow.attachments {
                    let animation = attachment.view.layer.animation(forKey: CoreVirtualListView.attachmentFlightKey) as? CAKeyframeAnimation
                    let values = (animation?.values as? [NSNumber])?.map(\.doubleValue) ?? []
                    let expected = fixedTracks[attachment.memberRange.lowerBound] ?? []
                    XCTAssertEqual(values.count, expected.count, "\(placement) run \(attachment.memberRange.lowerBound)")
                    for (value, other) in zip(values, expected) {
                        XCTAssertEqual(value, other, accuracy: 1e-6)
                    }
                    if !values.isEmpty {
                        tracked += 1
                    }
                }
            }
            XCTAssertGreaterThan(tracked, 0, "non-vacuity: \(placement) flights install tracks")
        }
    }
}

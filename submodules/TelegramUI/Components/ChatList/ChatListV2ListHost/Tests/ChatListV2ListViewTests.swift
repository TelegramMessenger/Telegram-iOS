import XCTest
import UIKit
@testable import CoreList
import ChatListV2Model
import ChatListV2ListHost

final class TestRowView: UIView, CoreListItemView {
    var height: CGFloat = 76.0
    var onContentDidChange: ((Bool) -> Void)?

    func update(width: CGFloat, transition: CoreListTransition) -> CGFloat {
        return self.height
    }
}

final class TestRow: CoreListItem {
    let identity: AnyHashable
    let height: CGFloat

    init(_ id: String, height: CGFloat = 76.0) {
        self.identity = AnyHashable(id)
        self.height = height
    }

    func view() -> UIView & CoreListItemView {
        let view = TestRowView()
        view.height = self.height
        return view
    }

    func isEqual(to other: CoreListItem) -> Bool {
        guard let other = other as? TestRow else {
            return false
        }
        return other.identity == self.identity && other.height == self.height
    }

    func apply(to view: UIView & CoreListItemView, transition: CoreListTransition) {
        (view as? TestRowView)?.height = self.height
    }
}

final class ChatListV2ListViewTests: XCTestCase {
    private let size = CGSize(width: 402.0, height: 874.0)
    private let insets = UIEdgeInsets(top: 150.0, left: 0.0, bottom: 83.0, right: 0.0)

    private func rows(_ count: Int, prefix: String = "r") -> [CoreListItem] {
        return (0 ..< count).map { TestRow("\(prefix)\($0)") }
    }

    private func makeList(rowCount: Int = 30) -> ChatListV2ListView {
        let list = ChatListV2ListView(preloadMargin: 160.0)
        list.frame = CGRect(origin: CGPoint(), size: self.size)
        list.update(size: self.size, insets: self.insets, items: self.rows(rowCount), transition: .immediate)
        return list
    }

    private func frame(_ list: ChatListV2ListView, _ id: String) -> CGRect? {
        guard let index = list.items.firstIndex(where: { $0.identity == AnyHashable(id) }), let view = list.coreList.loadedItemView(at: index) else {
            return nil
        }
        return list.coreList.presentedFrame(of: view)
    }

    /// The snap after a short stories pull. The header's stories strip animates only when it is driven every frame
    /// (`StoryPeerListComponent` drops the transition it is given), so the snap plays as the engine's own animated scroll,
    /// which `.stepped` mode reports every frame, as ListView's animated scroll did (`scrollToOffsetFromTop(_:animated:
    /// true)`). One animated pass reported once: the strip jumped while the rows slid.
    func test_anAnimatedScroll_inSteppedMode_isTheEnginesMotion_reportedEachFrame() {
        let list = self.makeList()
        list.setStoriesInset(96.0)
        list.scroll(toOffset: -20.0, transition: .immediate)
        list.coreList.physicsScrollEngine?.decelerationMode = .stepped
        var reported: [CGFloat] = []
        list.onOffsetChanged = { offset, _ in
            if case let .known(value) = offset {
                reported.append(value)
            }
        }
        list.animateScroll(toOffset: 0.0)
        XCTAssertTrue(list.isMoving, "the snap is not a motion of the list")
        if case let .known(value) = list.offset {
            XCTAssertEqual(value, -20.0, accuracy: 0.5, "the snap jumped")
        } else {
            XCTFail("the offset is not known")
        }
        // The frames a window's display link would deliver.
        guard let engine = list.coreList.physicsScrollEngine, let start = engine.programmaticMotion?.start else {
            return XCTFail("the snap is not the engine's motion")
        }
        var time = start
        while engine.programmaticMotion != nil && time < start + 2.0 {
            time += 1.0 / 60.0
            engine.stepProgrammaticMotion(at: time)
        }
        XCTAssertFalse(list.isMoving)
        XCTAssertEqual(list.offset, .known(0.0))
        XCTAssertTrue(reported.contains(where: { $0 > -19.0 && $0 < -1.0 }), "no frame between the ends was reported: \(reported)")
    }

    // MARK: - A touch that catches a flight

    private func pan(_ list: ChatListV2ListView) -> PhysicsPanGestureRecognizer? {
        return list.coreList.physicsScrollEngine?.panGestureRecognizer as? PhysicsPanGestureRecognizer
    }

    /// A touch that catches a fling ends the flight at touch-down, before any drag begins (and the drag's begin is held
    /// while the pager or the pop recognizer is undecided). The end is held until the finger lifts: reported at once,
    /// the screen snapped the list to the header's folds under the still finger.
    func test_aCatchingTouch_holdsTheScrollEndUntilTheFingerLifts() {
        let list = self.makeList()
        var ended = 0
        list.onScrollingEnded = {
            ended += 1
        }
        guard let pan = self.pan(list) else {
            XCTFail("no engine pan")
            return
        }
        pan.noteTouchDown(timestamp: 0.0)
        list.coreList.didEndScrolling?()
        XCTAssertEqual(ended, 0, "no end, and so no snap, under the finger")
        pan.noteTouchUp()
        XCTAssertEqual(ended, 1, "reported at the lift")
        pan.noteTouchDown(timestamp: 1.0)
        pan.noteTouchUp()
        XCTAssertEqual(ended, 1, "a later tap reports nothing")
    }

    func test_aFlightEndingWithNoFingerDown_isReportedAtOnce() {
        let list = self.makeList()
        var ended = 0
        list.onScrollingEnded = {
            ended += 1
        }
        list.coreList.didEndScrolling?()
        XCTAssertEqual(ended, 1)
    }

    /// The finger drags after the catch: the drag's own end reports the scroll's end, once.
    func test_aDragAfterTheCatch_endsThroughTheDrag() {
        let list = self.makeList()
        var ended = 0
        list.onScrollingEnded = {
            ended += 1
        }
        guard let pan = self.pan(list) else {
            XCTFail("no engine pan")
            return
        }
        pan.noteTouchDown(timestamp: 0.0)
        list.coreList.didEndScrolling?()
        list.coreList.willBeginDragging?()
        pan.noteTouchUp()
        XCTAssertEqual(ended, 0, "the drag is still running")
        list.coreList.didEndDragging?()
        XCTAssertEqual(ended, 1)
    }

    func test_offset_knownFromTheTopInsetEdge() {
        let list = self.makeList()
        list.scroll(toOffset: 54.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(54.0))
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 96.0, accuracy: 0.01)
    }

    func test_engineOffsetPlusTheRestingTopInsetIsTheReferenceOffset() {
        // CoreList's engine offset is measured from the view's top: with the first row loaded, the reference offset is
        // the engine offset plus the RESTING top inset, whatever the stories inset (referenceTimeline relies on it).
        let list = self.makeList()
        list.scroll(toOffset: 54.0, transition: .immediate)
        XCTAssertEqual(list.coreList.currentScrollOffset + 150.0, 54.0, accuracy: 0.01)
        list.setStoriesInset(96.0)
        list.scroll(toOffset: -96.0, transition: .immediate)
        XCTAssertEqual(list.coreList.currentScrollOffset + 150.0, -96.0, accuracy: 0.01)
    }

    func test_offset_unknownWhenRowZeroIsNotLoaded() {
        let list = self.makeList(rowCount: 200)
        list.coreList.applyChanges(scrollTo: CoreListScrollTarget(index: 150, pointOffset: 0.0), transition: .immediate)
        XCTAssertEqual(list.offset, .unknown)
    }

    func test_offset_noneWhenEmpty() {
        let list = self.makeList(rowCount: 0)
        XCTAssertEqual(list.offset, ChatListV2ScrollOffset.none)
    }

    func test_pass_reportsSettledOffsetWithItsTransition() {
        let list = self.makeList()
        list.scroll(toOffset: 54.0, transition: .immediate)
        var reports: [(ChatListV2ScrollOffset, CoreListTransition)] = []
        list.onOffsetChanged = { offset, transition in
            reports.append((offset, transition))
        }
        list.update(size: self.size, insets: self.insets, items: self.rows(31), transition: .spring(duration: 0.4))
        XCTAssertEqual(reports.first?.0, .known(54.0))
        XCTAssertEqual(reports.first?.1.duration ?? 0.0, 0.4, accuracy: 0.001)
    }

    func test_topInsertAtRest54_showsTheNewRowAtTheTop() {
        let list = self.makeList()
        list.scroll(toOffset: 54.0, transition: .immediate)
        list.update(size: self.size, insets: self.insets, items: [TestRow("new")] + self.rows(30), transition: .immediate)
        XCTAssertEqual(self.frame(list, "new")?.minY ?? -1.0, 96.0, accuracy: 0.01)
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 172.0, accuracy: 0.01)
        XCTAssertEqual(list.offset, .known(54.0))
    }

    func test_topInsertAtRest0_pinsAsCoreListDoes() {
        let list = self.makeList()
        list.scroll(toOffset: 0.0, transition: .immediate)
        list.update(size: self.size, insets: self.insets, items: [TestRow("new")] + self.rows(30), transition: .immediate)
        XCTAssertEqual(self.frame(list, "new")?.minY ?? -1.0, 150.0, accuracy: 0.01)
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 226.0, accuracy: 0.01)
    }

    func test_update_whileMovingPassesNoScrollTo() {
        let list = self.makeList()
        list.scroll(toOffset: 54.0, transition: .immediate)
        list.isMovingOverride = true
        list.update(size: self.size, insets: self.insets, items: [TestRow("new")] + self.rows(30), transition: .immediate)
        // Without the rest pin CoreList keeps the visible rows where they are: the new row goes in above them.
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 96.0, accuracy: 0.01)
    }

    func test_storiesInset_keepsContentOnScreen() {
        let list = self.makeList()
        list.scroll(toOffset: 0.0, transition: .immediate)
        list.setStoriesInset(96.0)
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 150.0, accuracy: 0.01)
        XCTAssertEqual(list.offset, .known(0.0))
        XCTAssertEqual(list.settledOffset, .known(0.0))
        XCTAssertEqual(list.coreList.overscrollDistance, 0.0, accuracy: 0.01)
        XCTAssertEqual(list.storiesInset, 96.0)
        list.setStoriesInset(0.0)
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 150.0, accuracy: 0.01)
        XCTAssertEqual(list.offset, .known(0.0))
    }

    func test_scrollToOffset_landsOnTarget() {
        let list = self.makeList()
        list.scroll(toOffset: 54.0, transition: .immediate)
        list.scroll(toOffset: 0.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(0.0))
        list.setStoriesInset(96.0)
        list.scroll(toOffset: -96.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(-96.0))
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 246.0, accuracy: 0.01)
    }

    /// A folder shorter than the screen folds the search field and keeps it folded across a data pass; the fold is as
    /// far as it scrolls.
    func test_shortList_holdsTheFold() {
        let list = self.makeList(rowCount: 2)
        list.scroll(toOffset: 54.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(54.0))
        list.update(size: self.size, insets: self.insets, items: self.rows(3), transition: .immediate)
        XCTAssertEqual(list.offset, .known(54.0))
        list.scroll(toOffset: 1000.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(54.0))
    }

    // MARK: The pinned colour above the first row (`keepTopItemOverscrollBackground`)

    private func topFillOnScreen(_ list: ChatListV2ListView) -> CGRect {
        return list.topFillView.convert(list.topFillView.bounds, to: list)
    }

    private func additiveYAnimations(_ layer: CALayer) -> [CAPropertyAnimation] {
        return (layer.animationKeys() ?? []).sorted().compactMap { key -> CAPropertyAnimation? in
            guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation, animation.keyPath == "position.y", animation.isAdditive else {
                return nil
            }
            return animation
        }
    }

    func test_topFill_endsAtTheFirstRow() {
        let list = self.makeList()
        list.topFillColor = .red
        list.scroll(toOffset: 54.0, transition: .immediate)
        XCTAssertFalse(list.topFillView.isHidden)
        let fill = self.topFillOnScreen(list)
        XCTAssertEqual(fill.maxY, self.frame(list, "r0")?.minY ?? -1.0, accuracy: 0.01)
        XCTAssertEqual(fill.maxY, 150.0 - 54.0, accuracy: 0.01)
        XCTAssertLessThanOrEqual(fill.minY, 0.0)
    }

    func test_topFill_followsThePull() {
        let list = self.makeList()
        list.topFillColor = .red
        list.setStoriesInset(ChatListV2HeaderMetrics.storiesHeight)
        list.scroll(toOffset: -96.0, transition: .immediate)
        let fill = self.topFillOnScreen(list)
        XCTAssertEqual(fill.maxY, self.frame(list, "r0")?.minY ?? -1.0, accuracy: 0.01)
        XCTAssertEqual(fill.maxY, 150.0 + 96.0, accuracy: 0.01)
        XCTAssertLessThanOrEqual(fill.minY, 0.0)
    }

    func test_topFill_takesAColourChange_andHidesWhenItGoes() {
        let list = self.makeList()
        list.topFillColor = .red
        XCTAssertEqual(list.topFillView.backgroundColor, .red)
        list.topFillColor = .blue
        XCTAssertEqual(list.topFillView.backgroundColor, .blue)
        list.topFillColor = nil
        XCTAssertTrue(list.topFillView.isHidden)
    }

    /// A scroll (not a pass) that unloads the first row hides the fill; one that brings it back shows it.
    func test_topFill_followsTheFirstRowsLoadingThroughScrolls() {
        let list = self.makeList(rowCount: 200)
        list.topFillColor = .red
        XCTAssertFalse(list.topFillView.isHidden)
        for _ in 0 ..< 40 {
            let _ = list.coreList.scroll(by: -150.0)
        }
        XCTAssertNil(list.coreList.loadedItemView(at: 0))
        XCTAssertTrue(list.topFillView.isHidden)
        for _ in 0 ..< 40 {
            let _ = list.coreList.scroll(by: 150.0)
        }
        XCTAssertNotNil(list.coreList.loadedItemView(at: 0))
        XCTAssertFalse(list.topFillView.isHidden)
    }

    func test_topFill_hiddenWithoutAColor() {
        let list = self.makeList()
        XCTAssertTrue(list.topFillView.isHidden)
    }

    func test_topFill_hiddenWithoutTheFirstRow() {
        let list = self.makeList(rowCount: 200)
        list.topFillColor = .red
        list.scroll(toRowAt: 150, transition: .immediate)
        XCTAssertNil(list.coreList.loadedItemView(at: 0))
        XCTAssertTrue(list.topFillView.isHidden)
    }

    /// The first row removed: the next one slides up into its place, and the fill's edge slides with it.
    func test_topFill_takesTheNewFirstRowsSlide() {
        let list = self.makeList()
        list.topFillColor = .red
        list.update(size: self.size, insets: self.insets, items: Array(self.rows(30).dropFirst()), transition: CoreListTransition(animation: .curve(duration: 0.4, curve: .spring)))
        guard let rowLayer = list.coreList.loadedItemView(at: 0)?.layer else {
            XCTFail("no first row")
            return
        }
        XCTAssertEqual(list.items.first?.identity, AnyHashable("r1"))
        let rowSlides = self.additiveYAnimations(rowLayer)
        XCTAssertFalse(rowSlides.isEmpty)
        let fillSlides = self.additiveYAnimations(list.topFillView.layer)
        XCTAssertEqual(fillSlides.count, rowSlides.count)
        for (row, fill) in zip(rowSlides, fillSlides) {
            XCTAssertEqual(row.duration, fill.duration)
            XCTAssertEqual((row as? CABasicAnimation)?.fromValue as? NSNumber, (fill as? CABasicAnimation)?.fromValue as? NSNumber)
            XCTAssertEqual((row as? CABasicAnimation)?.toValue as? NSNumber, (fill as? CABasicAnimation)?.toValue as? NSNumber)
            XCTAssertEqual((row as? CAKeyframeAnimation)?.values as? [NSNumber], (fill as? CAKeyframeAnimation)?.values as? [NSNumber])
        }
    }

    /// A short folder scrolls only far enough to fold the search field, never its rows away under the header.
    func test_aShortList_scrollsOnlyToFoldTheSearchField() {
        let list = self.makeList(rowCount: 2)
        list.scroll(toOffset: 300.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(ChatListV2HeaderMetrics.searchFold))
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 150.0 - ChatListV2HeaderMetrics.searchFold, accuracy: 0.01)
    }

    /// The stories pull's inset does not add to how far a short list scrolls down.
    func test_aShortList_withTheStoriesPullInset_stillScrollsOnlyToTheSearchFold() {
        let list = self.makeList(rowCount: 2)
        list.setStoriesInset(ChatListV2HeaderMetrics.storiesHeight)
        list.scroll(toOffset: 300.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(ChatListV2HeaderMetrics.searchFold))
    }

    /// The chat side list scrolls only as far as its rows reach (`keepMinimalScrollHeightWithTopInset = nil`): a short
    /// list does not move.
    func test_withoutTheMinimalScrollHeight_aShortListDoesNotScroll() {
        let list = ChatListV2ListView(preloadMargin: 160.0)
        list.keepsMinimalScrollHeight = false
        list.frame = CGRect(origin: CGPoint(), size: self.size)
        list.update(size: self.size, insets: self.insets, items: self.rows(2), transition: .immediate)
        list.scroll(toOffset: 54.0, transition: .immediate)
        XCTAssertEqual(list.offset, .known(0.0))
    }

    /// VoiceOver's three-finger swipe (`ListView.accessibilityScroll`): a page of the area between the insets.
    func test_accessibilityScrollDown_pagesByTheAreaBetweenTheInsets() {
        let list = self.makeList()
        XCTAssertEqual(self.frame(list, "r10")?.minY ?? -1.0, 150.0 + 10.0 * 76.0, accuracy: 0.01)
        XCTAssertTrue(list.accessibilityScroll(.down))
        XCTAssertEqual(self.frame(list, "r10")?.minY ?? -1.0, 150.0 + 10.0 * 76.0 - (874.0 - 150.0 - 83.0), accuracy: 0.51)
        XCTAssertTrue(list.accessibilityScroll(.up))
        XCTAssertEqual(list.offset, .known(0.0))
    }

    /// After a page VoiceOver's focus goes to the row's accessibility element (ListView posts the item node's view,
    /// LV:5583), not to CoreList's wrapper around it.
    func test_accessibilityFocusTarget_isTheRowsElementInsideItsWrapper() {
        let wrapper = UIView()
        let container = UIView()
        let element = UIView()
        element.isAccessibilityElement = true
        container.addSubview(element)
        wrapper.addSubview(container)
        XCTAssertTrue(chatListV2AccessibilityFocusTarget(in: wrapper) === element)
    }

    func test_accessibilityFocusTarget_withoutAnElement_isTheRowView() {
        let wrapper = UIView()
        wrapper.addSubview(UIView())
        XCTAssertTrue(chatListV2AccessibilityFocusTarget(in: wrapper) === wrapper)
    }

    /// At the top there is nothing to page to.
    func test_accessibilityScrollUp_atTheTop_doesNothing() {
        let list = self.makeList()
        XCTAssertFalse(list.accessibilityScroll(.up))
        XCTAssertEqual(list.offset, .known(0.0))
    }

    /// A keyboard step to a chat (`ChatListNode.selectChat`, `.scroll(..., .center(.top))`): the row comes to the middle of
    /// the area between the insets.
    func test_scrollToRow_centresItBetweenTheInsets() {
        let list = self.makeList()
        list.scroll(toRowAt: 15, transition: .immediate)
        XCTAssertEqual(self.frame(list, "r15")?.midY ?? -1.0, 150.0 + (874.0 - 150.0 - 83.0) / 2.0, accuracy: 0.51)
    }

    /// Near the top the list's end stops it: the first row stays at the top inset.
    func test_scrollToRow_nearTheTopStopsAtTheTop() {
        let list = self.makeList()
        list.scroll(toOffset: 400.0, transition: .immediate)
        list.scroll(toRowAt: 1, transition: .immediate)
        XCTAssertEqual(list.offset, .known(0.0))
        XCTAssertEqual(self.frame(list, "r0")?.minY ?? -1.0, 150.0, accuracy: 0.01)
    }

    func test_loadedRangeChanged_firesOnTheNextTurn() {
        let list = ChatListV2ListView(preloadMargin: 160.0)
        list.frame = CGRect(origin: CGPoint(), size: self.size)
        var ranges: [ClosedRange<Int>] = []
        let fired = self.expectation(description: "loaded range")
        list.onLoadedRangeChanged = { range in
            ranges.append(range)
            fired.fulfill()
        }
        list.update(size: self.size, insets: self.insets, items: self.rows(30), transition: .immediate)
        XCTAssertTrue(ranges.isEmpty)
        self.wait(for: [fired], timeout: 1.0)
        XCTAssertEqual(ranges.first?.lowerBound, 0)
    }

    func test_referenceTimeline_mapsEngineOffsetsToReferenceOffsets() {
        let list = self.makeList()
        list.setStoriesInset(96.0)
        let timeline = list.referenceTimeline(MotionTimeline(beginTime: 5.0, vertices: [MotionTimeline.Vertex(t: 0.0, channels: [-96.0]), MotionTimeline.Vertex(t: 1.0, channels: [-246.0])]))
        XCTAssertEqual(timeline?.beginTime, 5.0)
        XCTAssertEqual(timeline?.vertices.map { $0.channels[0] }, [54.0, -96.0])
    }

    func test_referenceTimeline_nilWithoutRowZero() {
        let list = self.makeList(rowCount: 200)
        list.coreList.applyChanges(scrollTo: CoreListScrollTarget(index: 150, pointOffset: 0.0), transition: .immediate)
        XCTAssertNil(list.referenceTimeline(MotionTimeline(beginTime: 0.0, vertices: [MotionTimeline.Vertex(t: 0.0, channels: [0.0]), MotionTimeline.Vertex(t: 1.0, channels: [100.0])])))
    }
}

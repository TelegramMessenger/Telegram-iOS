import Foundation
import UIKit
import CoreList
import ChatListV2Model

/// One chat list page on CoreList (design section 8): a `.keyframe` list whose scroll position is reported in the old
/// screen's terms (`ChatListV2ScrollOffset`, measured from the resting top inset), with the stories pull's temporary
/// inset, the rest pin and programmatic scrolls to an offset. The header follows it: drags and its own passes report
/// offsets, flights report themselves so a host can record the header onto them.
public final class ChatListV2ListView: UIView {
    public let coreList: CoreVirtualListView

    public private(set) var items: [CoreListItem] = []
    /// The resting insets; CoreList gets `top + storiesInset` and no side insets (rows take those themselves).
    public private(set) var insets = UIEdgeInsets()
    /// The stories pull's temporary top inset.
    public private(set) var storiesInset: CGFloat = 0.0
    public private(set) var isTracking = false
    /// A flight ended under a finger that has not dragged (a catch): `onScrollingEnded` waits for the lift.
    private var scrollEndAwaitsTouchUp = false
    /// Tests only: a logic test cannot drag or fling.
    public var isMovingOverride: Bool?

    /// The offset to follow and how: every drag frame `.immediate`; after each of this view's own passes the settled
    /// offset with the pass's transition, then again `.immediate` when it lands (CoreList reports nothing for them).
    public var onOffsetChanged: ((ChatListV2ScrollOffset, CoreListTransition) -> Void)?
    /// A flight started, was re-baked or spliced, or ended (`nil`).
    public var onFlightChanged: ((ScrollFlight?) -> Void)?
    /// A touch braked a flight: the braked flight, before `onFlightChanged(nil)`.
    public var onFlightBraked: ((ScrollFlight) -> Void)?
    /// Each sampling tick of a flight, with its time.
    public var onFlightTick: ((CFTimeInterval) -> Void)?
    /// The layer whose local time a flight's timeline and ticks are in (the engine's host): a recording of the flight
    /// converts its begin time from it (`MotionBake.bake(_:clock:)`).
    public var flightClock: CALayer {
        return self.coreList.scrollGestureHostView.layer
    }
    /// The loaded rows changed; on the next turn.
    public var onLoadedRangeChanged: ((ClosedRange<Int>) -> Void)?
    /// Asked once per release, with the offset and the release velocity in points per millisecond: true stops it.
    public var shouldStopRelease: ((ChatListV2ScrollOffset, CGFloat) -> Bool)?
    public var onDragBegan: (() -> Void)?
    public var onDragEnded: (() -> Void)?
    /// A release without momentum, or a flight's end while no finger holds the list.
    public var onScrollingEnded: (() -> Void)?

    /// The colour above the first row (`ChatListNode`'s `keepTopItemOverscrollBackground`, LV:1548-1611); nil: none.
    public var topFillColor: UIColor? {
        didSet {
            if self.topFillColor != oldValue {
                self.updateTopFill(copiesSlide: false)
            }
        }
    }
    /// The fill, in the content's coordinates: from one list height above the first row down to its top.
    public let topFillView = UIView()
    /// Behind the list, it repeats the content's motion (`addContentMotionMirror`): drags, flights on the render server,
    /// bounces and passes' viewport tracks, so the fill never trails the first row.
    private let topFillMirror = UIView()
    private static let topFillSlideKeyPrefix = "topFillSlide."

    private var settledReportGeneration = 0
    private var lastReportedLoadedRange: ClosedRange<Int>?
    private var isLoadedRangeReportPending = false
    private var stallTickCount = 0

    public init(preloadMargin: CGFloat) {
        self.coreList = CoreVirtualListView(forEmbedding: CGRect(), deceleration: .keyframe)
        self.coreList.preloadMargin = preloadMargin

        super.init(frame: CGRect())

        self.topFillMirror.isUserInteractionEnabled = false
        self.topFillMirror.accessibilityElementsHidden = true
        self.topFillView.isHidden = true
        self.topFillMirror.addSubview(self.topFillView)
        self.addSubview(self.topFillMirror)
        self.addSubview(self.coreList)
        self.coreList.addContentMotionMirror(self.topFillMirror)
        #if DEBUG
        ChatListV2ScrollTraceProbe.register(self)
        #endif

        self.coreList.onVisibleWindowChanged = { [weak self] in
            guard let self else {
                return
            }
            if self.coreList.isScrollFlightActive {
                self.flightTick()
            } else {
                self.onOffsetChanged?(self.offset, .immediate)
            }
            #if DEBUG
            ChatListV2ScrollTraceProbe.noteLoadedRange(self)
            #endif
            // The first row loaded or unloaded by a scroll.
            self.updateTopFill(copiesSlide: false)
            self.scheduleLoadedRangeReport()
        }
        self.coreList.willBeginDragging = { [weak self] in
            guard let self else {
                return
            }
            self.isTracking = true
            // The drag's end reports the scroll's end.
            self.scrollEndAwaitsTouchUp = false
            self.settledReportGeneration += 1
            self.onDragBegan?()
        }
        self.coreList.didEndDragging = { [weak self] in
            guard let self else {
                return
            }
            self.isTracking = false
            self.onDragEnded?()
            // With momentum, the flight's end reports it (`didEndScrolling`).
            if !self.coreList.isScrollDecelerating && !self.coreList.isScrollFlightActive {
                self.onScrollingEnded?()
            }
        }
        self.coreList.didEndScrolling = { [weak self] in
            guard let self else {
                return
            }
            if self.isTracking {
                return
            }
            // A touch that catches a flight ends it at touch-down, before any drag begins (and the pager or the pop
            // recognizer can hold the drag's begin while the finger stays down): the end waits for the lift, or the
            // screen would snap the list to the header's folds under the finger. A drag that follows reports it.
            if self.coreList.physicsScrollEngine?.isTouchDown == true {
                self.scrollEndAwaitsTouchUp = true
                return
            }
            self.onScrollingEnded?()
        }
        self.coreList.physicsScrollEngine?.onTouchUp = { [weak self] in
            guard let self, self.scrollEndAwaitsTouchUp else {
                return
            }
            self.scrollEndAwaitsTouchUp = false
            if !self.isTracking {
                self.onScrollingEnded?()
            }
        }
        self.coreList.onScrollFlightChanged = { [weak self] flight in
            self?.onFlightChanged?(flight)
        }
        self.coreList.physicsScrollEngine?.onFlightBraked = { [weak self] flight in
            self?.onFlightBraked?(flight)
        }
        self.coreList.shouldStopScrolling = { [weak self] velocity in
            guard let self, let shouldStopRelease = self.shouldStopRelease else {
                return false
            }
            // The recognizer's velocity, points per second.
            return shouldStopRelease(self.offset, velocity / 1000.0)
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    public var isMoving: Bool {
        if let isMovingOverride = self.isMovingOverride {
            return isMovingOverride
        }
        return self.isTracking || self.coreList.isScrollFlightActive || self.coreList.isScrollDecelerating
    }

    public var loadedRange: ClosedRange<Int>? {
        guard let range = self.coreList.loadedIndexRange else {
            return nil
        }
        return range.first ... range.last
    }

    /// Where the content is now (as of the last sampling tick). During a flight read the flight's timeline instead.
    public var offset: ChatListV2ScrollOffset {
        return self.scrollOffset(settled: false)
    }

    /// Where the content rests once the running pass's animations land.
    public var settledOffset: ChatListV2ScrollOffset {
        return self.scrollOffset(settled: true)
    }

    private var coreListInsets: UIEdgeInsets {
        return UIEdgeInsets(top: self.insets.top + self.storiesInset, left: 0.0, bottom: self.insets.bottom, right: 0.0)
    }

    private func scrollOffset(settled: Bool) -> ChatListV2ScrollOffset {
        let hasRows = !self.items.isEmpty
        guard hasRows, let range = self.coreList.loadedIndexRange, range.first == 0, let view = self.coreList.loadedItemView(at: 0) else {
            return chatListV2ReferenceOffset(insetEdgeOffset: 0.0, firstRowLoaded: false, hasRows: hasRows, storiesInset: self.storiesInset)
        }
        let frame = settled ? self.coreList.settledFrame(of: view) : self.coreList.presentedFrame(of: view)
        return chatListV2ReferenceOffset(insetEdgeOffset: self.coreListInsets.top - frame.minY, firstRowLoaded: true, hasRows: true, storiesInset: self.storiesInset)
    }

    /// A data or layout pass. Resting inside the header's fold, the first row keeps its offset (`chatListV2RestPin`);
    /// otherwise CoreList anchors as usual. `scrollToOffset` instead scrolls in the same pass (a new window at the top,
    /// arriving with the scroll to it), travelling in `direction` when no row survives.
    public func update(size: CGSize, insets: UIEdgeInsets, items: [CoreListItem], transition: CoreListTransition, scrollToOffset: CGFloat? = nil, direction: CoreListScrollTarget.Direction? = nil) {
        let pin = items.isEmpty ? nil : chatListV2RestPin(offset: self.settledOffset, isMoving: self.isMoving)
        self.coreList.frame = CGRect(origin: CGPoint(), size: size)
        self.topFillMirror.frame = self.coreList.frame
        // A list shorter than the screen still scrolls far enough to fold the search field, and no further: its rows
        // never go under the header (`ChatListNode.keepMinimalScrollHeightWithTopInset` made the content the viewport's
        // height, so such a list scrolled by both insets). The resting insets: the stories pull adds nothing. Handed to
        // the pass, which reads it with the size and insets it applies.
        let minimumContentHeight = self.keepsMinimalScrollHeight ? max(0.0, size.height - insets.top - insets.bottom + ChatListV2HeaderMetrics.searchFold) : 0.0
        self.items = items
        self.insets = insets
        let target: CoreListScrollTarget?
        if let scrollToOffset, !items.isEmpty {
            target = self.scrollTarget(toOffset: scrollToOffset, direction: direction)
        } else {
            target = pin.map { self.scrollTarget(toOffset: $0) }
        }
        self.coreList.applyChanges(
            items: items,
            newSize: size,
            newInsets: self.coreListInsets,
            scrollTo: target,
            minimumContentHeight: minimumContentHeight,
            transition: transition
        )
        self.reportPass(transition: transition)
    }

    /// Whether a list shorter than the screen still scrolls far enough to fold the search field (`update`); the chat side
    /// list's does not
    /// (`ChatListContainerItemNode`: `keepMinimalScrollHeightWithTopInset = nil`). Set before the first update.
    public var keepsMinimalScrollHeight: Bool = true

    /// The stories pull's inset: the content keeps its place on screen (the user's own drag changed it).
    public func setStoriesInset(_ inset: CGFloat) {
        if self.storiesInset == inset {
            return
        }
        self.storiesInset = inset
        // The content holds its presented place and the edge moves under it: at the top edge (or overscrolled past it)
        // the loaded-top pin would otherwise carry the first row to the new edge.
        self.coreList.applyChanges(newInsets: self.coreListInsets, compensatesInsetChange: false, absorbsEdgeChangeIntoOverscroll: true, transition: .immediate)
        self.updateTopFill(copiesSlide: false)
    }

    /// Scrolls so that the reference offset is `offset` (the first row at `-offset` from the resting top inset).
    public func scroll(toOffset offset: CGFloat, transition: CoreListTransition) {
        guard !self.items.isEmpty else {
            return
        }
        self.coreList.applyChanges(scrollTo: self.scrollTarget(toOffset: offset), transition: transition)
        self.reportPass(transition: transition)
    }

    /// Scrolls to the reference offset `offset` as UIKit's animated `setContentOffset` (0.3 s), played by the engine
    /// (`ScrollMotion.scroll`) while the first row is loaded, the engine's offset being the reference's less the resting
    /// top inset only then; otherwise as a pass. In `.stepped` mode the engine reports every frame (`onOffsetChanged`,
    /// `.immediate`), so what follows the offset frame by frame follows the scroll, as with ListView's animated scroll
    /// (`scrollToOffsetFromTop(_:animated: true)`): the header's stories strip animates only when driven every frame.
    public func animateScroll(toOffset offset: CGFloat) {
        guard !self.items.isEmpty else {
            return
        }
        guard let engine = self.coreList.physicsScrollEngine, let range = self.coreList.loadedIndexRange, range.first == 0 else {
            self.scroll(toOffset: offset, transition: .uiKitScroll(duration: 0.3))
            return
        }
        engine.play(.scroll(target: offset - self.insets.top))
    }

    /// The status VoiceOver announces after a page (`ListView.accessibilityPageScrolledString`): row, count.
    public var accessibilityPageScrolledString: ((String, String) -> String)?

    /// VoiceOver's three-finger swipe (`ListView.accessibilityScroll`, LV:5547-5612): a page of the area between the
    /// insets, taken in steps a drag could take (each rebalances the window). The row now where the focused one was takes
    /// the focus, and the list announces its place.
    override public func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let insets = self.coreListInsets
        let page = floor(self.coreList.bounds.height - insets.top - insets.bottom)
        let sign: CGFloat
        switch direction {
        case .down:
            sign = -1.0
        case .up:
            sign = 1.0
        default:
            return false
        }
        guard page > 0.0 else {
            return false
        }
        var focusedFrame: CGRect?
        for view in self.coreList.loadedItemViews where chatListV2ContainsAccessibilityFocus(view) {
            focusedFrame = self.coreList.presentedFrame(of: view)
            break
        }
        let step = max(1.0, self.coreList.preloadMargin)
        var remaining = page
        var moved = false
        while remaining > 0.0 {
            let distance = min(remaining, step)
            if !self.coreList.scroll(by: sign * distance) {
                break
            }
            moved = true
            remaining -= distance
        }
        guard moved else {
            return false
        }
        self.reportPass(transition: .immediate)
        if let focusedFrame {
            for (index, view) in self.coreList.loadedItemEntries {
                if self.coreList.presentedFrame(of: view).intersects(focusedFrame) {
                    UIAccessibility.post(notification: .layoutChanged, argument: chatListV2AccessibilityFocusTarget(in: view))
                    let status = self.accessibilityPageScrolledString?("\(index + 1)", "\(self.items.count)") ?? "Row \(index + 1) of \(self.items.count)"
                    UIAccessibility.post(notification: .pageScrolled, argument: status)
                    break
                }
            }
        }
        return true
    }

    /// Scrolls the row at `index` to the middle of the area between the insets (`ListViewScrollPosition.center(.top)`, the
    /// old list's keyboard step to a chat: a row taller than the area shows its top), as far as the list's ends allow.
    public func scroll(toRowAt index: Int, transition: CoreListTransition) {
        guard index >= 0 && index < self.items.count else {
            return
        }
        let insets = self.coreListInsets
        let visibleHeight = self.coreList.bounds.height - insets.top - insets.bottom
        let target = CoreListScrollTarget(index: index, direction: nil, pinsRow: false, resolve: { measuredHeight, _ in
            return max(0.0, floor((visibleHeight - measuredHeight) / 2.0))
        })
        self.coreList.applyChanges(scrollTo: target, transition: transition)
        self.reportPass(transition: transition)
    }

    /// Scrolls the row at `index` to `margin` inside the nearer edge of the area between the insets, unless it is already
    /// that far inside (`ChatListNode.scrollToChatIfOutsideSafeZone`, CLN:4176-4201). A row not loaded goes to the edge
    /// it lies beyond.
    public func scroll(toRowIfOutsideSafeZoneAt index: Int, margin: CGFloat, transition: CoreListTransition) {
        guard index >= 0 && index < self.items.count else {
            return
        }
        let insets = self.coreListInsets
        let safeTop = insets.top + margin
        let safeBottom = self.coreList.bounds.height - insets.bottom - margin
        let toTop: Bool
        if let view = self.coreList.loadedItemView(at: index) {
            let frame = self.coreList.presentedFrame(of: view)
            if frame.minY >= safeTop && frame.maxY <= safeBottom {
                return
            }
            toTop = frame.midY < (safeTop + safeBottom) * 0.5
        } else if let range = self.coreList.loadedIndexRange {
            toTop = index < range.first
        } else {
            toTop = true
        }
        let visibleHeight = self.coreList.bounds.height - insets.top - insets.bottom
        let target = CoreListScrollTarget(index: index, direction: nil, pinsRow: false, resolve: { measuredHeight, _ in
            return toTop ? margin : visibleHeight - measuredHeight - margin
        })
        self.coreList.applyChanges(scrollTo: target, transition: transition)
        self.reportPass(transition: transition)
    }

    /// A flight's timeline (`ScrollFlight.timeline`, engine offsets) in reference offsets, or nil when the first row is
    /// not loaded: the engine's coordinates are the reference's only while it is.
    public func referenceTimeline(_ timeline: MotionTimeline) -> MotionTimeline? {
        guard let range = self.coreList.loadedIndexRange, range.first == 0 else {
            return nil
        }
        // The engine's offset is measured from the view's top: the reference offset is it plus the resting top inset,
        // whatever the stories inset (`test_engineOffsetPlusTheRestingTopInsetIsTheReferenceOffset`).
        let restingTopInset = self.insets.top
        return MotionTimeline(beginTime: timeline.beginTime, vertices: timeline.vertices.map { vertex in
            var channels = vertex.channels
            if !channels.isEmpty {
                channels[0] += restingTopInset
            }
            return MotionTimeline.Vertex(t: vertex.t, channels: channels)
        })
    }

    private func scrollTarget(toOffset offset: CGFloat, direction: CoreListScrollTarget.Direction? = nil) -> CoreListScrollTarget {
        // The target's offset is from CoreList's top inset edge, which the stories inset moves down.
        let pointOffset = -(offset + self.storiesInset)
        return CoreListScrollTarget(index: 0, direction: direction, pinsRow: false, resolve: { _, _ in pointOffset })
    }

    /// Reports the offset as a pass does, without one: a host layout that changed nothing the list holds is not passed
    /// on (`ChatListV2PageView`), but what follows the list's reports (the screen's header and its pinned tint) still
    /// takes that layout's transition, as it did from the pass. Without it the header lost the animation of a forum
    /// opening or closing inline: the forum's own first report, immediate, came first.
    public func reportLayout(transition: CoreListTransition) {
        self.reportPass(transition: transition)
    }

    private func reportPass(transition: CoreListTransition) {
        self.updateTopFill(copiesSlide: true)
        self.onOffsetChanged?(self.settledOffset, transition)
        self.reportOnceSettled(after: transition)
        self.scheduleLoadedRangeReport()
    }

    /// Where a row is drawn this frame, read on the main thread: its frame in the list moved by what its layer's and its
    /// ancestors' running animations add (a pass's viewport track, the row's own slide), from their presentation layers.
    /// Measured by frame edges, so a container whose height a pass rewrote this turn (presentation not yet committed) does
    /// not shift its rows by half the change. Never rendered: CoreList's presented frame.
    public func liveFrame(of view: UIView) -> CGRect {
        guard let rowPresentation = view.layer.presentation() else {
            return self.coreList.presentedFrame(of: view)
        }
        var frame = self.coreList.convert(view.bounds, from: view)
        frame.size.height = rowPresentation.bounds.height
        var layer: CALayer? = view.layer
        while let current = layer, current !== self.coreList.layer {
            if let presentation = current.presentation() {
                frame.origin.y += presentation.frame.minY - current.frame.minY
                // An ancestor's scrolled bounds move its content; the row's own bounds do not move the row.
                if current !== view.layer {
                    frame.origin.y -= presentation.bounds.origin.y - current.bounds.origin.y
                }
            }
            layer = current.superlayer
        }
        return frame
    }

    /// Lays the fill out against the first row: hidden without a colour or without the first row loaded; otherwise ending
    /// at its top in the content's coordinates (the mirror's). After a pass it also takes the row's own slide, the
    /// additive `position.y` tracks a pass gives a row that stays loaded while its resting place changes at once
    /// (`NewsFeedListView.updateFreshGlows`); the mirror carries everything else.
    private func updateTopFill(copiesSlide: Bool) {
        guard let color = self.topFillColor, let row = self.coreList.loadedItemView(at: 0) else {
            if !self.topFillView.isHidden {
                self.topFillView.isHidden = true
            }
            return
        }
        let rowTop = self.coreList.contentFrame(of: row).minY
        let height = self.coreList.bounds.height
        let frame = CGRect(x: 0.0, y: rowTop - height, width: self.coreList.bounds.width, height: height)
        if self.topFillView.frame != frame {
            self.topFillView.frame = frame
        }
        if self.topFillView.backgroundColor != color {
            self.topFillView.backgroundColor = color
        }
        if self.topFillView.isHidden {
            self.topFillView.isHidden = false
        }
        if copiesSlide {
            let fillLayer = self.topFillView.layer
            for key in fillLayer.animationKeys() ?? [] where key.hasPrefix(ChatListV2ListView.topFillSlideKeyPrefix) {
                fillLayer.removeAnimation(forKey: key)
            }
            let rowLayer = row.layer
            for key in rowLayer.animationKeys() ?? [] {
                guard let animation = rowLayer.animation(forKey: key) as? CAPropertyAnimation, animation.keyPath == "position.y", animation.isAdditive, let copy = animation.copy() as? CAPropertyAnimation else {
                    continue
                }
                copy.delegate = nil
                fillLayer.add(copy, forKey: ChatListV2ListView.topFillSlideKeyPrefix + key)
            }
        }
    }

    private func reportOnceSettled(after transition: CoreListTransition) {
        if transition.isImmediate {
            return
        }
        self.settledReportGeneration += 1
        let generation = self.settledReportGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + transition.duration + 0.05) { [weak self] in
            guard let self, self.settledReportGeneration == generation, !self.isTracking, !self.coreList.isScrollFlightActive else {
                return
            }
            self.onOffsetChanged?(self.offset, .immediate)
        }
    }

    private func scheduleLoadedRangeReport() {
        if self.isLoadedRangeReportPending {
            return
        }
        self.isLoadedRangeReportPending = true
        // Rows load at the end of a pass or a rebalance: a host that loads more does it on the next turn.
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.isLoadedRangeReportPending = false
            guard let range = self.loadedRange, range != self.lastReportedLoadedRange else {
                return
            }
            self.lastReportedLoadedRange = range
            self.onLoadedRangeChanged?(range)
        }
    }

    private func flightTick() {
        if let stallMilliseconds = ChatListV2DebugSwitches.stallMilliseconds {
            self.stallTickCount += 1
            if self.stallTickCount % 4 == 0 {
                usleep(useconds_t(stallMilliseconds * 1000.0))
            }
        }
        // Flight times are layer-local seconds of the engine's host layer.
        self.onFlightTick?(self.flightClock.convertTime(CACurrentMediaTime(), from: nil))
    }
}

/// The element VoiceOver's focus moves to in a row after a page (ListView posts the item node's view, LV:5583): the
/// first accessibility element inside CoreList's wrapper, or the row view itself when it holds none.
public func chatListV2AccessibilityFocusTarget(in view: UIView) -> UIView {
    func find(_ view: UIView) -> UIView? {
        if view.isAccessibilityElement {
            return view
        }
        for subview in view.subviews {
            if let found = find(subview) {
                return found
            }
        }
        return nil
    }
    return find(view) ?? view
}

/// Whether VoiceOver's focus is on the view or inside it (a hosted row's node is the element, below the row's view).
private func chatListV2ContainsAccessibilityFocus(_ view: UIView) -> Bool {
    if view.accessibilityElementIsFocused() {
        return true
    }
    for subview in view.subviews {
        if chatListV2ContainsAccessibilityFocus(subview) {
            return true
        }
    }
    return false
}

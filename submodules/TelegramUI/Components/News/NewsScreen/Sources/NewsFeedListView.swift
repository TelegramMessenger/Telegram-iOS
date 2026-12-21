import Foundation
import UIKit
import UIKit.UIGestureRecognizerSubclass
import Display
import TelegramPresentationData
import TelegramUIPreferences
import CoreList
import CoreListComponentHost
import NewsFeedSupport
import NewsFeedComponents

/// One feed list: a `CoreVirtualListView` of component rows, plus the offset reporting, edge loading and
/// pull-to-refresh the screen needs.
final class NewsFeedListView: UIView {
    enum ScrollOffset: Equatable {
        /// Distance the content is scrolled from its top (0 at rest at the top).
        case known(CGFloat)
        /// The first row is not loaded.
        case unknown

        var knownValue: CGFloat? {
            if case let .known(value) = self {
                return value
            }
            return nil
        }
    }

    // Render-server keyframe flights, which keep going through main-thread stalls; what follows the offset (the
    // header, the pills, the drop) is recorded onto each flight (`MotionBake`, NewsScreenNode). Main-thread physics
    // only while the refresh pull runs (`scrollsOnMainThread`).
    let coreList = CoreVirtualListView(forEmbedding: CGRect(), deceleration: .keyframe)
    /// Set only during this list's own passes, whose rows are on screen at once; rows a scroll builds load
    /// their avatars in the background.
    let rowLoading = NewsFeedRowLoading()
    /// The new-posts blocks' glows, under the rows, which draw the blocks' fill. A glow runs through all of its block's
    /// rows (Feed3 `FreshBlock`), so no row can draw it. This view is the list's content motion mirror, so the glows
    /// ride the content as the rows do; each sits at its block's rows and takes its first row's own slide in a pass.
    private let freshGlowMirror = UIView()
    private var freshGlowViews: [NewsFreshGlowView] = []
    private let skeletonView = NewsFeedSkeletonView()
    private var showsSkeleton = false
    private var skeletonParameters: (theme: PresentationTheme, rowLayout: NewsSkeletonModelRow)?
    private(set) var items: [CoreListComponentItem] = []
    private(set) var insets = UIEdgeInsets()
    /// The refresh drop's hold (spec §1.4): extra top inset while it loads. `insets` stay the resting ones, so the
    /// offsets this view reports, and the header that follows them, are measured from the resting edge.
    private(set) var refreshHold: CGFloat = 0.0
    private(set) var isDragging = false

    private var coreListInsets: UIEdgeInsets {
        var insets = self.insets
        insets.top += self.refreshHold
        return insets
    }

    var reduceMotion = false
    /// The new-posts blocks' glow colour.
    var accentColor: UIColor = .clear {
        didSet {
            if !self.accentColor.isEqual(oldValue) {
                self.updateFreshGlows()
            }
        }
    }
    /// Content just replaced the skeleton: the next pass cascades its rows in.
    private var pendingCascade = false
    private var cascadeStart: (time: Double, firstIndex: Int)?
    private var cascadedViews = Set<ObjectIdentifier>()
    var onEdgeReached: ((CoreListLoadedEdge) -> Void)?
    /// The offset to follow and how to follow it: the presented offset, `.immediate`, while the user scrolls;
    /// after a programmatic pass, its settled offset with the pass's own transition, since CoreList reports
    /// nothing while that pass animates or when it lands.
    var onScrollOffsetChanged: ((ScrollOffset, CoreListTransition) -> Void)?
    var onVisibleRowsChanged: (() -> Void)?
    var onScrollingEnded: (() -> Void)?
    var onWillBeginDragging: (() -> Void)?
    /// A drag began (the screen's header recording ends; `onWillBeginDragging` is the Added feed's own).
    var onDragBegan: (() -> Void)?
    /// The list's read metrics, fed with its post rows whenever they move. Released with the list, or when it is
    /// detached: its reads then end.
    var readMetrics: NewsReadMetrics? {
        didSet {
            self.readMetrics?.rows = { [weak self] in
                guard let self else {
                    return ([], CGRect())
                }
                // The area no bar covers: `viewport` starts at the header's edge as it is now, which rises as the
                // search folds.
                return (self.readMetricsRows(), self.viewport)
            }
            self.readMetrics?.update()
        }
    }
    /// After a programmatic scroll (which fires no visible-window callback): re-read rows with settled geometry.
    var onProgrammaticScroll: (() -> Void)?
    /// A flight starts, re-bakes or splices (the flight), or ends (nil): the recording that follows it.
    var onFlightChanged: ((ScrollFlight?) -> Void)?
    /// A touch braked a flight: the braked flight, before `onFlightChanged(nil)`.
    var onFlightBraked: ((ScrollFlight) -> Void)?
    /// Each sampling tick of a flight, in the engine host layer's local time (the flight's clock), in place of an
    /// offset report: what follows the offset rides the flight's recording.
    var onFlightTick: ((CFTimeInterval) -> Void)?
    /// The layer whose local time a flight's timeline and ticks are in (the engine's host): a recording of the flight
    /// converts its begin time from it (`MotionBake.bake(_:clock:)`).
    var flightClock: CALayer {
        return self.coreList.scrollGestureHostView.layer
    }
    /// The list runs its motion on the main thread (`.stepped`, the refresh pull: `newsFeedScrollsOnMainThread`) or as
    /// render-server flights. A change waits for a running flight's end: a mode is never switched under a flight.
    var scrollsOnMainThread = false {
        didSet {
            if self.scrollsOnMainThread != oldValue {
                self.applyDecelerationMode()
            }
        }
    }

    /// A finger holds the list, or it flies or decelerates.
    /// The flight last published (a start, a re-bake, a splice, a coordinate shift), nil once it ends.
    private(set) var currentFlight: ScrollFlight?

    /// Row 0 is loaded: the header's reference offsets are known (`referenceTimeline`).
    var hasFirstRowLoaded: Bool {
        return !self.items.isEmpty && self.coreList.loadedIndexRange?.first == 0
    }

    var isMoving: Bool {
        return self.isDragging || self.coreList.isScrollFlightActive || self.coreList.isScrollDecelerating
    }

    private func applyDecelerationMode() {
        guard !self.coreList.isScrollFlightActive, let engine = self.coreList.physicsScrollEngine else {
            return
        }
        engine.decelerationMode = self.scrollsOnMainThread ? .stepped : .keyframe
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // A fling toward the top re-bakes once row 0 loads: wide enough that the new flight is recorded before it
        // reaches the header's fold (chat list v2's root list, `rootPreloadMargin`).
        self.coreList.preloadMargin = 600.0
        self.freshGlowMirror.isUserInteractionEnabled = false
        self.addSubview(self.freshGlowMirror)
        self.addSubview(self.coreList)
        self.coreList.addContentMotionMirror(self.freshGlowMirror)
        // Over the rows.
        self.skeletonView.isHidden = true
        self.addSubview(self.skeletonView)

        self.coreList.onLoadedEdgeReached = { [weak self] edge in
            // Runs at the end of a pass: load on the next turn.
            DispatchQueue.main.async {
                self?.onEdgeReached?(edge)
            }
        }
        self.coreList.onScrollFlightChanged = { [weak self] flight in
            guard let self else {
                return
            }
            self.currentFlight = flight
            self.onFlightChanged?(flight)
            if flight == nil {
                self.applyDecelerationMode()
            }
        }
        self.coreList.physicsScrollEngine?.onFlightBraked = { [weak self] flight in
            self?.onFlightBraked?(flight)
        }
        self.coreList.onVisibleWindowChanged = { [weak self] in
            guard let self else {
                return
            }
            if self.coreList.isScrollFlightActive {
                // CoreList reseeds its offset to the flight's sample before this tick; the flight's own clock is the
                // engine host layer's.
                self.onFlightTick?(self.flightClock.convertTime(CACurrentMediaTime(), from: nil))
            } else {
                self.onScrollOffsetChanged?(self.reportedOffset(), .immediate)
            }
            self.onVisibleRowsChanged?()
            if let readMetrics = self.readMetrics {
                if self.isDragging || self.coreList.isScrollDecelerating {
                    readMetrics.reportUserActivity()
                }
                readMetrics.update()
            }
            self.layoutSkeleton()
            self.applyCascade()
            // Rows loaded or rebased.
            self.updateFreshGlows()
            self.updateMediaVisibility()
        }
        self.coreList.didEndDragging = { [weak self] in
            guard let self else {
                return
            }
            self.isDragging = false
            // A release without momentum is where scrolling ends; with momentum, `didEndScrolling` reports the
            // end (a `.stepped` deceleration too). Snapping here mid-fling would halt it.
            if !self.coreList.isScrollDecelerating {
                self.onScrollingEnded?()
            }
        }
        self.coreList.didEndScrolling = { [weak self] in
            self?.onScrollingEnded?()
        }
        self.coreList.willBeginDragging = { [weak self] in
            self?.isDragging = true
            self?.readMetrics?.reportUserActivity()
            // Scrolling closes an open swipe (spec §5).
            self?.closeSwipedRows(animated: true)
            // It also lays out what Show more held below the screen, before the scroll brings it up.
            self?.releaseHeldTextExpansions()
            self?.onWillBeginDragging?()
            self?.onDragBegan?()
        }
        let touchInput = NewsTouchInputRecognizer(target: nil, action: nil)
        touchInput.touched = { [weak self] in
            self?.readMetrics?.reportUserActivity()
        }
        self.addGestureRecognizer(touchInput)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.viewportFollowLink?.invalidate()
    }

    func update(size: CGSize, insets: UIEdgeInsets, items: [CoreListComponentItem], scrollTo: CoreListScrollTarget?, anchorMode: CoreListAnchorMode, animatesInsertions: Bool = true, transition: CoreListTransition) {
        self.coreList.frame = CGRect(origin: CGPoint(), size: size)
        // The mirror's `bounds.origin` is the content's; its frame only sizes it.
        self.freshGlowMirror.frame = self.coreList.frame
        self.items = items
        self.insets = insets
        self.withSynchronousRowLoading {
            self.coreList.applyChanges(items: items, newSize: size, newInsets: self.coreListInsets, scrollTo: scrollTo, anchorMode: anchorMode, animatesInsertions: animatesInsertions, transition: transition)
        }
        // Rows may have moved under an open one: the separator above it is recomputed from scratch.
        self.updateSwipeSeparators()
        // A programmatic pass fires no scroll callback: report the settled offset.
        self.onScrollOffsetChanged?(self.scrollOffset(settled: true), transition)
        self.reportOffsetOnceSettled(after: transition)
        self.layoutSkeleton()
        if scrollTo != nil {
            self.onProgrammaticScroll?()
        }
        self.applyCascade()
        self.updateFreshGlows()
        self.updateMediaVisibility()
        // A pass that loads rows without moving the window (the first one, a size change) fires no scroll callback.
        self.readMetrics?.update()
    }

    // MARK: Media on screen

    /// Something covers the list (the search's results): nothing of it counts as on screen.
    var isCovered = false {
        didSet {
            if self.isCovered != oldValue {
                self.updateMediaVisibility()
            }
        }
    }

    /// Tells each loaded post row what of it is on screen: the viewport, inside the window (a page off to the side, a
    /// screen out of one, show nothing), so an expanded post's gallery plays its videos only there, as a chat plays
    /// its visible messages' (`NewsGalleryVideoPlayer`). A row of the preload margin is loaded but not on screen.
    func updateMediaVisibility() {
        var visible = CGRect.null
        if let window = self.window, !self.isCovered {
            visible = self.viewport.intersection(self.convert(window.bounds, from: window))
        }
        for view in self.coreList.loadedItemViews {
            guard let row = self.postRow(view) else {
                continue
            }
            let frame = self.coreList.presentedFrame(of: view)
            let shown = frame.intersection(visible)
            row.updateMediaVisibility(shown.isNull || shown.isEmpty ? nil : shown.offsetBy(dx: -frame.minX, dy: -frame.minY))
        }
    }

    // MARK: New-posts glow (spec §4.2)

    /// Keys of the row slides a glow copies.
    private static let freshGlowSlideKeyPrefix = "newsFreshGlow.row."

    /// Places each block's glow at its rows, in the content's coordinates (the mirror's), and gives it its first row's
    /// own slide: a pass slides a row that stays loaded with additive `position.y` tracks while its resting place changes
    /// at once. Copies keep their begin times (an uncommitted one commits with the row's), so this runs after every pass
    /// and on every scroll frame, from scratch.
    private func updateFreshGlows() {
        // No fresh row loaded and no glow up, as on almost every scroll frame.
        guard !self.freshGlowViews.isEmpty || self.coreList.loadedItemViews.contains(where: { self.postRow($0)?.freshSegment != nil }) else {
            return
        }
        var rows: [(frame: CGRect, segment: NewsFreshSegment?)] = []
        var rowLayers: [CALayer] = []
        for entry in self.coreList.loadedItemEntries {
            rows.append((self.coreList.contentFrame(of: entry.view), self.postRow(entry.view)?.freshSegment))
            rowLayers.append(entry.view.layer)
        }
        let blocks = newsFreshGlowBlocks(rows: rows)
        while self.freshGlowViews.count > blocks.count {
            self.freshGlowViews.removeLast().removeFromSuperview()
        }
        for (index, block) in blocks.enumerated() {
            let glowView: NewsFreshGlowView
            if index < self.freshGlowViews.count {
                glowView = self.freshGlowViews[index]
            } else {
                glowView = NewsFreshGlowView(frame: CGRect())
                self.freshGlowMirror.addSubview(glowView)
                self.freshGlowViews.append(glowView)
            }
            let layout = block.layout
            glowView.frame = layout.frame
            glowView.update(layout: layout, revealTime: block.revealTime, accentColor: self.accentColor)

            let glowLayer = glowView.layer
            for key in glowLayer.animationKeys() ?? [] where key.hasPrefix(Self.freshGlowSlideKeyPrefix) {
                glowLayer.removeAnimation(forKey: key)
            }
            let rowLayer = rowLayers[block.firstRow]
            for key in rowLayer.animationKeys() ?? [] {
                guard let animation = rowLayer.animation(forKey: key) as? CAPropertyAnimation, animation.keyPath == "position.y", animation.isAdditive, let copy = animation.copy() as? CAPropertyAnimation else {
                    continue
                }
                copy.delegate = nil
                // A committed animation's begin time is the row layer's time; one not yet committed (0) resolves at
                // the same commit on the glow's.
                if copy.beginTime != 0.0 {
                    copy.beginTime = glowLayer.convertTime(animation.beginTime, from: rowLayer)
                }
                glowLayer.add(copy, forKey: Self.freshGlowSlideKeyPrefix + key)
            }
        }
    }

    private var settledReportGeneration = 0
    /// When the pending check of where the list rests runs (`newsSettledReportDeadline`).
    private var pendingSettledReportDeadline: CFTimeInterval?
    /// A scroll pass's travel (to the top, to a row), followed frame by frame (`followViewportAnimation`).
    private var viewportFollowLink: SharedDisplayLinkDriver.Link?
    private var viewportFollowDeadline: CFTimeInterval?

    /// The offset an immediate report tells whoever follows the list: where it is, or where it rests while a pass's
    /// viewport animation still carries it there (`newsFeedReportsSettledOffset`): the header, animating to that on the
    /// pass's own spring, would otherwise be put back at the animation's start.
    private func reportedOffset() -> ScrollOffset {
        return self.scrollOffset(settled: newsFeedReportsSettledOffset(viewportAnimationOffset: self.coreList.viewportAnimationOffset, isFlightActive: self.coreList.isScrollFlightActive, followsViewportAnimation: self.viewportFollowLink != nil))
    }

    /// Whoever follows the offset (the header's search fold, the pills, the floating avatars' stick line) follows a
    /// scroll pass's travel frame by frame, where the rows are drawn (`drawnScrollOffset`), as ListView reported its
    /// animated scrolls: on the pass's own spring the header ran its unfold from the first frame, while its pose changes
    /// only over the last `blockHeight` of the travel, so the search opened over rows still on their way (a scroll to
    /// the top from a row or more down). Until the rows have landed (`newsViewportFollowIsOver`), or `duration` and a
    /// commit's delay with a frame's grace have passed.
    private func followViewportAnimation(duration: Double) {
        self.viewportFollowDeadline = CACurrentMediaTime() + duration + 0.4
        if self.viewportFollowLink == nil {
            self.viewportFollowLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                self?.viewportFollowTick()
            })
        }
    }

    private func viewportFollowTick() {
        let drawn = self.drawnScrollOffset()
        var drawnDistanceToRest: CGFloat?
        if case let .known(drawnValue) = drawn, case let .known(settledValue) = self.scrollOffset(settled: true) {
            drawnDistanceToRest = drawnValue - settledValue
        }
        if newsViewportFollowIsOver(modelOffset: self.coreList.viewportAnimationOffset, drawnDistanceToRest: drawnDistanceToRest, now: CACurrentMediaTime(), deadline: self.viewportFollowDeadline ?? 0.0) {
            self.stopFollowingViewportAnimation()
        }
        self.onScrollOffsetChanged?(drawn, .immediate)
    }

    /// The list's offset where row 0 is drawn now: its layer's presentation, which runs on Core Animation's clock.
    /// CoreList's `presentedFrame(of:)` samples its animation model, which counts from the pass's submission, while Core
    /// Animation starts the pass's animations at its commit, after the pass's own work: loading expanded rows
    /// synchronously took 52 ms on the simulator (2026-12-04), and the model's frame of row 0 was up to 320 pt ahead of
    /// the screen in a scroll to the top, so the search unfolded over posts still sliding in. Only for a pass's travel,
    /// whose animations are committed by the time the display link ticks; otherwise as `reportedOffset()`.
    private func drawnScrollOffset() -> ScrollOffset {
        guard !self.items.isEmpty, let range = self.coreList.loadedIndexRange, range.first == 0, let view = self.coreList.loadedItemView(at: 0), let rowLayer = view.layer.presentation(), let listLayer = self.coreList.layer.presentation() else {
            return self.reportedOffset()
        }
        let frame = rowLayer.convert(rowLayer.bounds, to: listLayer)
        return .known(-(frame.minY - self.insets.top))
    }

    private func stopFollowingViewportAnimation() {
        self.viewportFollowLink?.invalidate()
        self.viewportFollowLink = nil
        self.viewportFollowDeadline = nil
    }

    /// Once a pass's animation is over, where the list really rests: a pass can land elsewhere than the settled
    /// frames said at submission (clamped against an edge, re-anchored by a later pass), and CoreList reports
    /// nothing for a landing, so whoever follows the offset (the header's search fold) would keep the stale value
    /// until the next scroll. Superseded by any later pass; skipped while a finger scrolls (that reports itself).
    private func reportOffsetOnceSettled(after transition: CoreListTransition) {
        self.settledReportGeneration += 1
        let generation = self.settledReportGeneration
        // Never before an earlier pass's animation is over: an immediate pass during a scroll's travel would run the
        // check at its first frame and drop the scroll's own.
        let now = CACurrentMediaTime()
        let deadline = newsSettledReportDeadline(now: now, transitionDuration: transition.isImmediate ? nil : transition.duration, pendingDeadline: self.pendingSettledReportDeadline)
        self.pendingSettledReportDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.0, deadline - now)) { [weak self] in
            guard let self, self.settledReportGeneration == generation else {
                return
            }
            self.pendingSettledReportDeadline = nil
            guard !self.isDragging else {
                return
            }
            self.onScrollOffsetChanged?(self.reportedOffset(), .immediate)
        }
    }

    // MARK: Swipe (spec §1, §4, §5)

    private func postRow(_ view: UIView) -> NewsFeedPostComponent.View? {
        return (view as? CoreListComponentItemView)?.componentView as? NewsFeedPostComponent.View
    }

    /// The loaded post row of `identity`, if any.
    func postRow(identity: AnyHashable) -> NewsFeedPostComponent.View? {
        guard let index = self.items.firstIndex(where: { $0.identity == identity }), let view = self.coreList.loadedItemView(at: index) else {
            return nil
        }
        return self.postRow(view)
    }

    private func releaseHeldTextExpansions() {
        var released = false
        for view in self.coreList.loadedItemViews {
            if self.postRow(view)?.releaseHeldTextExpansion() == true {
                released = true
            }
        }
        // Laid out now, in the frame of the drag's first move: the row's own request is a pass on the next turn, and
        // until then that move brings up what was held, the cut text with the next row right under it (three frames
        // at 120 Hz, recorded).
        if released {
            self.coreList.applyChanges(transition: .immediate)
        }
    }

    /// One open row at a time: closes every loaded row but `keptRow`. A row outside the loaded window is gone and
    /// comes back closed.
    func closeSwipedRows(except keptRow: NewsFeedPostComponent.View? = nil, animated: Bool) {
        for view in self.coreList.loadedItemViews {
            guard let row = self.postRow(view), row !== keptRow else {
                continue
            }
            row.closeSwipe(animated: animated)
        }
    }

    /// A switch of the feed's mode: every open row closes at once, the switch morphing it, its content springing back
    /// on the morph's spring (`NewsFeedPostComponent.View.closeSwipeForMorph`).
    func closeSwipedRowsForMorph() {
        for view in self.coreList.loadedItemViews {
            self.postRow(view)?.closeSwipeForMorph()
        }
    }

    /// A pinch began: a long press in progress on a row yields to it.
    func cancelContextGestures() {
        for view in self.coreList.loadedItemViews {
            self.postRow(view)?.cancelContextGesture()
        }
    }

    /// The separator above a row is the bottom separator of the row before it; it fades with that row's swipe (the
    /// chat list finds the row above among `ListView` siblings, which CoreList rows are not).
    func updateSwipeSeparators() {
        var rows: [Int: NewsFeedPostComponent.View] = [:]
        var alphas: [Int: CGFloat] = [:]
        for entry in self.coreList.loadedItemEntries {
            guard let row = self.postRow(entry.view) else {
                continue
            }
            rows[entry.index] = row
            alphas[entry.index] = row.swipeSeparatorAlpha
        }
        for (index, alpha) in newsSeparatorAlphasFromRowsBelow(alphas) {
            rows[index]?.setRowBelowSeparatorAlpha(alpha)
        }
    }

    /// Whether `point` (in this view) is on a post row with swipe actions, for the tab bar's swipe's rule.
    func hasSwipeableRow(at point: CGPoint) -> Bool {
        for view in self.coreList.loadedItemViews {
            guard let row = self.postRow(view), row.hasSwipeActions else {
                continue
            }
            if row.bounds.contains(row.convert(point, from: self)) {
                return true
            }
        }
        return false
    }

    /// Where the expanded rows' floating avatars stick: the header's bottom edge, which rises with the top row as the
    /// search block folds under it (`NewsHeaderView.currentBottom`), while the rows' own top inset stays the resting
    /// header's. `.followsFirstRow` (set per layout) has CoreList solve that edge itself, at rest and along a flight's
    /// track; `.insets` with `setFloatingTopInset(_:)` each frame while the header follows something else (the
    /// search).
    func setFloatingDisplayTop(_ top: CoreListAttachmentDisplayTop) {
        self.coreList.updateAttachmentDisplayTop(top)
    }

    /// The floating avatars' top for `.insets` (`setFloatingDisplayTop`).
    func setFloatingTopInset(_ top: CGFloat) {
        var insets = self.coreListInsets
        insets.top = top
        self.coreList.updateAttachmentDisplayInsets(insets)
    }

    /// Whether `point` (in this view) is on an expanded post's strip that scrolls sideways (its gallery), for the
    /// tab bar's swipe's rule: the strip scrolls, the screen does not swipe.
    func hasHorizontalScrollingRow(at point: CGPoint) -> Bool {
        for view in self.coreList.loadedItemViews {
            guard let row = self.postRow(view) else {
                continue
            }
            let pointInRow = row.convert(point, from: self)
            if row.bounds.contains(pointInRow), row.hasHorizontalScrollingContent(at: pointInRow) {
                return true
            }
        }
        return false
    }

    /// CoreList's own preload margin, back in force once a pass that changes rows' heights has run.
    private lazy var restingPreloadMargin: CGFloat = self.coreList.preloadMargin
    private var heightChangeGeneration = 0

    /// Before an animated pass that changes rows' heights (a display-mode switch, Show more), so every row the pass
    /// carries across the screen morphs (`NewsFeedPostComponent`'s morph runs only in an animated update of a loaded
    /// row). CoreList animates only the union of the old loaded window and the new one, a
    /// screen plus `preloadMargin` each, and such a pass carries nothing out of it: a row a taller layout pushes past
    /// the new band leaves in the pass's first frame, and a row a shorter layout pulls in from beyond the old band
    /// arrives at its final place with no morph. So the margin grows by how far rows may travel (`travel`) for the
    /// pass, and returns once it has run; the next pass unloads what is out of reach.
    /// `preloadsRows`: the layout shrinks, so the rows it will pull in are laid out now, in their old layout, by an
    /// immediate pass handed the items again (CoreList skips a pass with nothing changed before it builds a window). A
    /// growing layout needs only the room: the rows it pushes away are loaded already.
    /// A margin already that wide (a switch flipped back mid-flight) changes nothing, so no extra pass re-bases rows in
    /// flight.
    func prepareHeightChange(travel: CGFloat, preloadsRows: Bool, duration: Double) {
        self.heightChangeGeneration += 1
        let generation = self.heightChangeGeneration
        let margin = self.restingPreloadMargin + max(0.0, travel)
        if margin > self.coreList.preloadMargin + 0.5 {
            self.coreList.preloadMargin = margin
            if preloadsRows {
                self.withSynchronousRowLoading {
                    self.coreList.applyChanges(items: self.items, transition: .immediate)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.1) { [weak self] in
            guard let self, self.heightChangeGeneration == generation else {
                return
            }
            self.coreList.preloadMargin = self.restingPreloadMargin
        }
    }

    /// Before Show more's pass on `identity`'s post: the post holds back the growth past this list's bottom, so the rows
    /// under it travel no farther than the screen's room on the pass's spring and the rest comes at once, below the
    /// screen (`NewsExpandedPostContentView.heldGrowth`); and the window widens by that travel.
    func prepareTextExpansion(identity: AnyHashable, duration: Double) {
        guard let row = self.postRow(identity: identity), let growth = row.textExpansionGrowth else {
            return
        }
        row.holdTextExpansion(visibleBottom: self.convert(CGPoint(x: 0.0, y: self.bounds.maxY), to: row).y)
        self.prepareHeightChange(travel: min(growth, self.bounds.height), preloadsRows: false, duration: duration)
    }

    /// `prepareHeightChange` for rows that may travel `screens` heights of this list.
    func prepareHeightChange(screens: CGFloat, preloadsRows: Bool, duration: Double) {
        self.prepareHeightChange(travel: self.bounds.height * screens, preloadsRows: preloadsRows, duration: duration)
    }

    private func withSynchronousRowLoading(_ f: () -> Void) {
        let previous = self.rowLoading.isSynchronous
        self.rowLoading.isSynchronous = true
        f()
        self.rowLoading.isSynchronous = previous
    }

    /// Until the list's first content arrives a skeleton stands in for it, moving with the list's offset (an
    /// overscroll while there are no rows); when it arrives, the skeleton fades out and, if `revealCascades`, the
    /// rows fade and rise in.
    func setShowsSkeleton(_ value: Bool, revealCascades: Bool = true, theme: PresentationTheme, rowLayout: NewsSkeletonModelRow) {
        self.skeletonParameters = (theme, rowLayout)
        if value {
            if !self.showsSkeleton {
                self.showsSkeleton = true
                self.skeletonView.layer.removeAllAnimations()
                self.skeletonView.alpha = 1.0
                self.skeletonView.isHidden = false
            }
            self.layoutSkeleton()
        } else if self.showsSkeleton {
            self.showsSkeleton = false
            if revealCascades {
                self.pendingCascade = true
            }
            // Measured on the mockup's Reload: the skeleton is gone in about 0.1 s as the rows start.
            self.skeletonView.alpha = 0.0
            self.skeletonView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.1, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, completion: { [weak self] _ in
                guard let self, !self.showsSkeleton else {
                    return
                }
                self.skeletonView.isHidden = true
            })
        }
    }

    /// The list is being replaced and only animates away: it reports nothing more and takes no touches.
    func detach() {
        self.onEdgeReached = nil
        self.onScrollOffsetChanged = nil
        self.onVisibleRowsChanged = nil
        self.onScrollingEnded = nil
        self.onWillBeginDragging = nil
        self.onDragBegan = nil
        self.onProgrammaticScroll = nil
        self.onFlightChanged = nil
        self.onFlightBraked = nil
        self.onFlightTick = nil
        self.readMetrics = nil
        self.stopFollowingViewportAnimation()
        self.isUserInteractionEnabled = false
    }

    /// The time since the rows began cascading in (`applyCascade`): 0 while a cascade waits for the list's next pass, nil
    /// without one.
    var cascadeElapsed: Double? {
        if self.pendingCascade {
            return 0.0
        }
        guard let start = self.cascadeStart else {
            return nil
        }
        return CACurrentMediaTime() - start.time
    }

    /// Rows present within 0.6 s of the content arriving fade and rise in, top to bottom, 45 ms apart (Feed2
    /// FeedRow.swift:104-112). Positions count from the first row loaded when the content arrived (spec §11.4). An
    /// expanded row's floating avatar, which is no part of the row, fades and rises with the row it sits on
    /// (`newsCascadeAvatarRow`).
    private func applyCascade() {
        if self.pendingCascade {
            self.pendingCascade = false
            guard let range = self.coreList.loadedIndexRange else {
                return
            }
            self.cascadeStart = (CACurrentMediaTime(), range.first)
            self.cascadedViews.removeAll()
        }
        guard let start = self.cascadeStart else {
            return
        }
        let now = CACurrentMediaTime()
        guard now - start.time <= NewsCascade.window else {
            self.cascadeStart = nil
            self.cascadedViews.removeAll()
            return
        }
        guard let range = self.coreList.loadedIndexRange else {
            return
        }
        var delays: [Int: Double] = [:]
        // Each run's avatar, with the run's rows cascading in this pass, in the list's order.
        var avatarRuns: [(avatar: NewsFloatingAvatarView, rows: [(index: Int, minY: CGFloat, maxY: CGFloat)])] = []
        for index in range.first ... range.last {
            guard let itemView = self.coreList.loadedItemView(at: index) as? CoreListComponentItemView, let content = itemView.componentView else {
                continue
            }
            guard self.cascadedViews.insert(ObjectIdentifier(itemView)).inserted else {
                continue
            }
            let delay = max(0.0, start.time + NewsCascade.delay(position: max(0, index - start.firstIndex)) - now)
            delays[index] = delay
            self.cascadeIn(content.layer, delay: delay)
            guard let post = content as? NewsFeedPostComponent.View else {
                continue
            }
            let rowFrame = itemView.convert(itemView.bounds, to: self)
            for avatar in post.floatingAvatars where !self.cascadedViews.contains(ObjectIdentifier(avatar)) {
                let row = (index: index, minY: rowFrame.minY, maxY: rowFrame.maxY)
                if let runIndex = avatarRuns.firstIndex(where: { $0.avatar === avatar }) {
                    avatarRuns[runIndex].rows.append(row)
                } else {
                    avatarRuns.append((avatar, [row]))
                }
            }
        }
        for (avatar, rows) in avatarRuns {
            guard let layer = avatar.avatarLayer else {
                continue
            }
            let avatarMidY = avatar.convert(avatar.avatarFrame, to: self).midY
            guard let index = newsCascadeAvatarRow(avatarMidY: avatarMidY, rows: rows), let delay = delays[index] else {
                continue
            }
            self.cascadedViews.insert(ObjectIdentifier(avatar))
            self.cascadeIn(layer, delay: delay)
        }
    }

    /// A row's content, or the floating avatar sitting on it, fades and rises in after `delay`.
    private func cascadeIn(_ layer: CALayer, delay: Double) {
        // A loaded row and its run's attachments are in the list, so the layer converts to the list's clock.
        layer.add(NewsSpring.appear.makeAnimation(keyPath: "opacity", from: 0.0 as NSNumber, to: 1.0 as NSNumber, delay: delay, on: layer), forKey: "newsCascadeAlpha")
        if !self.reduceMotion {
            layer.add(NewsSpring.appear.makeAnimation(keyPath: "transform.translation.y", from: NewsCascade.offset as NSNumber, to: 0.0 as NSNumber, delay: delay, on: layer), forKey: "newsCascadeOffset")
        }
    }

    private func layoutSkeleton() {
        guard !self.skeletonView.isHidden, let (theme, rowLayout) = self.skeletonParameters else {
            return
        }
        // Rows start at the content inset; the skeleton moves with the first row, or with the overscroll while
        // there is none.
        let offset = self.scrollOffset(settled: false).knownValue ?? self.coreList.overscrollDistance
        let size = CGSize(width: max(1.0, self.bounds.width - self.insets.left - self.insets.right), height: max(1.0, self.bounds.height))
        self.skeletonView.frame = CGRect(origin: CGPoint(x: self.insets.left, y: self.insets.top - offset), size: size)
        self.skeletonView.update(size: size, theme: theme, rowLayout: rowLayout)
    }

    /// As the chat's overscroll hold: engaging keeps the content under the finger (the band re-measures against
    /// the moved edge); releasing keeps the band's magnitude, so the content rides back with the edge.
    func setRefreshHold(_ hold: CGFloat) {
        guard hold != self.refreshHold else {
            return
        }
        let engaging = hold > self.refreshHold
        self.refreshHold = hold
        self.withSynchronousRowLoading {
            self.coreList.applyChanges(newInsets: self.coreListInsets, compensatesInsetChange: false, absorbsEdgeChangeIntoOverscroll: engaging, transition: .immediate)
        }
        // CoreList reports nothing for a pass it ran itself.
        self.onScrollOffsetChanged?(self.reportedOffset(), .immediate)
        self.layoutSkeleton()
        self.updateFreshGlows()
        self.updateMediaVisibility()
    }

    /// How far the list is pulled past its resting top, hold included; 0 when scrolled or unknown.
    var pullDistance: CGFloat {
        return max(0.0, -(self.scrollOffset(settled: false).knownValue ?? 0.0))
    }

    /// Resting at its current top edge, held or not (the mockup's `atEdge`).
    var isAtTopEdge: Bool {
        guard let offset = self.scrollOffset(settled: false).knownValue else {
            return false
        }
        return abs(offset + self.refreshHold) < 1.5
    }

    /// Index 0's presented frame, if it is loaded.
    var firstRowFrame: CGRect? {
        guard let range = self.coreList.loadedIndexRange, range.first == 0, let view = self.coreList.loadedItemView(at: 0) else {
            return nil
        }
        return self.coreList.presentedFrame(of: view)
    }

    /// The refreshed posts sliding in: `NewsSpring.spread`, run for its settling time (spec §3.4).
    static var refreshInsertTransition: CoreListTransition {
        let spring = NewsSpring.spread
        return CoreListTransition(animation: .curve(duration: spring.settlingDuration, curve: .customSpring(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, initialVelocity: 0.0)))
    }

    /// Rows going in or out for the "Post hidden" flow: `NewsSpring.rows` (`Motion.rows`), run for its settling time.
    static var feedbackRowsTransition: CoreListTransition {
        let spring = NewsSpring.rows
        return CoreListTransition(animation: .curve(duration: spring.settlingDuration, curve: .customSpring(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, initialVelocity: 0.0)))
    }

    func scrollOffset(settled: Bool) -> ScrollOffset {
        if self.items.isEmpty {
            // No rows (the skeleton stands in, or the page is empty): the list rests at its top and only an
            // overscroll moves it, so the header shows its search as it would above a first row.
            return .known(self.coreList.overscrollDistance - self.refreshHold)
        }
        guard let range = self.coreList.loadedIndexRange, range.first == 0, let view = self.coreList.loadedItemView(at: 0) else {
            return .unknown
        }
        let frame = settled ? self.coreList.settledFrame(of: view) : self.coreList.presentedFrame(of: view)
        return .known(-(frame.minY - self.insets.top))
    }

    /// The header's bottom edge in this view's coordinates, asked when the viewport is (NewsScreenNode): it rises as the
    /// search folds.
    var headerBottom: (() -> CGFloat?)?

    /// What the list shows (`newsFeedViewport`): from the header's bottom edge, which rises above the rows' top inset
    /// as the search folds, to the bottom inset. Reading, the pills and the read metrics measure against it.
    var viewport: CGRect {
        return newsFeedViewport(size: self.bounds.size, topInset: self.insets.top, bottomInset: self.insets.bottom, headerBottom: self.headerBottom?())
    }

    /// The identities of the rows on screen now (their frames meet the viewport).
    var visibleItemIdentities: Set<AnyHashable> {
        let viewport = self.viewport
        var result = Set<AnyHashable>()
        for row in self.visibleRowFrames() where row.index < self.items.count && row.frame.intersects(viewport) {
            result.insert(self.items[row.index].identity)
        }
        return result
    }

    /// The identities of the rows the list draws now: their frames meet its bounds, under the header's and the tab bar's
    /// glass too, where `visibleItemIdentities` stops at the viewport.
    var drawnItemIdentities: Set<AnyHashable> {
        let bounds = CGRect(origin: CGPoint(), size: self.bounds.size)
        var result = Set<AnyHashable>()
        for row in self.visibleRowFrames() where row.index < self.items.count && row.frame.intersects(bounds) {
            result.insert(self.items[row.index].identity)
        }
        return result
    }

    /// The identities of the rows at least half on screen (or filling half the viewport): what counts as seen.
    var halfVisibleItemIdentities: [AnyHashable] {
        let viewport = self.viewport
        var result: [AnyHashable] = []
        for row in self.visibleRowFrames() where row.index < self.items.count {
            let shown = row.frame.intersection(viewport)
            if !shown.isNull, shown.height >= min(row.frame.height, viewport.height) * 0.5 {
                result.append(self.items[row.index].identity)
            }
        }
        return result
    }

    /// The post rows loaded now, for the read metrics.
    private func readMetricsRows() -> [NewsReadMetricsRow] {
        guard let range = self.coreList.loadedIndexRange else {
            return []
        }
        var result: [NewsReadMetricsRow] = []
        for index in range.first ... range.last {
            guard let view = self.coreList.loadedItemView(at: index), let subject = self.postRow(view)?.readMetricsSubject else {
                continue
            }
            result.append(NewsReadMetricsRow(messageId: subject.messageId, frame: self.coreList.presentedFrame(of: view), layout: subject.layout))
        }
        return result
    }

    /// Loaded rows and their frames: on screen now, or where a programmatic scroll will leave them (`settled`).
    func visibleRowFrames(settled: Bool = false) -> [(index: Int, frame: CGRect)] {
        guard let range = self.coreList.loadedIndexRange else {
            return []
        }
        var result: [(index: Int, frame: CGRect)] = []
        for index in range.first ... range.last {
            if let view = self.coreList.loadedItemView(at: index) {
                result.append((index, settled ? self.coreList.settledFrame(of: view) : self.coreList.presentedFrame(of: view)))
            }
        }
        return result
    }

    /// A flight's timeline (`ScrollFlight.timeline`, engine offsets) in this view's reference offsets (`scrollOffset`),
    /// or nil without row 0 loaded: the engine's offset is the reference's less the resting top inset (the refresh hold
    /// excluded) only while it is (chat list v2's `referenceTimeline`).
    func referenceTimeline(_ timeline: MotionTimeline) -> MotionTimeline? {
        guard !self.items.isEmpty, let range = self.coreList.loadedIndexRange, range.first == 0 else {
            return nil
        }
        let restingTopInset = self.insets.top
        return MotionTimeline(beginTime: timeline.beginTime, vertices: timeline.vertices.map { vertex in
            var channels = vertex.channels
            if !channels.isEmpty {
                channels[0] += restingTopInset
            }
            return MotionTimeline.Vertex(t: vertex.t, channels: channels)
        })
    }

    /// Scrolls to the reference offset `offset` as UIKit's animated `setContentOffset` (0.3 s), played by the engine
    /// while row 0 is loaded, so a recording follows it like a fling; otherwise as a pass.
    func animateScroll(toOffset offset: CGFloat) {
        guard !self.items.isEmpty, let engine = self.coreList.physicsScrollEngine, let range = self.coreList.loadedIndexRange, range.first == 0 else {
            self.scroll(toIndex: 0, pointOffset: -offset, transition: .uiKitScroll())
            return
        }
        engine.play(.scroll(target: offset - self.insets.top))
    }

    func scroll(toIndex index: Int, pointOffset: CGFloat, transition: CoreListTransition) {
        guard index >= 0, index < self.items.count else {
            return
        }
        self.withSynchronousRowLoading {
            self.coreList.applyChanges(scrollTo: CoreListScrollTarget(index: index, pointOffset: pointOffset), transition: transition)
        }
        if transition.isImmediate {
            self.stopFollowingViewportAnimation()
            self.onScrollOffsetChanged?(self.scrollOffset(settled: true), transition)
        } else {
            // From where the rows are drawn now, the travel's start, then every frame (`followViewportAnimation`).
            self.followViewportAnimation(duration: transition.duration)
            self.onScrollOffsetChanged?(self.reportedOffset(), .immediate)
        }
        self.reportOffsetOnceSettled(after: transition)
        self.onProgrammaticScroll?()
        self.updateFreshGlows()
        self.updateMediaVisibility()
    }

    func scrollToTop() {
        // The default spring; the header follows the travel frame by frame (`followViewportAnimation`).
        self.scroll(toIndex: 0, pointOffset: 0.0, transition: .spring(duration: 0.5))
    }
}

/// Any touch on a list is the user's input for its reads (reads.md §4): a tap resumes a parked read. It fails at the
/// touch's start, so it holds nothing back from the rows, the scroll or the tab bar's swipe.
private final class NewsTouchInputRecognizer: UIGestureRecognizer {
    var touched: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        self.touched?()
        self.state = .failed
    }
}

import Foundation
import UIKit
import AsyncDisplayKit
import Display
import MotionBake
import ComponentFlow
import AccountContext
import TelegramPresentationData
import SearchUI
import ChatListHeaderComponent
import NavigationBarComponent
import GlassBackgroundComponent
import EdgeEffect
import SideColumnLayout
import TelegramUIPreferences
import NewsFeedSupport

/// The top row's content. It spans the header, above the search block, so its children keep the header's coordinates;
/// it takes no touch of its own, so a touch it does not give a child reaches the search block under it.
private final class NewsHeaderRowContentView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }
}

/// The News header, one instance over both pages (Feed2 FeedScreen.swift:203-272). Back to front:
/// - the search block, which scrolls with the active list (above everything while search is open);
/// - the soft scroll edge (blur and whitening, shown once content scrolls under the header);
/// - the mockup's static header gradient;
/// - page overlays, a page's content drawn above the edges (Added's New posts pill);
/// - the tab-switch shutter, over the edges too: they only blend towards its colour, so it looks the same there;
/// - the top row (the settings key, the tabs island and the Compact / Expanded switch), which never moves.
///
/// The view covers the screen and takes only its children's touches. In a navigation transition the top row is the
/// bar: it is lifted above both screens, its switch's capsule drawn by the transition's glass and its island taking
/// part as the bar's title pill (it morphs with the other screen's, a chat's header), while the search block, the
/// shutter and the edges ride this screen.
final class NewsHeaderView: UIView, NavigationBarComponentTransitionSource {
    struct Params {
        let context: AccountContext
        let theme: PresentationTheme
        let strings: PresentationStrings
        let layout: ContainerViewLayout
        let isSearchActive: Bool
        let selectedSegment: Int
        /// iPhone Duo: where the Compact / Expanded switch goes in the side strip (`sideColumnRegion`, above the
        /// vertical tab bar), as Chats' buttons do; nil lays it out in the top row.
        let sideColumn: SideColumnRegion?
        /// The settings key at the row's leading end (the News Settings sheet, layer 237).
        let showsSettings: Bool
    }

    /// The mockup's header gradient (FeedScreen.swift:260-269): list background 0.92 → 0.6 at 55 % → clear, from the
    /// screen top to the folded header's bottom (`NewsHeaderGeometry.edgeEffectHeight`; the mockup ran it 22 pt further,
    /// over the floating avatars stuck there). Always shown.
    private static let staticGradient: [EdgeEffectView.GradientStop] = [
        EdgeEffectView.GradientStop(location: 0.0, alpha: 0.92),
        EdgeEffectView.GradientStop(location: 0.55, alpha: 0.6),
        EdgeEffectView.GradientStop(location: 1.0, alpha: 0.0)
    ]
    /// The system soft scroll edge the mockup's gradient lies over: blur plus whitening, absent at rest and shown
    /// once content scrolls under the header (`newsHeaderSoftEdgeAlpha`). With the static gradient over it, these
    /// stops give the combined whitening measured on Simulator A with content scrolled under the mockup's header (the
    /// darkest content pixel at each height over 12 scroll positions: y 48: 246, 72: 238, 96: 196, 108: 154,
    /// 120: 105, 132: 45, 144: 8), less what the blur adds. Measured over the mockup's 150 pt edge; the edge now ends at
    /// the folded header's bottom, so the stops spread over that height.
    private static let softEdgeGradient: [EdgeEffectView.GradientStop] = [
        EdgeEffectView.GradientStop(location: 0.0, alpha: 0.625),
        EdgeEffectView.GradientStop(location: 0.32, alpha: 0.72),
        EdgeEffectView.GradientStop(location: 0.56, alpha: 0.714),
        EdgeEffectView.GradientStop(location: 0.64, alpha: 0.54),
        EdgeEffectView.GradientStop(location: 0.72, alpha: 0.394),
        EdgeEffectView.GradientStop(location: 0.80, alpha: 0.265),
        EdgeEffectView.GradientStop(location: 0.88, alpha: 0.126),
        EdgeEffectView.GradientStop(location: 0.96, alpha: 0.03),
        EdgeEffectView.GradientStop(location: 1.0, alpha: 0.0)
    ]

    let segmentNode = NewsSegmentNode()
    let shutterView = UIView()
    private let softEdgeView = EdgeEffectView()
    private let gradientView = EdgeEffectView()
    /// The top row's content: what a navigation transition lifts.
    private let rowContentView = NewsHeaderRowContentView()
    private let buttonsContainer = GlassBackgroundContainerView()
    private let buttons = ComponentView<Empty>()
    private var isContentLifted = false
    private var transitionRole: NavigationBarTransitionRole?
    private let glassHold = NavigationBarGlassHold()
    /// The island's tabs lent to the transition that draws the island (`NewsSegmentNode.lendTabs`), in a wrapper the
    /// transition animates.
    private var lentIslandContent: UIView?
    var transitionContentFrameUpdated: ((CGRect) -> Void)?
    private(set) var searchContentNode: NavigationBarSearchContentNode?
    /// The search node's last layout, for re-laying it out as it folds.
    private var searchLayout: (size: CGSize, leftInset: CGFloat, rightInset: CGFloat)?
    /// The search field's frame in its node, measured while the field was whole: what the header's geometry is built
    /// on (`newsHeaderWholeSearchField`).
    private var wholeSearchFieldFrame: CGRect?
    private(set) var geometry: NewsHeaderGeometry?
    /// iPhone Duo: hosts the header component's side column at its region, in a glass container of its own (as
    /// `ChatListNavigationBar`): hidden with search open and while a transition draws the bar's glass.
    private var sideColumnContainer: GlassBackgroundContainerView?
    private var appliedSideColumn: SideColumnRegion?
    private var sideColumnIsVisible = false
    private(set) var blockOffset: CGFloat = 0.0
    private var params: Params?
    private var searchTheme: PresentationTheme?
    private var searchStrings: PresentationStrings?
    /// The posts' mode the switch shows (`NewsDisplayModeButtonComponent`), and whether its latest change plays the
    /// switch's animation.
    private var displayMode: NewsFeedDisplayMode = .compact
    private var displayModeChangeAnimates = false

    var activateSearch: (() -> Void)?
    /// The switch was tapped: the screen switches the feed to the other mode.
    var toggleDisplayMode: (() -> Void)?
    /// The tab bar item's menu (Reload Feed, Mark All as Read), which VoiceOver cannot long-press: the switch offers
    /// both as VoiceOver actions.
    var reloadFeed: (() -> Void)?
    var markAllAsRead: (() -> Void)?
    var selectSegment: ((Int) -> Void)?
    /// The settings key was tapped: the News Settings sheet.
    var openSettings: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.softEdgeView.isUserInteractionEnabled = false
        self.softEdgeView.alpha = 0.0
        self.addSubview(self.softEdgeView)
        self.gradientView.isUserInteractionEnabled = false
        self.addSubview(self.gradientView)
        self.shutterView.isUserInteractionEnabled = false
        self.shutterView.alpha = 0.0
        self.addSubview(self.shutterView)
        self.addSubview(self.rowContentView)
        self.buttonsContainer.layer.anchorPoint = CGPoint()
        self.rowContentView.addSubview(self.buttonsContainer)
        self.rowContentView.addSubview(self.segmentNode.view)
        self.glassHold.changed = { [weak self] in
            self?.applyGlassVisibility()
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    /// Adds a page's content above the edges and under the tab-switch shutter, which whitens it with the lists. The
    /// caller lays it out; it should take no touches of its own.
    func addPageOverlay(_ view: UIView) {
        self.insertSubview(view, belowSubview: self.shutterView)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.glassHold.isHeld, event.flatMap({ $0.type == .touches }) ?? true, let geometry = self.geometry {
            var isOnHeader = newsHeaderTopBandContains(y: point.y, geometry: geometry)
            if !isOnHeader, let sideColumnContainer = self.sideColumnContainer, self.sideColumnIsVisible, let columnView = self.headerComponentView?.sideColumnView {
                isOnHeader = sideColumnContainer.frame.contains(point) && columnView.hitTest(self.convert(point, to: columnView), with: event) != nil
            }
            if isOnHeader {
                // A touch on the top row or the side column while the transition's glass finishes above it: it hands
                // over now, so the touch finds the header's own capsule.
                self.glassHold.interrupt()
            }
        }
        // iPhone Duo: the side column hangs in the strip; only its capsules take touches (`sideColumnView` is sparse).
        if let sideColumnContainer = self.sideColumnContainer, sideColumnContainer.isUserInteractionEnabled, sideColumnContainer.alpha > 0.0, let headerView = self.headerComponentView, let columnView = headerView.sideColumnView {
            if let result = headerView.navigationBarComponentView?.sideColumnHitTest(self.convert(point, to: columnView), with: event) {
                return result
            }
        }
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        if let geometry = self.geometry, let params = self.params, !params.isSearchActive, newsHeaderTopBandContains(y: point.y, geometry: geometry) {
            // The top row's band takes its own touches, as a navigation bar does: its controls get them, and
            // the search scrolled under it or the rows beneath do not.
            if result.isDescendant(of: self.segmentNode.view) || result.isDescendant(of: self.buttonsContainer) {
                return result
            }
            return self
        }
        if result === self || result === self.shutterView || result === self.softEdgeView || result === self.gradientView {
            return nil
        }
        if let sideColumnContainer = self.sideColumnContainer, result === sideColumnContainer || result.isDescendant(of: sideColumnContainer) {
            // The column's capsules were asked above; the rest of the strip lets touches through.
            return nil
        }
        return result
    }

    /// The bar height search results are laid out under while search is active (as `ChatListNavigationBar`).
    var activeSearchNavigationHeight: CGFloat {
        let statusBarHeight = self.params?.layout.navigationBarStatusBarHeight ?? 0.0
        return statusBarHeight + NewsHeaderMetrics.activeSearchBarExtra + navigationBarSearchContentHeight
    }

    /// The header's bottom edge now: the search field's bottom, or the top row's once the field is under it.
    var currentBottom: CGFloat {
        guard let geometry = self.geometry else {
            return 0.0
        }
        return newsHeaderBottom(geometry: geometry, blockOffset: self.blockOffset)
    }

    func update(params: Params, transition: ComponentTransition) -> NewsHeaderGeometry {
        let previousParams = self.params
        self.params = params
        let layout = params.layout
        let theme = params.theme
        let width = layout.size.width
        let statusBarHeight = layout.navigationBarStatusBarHeight ?? 0.0

        // The search block: the chat list's own search node, so it looks and activates as before.
        let searchContentNode: NavigationBarSearchContentNode
        if let current = self.searchContentNode {
            searchContentNode = current
            if self.searchTheme !== theme || self.searchStrings !== params.strings {
                searchContentNode.updateThemeAndPlaceholder(theme: theme, placeholder: params.strings.Common_Search, compactPlaceholder: params.strings.Common_Search)
            }
        } else {
            searchContentNode = NavigationBarSearchContentNode(theme: theme, placeholder: params.strings.Common_Search, compactPlaceholder: params.strings.Common_Search, activate: { [weak self] in
                self?.activateSearch?()
            })
            searchContentNode.view.layer.anchorPoint = CGPoint()
            // Above the edges, as the chat list's search is the bar's own content (under them the static gradient
            // faded the resting field's top), and under the pages' overlays and the shutter, so a tab switch whitens
            // it with the lists.
            self.insertSubview(searchContentNode.view, aboveSubview: self.gradientView)
            self.searchContentNode = searchContentNode
        }
        self.searchTheme = theme
        self.searchStrings = params.strings
        // An active search takes the top row, so it ends left of a status island like the row's buttons (as in
        // ChatListNavigationBar).
        let searchRightInset = layout.safeInsets.right + (params.isSearchActive ? layout.navigationBarTrailingButtonsInset : 0.0)
        self.searchLayout = (CGSize(width: width, height: navigationBarSearchContentHeight), layout.safeInsets.left, searchRightInset)
        let _ = searchContentNode.updateLayout(size: CGSize(width: width, height: navigationBarSearchContentHeight), leftInset: layout.safeInsets.left, rightInset: searchRightInset, transition: transition.containedViewLayoutTransition)
        // A layout pass may come with the search folded (a tab switch away from a scrolled list, a
        // theme change, any container layout): the field's place is taken only from a whole field, as when the node
        // is made (expansion 1).
        let measuredSearchField = searchContentNode.placeholderNode.frame
        if searchContentNode.expansionProgress > 0.9999 {
            self.wholeSearchFieldFrame = measuredSearchField
        }

        let buttonsSize = self.updateButtons(params: params, transition: transition)
        self.updateSideColumn(params: params, transition: transition)
        // What the island keeps clear of at the row's end: the switch, or the band's edge once it is in the column (the
        // switch takes the "…" button's cell, so the geometry kept its terms). Neither button overflows, so a column too
        // short for both leaves both in the row (`navigationBarButtonPlacement`).
        let buttonsInSideColumn = params.sideColumn.flatMap { region in
            sideColumnItemsLayout(regionLength: region.frame.height, hasBack: false, priorities: params.showsSettings ? [nil, nil] : [nil])
        } != nil
        let moreButtonMinX = newsHeaderRowTrailingObstacleX(width: width, safeRightInset: layout.safeInsets.right, trailingButtonsInset: layout.navigationBarTrailingButtonsInset, moreButtonInSideColumn: buttonsInSideColumn)

        let geometry = newsHeaderGeometry(
            width: width,
            statusBarHeight: statusBarHeight,
            leftInset: layout.safeInsets.left,
            rightInset: layout.safeInsets.right,
            islandFittingWidth: self.segmentNode.fittingWidth(context: params.context, theme: theme, strings: params.strings),
            moreButtonMinX: moreButtonMinX,
            searchNodeHeight: navigationBarSearchContentHeight,
            searchFieldFrameInNode: newsHeaderWholeSearchField(measured: measuredSearchField, expansion: searchContentNode.expansionProgress, whole: self.wholeSearchFieldFrame)
        )
        self.geometry = geometry

        self.shutterView.backgroundColor = theme.list.plainBackgroundColor
        transition.setFrame(view: self.shutterView, frame: CGRect(origin: CGPoint(), size: layout.size))

        // With search open the edge ends where the results begin, under the field, so it does not lie over them;
        // the mockup's header gradient belongs to the resting header and fades out with its row.
        // Resting, both edges end at the folded header's bottom, where the stuck floating avatars begin.
        let softEdgeHeight = params.isSearchActive ? self.activeSearchNavigationHeight : geometry.edgeEffectHeight
        let softEdgeFrame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: softEdgeHeight))
        transition.setFrame(view: self.softEdgeView, frame: softEdgeFrame)
        self.softEdgeView.update(content: theme.list.plainBackgroundColor, blur: true, alpha: 1.0, contentGradient: NewsHeaderView.softEdgeGradient, rect: softEdgeFrame, edge: .top, edgeSize: softEdgeFrame.height, transition: transition)
        let gradientFrame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: geometry.edgeEffectHeight))
        transition.setFrame(view: self.gradientView, frame: gradientFrame)
        self.gradientView.update(content: theme.list.plainBackgroundColor, blur: false, alpha: 1.0, contentGradient: NewsHeaderView.staticGradient, rect: gradientFrame, edge: .top, edgeSize: gradientFrame.height, transition: transition)
        transition.setAlpha(view: self.gradientView, alpha: params.isSearchActive ? 0.0 : 1.0)

        // An open search field takes the top row and is drawn above everything, as the bar's own content is; at
        // rest the search block lies above the edges and under the pages' overlays and the tab-switch shutter.
        if params.isSearchActive {
            if searchContentNode.view.superview === self, self.subviews.last !== searchContentNode.view {
                self.bringSubviewToFront(searchContentNode.view)
            }
        } else if let index = self.subviews.firstIndex(of: searchContentNode.view), let gradientIndex = self.subviews.firstIndex(of: self.gradientView), index != gradientIndex + 1 {
            self.insertSubview(searchContentNode.view, aboveSubview: self.gradientView)
        }

        // Search takes the top row, as in the chat list: the row's content leaves upwards.
        let rowY = params.isSearchActive ? -geometry.topRow.height : geometry.topRow.minY
        let buttonsFrame = CGRect(origin: CGPoint(x: 0.0, y: rowY), size: buttonsSize)
        transition.setFrameWithAdditivePosition(view: self.buttonsContainer, frame: buttonsFrame)
        self.buttonsContainer.update(size: buttonsFrame.size, isDark: theme.overallDarkAppearance, transition: transition)
        if let buttonsView = self.buttons.view {
            if buttonsView.superview == nil {
                buttonsView.layer.anchorPoint = CGPoint()
                self.buttonsContainer.contentView.addSubview(buttonsView)
            }
            transition.setFrameWithAdditivePosition(view: buttonsView, frame: CGRect(origin: CGPoint(), size: buttonsFrame.size))
        }

        let islandFrame = geometry.island.offsetBy(dx: 0.0, dy: rowY - geometry.topRow.minY)
        transition.setFrame(view: self.segmentNode.view, frame: islandFrame)
        self.segmentNode.update(context: params.context, size: islandFrame.size, theme: theme, strings: params.strings, selectedIndex: params.selectedSegment, liftWhileSwitching: layout.deviceMetrics.type != .tablet, action: { [weak self] index in
            self?.selectSegment?(index)
        }, transition: transition)

        let rowAlpha: CGFloat = params.isSearchActive ? 0.0 : 1.0
        for view in [self.buttonsContainer, self.segmentNode.view] where view.alpha != rowAlpha {
            view.alpha = rowAlpha
            if previousParams != nil && !transition.animation.isImmediate {
                // ChatListNavigationBar's timing: out in 0.14 s, back in 0.3 s.
                view.layer.animateAlpha(from: 1.0 - rowAlpha, to: rowAlpha, duration: params.isSearchActive ? 0.14 : 0.3)
            }
        }

        // The top row's content spans the view, so its children keep this view's coordinates. While a transition holds
        // it, the transition places it and is told where it now goes.
        let rowContentFrame = CGRect(origin: CGPoint(), size: layout.size)
        if self.isContentLifted {
            self.transitionContentFrameUpdated?(rowContentFrame)
        } else {
            self.rowContentView.frame = rowContentFrame
        }
        self.glassHold.barLaidOut(content: self.transitionContent, rowFrame: self.transitionRowFrame)
        self.applyGlassVisibility()

        return geometry
    }

    /// The top row's buttons, laid out by the chat list's header component (where they sit, their glass, iPhone Duo's
    /// side column), which owns their taps and highlight: the Compact / Expanded switch at the trailing end (in place of
    /// the "…" menu, which the tab bar item's long press keeps), where a tap switches the feed's mode at once, and the
    /// settings key at the leading end, a circle of the switch's size so the centred island keeps clear of both
    /// (`newsHeaderGeometry`). On iPhone Duo both go into the side column, the key first.
    private func updateButtons(params: Params, transition: ComponentTransition) -> CGSize {
        let layout = params.layout
        let displayMode = self.displayMode
        let settingsButton: NavigationBarComponent.Button? = params.showsSettings ? NavigationBarComponent.Button(
            id: "settings",
            content: .icon(imageName: "Camera/Settings"),
            overflow: NavigationBarComponent.OverflowInfo(title: params.strings.News_Settings_Title, iconName: nil, priority: nil),
            action: { [weak self] _ in
                self?.openSettings?()
            },
            accessibilityLabel: params.strings.News_Settings_Title
        ) : nil
        return self.buttons.update(
            transition: transition,
            component: AnyComponent(ChatListHeaderComponent(
                leftInset: layout.safeInsets.left + 16.0,
                rightInset: layout.safeInsets.right + 16.0,
                trailingButtonsInset: layout.navigationBarTrailingButtonsInset,
                primaryContent: ChatListHeaderComponent.Content(
                    title: "",
                    titleComponent: nil,
                    chatListTitle: nil,
                    leftButton: settingsButton,
                    rightButtons: [
                        NavigationBarComponent.Button(
                            id: "displayMode",
                            content: .custom(AnyComponent(NewsDisplayModeButtonComponent(
                                displayMode: displayMode,
                                animatesChange: self.displayModeChangeAnimates
                            ))),
                            action: { [weak self] _ in
                                self?.toggleDisplayMode?()
                            },
                            // VoiceOver names the action: a mode's name would be heard as the mode on screen.
                            accessibilityLabel: displayMode == .compact ? params.strings.VoiceOver_Common_Expand : params.strings.VoiceOver_Common_Collapse,
                            // The tab bar item's long-press menu, which VoiceOver cannot reach there.
                            accessibilityActions: [
                                NavigationBarComponent.Button.AccessibilityAction(name: params.strings.News_ReloadFeed, perform: { [weak self] in
                                    self?.reloadFeed?()
                                }),
                                NavigationBarComponent.Button.AccessibilityAction(name: params.strings.News_MarkAllAsRead, perform: { [weak self] in
                                    self?.markAllAsRead?()
                                })
                            ]
                        )
                    ],
                    backPressed: nil
                ),
                secondaryContent: nil,
                secondaryTransition: 0.0,
                storySubscriptions: nil,
                storiesIncludeHidden: true,
                storiesFraction: 0.0,
                storiesUnlocked: false,
                uploadProgress: [:],
                context: params.context,
                theme: params.theme,
                strings: params.strings,
                openStatusSetup: { _ in
                },
                toggleIsLocked: {
                },
                sideColumnLength: params.sideColumn?.frame.height
            )),
            environment: {},
            containerSize: CGSize(width: layout.size.width, height: NewsHeaderMetrics.topRowHeight)
        )
    }

    /// The switch shows `displayMode`, playing its animation into it when `animated`. Only the top row's button is laid
    /// out again: a layout pass of the whole header would cut what it animates meanwhile (the search's fold, the row's
    /// fade with search).
    func setDisplayMode(_ displayMode: NewsFeedDisplayMode, animated: Bool) {
        guard self.displayMode != displayMode else {
            return
        }
        self.displayMode = displayMode
        self.displayModeChangeAnimates = animated
        if let params = self.params {
            if newsDisplayModeChangeHandsOverGlassFirst(arrowsAnimate: animated, isGlassHeld: self.glassHold.isHeld) {
                // The hold keeps the bar's capsules out of the window, where the arrows' animation would stop on its
                // end frame: they come back (`applyGlassVisibility`, through the hold's `changed`) before the button
                // updates.
                self.glassHold.interrupt()
            }
            let _ = self.updateButtons(params: params, transition: .immediate)
            // A glass hold compares the bar's content: a switch during one hands the glass over at once, as a layout
            // does.
            self.glassHold.barLaidOut(content: self.transitionContent, rowFrame: self.transitionRowFrame)
            self.applyGlassVisibility()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil {
            self.glassHold.barLeftHierarchy()
        } else {
            self.glassHold.barEnteredHierarchy()
        }
    }

    // MARK: Navigation transitions

    private var headerComponentView: ChatListHeaderComponent.View? {
        return self.buttons.view as? ChatListHeaderComponent.View
    }

    private var transitionContent: NavigationBarComponent.Content? {
        return self.headerComponentView?.transitionContent
    }

    /// The button row's frame in the top row's content.
    private var transitionRowFrame: CGRect {
        guard let barView = self.headerComponentView?.navigationBarComponentView else {
            return CGRect()
        }
        return barView.convert(barView.bounds, to: self.rowContentView)
    }

    func takeView() -> NavigationBarTransitionTakeViewInfo? {
        guard !self.isContentLifted, self.params != nil, self.alpha >= 1.0, !self.isHidden, self.rowContentView.superview === self else {
            return nil
        }
        self.isContentLifted = true
        return NavigationBarTransitionTakeViewInfo(containingView: self, contentView: self.rowContentView)
    }

    func putBack() {
        guard self.isContentLifted else {
            return
        }
        self.isContentLifted = false
        self.transitionContentFrameUpdated = nil
        self.updateTransition(role: nil, fraction: 0.0, transition: .immediate)
        self.insertSubview(self.rowContentView, aboveSubview: self.shutterView)
        self.rowContentView.frame = CGRect(origin: CGPoint(), size: self.bounds.size)
        // An open search field stays above the row, as `update` puts it.
        if let params = self.params, params.isSearchActive, let searchContentNode = self.searchContentNode, searchContentNode.view.superview === self {
            self.bringSubviewToFront(searchContentNode.view)
        }
    }

    func updateTransition(role: NavigationBarTransitionRole?, fraction: CGFloat, transition: ContainedViewLayoutTransition) {
        // In a role the transition draws the switch's capsule and the island.
        self.transitionRole = role
        self.applyGlassVisibility()
    }

    func holdGlass(_ held: Bool, interrupted: (() -> Void)?) -> Bool {
        self.glassHold.hold(held, interrupted: interrupted, content: self.transitionContent, rowFrame: self.transitionRowFrame)
        self.applyGlassVisibility()
        return true
    }

    /// iPhone Duo: the header component's side column at the region, in its own glass container (`ChatListNavigationBar`'s
    /// `updateSideColumn`): it fades with search open, and a rotation or the strip switching sides fades it across.
    private func updateSideColumn(params: Params, transition: ComponentTransition) {
        self.sideColumnIsVisible = params.sideColumn != nil && !params.isSearchActive
        let change = sideColumnPlacementChange(from: self.appliedSideColumn, to: params.sideColumn)
        self.appliedSideColumn = params.sideColumn
        guard let sideColumnView = self.headerComponentView?.sideColumnView else {
            return
        }
        if params.sideColumn == nil && self.sideColumnContainer == nil {
            return
        }
        let container: GlassBackgroundContainerView
        if let current = self.sideColumnContainer {
            container = current
        } else {
            container = GlassBackgroundContainerView()
            container.alpha = 0.0
            self.sideColumnContainer = container
            // Above the edges and the shutter, with the top row.
            self.insertSubview(container, aboveSubview: self.rowContentView)
        }
        if sideColumnView.superview !== container.contentView {
            container.contentView.addSubview(sideColumnView)
        }
        if let region = params.sideColumn {
            var frameTransition = transition
            switch change {
            case .appear:
                frameTransition = .immediate
            case .move:
                frameTransition = .immediate
                if case let .curve(duration, _) = transition.animation, container.alpha > 0.0, let snapshotView = container.snapshotView(afterScreenUpdates: false) {
                    snapshotView.isUserInteractionEnabled = false
                    snapshotView.frame = container.frame
                    self.insertSubview(snapshotView, aboveSubview: container)
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration * 0.5, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                    container.layer.animateAlpha(from: 0.0, to: 1.0, duration: duration * 0.5, delay: duration * 0.5)
                }
            case .none, .disappear, .animate:
                break
            }
            frameTransition.setFrame(view: container, frame: region.frame)
            container.update(size: region.frame.size, isDark: params.theme.overallDarkAppearance, transition: frameTransition)
            frameTransition.setFrame(view: sideColumnView, frame: CGRect(origin: CGPoint(), size: region.frame.size))
        }
        self.applyGlassVisibility(transition: transition)
    }

    private func applyGlassVisibility(transition: ComponentTransition = .immediate) {
        let detached = self.transitionRole != nil || self.glassHold.isHeld
        self.headerComponentView?.navigationBarComponentView?.plattersDetached = detached
        if let sideColumnContainer = self.sideColumnContainer {
            let isVisible = self.sideColumnIsVisible && !detached
            transition.setAlpha(view: sideColumnContainer, alpha: isVisible ? 1.0 : 0.0)
            sideColumnContainer.isUserInteractionEnabled = isVisible
        }
        self.segmentNode.isIslandDetached = detached && self.transitionTitlePill != nil
        if !detached {
            self.segmentNode.reclaimTabs()
            self.lentIslandContent = nil
        }
    }

    /// The island as the bar's title pill, in the top row's content; none while an open search hides the row.
    private var transitionTitlePill: NavigationBarTransitionTitlePill? {
        guard self.params != nil, self.buttonsContainer.alpha >= 0.5, self.segmentNode.view.superview === self.rowContentView else {
            return nil
        }
        let frame = self.segmentNode.view.convert(self.segmentNode.islandFrame, to: self.rowContentView)
        guard !frame.isEmpty else {
            return nil
        }
        return NavigationBarTransitionTitlePill(frame: frame, signature: ObjectIdentifier(self.segmentNode), lendContent: { [weak self] in
            // The live tabs, lent for as long as the transition draws the island (one wrapper per transition).
            guard let self, self.transitionRole != nil || self.glassHold.isHeld else {
                return UIView()
            }
            if let current = self.lentIslandContent {
                return current
            }
            let view = UIView(frame: CGRect(origin: CGPoint(), size: frame.size))
            view.isUserInteractionEnabled = false
            self.segmentNode.lendTabs(to: view)
            self.lentIslandContent = view
            return view
        })
    }

    var componentTransitionState: NavigationBarComponentTransitionState? {
        guard let params = self.params, let geometry = self.geometry, let headerView = self.headerComponentView, let content = headerView.transitionContent, let theme = headerView.navigationBarThemeValue, let strings = headerView.navigationBarStringsValue, let barView = headerView.navigationBarComponentView else {
            return nil
        }
        let layout = params.layout
        // The header's edges ride its screen with the search block, so it hands the transition no backdrop; an open
        // search hides the row (no capsules then).
        return NavigationBarComponentTransitionState(
            content: content,
            theme: theme,
            strings: strings,
            rowFrame: self.transitionRowFrame,
            rowAlpha: self.buttonsContainer.alpha,
            leftInset: layout.safeInsets.left + 16.0,
            rightInset: layout.safeInsets.right + 16.0,
            trailingButtonsInset: layout.navigationBarTrailingButtonsInset,
            placesLeadingButtonsOnRight: headerView.placesLeadingButtonsOnRight,
            sideColumnFrame: self.sideColumnIsVisible ? self.appliedSideColumn?.frame : nil,
            hidesSideColumnButtons: false,
            backdropHeight: max(0.0, geometry.edgeEffectHeight - 24.0),
            backdropColor: nil,
            backdropAlpha: 0.0,
            backdropExtension: 0.0,
            leadingPressScale: barView.detachedLeftPressScale,
            leadingPressGlow: barView.detachedLeftPressGlow,
            trailingPressScales: barView.detachedRightPressScales,
            trailingPressGlows: barView.detachedRightPressGlows,
            titlePill: self.transitionTitlePill
        )
    }

    /// Folds the search block for the list's scroll offset (0 at rest, positive scrolled, negative overscrolled), as
    /// the chat list folds its field: the field shrinks and fades while the node lifts a little. `mode` is the recording's
    /// (`MotionBake`): `.record` writes one vertex's pose at once (laid out, so the capture reads it), `.events` updates
    /// the fold's state only, for a tick of a recorded flight.
    func applyScroll(listOffset: CGFloat, transition: ComponentTransition, mode: MotionBake.PassMode = .apply) {
        guard let geometry = self.geometry, let params = self.params, let searchContentNode = self.searchContentNode else {
            return
        }
        if mode == .events {
            self.blockOffset = params.isSearchActive ? 0.0 : newsHeaderBlockOffset(listOffset: listOffset, blockHeight: geometry.blockHeight)
            return
        }
        let transition: ComponentTransition = mode == .record ? .immediate : transition
        transition.setAlpha(view: self.softEdgeView, alpha: newsHeaderSoftEdgeAlpha(listOffset: listOffset, isSearchActive: params.isSearchActive))
        let frame: CGRect
        let expansion: CGFloat
        if params.isSearchActive {
            self.blockOffset = 0.0
            expansion = 1.0
            let statusBarHeight = params.layout.navigationBarStatusBarHeight ?? 0.0
            frame = CGRect(origin: CGPoint(x: 0.0, y: statusBarHeight + NewsHeaderMetrics.activeSearchNodeOffset), size: geometry.searchNodeAtRest.size)
        } else {
            self.blockOffset = newsHeaderBlockOffset(listOffset: listOffset, blockHeight: geometry.blockHeight)
            expansion = newsHeaderSearchExpansion(listOffset: listOffset, blockHeight: geometry.blockHeight)
            frame = geometry.searchNodeAtRest.offsetBy(dx: 0.0, dy: -newsHeaderSearchLift(listOffset: listOffset, blockHeight: geometry.blockHeight))
        }
        if abs(searchContentNode.expansionProgress - expansion) > 0.0001, let searchLayout = self.searchLayout {
            searchContentNode.expansionProgress = expansion
            let _ = searchContentNode.updateLayout(size: searchLayout.size, leftInset: searchLayout.leftInset, rightInset: searchLayout.rightInset, transition: transition.containedViewLayoutTransition)
        }
        transition.setFrameWithAdditivePosition(view: searchContentNode.view, frame: frame)
    }
}

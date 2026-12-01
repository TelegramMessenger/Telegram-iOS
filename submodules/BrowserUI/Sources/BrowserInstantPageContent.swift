import Foundation
import UIKit
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import AppBundle
import InstantPageUI
import UndoUI
import TranslateUI
import TextProcessingScreen
import ContextUI
import Pasteboard
import ChatRichTextEditorComposer
import SaveToCameraRoll
import SafariServices
import LocationUI
import OpenInExternalAppUI
import GalleryUI
import TextFormat
import UrlWhitelist
import TextSelectionNode
import XPostPreview

final class BrowserInstantPageContent: UIView, BrowserContent, UIScrollViewDelegate {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var theme: InstantPageTheme
    private var settings: InstantPagePresentationSettings = .defaultSettings
    private let sourceLocation: InstantPageSourceLocation
    private let preloadedResouces: [Any]?
    private var originalContent: BrowserContent?
    private let url: String
    
    private var webPage: (webPage: TelegramMediaWebpage, instantPage: InstantPage?)?
    
    let uuid: UUID
    
    var currentState: BrowserContentState {
        return self._state
    }
    private var _state: BrowserContentState
    private let statePromise: Promise<BrowserContentState>
    var state: Signal<BrowserContentState, NoError> {
        return self.statePromise.get()
    }
        
    private var initialAnchor: String?
    private var pendingAnchor: String?
    private var initialState: InstantPageStoredState?
    
    private let wrapperNode: ASDisplayNode
    let scrollNode: ASScrollNode
    private let scrollNodeFooter: ASDisplayNode
    private var linkHighlightingNode: LinkHighlightingNode?
    private var textSelectionNode: TextSelectionNode?
    private var textSelectionAdapter: InstantPageMultiTextAdapter?
    private var textSelectionHighlightArea: CGRect?
    private var textSelectionNeedsRelayout = false
    var searchState: BrowserInstantPageSearchState?
    
    var currentLayout: InstantPageLayout?
    var currentLayoutTiles: [InstantPageTile] = []
    var currentLayoutItemsWithNodes: [InstantPageItem] = []
    var distanceThresholdGroupCount: [Int: Int] = [:]
    
    var visibleTiles: [Int: InstantPageTileNode] = [:]
    var visibleItemsWithNodes: [Int: InstantPageNode] = [:]
    
    var currentWebEmbedHeights: [Int : CGFloat] = [:]
    var currentExpandedDetails: [Int : Bool]?
    var currentDetailsItems: [InstantPageDetailsItem] = []
    private var resolvedExternalMediaDimensions: [EngineMedia.Id: PixelDimensions] = [:]
    private var pendingResolvedExternalMediaDimensions = Set<EngineMedia.Id>()
    private var codeHighlight: CachedMessageSyntaxHighlight?
    private var codeHighlightState: (specs: [CachedMessageSyntaxHighlight.Spec], disposable: Disposable)?
    
    var currentAccessibilityAreas: [AccessibilityAreaNode] = []
    
    var pushContent: (BrowserScreen.Subject, BrowserContent?) -> Void = { _, _ in }
    var restoreContent: (BrowserContent) -> Void = { _ in }
    var openAppUrl: (String) -> Void = { _ in }
    var onScrollingUpdate: (ContentScrollingUpdate) -> Void = { _ in }
    var minimize: () -> Void = { }
    var close: () -> Void = { }
    
    var openPeer: (EnginePeer) -> Void = { _ in }
    
    var present: (ViewController, Any?) -> Void = { _, _ in }
    var presentInGlobalOverlay: (ViewController) -> Void = { _ in }
    var push: (ViewController) -> Void = { _ in }
    var getNavigationController: () -> NavigationController? = { return nil }
    
    private var webpageDisposable: Disposable?
    private let hiddenMediaDisposable = MetaDisposable()
    private let loadWebpageDisposable = MetaDisposable()
    private let resolveUrlDisposable = MetaDisposable()
    private let updateLayoutDisposable = MetaDisposable()
    private let updateExternalMediaDimensionsDisposable = MetaDisposable()
    private let updateCodeHighlightDisposable = MetaDisposable()
        
    private let loadProgress = ValuePromise<CGFloat>(1.0, ignoreRepeated: true)
    private let readingProgress = ValuePromise<CGFloat>(0.0, ignoreRepeated: true)

    private var containerLayout: (size: CGSize, insets: UIEdgeInsets, fullInsets: UIEdgeInsets)?
    private var setupScrollOffsetOnLayout = false
    
    init(
        context: AccountContext,
        presentationData: PresentationData,
        webPage: TelegramMediaWebpage,
        anchor: String?,
        url: String,
        sourceLocation: InstantPageSourceLocation,
        preloadedResouces: [Any]?,
        originalContent: BrowserContent? = nil
    ) {
        self.context = context
        var instantPage: InstantPage?
        if case let .Loaded(content) = webPage.content {
            instantPage = content.instantPage?._parse()
        }
        self.webPage = (webPage, instantPage)
        self.presentationData = presentationData
        self.theme = instantPageThemeForType(presentationData.theme.overallDarkAppearance ? .dark : .light, settings: .defaultSettings)
        self.sourceLocation = sourceLocation
        self.preloadedResouces = preloadedResouces
        self.originalContent = originalContent
        self.url = url
        self.initialAnchor = anchor
        
        self.uuid = UUID()
        
        let title: String
        if case let .Loaded(content) = webPage.content {
            title = content.title ?? ""
        } else {
            title = ""
        }
        
        let isInnerInstantViewEnabled = originalContent != nil
        self._state = BrowserContentState(title: title, url: url, estimatedProgress: 0.0, readingProgress: 0.0, contentType: .instantPage, isInnerInstantViewEnabled: isInnerInstantViewEnabled)
        self.statePromise = Promise<BrowserContentState>(self._state)
        
        self.wrapperNode = ASDisplayNode()
        self.scrollNode = ASScrollNode()
        self.scrollNode.backgroundColor = self.theme.pageBackgroundColor
        
        self.scrollNodeFooter = ASDisplayNode()
        self.scrollNodeFooter.backgroundColor = self.theme.panelBackgroundColor
        
        super.init(frame: .zero)
        
        self.backgroundColor = self.theme.pageBackgroundColor
        
        self.statePromise.set(.single(self._state)
        |> then(
            combineLatest(
                self.loadProgress.get(),
                self.readingProgress.get()
            )
            |> map { estimatedProgress, readingProgress in
                return BrowserContentState(title: title, url: url, estimatedProgress: estimatedProgress, readingProgress: readingProgress, contentType: .instantPage, isInnerInstantViewEnabled: isInnerInstantViewEnabled)
            }
        ))
        
        self.addSubnode(self.wrapperNode)
        self.wrapperNode.addSubnode(self.scrollNode)
        self.scrollNode.addSubnode(self.scrollNodeFooter)
        
        self.scrollNode.view.delaysContentTouches = false
        self.scrollNode.view.delegate = self
        self.scrollNode.view.scrollsToTop = false
        
        if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
            self.scrollNode.view.contentInsetAdjustmentBehavior = .never
        }
        
        let recognizer = TapLongTapOrDoubleTapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        recognizer.delaysTouchesBegan = false
        recognizer.tapActionAtPoint = { [weak self] point in
            if let strongSelf = self {
                return strongSelf.tapActionAtPoint(point)
            }
            return .waitForSingleTap
        }
        recognizer.highlight = { [weak self] point in
            if let strongSelf = self {
                strongSelf.updateTouchesAtPoint(point)
            }
        }
        self.scrollNode.view.addGestureRecognizer(recognizer)
        
        var isLocalSyntheticWebpage = false
        if webPage.webpageId.namespace == 0 && webPage.webpageId.id == 0, case let .Loaded(content) = webPage.content {
            isLocalSyntheticWebpage = XPostUrlParser.isXStatusUrl(content.url)
        }
        if !isLocalSyntheticWebpage, case let .Loaded(content) = webPage.content, let scheme = URL(string: content.url)?.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            self.webpageDisposable = (actualizedWebpage(account: context.account, webpage: webPage) |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self else {
                    return
                }
                if case let .Loaded(updatedContent) = result.content, updatedContent.instantPage == nil,
                   let current = self.webPage, current.instantPage != nil {
                    return
                }
                self.updateWebPage(result, anchor: self.initialAnchor)
            })
        }

        self.updateCodeHighlight()
    }
    
    deinit {
        self.webpageDisposable?.dispose()
        self.hiddenMediaDisposable.dispose()
        self.loadWebpageDisposable.dispose()
        self.resolveUrlDisposable.dispose()
        self.updateLayoutDisposable.dispose()
        self.updateExternalMediaDimensionsDisposable.dispose()
        self.updateCodeHighlightDisposable.dispose()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func updatePresentationData(_ presentationData: PresentationData) {
        if presentationData.theme !== self.presentationData.theme {
            // The selection is drawn in the theme's colours.
            self.endTextSelection(animated: false)
        }
        self.presentationData = presentationData
        
        self.theme = instantPageThemeForType(presentationData.theme.overallDarkAppearance ? .dark : .light, settings: self.settings)
        self.backgroundColor = self.theme.pageBackgroundColor
        
        self.updatePageLayout()
        self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
    }
    
    func tapActionAtPoint(_ point: CGPoint) -> TapLongTapOrDoubleTapGestureRecognizerAction {
        if self.textSelectionNode != nil {
            // The selection node takes the touches while a selection is shown.
            return .fail
        }
        if let currentLayout = self.currentLayout {
            for item in currentLayout.items {
                let frame = self.effectiveFrameForItem(item)
                if frame.contains(point) {
                    if item is InstantPagePeerReferenceItem {
                        return .fail
                    } else if item is InstantPageAudioItem {
                        return .fail
                    } else if item is InstantPageArticleItem {
                        return .fail
                    } else if item is InstantPageFeedbackItem {
                        return .fail
                    } else if let item = item as? InstantPageDetailsItem {
                        for (_, itemNode) in self.visibleItemsWithNodes {
                            if let itemNode = itemNode as? InstantPageDetailsNode, itemNode.item === item {
                                return itemNode.tapActionAtPoint(point.offsetBy(dx: -itemNode.frame.minX, dy: -itemNode.frame.minY))
                            }
                        }
                    }
                    if !(item is InstantPageImageItem || item is InstantPagePlayableVideoItem) {
                        break
                    }
                }
            }
        }
        return .waitForSingleTap
    }
    
    private func updateTouchesAtPoint(_ location: CGPoint?) {
        var rects: [CGRect]?
        if let location = location, let currentLayout = self.currentLayout {
            for item in currentLayout.items {
                let itemFrame = self.effectiveFrameForItem(item)
                if itemFrame.contains(location) {
                    var contentOffset = CGPoint()
                    if let item = item as? InstantPageScrollableItem {
                        contentOffset = self.scrollableContentOffset(item: item)
                    }
                    var itemRects = item.linkSelectionRects(at: location.offsetBy(dx: -itemFrame.minX + contentOffset.x, dy: -itemFrame.minY))
                    
                    for i in 0 ..< itemRects.count {
                        itemRects[i] = itemRects[i].offsetBy(dx: itemFrame.minX - contentOffset.x, dy: itemFrame.minY).insetBy(dx: -2.0, dy: -2.0)
                    }
                    if !itemRects.isEmpty {
                        rects = itemRects
                        break
                    }
                }
            }
        }
        
        if let rects = rects {
            let linkHighlightingNode: LinkHighlightingNode
            if let current = self.linkHighlightingNode {
                linkHighlightingNode = current
            } else {
                let highlightColor = self.theme.linkHighlightColor
                linkHighlightingNode = LinkHighlightingNode(color: highlightColor)
                linkHighlightingNode.isUserInteractionEnabled = false
                self.linkHighlightingNode = linkHighlightingNode
                self.scrollNode.addSubnode(linkHighlightingNode)
            }
            linkHighlightingNode.frame = CGRect(origin: CGPoint(), size: self.scrollNode.bounds.size)
            linkHighlightingNode.updateRects(rects)
        } else if let linkHighlightingNode = self.linkHighlightingNode {
            self.linkHighlightingNode = nil
            linkHighlightingNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.18, removeOnCompletion: false, completion: { [weak linkHighlightingNode] _ in
                linkHighlightingNode?.removeFromSupernode()
            })
        }
    }
    
    private func updateWebPage(_ webPage: TelegramMediaWebpage?, anchor: String?, state: InstantPageStoredState? = nil) {
        if self.webPage?.webPage != webPage {
            if self.webPage != nil && self.currentLayout != nil {
                if let snapshotView = self.scrollNode.view.snapshotView(afterScreenUpdates: false) {
                    snapshotView.frame = self.scrollNode.frame
                    self.scrollNode.view.superview?.insertSubview(snapshotView, aboveSubview: self.scrollNode.view)
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                }
            }
            
            self.setupScrollOffsetOnLayout = self.webPage == nil
            if let webPage {
                var instantPage: InstantPage?
                if case let .Loaded(content) = webPage.content {
                    instantPage = content.instantPage?._parse()
                }
                self.webPage = (webPage, instantPage)
            } else {
                self.webPage = nil
            }
            self.resolvedExternalMediaDimensions.removeAll()
            self.pendingResolvedExternalMediaDimensions.removeAll()
            if let anchor = anchor {
                self.initialAnchor = anchor.removingPercentEncoding
            } else if let state = state {
                self.initialState = state
                if !state.details.isEmpty {
                    var storedExpandedDetails: [Int: Bool] = [:]
                    for state in state.details {
                        storedExpandedDetails[Int(clamping: state.index)] = state.expanded
                    }
                    self.currentExpandedDetails = storedExpandedDetails
                }
            }
            self.currentLayout = nil
            self.updateCodeHighlight()
            self.updatePageLayout()
            
            self.scrollNode.frame = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
            self.requestLayout(transition: .immediate)
            
            if let webPage = webPage, case let .Loaded(content) = webPage.content, let instantPage = content.instantPage, instantPage.isComplete {
                self.loadProgress.set(1.0)
                
                if let anchor = self.pendingAnchor {
                    self.pendingAnchor = nil
                    self.scrollToAnchor(anchor)
                }
            }
        }
    }
    
    private func requestLayout(transition: ContainedViewLayoutTransition) {
        guard let (size, insets, fullInsets) = self.containerLayout else {
            return
        }
        self.updateLayout(size: size, insets: insets, fullInsets: fullInsets, safeInsets: .zero, transition: transition)
    }
    
    func reload() {
    }
    
    func stop() {
    }
    
    func navigateBack() {
        
    }
    
    func navigateForward() {
        
    }
    
    func navigateTo(historyItem: BrowserContentState.HistoryItem) {
        
    }
    
    var currentFontState = BrowserPresentationState.FontState(size: 100, isSerif: false)
    func updateFontState(_ state: BrowserPresentationState.FontState) {
        self.currentFontState = state
        
        let fontSize: InstantPagePresentationFontSize
        switch state.size {
        case 50:
            fontSize = .xxsmall
        case 75:
            fontSize = .xsmall
        case 85:
            fontSize = .small
        case 100:
            fontSize = .standard
        case 115:
            fontSize = .large
        case 125:
            fontSize = .xlarge
        case 150:
            fontSize = .xxlarge
        default:
            fontSize = .standard
        }
        
        self.settings = InstantPagePresentationSettings(
            themeType: self.presentationData.theme.overallDarkAppearance ? .dark : .light,
            fontSize: fontSize,
            lineSpacingFactor: 1.0,
            forceSerif: state.isSerif,
            autoNightMode: false,
            ignoreAutoNightModeUntil: 0
        )
        self.theme = instantPageThemeForType(self.presentationData.theme.overallDarkAppearance ? .dark : .light, settings: self.settings)
        self.updatePageLayout()
        self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
    }
    
    func toggleInstantView(_ enabled: Bool) {
        if !enabled, let originalContent = self.originalContent {
            self.restoreContent(originalContent)
        }
    }
        
    func setSearch(_ query: String?, completion: ((Int) -> Void)?) {
        // Closing search passes no completion, and `completion?(self.updateSearch(…))` would then not search at all.
        let count = self.updateSearch(query: query)
        completion?(count)
    }
    
    func scrollToPreviousSearchResult(completion: ((Int, Int) -> Void)?) {
        let (index, count) = self.moveToSearchResult(offset: -1)
        completion?(index, count)
    }
    
    func scrollToNextSearchResult(completion: ((Int, Int) -> Void)?) {
        let (index, count) = self.moveToSearchResult(offset: 1)
        completion?(index, count)
    }
    
    func scrollToTop() {
        let scrollView = self.scrollNode.view
        scrollView.setContentOffset(CGPoint(x: 0.0, y: -scrollView.contentInset.top), animated: true)
    }
    
    func updateLayout(size: CGSize, insets: UIEdgeInsets, fullInsets: UIEdgeInsets, safeInsets: UIEdgeInsets, transition: ComponentTransition) {
        self.updateLayout(size: size, insets: insets, fullInsets: fullInsets, safeInsets: safeInsets, transition: transition.containedViewLayoutTransition)
    }
    
    func updateLayout(size: CGSize, insets: UIEdgeInsets, fullInsets: UIEdgeInsets, safeInsets: UIEdgeInsets, transition: ContainedViewLayoutTransition) {
        self.containerLayout = (size, insets, fullInsets)
        
        var updateVisibleItems = false
        let resetContentOffset = self.scrollNode.bounds.size.width.isZero || self.setupScrollOffsetOnLayout || !(self.initialAnchor ?? "").isEmpty
        
        let band = self.pageBand(size: size, insets: insets)
        var scrollInsets = fullInsets
        if band.width != size.width {
            // The scroll view is framed in the band already; side content insets would let it scroll sideways.
            scrollInsets.left = 0.0
            scrollInsets.right = 0.0
        }
        if self.scrollNode.view.contentInset != scrollInsets {
            self.scrollNode.view.contentInset = scrollInsets
            self.scrollNode.view.scrollIndicatorInsets = scrollInsets
        }

        self.wrapperNode.frame = CGRect(origin: .zero, size: size)

        let scrollFrame = CGRect(origin: CGPoint(x: band.minX, y: 0.0), size: CGSize(width: band.width, height: size.height))
        let scrollFrameUpdated = self.scrollNode.bounds.size != scrollFrame.size || self.scrollNode.frame.minX != scrollFrame.minX
        if scrollFrameUpdated {
            let widthUpdated = self.scrollNode.bounds.size.width != scrollFrame.width
            self.scrollNode.frame = scrollFrame
            if widthUpdated {
                self.updatePageLayout()
            }
            updateVisibleItems = true
            self.updateTextSelectionFrames()
            self.updateTextSelectionHighlightArea()
        }
        
        if resetContentOffset {
            var didSetScrollOffset = false
            var contentOffset = CGPoint(x: 0.0, y: -self.scrollNode.view.contentInset.top)
            if let state = self.initialState {
                didSetScrollOffset = true
                contentOffset = CGPoint(x: 0.0, y: CGFloat(state.contentOffset))
            } else if let anchor = self.initialAnchor, !anchor.isEmpty {
                self.initialAnchor = nil
                if let items = self.currentLayout?.items {
                    didSetScrollOffset = true
                    if let (item, lineOffset, _, _) = self.findAnchorItem(anchor, items: items) {
                        contentOffset = CGPoint(x: 0.0, y: item.frame.minY + lineOffset - self.scrollNode.view.contentInset.top)
                    }
                }
            } else {
                didSetScrollOffset = true
            }
            self.scrollNode.view.contentOffset = contentOffset
            if didSetScrollOffset {
                //update scroll event
                if self.currentLayout != nil {
                    self.setupScrollOffsetOnLayout = false
                }
            }
        }
        
        if updateVisibleItems {
            self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
        }
    }
    
    /// The horizontal band the page is laid out in, in this view's coordinates, and the safe inset the layout keeps
    /// on both sides of it. Beside iPhone Duo's side strip (the side insets differ) the page keeps to the band
    /// between the insets, where the symmetric layout inset would leave text under the strip on one side and a gap
    /// on the other; equal insets keep the full-width page with its symmetric safe inset.
    private func pageBand(size: CGSize, insets: UIEdgeInsets) -> (minX: CGFloat, width: CGFloat, safeInset: CGFloat) {
        if insets.left != insets.right {
            return (insets.left, size.width - insets.left - insets.right, 0.0)
        }
        return (0.0, size.width, insets.left)
    }

    private func updatePageLayout() {
        guard let (size, insets, _) = self.containerLayout, let (webPage, instantPage) = self.resolvedWebPage() else {
            self.endTextSelection(animated: false)
            return
        }
        // A selection holds the previous layout's text items and frames. It is moved onto the new ones once their item
        // nodes are in place (`updateVisibleItems`), in place and with its range: a relayout for an embed's height or a
        // media's size only moves the text, and comes while the reader scrolls or drags a handle to extend it.
        if self.textSelectionNode != nil {
            self.textSelectionNeedsRelayout = true
        }

        let band = self.pageBand(size: size, insets: insets)
        let currentLayout = instantPageLayoutForWebPage(webPage, instantPage: instantPage, userLocation: self.sourceLocation.userLocation, boundingWidth: band.width, sideInset: 17.0, safeInset: band.safeInset, strings: self.presentationData.strings, theme: self.theme, dateTimeFormat: self.presentationData.dateTimeFormat, webEmbedHeights: self.currentWebEmbedHeights, cachedMessageSyntaxHighlight: self.codeHighlight)

        let currentLayoutTiles = instantPageTilesFromLayout(currentLayout, boundingWidth: band.width)
        
        var currentDetailsItems: [InstantPageDetailsItem] = []
        var currentLayoutItemsWithNodes: [InstantPageItem] = []
        var distanceThresholdGroupCount: [Int : Int] = [:]
        
        var expandedDetails: [Int : Bool] = [:]
        
        var detailsIndex = -1
        for item in currentLayout.items {
            if item.wantsNode {
                currentLayoutItemsWithNodes.append(item)
                if let group = item.distanceThresholdGroup() {
                    let count: Int
                    if let currentCount = distanceThresholdGroupCount[Int(group)] {
                        count = currentCount
                    } else {
                        count = 0
                    }
                    distanceThresholdGroupCount[Int(group)] = count + 1
                }
                if let detailsItem = item as? InstantPageDetailsItem {
                    detailsIndex += 1
                    expandedDetails[detailsIndex] = detailsItem.initiallyExpanded
                    currentDetailsItems.append(detailsItem)
                }
            }
        }
        
        if var currentExpandedDetails = self.currentExpandedDetails {
            for (index, expanded) in expandedDetails {
                if currentExpandedDetails[index] == nil {
                    currentExpandedDetails[index] = expanded
                }
            }
            self.currentExpandedDetails = currentExpandedDetails
        } else {
            self.currentExpandedDetails = expandedDetails
        }
        
        let accessibilityAreas = instantPageAccessibilityAreasFromLayout(currentLayout, boundingWidth: band.width)
        
        self.currentLayout = currentLayout
        self.currentLayoutTiles = currentLayoutTiles
        self.currentLayoutItemsWithNodes = currentLayoutItemsWithNodes
        self.currentDetailsItems = currentDetailsItems
        self.distanceThresholdGroupCount = distanceThresholdGroupCount
        
        for areaNode in self.currentAccessibilityAreas {
            areaNode.removeFromSupernode()
        }
        for areaNode in accessibilityAreas {
            self.scrollNode.addSubnode(areaNode)
        }
        self.currentAccessibilityAreas = accessibilityAreas
        
        self.scrollNode.view.contentSize = currentLayout.contentSize
        self.scrollNodeFooter.frame = CGRect(origin: CGPoint(x: 0.0, y: currentLayout.contentSize.height), size: CGSize(width: band.width, height: 2000.0))
        
        self.updateSearchAfterPageLayout()
    }

    private func updateCodeHighlight() {
        guard let instantPage = self.webPage?.instantPage else {
            self.codeHighlight = nil
            self.codeHighlightState = nil
            self.updateCodeHighlightDisposable.set(nil)
            return
        }

        let specs = instantPageSyntaxHighlightSpecs(for: instantPage.blocks)
        if let currentState = self.codeHighlightState, currentState.specs == specs {
            return
        }

        if specs.isEmpty {
            let hadHighlight = self.codeHighlight != nil
            self.codeHighlight = nil
            self.codeHighlightState = nil
            self.updateCodeHighlightDisposable.set(nil)
            if hadHighlight {
                self.updatePageLayout()
                self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
            }
            return
        }

        let disposable = MetaDisposable()
        self.codeHighlightState = (specs, disposable)
        self.updateCodeHighlightDisposable.set(disposable)
        disposable.set((asyncStanaloneSyntaxHighlight(current: self.codeHighlight, specs: specs)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else {
                return
            }
            if self.codeHighlight != result {
                self.codeHighlight = result
                self.updatePageLayout()
                self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
            }
        }))
    }

    
    func updateVisibleItems(visibleBounds: CGRect, animated: Bool = false) {
        var visibleTileIndices = Set<Int>()
        var visibleItemIndices = Set<Int>()
        
        var topNode: ASDisplayNode?
        let topTileNode = topNode
        if let scrollSubnodes = self.scrollNode.subnodes {
            for node in scrollSubnodes.reversed() {
                if let node = node as? InstantPageTileNode {
                    topNode = node
                    break
                }
            }
        }
        
        var collapseOffset: CGFloat = 0.0
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: 0.3, curve: .spring)
        } else {
            transition = .immediate
        }
        
        var itemIndex = -1
        var embedIndex = -1
        var detailsIndex = -1
        
        var previousDetailsNode: InstantPageDetailsNode?
        
        for item in self.currentLayoutItemsWithNodes {
            itemIndex += 1
            if item is InstantPageWebEmbedItem {
                embedIndex += 1
            }
            if let imageItem = item as? InstantPageImageItem, imageItem.media.media._asMedia() is TelegramMediaWebpage {
                embedIndex += 1
            }
            if item is InstantPageDetailsItem {
                detailsIndex += 1
            }
    
            var itemThreshold: CGFloat = 0.0
            if let group = item.distanceThresholdGroup() {
                var count: Int = 0
                if let currentCount = self.distanceThresholdGroupCount[group] {
                    count = currentCount
                }
                itemThreshold = item.distanceThresholdWithGroupCount(count)
            }
            
            var itemFrame = item.frame.offsetBy(dx: 0.0, dy: -collapseOffset)
            var thresholdedItemFrame = itemFrame
            thresholdedItemFrame.origin.y -= itemThreshold
            thresholdedItemFrame.size.height += itemThreshold * 2.0
            
            if let detailsItem = item as? InstantPageDetailsItem, let expanded = self.currentExpandedDetails?[detailsIndex] {
                let height = expanded ? self.effectiveSizeForDetails(detailsItem).height : detailsItem.titleHeight
                collapseOffset += itemFrame.height - height
                itemFrame = CGRect(origin: itemFrame.origin, size: CGSize(width: itemFrame.width, height: height))
            }
            
            if visibleBounds.intersects(thresholdedItemFrame) {
                visibleItemIndices.insert(itemIndex)
                
                var itemNode = self.visibleItemsWithNodes[itemIndex]
                if let currentItemNode = itemNode {
                    if !item.matchesNode(currentItemNode) {
                        currentItemNode.removeFromSupernode()
                        self.visibleItemsWithNodes.removeValue(forKey: itemIndex)
                        itemNode = nil
                    }
                }
                
                if itemNode == nil {
                    let itemIndex = itemIndex
                    let embedIndex = embedIndex
                    let detailsIndex = detailsIndex
                    if let newNode = item.node(context: self.context, strings: self.presentationData.strings, nameDisplayOrder: self.presentationData.nameDisplayOrder, theme: self.theme, sourceLocation: self.sourceLocation, openMedia: { [weak self] media in
                        self?.openMedia(media)
                    }, longPressMedia: { [weak self] media in
                        self?.longPressMedia(media)
                    }, activatePinchPreview: { [weak self] sourceNode in
                        self?.activatePinchPreview(sourceNode: sourceNode)
                    }, pinchPreviewFinished: { [weak self] itemNode in
                        self?.pinchPreviewFinished(itemNode: itemNode)
                    }, openPeer: { [weak self] peerId in
                        self?.openPeer(peerId)
                    }, openUrl: { [weak self] url in
                        self?.openUrl(url)
                    }, updateWebEmbedHeight: { [weak self] height in
                        self?.updateWebEmbedHeight(embedIndex, height)
                    }, updateDetailsExpanded: { [weak self] expanded in
                        self?.updateDetailsExpanded(detailsIndex, expanded)
                    }, currentExpandedDetails: self.currentExpandedDetails, getPreloadedResource: { [weak self] url in
                        return self?.getPreloadedResource(url)
                    }) {
                        newNode.frame = itemFrame
                        newNode.updateLayout(size: itemFrame.size, transition: transition)
                        if let topNode = topNode {
                            self.scrollNode.insertSubnode(newNode, aboveSubnode: topNode)
                        } else {
                            self.scrollNode.insertSubnode(newNode, at: 0)
                        }
                        topNode = newNode
                        self.visibleItemsWithNodes[itemIndex] = newNode
                        itemNode = newNode
                        self.configureExternalMediaDimensionsUpdates(for: newNode)
                        if newNode is InstantPageDetailsNode {
                            self.textSelectionItemNodeUpdated()
                        }
                        
                        if let itemNode = itemNode as? InstantPageDetailsNode {
                            itemNode.requestLayoutUpdate = { [weak self] animated in
                                if let strongSelf = self {
                                    strongSelf.updateVisibleItems(visibleBounds: strongSelf.scrollNode.view.bounds, animated: animated)
                                }
                            }
                            
                            if let previousDetailsNode = previousDetailsNode {
                                if itemNode.frame.minY - previousDetailsNode.frame.maxY < 1.0 {
                                    itemNode.previousNode = previousDetailsNode
                                }
                            }
                            previousDetailsNode = itemNode
                        }
                    }
                } else {
                    if let itemNode = itemNode, itemNode.frame != itemFrame {
                        transition.updateFrame(node: itemNode, frame: itemFrame)
                        itemNode.updateLayout(size: itemFrame.size, transition: transition)
                    }
                }
                
                if let itemNode = itemNode {
                    self.configureExternalMediaDimensionsUpdates(for: itemNode)
                }
                
                if let itemNode = itemNode as? InstantPageDetailsNode {
                    itemNode.updateVisibleItems(visibleBounds: visibleBounds.offsetBy(dx: -itemNode.frame.minX, dy: -itemNode.frame.minY), animated: animated)
                }
            }
        }
        
        topNode = topTileNode
        
        var tileIndex = -1
        for tile in self.currentLayoutTiles {
            tileIndex += 1
            
            let tileFrame = effectiveFrameForTile(tile)
            var tileVisibleFrame = tileFrame
            tileVisibleFrame.origin.y -= 400.0
            tileVisibleFrame.size.height += 400.0 * 2.0
            if tileVisibleFrame.intersects(visibleBounds) {
                visibleTileIndices.insert(tileIndex)
                
                if self.visibleTiles[tileIndex] == nil {
                    let tileNode = InstantPageTileNode(tile: tile, backgroundColor: theme.pageBackgroundColor)
                    tileNode.frame = tileFrame
                    if let topNode = topNode {
                        self.scrollNode.insertSubnode(tileNode, aboveSubnode: topNode)
                    } else {
                        self.scrollNode.insertSubnode(tileNode, at: 0)
                    }
                    topNode = tileNode
                    self.visibleTiles[tileIndex] = tileNode
                } else {
                    if let tileNode = self.visibleTiles[tileIndex] {
                        tileNode.update(tile: tile, backgroundColor: theme.pageBackgroundColor)
                        if tileNode.frame != tileFrame {
                            transition.updateFrame(node: tileNode, frame: tileFrame)
                        }
                    }
                }
            }
        }
    
        if let currentLayout = self.currentLayout {
            let effectiveContentHeight = currentLayout.contentSize.height - collapseOffset
            if effectiveContentHeight != self.scrollNode.view.contentSize.height {
                if self.textSelectionNode != nil {
                    self.textSelectionNeedsRelayout = true
                }
                transition.animateView {
                    self.scrollNode.view.contentSize = CGSize(width: currentLayout.contentSize.width, height: effectiveContentHeight)
                }
                let previousFrame = self.scrollNodeFooter.frame
                self.scrollNodeFooter.frame = CGRect(origin: CGPoint(x: 0.0, y: effectiveContentHeight), size: CGSize(width: previousFrame.width, height: 2000.0))
                transition.animateFrame(node: self.scrollNodeFooter, from: previousFrame)
            }
        }
        
        var removeTileIndices: [Int] = []
        for (index, tileNode) in self.visibleTiles {
            if !visibleTileIndices.contains(index) {
                removeTileIndices.append(index)
                tileNode.removeFromSupernode()
            }
        }
        for index in removeTileIndices {
            self.visibleTiles.removeValue(forKey: index)
        }
        
        var removeItemIndices: [Int] = []
        for (index, itemNode) in self.visibleItemsWithNodes {
            if !visibleItemIndices.contains(index) {
                removeItemIndices.append(index)
                itemNode.removeFromSupernode()
                if let scrollableNode = itemNode as? InstantPageScrollableNode {
                    // It comes back at its initial scroll, where an unloaded block is measured.
                    if scrollableNode.contentOffset != instantPageScrollableInitialContentOffset(scrollableNode.item) {
                        self.textSelectionItemNodeUpdated()
                    }
                } else if itemNode is InstantPageDetailsNode {
                    self.textSelectionItemNodeUpdated()
                }
            } else {
                var itemFrame = itemNode.frame
                let itemThreshold: CGFloat = 200.0
                itemFrame.origin.y -= itemThreshold
                itemFrame.size.height += itemThreshold * 2.0
                itemNode.updateIsVisible(visibleBounds.intersects(itemFrame))
            }
        }
        for index in removeItemIndices {
            self.visibleItemsWithNodes.removeValue(forKey: index)
        }
        
        if self.textSelectionNeedsRelayout {
            self.textSelectionNeedsRelayout = false
            self.relayoutTextSelection()
        }
        self.updateSearchHighlights()
    }
    
    private func getPreloadedResource(_ url: String) -> Data? {
        guard let preloadedResouces = self.preloadedResouces else {
            return nil
        }
        var cleanUrl = url
        var components = URLComponents(string: url)
        components?.queryItems = nil
        cleanUrl = components?.url?.absoluteString ?? cleanUrl
        for resource in preloadedResouces {
            if let resource = resource as? [String: Any], let resourceUrl = resource["WebResourceURL"] as? String {
                if resourceUrl == url || resourceUrl.hasPrefix(cleanUrl) {
                    return resource["WebResourceData"] as? Data
                }
            }
        }
        return nil
    }
    
    private struct ScrollingOffsetState: Equatable {
        var value: CGFloat
        var isDraggingOrDecelerating: Bool
    }
    
    private var previousScrollingOffset: ScrollingOffsetState?
    
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
        self.updateTextSelectionHighlightArea()
        self.updateScrollingOffset(isReset: false, transition: .immediate)
    }
    
    private func snapScrollingOffsetToInsets() {
        let transition = ComponentTransition(animation: .curve(duration: 0.4, curve: .spring))
        self.updateScrollingOffset(isReset: false, transition: transition)
    }
    
    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            self.snapScrollingOffsetToInsets()
        }
    }
    
    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        self.snapScrollingOffsetToInsets()
    }
    
    private func updateScrollingOffset(isReset: Bool, transition: ComponentTransition) {
        let scrollView = self.scrollNode.view
        let isInteracting = scrollView.isDragging || scrollView.isDecelerating
        if let previousScrollingOffsetValue = self.previousScrollingOffset {
            let currentBounds = scrollView.bounds
            let offsetToTopEdge = max(0.0, currentBounds.minY - 0.0)
            let offsetToBottomEdge = max(0.0, scrollView.contentSize.height - currentBounds.maxY)
            
            let relativeOffset = scrollView.contentOffset.y - previousScrollingOffsetValue.value
            self.onScrollingUpdate(ContentScrollingUpdate(
                relativeOffset: relativeOffset,
                absoluteOffsetToTopEdge: offsetToTopEdge,
                absoluteOffsetToBottomEdge: offsetToBottomEdge,
                isReset: isReset,
                isInteracting: isInteracting,
                transition: transition
            ))
        }
        self.previousScrollingOffset = ScrollingOffsetState(value: scrollView.contentOffset.y, isDraggingOrDecelerating: isInteracting)
        
        var readingProgress: CGFloat = 0.0
        if !scrollView.contentSize.height.isZero {
            let value = (scrollView.contentOffset.y + scrollView.contentInset.top) / (scrollView.contentSize.height - scrollView.bounds.size.height + scrollView.contentInset.top)
            readingProgress = max(0.0, min(1.0, value))
        }
        self.readingProgress.set(readingProgress)
    }
    
    func resetScrolling() {
        self.updateScrollingOffset(isReset: true, transition: .spring(duration: 0.4))
    }
    
    func scrollableContentOffset(item: InstantPageScrollableItem) -> CGPoint {
        var contentOffset = instantPageScrollableInitialContentOffset(item)
        for (_, itemNode) in self.visibleItemsWithNodes {
            if let itemNode = itemNode as? InstantPageScrollableNode, itemNode.item === item {
                contentOffset = itemNode.contentOffset
                break
            }
        }
        return contentOffset
    }
    
    func nodeForDetailsItem(_ item: InstantPageDetailsItem) -> InstantPageDetailsNode? {
        for (_, itemNode) in self.visibleItemsWithNodes {
            if let detailsNode = itemNode as? InstantPageDetailsNode, detailsNode.item === item {
                return detailsNode
            }
        }
        return nil
    }
    
    private func effectiveSizeForDetails(_ item: InstantPageDetailsItem) -> CGSize {
        if let node = nodeForDetailsItem(item) {
            return CGSize(width: item.frame.width, height: node.effectiveContentSize.height + item.titleHeight)
        } else {
            return item.frame.size
        }
    }
    
    private func effectiveFrameForTile(_ tile: InstantPageTile) -> CGRect {
        let layoutOrigin = tile.frame.origin
        var origin = layoutOrigin
        for item in self.currentDetailsItems {
            let expanded = self.currentExpandedDetails?[item.index] ?? item.initiallyExpanded
            if layoutOrigin.y >= item.frame.maxY {
                let height = expanded ? self.effectiveSizeForDetails(item).height : item.titleHeight
                origin.y += height - item.frame.height
            }
        }
        return CGRect(origin: origin, size: tile.frame.size)
    }
    
    func effectiveFrameForItem(_ item: InstantPageItem) -> CGRect {
        let layoutOrigin = item.frame.origin
        var origin = layoutOrigin
        
        for item in self.currentDetailsItems {
            let expanded = self.currentExpandedDetails?[item.index] ?? item.initiallyExpanded
            if layoutOrigin.y >= item.frame.maxY {
                let height = expanded ? self.effectiveSizeForDetails(item).height : item.titleHeight
                origin.y += height - item.frame.height
            }
        }
        
        if let item = item as? InstantPageDetailsItem {
            let expanded = self.currentExpandedDetails?[item.index] ?? item.initiallyExpanded
            let height = expanded ? self.effectiveSizeForDetails(item).height : item.titleHeight
            return CGRect(origin: origin, size: CGSize(width: item.frame.width, height: height))
        } else {
            return CGRect(origin: origin, size: item.frame.size)
        }
    }
    
    private func textItemAtLocation(_ location: CGPoint) -> (InstantPageTextItem, CGPoint)? {
        if let currentLayout = self.currentLayout {
            for item in currentLayout.items {
                let itemFrame = self.effectiveFrameForItem(item)
                if itemFrame.contains(location) {
                    if let item = item as? InstantPageTextItem, item.selectable {
                        return (item, CGPoint(x: itemFrame.minX - item.frame.minX, y: itemFrame.minY - item.frame.minY))
                    } else if let item = item as? InstantPageScrollableItem {
                        let contentOffset = scrollableContentOffset(item: item)
                        if let (textItem, parentOffset) = item.textItemAtLocation(location.offsetBy(dx: -itemFrame.minX + contentOffset.x, dy: -itemFrame.minY)) {
                            return (textItem, itemFrame.origin.offsetBy(dx: parentOffset.x - contentOffset.x, dy: parentOffset.y))
                        }
                    } else if let item = item as? InstantPageDetailsItem {
                        for (_, itemNode) in self.visibleItemsWithNodes {
                            if let itemNode = itemNode as? InstantPageDetailsNode, itemNode.item === item {
                                if let (textItem, parentOffset) = itemNode.textItemAtLocation(location.offsetBy(dx: -itemFrame.minX, dy: -itemFrame.minY)) {
                                    return (textItem, itemFrame.origin.offsetBy(dx: parentOffset.x, dy: parentOffset.y))
                                }
                            }
                        }
                    }
                }
            }
        }
        return nil
    }
    
    private func urlForTapLocation(_ location: CGPoint) -> InstantPageUrlItem? {
        if let (item, parentOffset) = self.textItemAtLocation(location) {
            return item.urlAttribute(at: location.offsetBy(dx: -item.frame.minX - parentOffset.x, dy: -item.frame.minY - parentOffset.y))
        }
        return nil
    }
    
    private func configureExternalMediaDimensionsUpdates(for itemNode: InstantPageNode) {
        let update: (EngineMedia.Id, PixelDimensions) -> Void = { [weak self] mediaId, dimensions in
            self?.updateExternalMediaDimensions(mediaId, dimensions)
        }
        if let itemNode = itemNode as? InstantPageExternalMediaDimensionsNode {
            itemNode.updateExternalMediaDimensions = update
        }
        if let itemNode = itemNode as? InstantPageDetailsNode {
            itemNode.contentNode.updateExternalMediaDimensions = update
        }
    }
    
    private func updateExternalMediaDimensions(_ mediaId: EngineMedia.Id, _ dimensions: PixelDimensions) {
        if self.resolvedExternalMediaDimensions[mediaId] == dimensions {
            return
        }
        self.resolvedExternalMediaDimensions[mediaId] = dimensions
        self.pendingResolvedExternalMediaDimensions.insert(mediaId)
        
        let signal: Signal<Void, NoError> = (.complete() |> delay(0.08, queue: Queue.mainQueue()))
        self.updateExternalMediaDimensionsDisposable.set(signal.start(completed: { [weak self] in
            self?.relayoutForResolvedExternalMediaDimensions()
        }))
    }
    
    private func relayoutForResolvedExternalMediaDimensions() {
        guard !self.pendingResolvedExternalMediaDimensions.isEmpty else {
            return
        }
        
        let mediaIds = Array(self.pendingResolvedExternalMediaDimensions)
        self.pendingResolvedExternalMediaDimensions.removeAll()
        
        let detailsStateMaps = self.captureExpandedDetailsStateMaps()
        let viewportTop = self.scrollNode.view.contentOffset.y + self.scrollNode.view.contentInset.top
        var oldFrames: [EngineMedia.Id: CGRect] = [:]
        for mediaId in mediaIds {
            if let frame = self.effectiveFrameForMedia(mediaId, detailsStateMaps: detailsStateMaps) {
                oldFrames[mediaId] = frame
            }
        }
        
        self.updatePageLayout()
        
        var newFrames: [EngineMedia.Id: CGRect] = [:]
        for mediaId in mediaIds {
            if let frame = self.effectiveFrameForMedia(mediaId, detailsStateMaps: detailsStateMaps) {
                newFrames[mediaId] = frame
            }
        }
        
        if let compensatedViewportTop = self.compensatedViewportTop(oldFrames: oldFrames, newFrames: newFrames, viewportTop: viewportTop) {
            self.setViewportTop(compensatedViewportTop)
        }
        self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
    }
    
    private func setViewportTop(_ viewportTop: CGFloat) {
        let scrollView = self.scrollNode.view
        let minOffsetY = -scrollView.contentInset.top
        let maxOffsetY = max(minOffsetY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        let contentOffsetY = min(max(viewportTop - scrollView.contentInset.top, minOffsetY), maxOffsetY)
        if contentOffsetY.isFinite {
            scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: contentOffsetY)
        }
    }
    
    private func compensatedViewportTop(oldFrames: [EngineMedia.Id: CGRect], newFrames: [EngineMedia.Id: CGRect], viewportTop: CGFloat) -> CGFloat? {
        var pairedFrames: [(old: CGRect, new: CGRect)] = []
        for (mediaId, oldFrame) in oldFrames {
            if let newFrame = newFrames[mediaId] {
                pairedFrames.append((oldFrame, newFrame))
            }
        }
        if pairedFrames.isEmpty {
            return nil
        }
        
        if let intersecting = pairedFrames
            .filter({ $0.old.height > 0.0 && $0.new.height > 0.0 && viewportTop > $0.old.minY && viewportTop < $0.old.maxY })
            .max(by: { $0.old.minY < $1.old.minY }) {
            let ratio = min(max((viewportTop - intersecting.old.minY) / intersecting.old.height, 0.0), 1.0)
            return intersecting.new.minY + ratio * intersecting.new.height
        }
        
        if let above = pairedFrames
            .filter({ viewportTop >= $0.old.maxY })
            .max(by: { $0.old.maxY < $1.old.maxY }) {
            return viewportTop + (above.new.maxY - above.old.maxY)
        }
        
        return nil
    }
    
    private func captureExpandedDetailsStateMaps() -> [String: [Int: Bool]] {
        guard let currentLayout = self.currentLayout else {
            return [:]
        }
        var result: [String: [Int: Bool]] = [:]
        self.captureExpandedDetailsStateMaps(items: currentLayout.items, visibleItemsWithNodes: self.visibleItemsWithNodes, path: [], result: &result)
        return result
    }
    
    private func captureExpandedDetailsStateMaps(items: [InstantPageItem], visibleItemsWithNodes: [Int: InstantPageNode], path: [Int], result: inout [String: [Int: Bool]]) {
        let detailsNodes = visibleItemsWithNodes.compactMap { $0.value as? InstantPageDetailsNode }
        
        var detailsIndex = -1
        for item in items {
            guard let detailsItem = item as? InstantPageDetailsItem else {
                continue
            }
            detailsIndex += 1
            
            guard let detailsNode = detailsNodes.first(where: { $0.item === detailsItem }) else {
                continue
            }
            let nextPath = path + [detailsIndex]
            result[self.detailsStateKey(nextPath)] = detailsNode.contentNode.currentExpandedDetails ?? [:]
            self.captureExpandedDetailsStateMaps(items: detailsItem.items, visibleItemsWithNodes: detailsNode.contentNode.visibleItemsWithNodes, path: nextPath, result: &result)
        }
    }
    
    private func detailsStateKey(_ path: [Int]) -> String {
        if path.isEmpty {
            return ""
        }
        return path.map(String.init).joined(separator: ".")
    }
    
    private func effectiveFrameForMedia(_ mediaId: EngineMedia.Id, detailsStateMaps: [String: [Int: Bool]]) -> CGRect? {
        guard let currentLayout = self.currentLayout else {
            return nil
        }
        return self.effectiveFrameForMedia(mediaId, items: currentLayout.items, origin: .zero, expandedDetails: self.currentExpandedDetails, path: [], detailsStateMaps: detailsStateMaps)
    }
    
    private func effectiveFrameForMedia(_ mediaId: EngineMedia.Id, items: [InstantPageItem], origin: CGPoint, expandedDetails: [Int: Bool]?, path: [Int], detailsStateMaps: [String: [Int: Bool]]) -> CGRect? {
        var collapseOffset: CGFloat = 0.0
        var detailsIndex = -1
        
        for item in items {
            if item is InstantPageDetailsItem {
                detailsIndex += 1
            }
            
            var itemFrame = item.frame.offsetBy(dx: origin.x, dy: origin.y - collapseOffset)
            if let detailsItem = item as? InstantPageDetailsItem {
                let nextPath = path + [detailsIndex]
                let nestedExpandedDetails = detailsStateMaps[self.detailsStateKey(nextPath)]
                let expanded = expandedDetails?[detailsIndex] ?? detailsItem.initiallyExpanded
                let height = expanded ? detailsItem.titleHeight + self.effectiveContentHeight(items: detailsItem.items, baseHeight: detailsItem.frame.height - detailsItem.titleHeight, expandedDetails: nestedExpandedDetails, path: nextPath, detailsStateMaps: detailsStateMaps) : detailsItem.titleHeight
                collapseOffset += item.frame.height - height
                itemFrame.size.height = height
                
                if expanded, let nestedFrame = self.effectiveFrameForMedia(mediaId, items: detailsItem.items, origin: CGPoint(x: itemFrame.minX, y: itemFrame.minY + detailsItem.titleHeight), expandedDetails: nestedExpandedDetails, path: nextPath, detailsStateMaps: detailsStateMaps) {
                    return nestedFrame
                }
                continue
            }
            
            if self.itemContainsMedia(item, mediaId: mediaId) {
                return itemFrame
            }
        }
        
        return nil
    }
    
    private func effectiveContentHeight(items: [InstantPageItem], baseHeight: CGFloat, expandedDetails: [Int: Bool]?, path: [Int], detailsStateMaps: [String: [Int: Bool]]) -> CGFloat {
        var contentHeight = baseHeight
        var detailsIndex = -1
        
        for item in items {
            guard let detailsItem = item as? InstantPageDetailsItem else {
                continue
            }
            detailsIndex += 1
            
            let nextPath = path + [detailsIndex]
            let nestedExpandedDetails = detailsStateMaps[self.detailsStateKey(nextPath)]
            let expanded = expandedDetails?[detailsIndex] ?? detailsItem.initiallyExpanded
            let height = expanded ? detailsItem.titleHeight + self.effectiveContentHeight(items: detailsItem.items, baseHeight: detailsItem.frame.height - detailsItem.titleHeight, expandedDetails: nestedExpandedDetails, path: nextPath, detailsStateMaps: detailsStateMaps) : detailsItem.titleHeight
            contentHeight += -detailsItem.frame.height + height
        }
        
        return contentHeight
    }
    
    private func itemContainsMedia(_ item: InstantPageItem, mediaId: EngineMedia.Id) -> Bool {
        for media in item.medias {
            if media.media.id == mediaId {
                return true
            }
        }
        return false
    }
    
    private func resolvedWebPage() -> (webPage: TelegramMediaWebpage, instantPage: InstantPage?)? {
        guard let (webPage, instantPage) = self.webPage else {
            return nil
        }
        guard !self.resolvedExternalMediaDimensions.isEmpty, case let .Loaded(content) = webPage.content else {
            return (webPage, instantPage)
        }
        
        var instantPageUpdated = false
        var effectiveInstantPage = instantPage
        if let instantPage {
            let currentMediaById = instantPage.media
            var media = currentMediaById
            for (mediaId, currentMedia) in currentMediaById {
                if let updatedMedia = self.updatedMediaIfNeeded(currentMedia) {
                    media[mediaId] = updatedMedia
                    instantPageUpdated = true
                }
            }
            if instantPageUpdated {
                effectiveInstantPage = InstantPage(blocks: instantPage.blocks, media: media, isComplete: instantPage.isComplete, rtl: instantPage.rtl, url: instantPage.url, views: instantPage.views)
            }
        }
        
        var imageUpdated = false
        let effectiveImage = content.image.map { image -> TelegramMediaImage in
            if let updated = self.updatedImageIfNeeded(image) {
                imageUpdated = true
                return updated
            } else {
                return image
            }
        }
        
        var fileUpdated = false
        let effectiveFile = content.file.map { file -> TelegramMediaFile in
            if let updated = self.updatedFileIfNeeded(file) {
                fileUpdated = true
                return updated
            } else {
                return file
            }
        }
        
        if !instantPageUpdated && !imageUpdated && !fileUpdated {
            return (webPage, instantPage)
        }
        
        let effectiveContent = TelegramMediaWebpageLoadedContent(
            url: content.url,
            displayUrl: content.displayUrl,
            hash: content.hash,
            type: content.type,
            websiteName: content.websiteName,
            title: content.title,
            text: content.text,
            embedUrl: content.embedUrl,
            embedType: content.embedType,
            embedSize: content.embedSize,
            duration: content.duration,
            author: content.author,
            isMediaLargeByDefault: content.isMediaLargeByDefault,
            imageIsVideoCover: content.imageIsVideoCover,
            image: effectiveImage,
            file: effectiveFile,
            story: content.story,
            attributes: content.attributes,
            instantPage: effectiveInstantPage
        )
        return (TelegramMediaWebpage(webpageId: webPage.webpageId, content: .Loaded(effectiveContent)), effectiveInstantPage)
    }
    
    private func updatedMediaIfNeeded(_ media: EngineMedia) -> EngineMedia? {
        switch media {
        case let .image(image):
            return self.updatedImageIfNeeded(image).flatMap(EngineMedia.image)
        case let .file(file):
            return self.updatedFileIfNeeded(file).flatMap(EngineMedia.file)
        default:
            return nil
        }
    }
    
    private func updatedImageIfNeeded(_ image: TelegramMediaImage) -> TelegramMediaImage? {
        guard let dimensions = self.resolvedExternalMediaDimensions[image.imageId] else {
            return nil
        }
        
        var updatedRepresentations = image.representations
        var didUpdate = false
        for i in 0 ..< updatedRepresentations.count {
            let representation = updatedRepresentations[i]
            guard representation.resource is InstantPageExternalMediaResource, representation.dimensions != dimensions else {
                continue
            }
            updatedRepresentations[i] = TelegramMediaImageRepresentation(
                dimensions: dimensions,
                resource: representation.resource,
                progressiveSizes: representation.progressiveSizes,
                immediateThumbnailData: representation.immediateThumbnailData,
                hasVideo: representation.hasVideo,
                isPersonal: representation.isPersonal,
                typeHint: representation.typeHint
            )
            didUpdate = true
        }
        
        guard didUpdate else {
            return nil
        }
        return TelegramMediaImage(
            imageId: image.imageId,
            representations: updatedRepresentations,
            videoRepresentations: image.videoRepresentations,
            immediateThumbnailData: image.immediateThumbnailData,
            emojiMarkup: image.emojiMarkup,
            reference: image.reference,
            partialReference: image.partialReference,
            flags: image.flags,
            video: image.video
        )
    }
    
    private func updatedFileIfNeeded(_ file: TelegramMediaFile) -> TelegramMediaFile? {
        guard let dimensions = self.resolvedExternalMediaDimensions[file.fileId], file.resource is InstantPageExternalMediaResource else {
            return nil
        }
        
        let (attributes, didUpdate) = self.fileAttributesWithResolvedDimensions(file.attributes, dimensions: dimensions)
        guard didUpdate else {
            return nil
        }
        
        return TelegramMediaFile(
            fileId: file.fileId,
            partialReference: file.partialReference,
            resource: file.resource,
            previewRepresentations: file.previewRepresentations,
            videoThumbnails: file.videoThumbnails,
            videoCover: file.videoCover,
            immediateThumbnailData: file.immediateThumbnailData,
            mimeType: file.mimeType,
            size: file.size,
            attributes: attributes,
            alternativeRepresentations: file.alternativeRepresentations
        )
    }
    
    private func fileAttributesWithResolvedDimensions(_ attributes: [TelegramMediaFileAttribute], dimensions: PixelDimensions) -> ([TelegramMediaFileAttribute], Bool) {
        var updatedAttributes: [TelegramMediaFileAttribute] = []
        var didUpdate = false
        var hasSizeAttribute = false
        
        for attribute in attributes {
            switch attribute {
            case let .ImageSize(size):
                hasSizeAttribute = true
                if size != dimensions {
                    updatedAttributes.append(.ImageSize(size: dimensions))
                    didUpdate = true
                } else {
                    updatedAttributes.append(attribute)
                }
            case let .Video(duration, size, flags, preloadSize, coverTime, videoCodec):
                hasSizeAttribute = true
                if size != dimensions {
                    updatedAttributes.append(.Video(duration: duration, size: dimensions, flags: flags, preloadSize: preloadSize, coverTime: coverTime, videoCodec: videoCodec))
                    didUpdate = true
                } else {
                    updatedAttributes.append(attribute)
                }
            default:
                updatedAttributes.append(attribute)
            }
        }
        
        if !hasSizeAttribute {
            updatedAttributes.append(.ImageSize(size: dimensions))
            didUpdate = true
        }
        
        return (updatedAttributes, didUpdate)
    }
    
    private func openUrl(_ url: InstantPageUrlItem) {
        var baseUrl = url.url
        var anchor: String?
        if let anchorRange = url.url.range(of: "#") {
            anchor = String(baseUrl[anchorRange.upperBound...]).removingPercentEncoding
            baseUrl = String(baseUrl[..<anchorRange.lowerBound])
        }
        
        if !baseUrl.hasPrefix("http://") && !baseUrl.hasPrefix("https://") {
            if let updatedUrl = URL(string: baseUrl, relativeTo: URL(string: "/", relativeTo: URL(string: self.url))) {
                baseUrl = updatedUrl.absoluteString
            }
        }

        if let page = self.webPage?.instantPage, page.url == baseUrl || baseUrl.isEmpty, let anchor = anchor {
            self.scrollToAnchor(anchor)
            return
        }
        
        self.loadProgress.set(0.0)
        self.loadProgress.set(0.02)
    
        self.loadWebpageDisposable.set(nil)
        if let xRef = XPostUrlParser.parse(baseUrl) {
            if let cachedPost = XPostSyndicationClient.shared.cachedPost(for: xRef.tweetId) {
                self.loadProgress.set(1.0)
                let builtWebPage = XInstantPageBuilder.build(post: cachedPost, originalUrl: baseUrl)
                self.pushContent(.instantPage(webPage: builtWebPage, anchor: anchor, sourceLocation: self.sourceLocation, preloadedResources: nil), nil)
                return
            }
            let targetUrl = baseUrl
            let targetAnchor = anchor
            let lang = self.presentationData.strings.baseLanguageCode
            let task = Task { @MainActor [weak self] in
                let post = try? await XPostSyndicationClient.shared.fetch(tweetId: xRef.tweetId, lang: lang)
                guard !Task.isCancelled, let self else {
                    return
                }
                self.loadProgress.set(1.0)
                if let post {
                    let builtWebPage = XInstantPageBuilder.build(post: post, originalUrl: targetUrl)
                    self.pushContent(.instantPage(webPage: builtWebPage, anchor: targetAnchor, sourceLocation: self.sourceLocation, preloadedResources: nil), nil)
                } else {
                    self.pushContent(.webPage(url: targetUrl), nil)
                }
            }
            self.resolveUrlDisposable.set(ActionDisposable {
                task.cancel()
            })
            return
        }
        self.resolveUrlDisposable.set((self.context.sharedContext.resolveUrl(context: self.context, peerId: nil, url: baseUrl, skipUrlAuth: true)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            if let strongSelf = self {
                strongSelf.loadProgress.set(0.07)
                switch result {
                    case let .externalUrl(externalUrl):
                        if let webpageId = url.webpageId {
                            var anchor: String?
                            if let anchorRange = externalUrl.range(of: "#") {
                                anchor = String(externalUrl[anchorRange.upperBound...])
                            }
                            strongSelf.loadWebpageDisposable.set((webpagePreviewWithProgress(account: strongSelf.context.account, urls: [externalUrl], webpageId: webpageId)
                            |> deliverOnMainQueue).start(next: { result in
                                if let strongSelf = self {
                                    switch result {
                                        case let .result(webpageResult):
                                            if let webpageResult = webpageResult, case .Loaded = webpageResult.webpage.content {
                                                strongSelf.loadProgress.set(1.0)
                                                strongSelf.pushContent(.instantPage(webPage: webpageResult.webpage, anchor: anchor, sourceLocation: strongSelf.sourceLocation, preloadedResources: nil), nil)
                                            }
                                            break
                                        case let .progress(progress):
                                            strongSelf.loadProgress.set(CGFloat(0.07 + progress * (1.0 - 0.07)))
                                    }
                                }
                            }))
                        } else {
                            strongSelf.loadProgress.set(1.0)
                            strongSelf.pushContent(.webPage(url: externalUrl), nil)
                        }
                    case let .instantView(webpage, anchor):
                        strongSelf.loadProgress.set(1.0)
                        strongSelf.pushContent(.instantPage(webPage: webpage, anchor: anchor, sourceLocation: strongSelf.sourceLocation, preloadedResources: nil), nil)
                    default:
                        strongSelf.loadProgress.set(1.0)
                        strongSelf.minimize()
                        strongSelf.context.sharedContext.openResolvedUrl(result, context: strongSelf.context, urlContext: .generic, navigationController: strongSelf.getNavigationController(), forceExternal: false, forceUpdate: false, openPeer: { peer, navigation in
                            switch navigation {
                                case let .chat(_, subject, peekData):
                                    if let navigationController = strongSelf.getNavigationController() {
                                        strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer), subject: subject, peekData: peekData))
                                    }
                                case let .withBotStartPayload(botStart):
                                    if let navigationController = strongSelf.getNavigationController() {
                                        strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer), botStart: botStart, keepStack: .always))
                                    }
                                case let .withAttachBot(attachBotStart):
                                    if let navigationController = strongSelf.getNavigationController() {
                                        strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer), attachBotStart: attachBotStart))
                                    }
                                case let .withBotApp(botAppStart):
                                    if let navigationController = strongSelf.getNavigationController() {
                                        strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer), botAppStart: botAppStart))
                                    }
                                case .info:
                                    let _ = (strongSelf.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id))
                                    |> deliverOnMainQueue).start(next: { peer in
                                        if let strongSelf = self, let peer = peer {
                                            // No source: this content view holds no controller of its own.
                                            strongSelf.context.sharedContext.pushPeerInfoController(context: strongSelf.context, peer: peer, push: { [weak strongSelf] controller in
                                                strongSelf?.getNavigationController()?.pushViewController(controller)
                                            })
                                        }
                                    })
                                default:
                                    break
                            }
                        },
                        sendFile: nil,
                        sendSticker: nil,
                        sendEmoji: nil,
                        requestMessageActionUrlAuth: nil,
                        joinVoiceChat: nil,
                        present: { c, a in
                            self?.present(c, a)
                        }, dismissInput: { [weak self] in
                            self?.endEditing(true)
                        }, contentContext: nil, progress: nil, completion: nil)
                }
            }
        }))
    }
    
    private func openUrlIn(_ url: InstantPageUrlItem) {
        var baseUrl = url.url
        if !baseUrl.hasPrefix("http://") && !baseUrl.hasPrefix("https://") {
            if let updatedUrl = URL(string: baseUrl, relativeTo: URL(string: "/", relativeTo: URL(string: self.url))) {
                baseUrl = updatedUrl.absoluteString
            }
        }
        
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = OpenInOptionsScreen(context: self.context, item: .url(url: baseUrl), openUrl: { [weak self] url in
            if let self {
                self.context.sharedContext.openExternalUrl(context: self.context, urlContext: .generic, url: url, forceExternal: true, presentationData: presentationData, navigationController: nil, dismissInput: {})
            }
        })
        self.push(actionSheet)
    }
        
    private func openMedia(_ media: InstantPageMedia) {
        guard let items = self.currentLayout?.items, let (webPage, _) = self.webPage else {
            return
        }
        
        func mediasFromItems(_ items: [InstantPageItem]) -> [InstantPageMedia] {
            var medias: [InstantPageMedia] = []
            for item in items {
                if let detailsItem = item as? InstantPageDetailsItem {
                    medias.append(contentsOf: mediasFromItems(detailsItem.items))
                } else {
                    if let item = item as? InstantPageImageItem, item.interactive {
                        medias.append(contentsOf: item.medias)
                    } else if let item = item as? InstantPagePlayableVideoItem, item.interactive {
                        medias.append(contentsOf: item.medias)
                    }
                }
            }
            return medias
        }
        
        if case let .geo(map) = media.media {
            let controllerParams = LocationViewParams(sendLiveLocation: { _ in
            }, stopLiveLocation: { _ in
            }, openUrl: { _ in }, openPeer: { _ in
            }, showAll: false)
            
            let peer = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(0)), accessHash: nil, firstName: "", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            let message = EngineMessage(stableId: 0, stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: 0, id: 0), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: .user(peer), text: "", attributes: [], media: [.geo(map)], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            
            let controller = LocationViewController(context: self.context, subject: message, params: controllerParams)
            self.push(controller)
            return
        }
        
        if case let .file(file) = media.media, (file.isVoice || file.isMusic) {
            var medias: [InstantPageMedia] = []
            var initialIndex = 0
            for item in items {
                for itemMedia in item.medias {
                    if case let .file(itemFile) = itemMedia.media, (itemFile.isVoice || itemFile.isMusic) {
                        if itemMedia.index == media.index {
                            initialIndex = medias.count
                        }
                        medias.append(itemMedia)
                    }
                }
            }
            self.context.sharedContext.mediaManager.setPlaylist((self.context, InstantPageMediaPlaylist(playlistId: .instantPage(webpageId: webPage.webpageId), webPage: webPage, messageReference: nil, items: medias, initialItemIndex: initialIndex)), type: file.isVoice ? .voice : .music, control: .playback(.play))
            return
        }
        
        var fromPlayingVideo = false
        
        var entries: [InstantPageGalleryEntry] = []
        if case let .webpage(webPage) = media.media {
            entries.append(InstantPageGalleryEntry(index: 0, pageId: webPage.webpageId, media: media, caption: nil, credit: nil, location: nil))
        } else if case let .file(file) = media.media, file.isAnimated {
            fromPlayingVideo = true
            entries.append(InstantPageGalleryEntry(index: Int32(media.index), pageId: webPage.webpageId, media: media, caption: media.caption, credit: media.credit, location: nil))
        } else {
            fromPlayingVideo = true
            var medias: [InstantPageMedia] = mediasFromItems(items)
            medias = medias.filter { item in
                switch item.media {
                case .image, .file:
                    return true
                default:
                    return false
                }
            }
            
            for media in medias {
                entries.append(InstantPageGalleryEntry(index: Int32(media.index), pageId: webPage.webpageId, media: media, caption: media.caption, credit: media.credit, location: InstantPageGalleryEntryLocation(position: Int32(entries.count), totalCount: Int32(medias.count))))
            }
        }
        
        var centralIndex: Int?
        for i in 0 ..< entries.count {
            if entries[i].media == media {
                centralIndex = i
                break
            }
        }
        
        if let centralIndex = centralIndex {
            let controller = InstantPageGalleryController(context: self.context, userLocation: self.sourceLocation.userLocation, webPage: webPage, entries: entries, centralIndex: centralIndex, fromPlayingVideo: fromPlayingVideo, replaceRootController: { _, _ in
            }, baseNavigationController: self.getNavigationController(), getPreloadedResource: { [weak self] url in
                return self?.getPreloadedResource(url)
            })
            self.hiddenMediaDisposable.set((controller.hiddenMedia |> deliverOnMainQueue).start(next: { [weak self] entry in
                if let strongSelf = self {
                    for (_, itemNode) in strongSelf.visibleItemsWithNodes {
                        itemNode.updateHiddenMedia(media: entry?.media)
                    }
                }
            }))
            controller.openUrl = { [weak self] url in
                self?.openUrl(url)
            }
            self.present(controller, InstantPageGalleryControllerPresentationArguments(transitionArguments: { [weak self] entry -> GalleryTransitionArguments? in
                if let strongSelf = self {
                    for (_, itemNode) in strongSelf.visibleItemsWithNodes {
                        if let transitionNode = itemNode.transitionNode(media: entry.media) {
                            return GalleryTransitionArguments(transitionNode: transitionNode, addToTransitionSurface: { view in
                                if let strongSelf = self {
                                    strongSelf.scrollNode.view.superview?.insertSubview(view, aboveSubview: strongSelf.scrollNode.view)
                                }
                            })
                        }
                    }
                }
                return nil
            }))
        }
    }
    
    private func longPressMedia(_ media: InstantPageMedia) {
        let controller = makeContextMenuController(actions: [ContextMenuAction(content: .text(title: self.presentationData.strings.Conversation_ContextMenuCopy, accessibilityLabel: self.presentationData.strings.Conversation_ContextMenuCopy), action: { [weak self] in
            if let self, let image = media.media._asMedia() as? TelegramMediaImage {
                let media = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: image.representations, immediateThumbnailData: image.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                let _ = copyToPasteboard(context: self.context, userLocation: self.sourceLocation.userLocation, mediaReference: .standalone(media: media)).start()
            }
        }), ContextMenuAction(content: .text(title: self.presentationData.strings.Conversation_LinkDialogSave, accessibilityLabel: self.presentationData.strings.Conversation_LinkDialogSave), action: { [weak self] in
            if let self, let image = media.media._asMedia() as? TelegramMediaImage {
                let media = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: image.representations, immediateThumbnailData: image.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                let _ = saveToCameraRoll(context: self.context, userLocation: self.sourceLocation.userLocation, mediaReference: .standalone(media: media)).start()
            }
        }), ContextMenuAction(content: .text(title: self.presentationData.strings.Conversation_ContextMenuShare, accessibilityLabel: self.presentationData.strings.Conversation_ContextMenuShare), action: { [weak self] in
            if let self, let (webPage, _) = self.webPage, let image = media.media._asMedia() as? TelegramMediaImage {
                self.present(self.context.sharedContext.makeShareScreen(context: self.context, params: ShareControllerParams(subject: .image(image.representations.map({ ImageRepresentationWithReference(representation: $0, reference: MediaResourceReference.media(media: .webPage(webPage: WebpageReference(webPage), media: image), resource: $0.resource)) })))), nil)
            }
        })], catchTapsOutside: true)
        self.present(controller, ContextMenuControllerPresentationArguments(sourceNodeAndRect: { [weak self] in
            if let self {
                for (_, itemNode) in self.visibleItemsWithNodes {
                    if let (node, _, _) = itemNode.transitionNode(media: media) {
                        return (self.scrollNode, node.convert(node.bounds, to: self.scrollNode), self.wrapperNode, self.wrapperNode.bounds)
                    }
                }
            }
            return nil
        }))
    }
    
    private func activatePinchPreview(sourceNode: PinchSourceContainerNode) {
        let pinchController = makePinchController(sourceNode: sourceNode, getContentAreaInScreenSpace: { [weak self] in
            guard let self else {
                return CGRect()
            }
            let localRect = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: self.bounds.width, height: self.bounds.height))
            return self.convert(localRect, to: nil)
        })
        self.presentInGlobalOverlay(pinchController)
    }
    
    private func pinchPreviewFinished(itemNode: ASDisplayNode) {
        for (_, listItemNode) in self.visibleItemsWithNodes {
            if let listItemNode = listItemNode as? InstantPagePeerReferenceNode {
                if listItemNode.frame.intersects(itemNode.frame) && listItemNode.frame.maxY <= itemNode.frame.maxY + 2.0 {
                    listItemNode.layer.animateAlpha(from: 0.0, to: listItemNode.alpha, duration: 0.25)
                    break
                }
            }
        }
    }
    
    @objc private func tapGesture(_ recognizer: TapLongTapOrDoubleTapGestureRecognizer) {
        switch recognizer.state {
            case .ended:
                if let (gesture, location) = recognizer.lastRecognizedGestureAndLocation {
                    switch gesture {
                        case .tap:
                            if let url = self.urlForTapLocation(location) {
                                self.openUrl(url)
                            }
                        case .longTap:
                            if let url = self.urlForTapLocation(location) {
                                var baseUrl = url.url
                                if !baseUrl.hasPrefix("http://") && !baseUrl.hasPrefix("https://") {
                                    if let updatedUrl = URL(string: baseUrl, relativeTo: URL(string: "/", relativeTo: URL(string: self.url))) {
                                        baseUrl = updatedUrl.absoluteString
                                    }
                                }
                                
                                let canOpenIn = availableOpenInOptions(context: self.context, item: .url(url: baseUrl)).count > 1
                                let openText = canOpenIn ? self.presentationData.strings.Conversation_FileOpenIn : self.presentationData.strings.Conversation_LinkDialogOpen
                                let presentationData = self.presentationData
                                var items: [ContextMenuItem] = []
                                items.append(.action(ContextMenuActionItem(text: displayUrlRevealingLoginPart(baseUrl) ?? baseUrl, textLayout: .multiline, textFont: .small, icon: { _ in return nil }, action: nil as ((ContextMenuActionItem.Action) -> Void)?)))
                                items.append(.separator)
                                items.append(.action(ContextMenuActionItem(text: openText, icon: { theme in
                                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Browser"), color: theme.contextMenu.primaryColor)
                                }, action: { [weak self] _, f in
                                    f(.default)
                                    if let strongSelf = self {
                                        if canOpenIn {
                                            strongSelf.openUrlIn(url)
                                        } else {
                                            strongSelf.openUrl(url)
                                        }
                                    }
                                })))
                                items.append(.action(ContextMenuActionItem(text: presentationData.strings.ShareMenu_CopyShareLink, icon: { theme in
                                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                                }, action: { _, f in
                                    f(.default)
                                    UIPasteboard.general.string = baseUrl
                                })))
                                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_AddToReadingList, icon: { theme in
                                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadingList"), color: theme.contextMenu.primaryColor)
                                }, action: { _, f in
                                    f(.default)
                                    if let link = URL(string: baseUrl) {
                                        let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
                                    }
                                })))
                                let contextController = makeContextController(presentationData: presentationData, source: .location(BrowserInstantPageLinkContextLocationContentSource(location: self.scrollNode.view.convert(location, to: nil))), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
                                self.presentInGlobalOverlay(contextController)
                            } else if self.textItemAtLocation(location) != nil {
                                self.beginTextSelection(at: location)
                            }
                        default:
                            break
                    }
                }
            default:
                break
        }
    }
    
    /// Starts a selection at the word under `location` (scroll content coordinates). The selection spans the page's
    /// whole text, so its handles extend it within a paragraph and across paragraphs, tables and expanded details. While
    /// it is shown the selection node covers the page and takes its touches: a tap ends it, scrolling keeps it.
    private func beginTextSelection(at location: CGPoint) {
        self.endTextSelection(animated: false)
        self.installTextSelection()?.beginSelection(at: location)
    }
    
    private func selectableTextEntries() -> [InstantPageMultiTextAdapter.Entry] {
        guard let currentLayout = self.currentLayout else {
            return []
        }
        return instantPageSelectableTextEntries(
            items: currentLayout.items,
            effectiveFrame: { self.effectiveFrameForItem($0) },
            scrollableContentOffset: { self.scrollableContentOffset(item: $0) },
            detailsNode: { self.nodeForDetailsItem($0) },
            isDetailsExpanded: { self.currentExpandedDetails?[$0.index] ?? $0.initiallyExpanded }
        )
    }
    
    /// The selection node over the current layout's text, with no range yet.
    private func installTextSelection() -> TextSelectionNode? {
        let entries = self.selectableTextEntries()
        guard !entries.isEmpty else {
            return nil
        }
        
        let adapter = InstantPageMultiTextAdapter(entries: entries)
        self.scrollNode.addSubnode(adapter)
        self.textSelectionAdapter = adapter
        
        let theme = self.presentationData.theme
        let textSelectionNode = TextSelectionNode(
            theme: TextSelectionTheme(selection: theme.list.itemAccentColor.withMultipliedAlpha(0.2), knob: theme.list.itemAccentColor, isDark: theme.overallDarkAppearance),
            strings: self.presentationData.strings,
            textNodeOrView: .node(adapter),
            updateIsActive: { [weak self] isActive in
                // A long press that found no character under it selects nothing but still reports itself active.
                if !isActive || self?.textSelectionNode?.getSelection() == nil {
                    self?.endTextSelection(animated: true)
                }
            },
            present: { [weak self] c, a in
                self?.present(c, a)
            },
            rootView: { [weak self] in
                return self?.wrapperNode.view
            },
            performAction: { [weak self] text, action in
                self?.performTextSelectionAction(text: text.string, action: action)
            }
        )
        textSelectionNode.enableShareForPartialSelection = true
        textSelectionNode.highlightArea = { [weak self] in
            return self?.textSelectionHighlightArea
        }
        self.textSelectionHighlightArea = self.currentTextSelectionHighlightArea()
        // Above the tiles, which are opaque, and the item nodes; it must not take the touches of what it covers.
        textSelectionNode.highlightAreaNode.isUserInteractionEnabled = false
        self.scrollNode.addSubnode(textSelectionNode.highlightAreaNode)
        self.scrollNode.addSubnode(textSelectionNode)
        self.textSelectionNode = textSelectionNode
        self.updateTextSelectionFrames()
        return textSelectionNode
    }
    
    private func updateTextSelectionFrames() {
        guard let textSelectionNode = self.textSelectionNode, let adapter = self.textSelectionAdapter else {
            return
        }
        let contentSize = self.scrollNode.view.contentSize
        let contentFrame = CGRect(origin: CGPoint(), size: contentSize)
        adapter.frame = contentFrame
        // Down through the footer too, so that a tap below a short page also ends the selection.
        textSelectionNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: contentSize.width, height: contentSize.height + self.scrollNode.bounds.height))
        textSelectionNode.highlightAreaNode.frame = contentFrame
    }
    
    /// A details node loading or unloading, or a scrolled table unloading, moves the text it holds (a details block's
    /// real height, a table's horizontal scroll): the selection is re-measured at the end of this `updateVisibleItems`.
    private func textSelectionItemNodeUpdated() {
        if self.textSelectionNode != nil {
            self.textSelectionNeedsRelayout = true
        }
    }
    
    /// Moves the selection onto the current layout, keeping the node, its range, menu and any handle drag, when the
    /// text is the same; ends it otherwise.
    private func relayoutTextSelection() {
        guard let textSelectionNode = self.textSelectionNode, let adapter = self.textSelectionAdapter else {
            return
        }
        let previousText = adapter.currentText?.string
        adapter.update(entries: self.selectableTextEntries())
        guard let text = adapter.currentText?.string, !text.isEmpty, text == previousText else {
            self.endTextSelection(animated: false)
            return
        }
        self.updateTextSelectionFrames()
        self.textSelectionHighlightArea = self.currentTextSelectionHighlightArea()
        textSelectionNode.updateLayout()
    }
    
    /// Two screens tall, centred on the visible one: the highlight is a bitmap spanning what it draws, so selecting a whole long
    /// article would otherwise allocate one the size of the article.
    private func currentTextSelectionHighlightArea() -> CGRect {
        let bounds = self.scrollNode.view.bounds
        return bounds.insetBy(dx: 0.0, dy: -bounds.height * 0.5)
    }
    
    private func updateTextSelectionHighlightArea() {
        guard let textSelectionNode = self.textSelectionNode else {
            return
        }
        // Redrawn once the visible area nears the edge of the drawn one, not on every scroll step.
        let bounds = self.scrollNode.view.bounds
        if let area = self.textSelectionHighlightArea, area.contains(bounds.insetBy(dx: 0.0, dy: -bounds.height * 0.25)) {
            return
        }
        self.textSelectionHighlightArea = self.currentTextSelectionHighlightArea()
        textSelectionNode.updateHighlightArea()
    }
    
    private func endTextSelection(animated: Bool) {
        guard let textSelectionNode = self.textSelectionNode else {
            return
        }
        self.textSelectionNode = nil
        self.textSelectionHighlightArea = nil
        let adapter = self.textSelectionAdapter
        self.textSelectionAdapter = nil
        
        if animated {
            // Called from the selection node's own gesture and menu callbacks: leave them before removing it, and let
            // the highlight finish fading out.
            DispatchQueue.main.async {
                textSelectionNode.removeFromSupernode()
                adapter?.removeFromSupernode()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                textSelectionNode.highlightAreaNode.removeFromSupernode()
            }
        } else {
            textSelectionNode.cancelSelection()
            textSelectionNode.removeFromSupernode()
            textSelectionNode.highlightAreaNode.removeFromSupernode()
            adapter?.removeFromSupernode()
        }
    }
    
    private func performTextSelectionAction(text: String, action: TextSelectionAction) {
        let context = self.context
        let presentationData = self.presentationData
        let strings = presentationData.strings
        switch action {
        case .copy:
            UIPasteboard.general.string = text
            self.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: strings.Conversation_TextCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), nil)
        case .share:
            if let (webPage, _) = self.webPage, case let .Loaded(content) = webPage.content {
                self.present(context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .quote(text: text, url: content.url))), nil)
            }
        case .lookup:
            let controller = UIReferenceLibraryViewController(term: text)
            if let window = self.window {
                controller.popoverPresentationController?.sourceView = window
                controller.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.size.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
                window.rootViewController?.present(controller, animated: true)
            }
        case .translate:
            let _ = (context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] sharedData in
                let translationSettings: TranslationSettings
                if let current = sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) {
                    translationSettings = current
                } else {
                    translationSettings = TranslationSettings.defaultSettings
                }
                let (_, language) = canTranslateText(context: context, text: text, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: false, ignoredLanguages: translationSettings.ignoredLanguages)
                Task { @MainActor [weak self] in
                    guard let self else {
                        return
                    }
                    let controller = await TextProcessingScreen(
                        context: context,
                        mode: .translate(fromLanguage: language, applyResult: nil),
                        inputText: .plain(text: text, entities: []),
                        copyResult: { [weak self] text in
                            storeComposedRichMessageInPasteboard(text)
                            self?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: strings.Conversation_TextCopied), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), nil)
                        },
                        translateChat: nil
                    )
                    self.present(controller, nil)
                }
            })
        case .speak, .quote:
            break
        }
    }
    
    private func findAnchorItem(_ anchor: String, items: [InstantPageItem]) -> (InstantPageItem, CGFloat, Bool, [InstantPageDetailsItem])? {
        for item in items {
            if let item = item as? InstantPageAnchorItem, item.anchor == anchor {
                return (item, -10.0, false, [])
            } else if let item = item as? InstantPageTextItem {
                if let (lineIndex, empty) = item.anchors[anchor] {
                    return (item, item.lines[lineIndex].frame.minY - 10.0, !empty, [])
                }
            }
            else if let item = item as? InstantPageTableItem {
                if let (offset, empty) = item.anchors[anchor] {
                    return (item, offset - 10.0, !empty, [])
                }
            }
            else if let item = item as? InstantPageDetailsItem {
                if let (foundItem, offset, reference, detailsItems) = self.findAnchorItem(anchor, items: item.items) {
                    var detailsItems = detailsItems
                    detailsItems.insert(item, at: 0)
                    return (foundItem, offset, reference, detailsItems)
                }
            }
        }
        return nil
    }
    
    private func presentReferenceView(item: InstantPageTextItem, referenceAnchor: String) {
        guard let (webPage, instantPage) = self.webPage else {
            return
        }
        
        var targetAnchor: InstantPageTextAnchorItem?
        for (name, (line, _)) in item.anchors {
            if name == referenceAnchor {
                let anchors = item.lines[line].anchorItems
                for anchor in anchors {
                    if anchor.name == referenceAnchor {
                        targetAnchor = anchor
                        break
                    }
                }
            }
        }
        
        guard let anchorText = targetAnchor?.anchorText else {
            return
        }
        
        let controller = InstantPageReferenceController(context: self.context, sourceLocation: self.sourceLocation, theme: theme, webPage: webPage, instantPage: instantPage, anchorText: anchorText, openUrl: { [weak self] url in
            self?.openUrl(url)
        }, openUrlIn: { [weak self] url in
            self?.openUrlIn(url)
        }, present: { [weak self] c, a in
            self?.present(c, a)
        })
        self.present(controller, nil)
    }
    
    private func scrollToAnchor(_ anchor: String) {
        guard let items = self.currentLayout?.items else {
            return
        }
        
        if !anchor.isEmpty {
            if let (item, lineOffset, reference, detailsItems) = findAnchorItem(String(anchor), items: items) {
                if let item = item as? InstantPageTextItem, reference {
                    self.presentReferenceView(item: item, referenceAnchor: anchor)
                } else {
                    var previousDetailsNode: InstantPageDetailsNode?
                    var containerOffset: CGFloat = 0.0
                    for detailsItem in detailsItems {
                        if let previousNode = previousDetailsNode {
                            previousNode.contentNode.updateDetailsExpanded(detailsItem.index, true, animated: false)
                            let frame = previousNode.effectiveFrameForItem(detailsItem)
                            containerOffset += frame.minY
                            
                            previousDetailsNode = previousNode.contentNode.nodeForDetailsItem(detailsItem)
                            previousDetailsNode?.setExpanded(true, animated: false)
                        } else {
                            self.updateDetailsExpanded(detailsItem.index, true, animated: false)
                            let frame = self.effectiveFrameForItem(detailsItem)
                            containerOffset += frame.minY
                            
                            previousDetailsNode = self.nodeForDetailsItem(detailsItem)
                            previousDetailsNode?.setExpanded(true, animated: false)
                        }
                    }
                    
                    let frame: CGRect
                    if let previousDetailsNode = previousDetailsNode {
                        frame = previousDetailsNode.effectiveFrameForItem(item)
                    } else {
                        frame = self.effectiveFrameForItem(item)
                    }
                    
                    var targetY = min(containerOffset + frame.minY + lineOffset, self.scrollNode.view.contentSize.height - self.scrollNode.frame.height)
                    if targetY < self.scrollNode.view.contentOffset.y {
                        targetY -= self.scrollNode.view.contentInset.top
                    } else {
                        targetY -= self.containerLayout?.insets.top ?? 20.0
                    }
                    self.scrollNode.view.setContentOffset(CGPoint(x: 0.0, y: targetY), animated: true)
                }
            } else if let instantPage = self.webPage?.instantPage, !instantPage.isComplete {
//                self.loadProgress.set(0.5)
                self.pendingAnchor = anchor
            }
        } else {
            self.scrollNode.view.setContentOffset(CGPoint(x: 0.0, y: -self.scrollNode.view.contentInset.top), animated: true)
        }
    }
    
    private func updateWebEmbedHeight(_ index: Int, _ height: CGFloat) {
        let currentHeight = self.currentWebEmbedHeights[index]
        if height != currentHeight {
            if let currentHeight = currentHeight, currentHeight > height {
                return
            }
            self.currentWebEmbedHeights[index] = height
            
            let signal: Signal<Void, NoError> = (.complete() |> delay(0.08, queue: Queue.mainQueue()))
            self.updateLayoutDisposable.set(signal.start(completed: { [weak self] in
                if let self {
                    self.updatePageLayout()
                    self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds)
                }
            }))
        }
    }
    
    func updateDetailsExpanded(_ index: Int, _ expanded: Bool, animated: Bool = true) {
        if var currentExpandedDetails = self.currentExpandedDetails {
            currentExpandedDetails[index] = expanded
            self.currentExpandedDetails = currentExpandedDetails
        }
        self.updateVisibleItems(visibleBounds: self.scrollNode.view.bounds, animated: animated)
    }
    
    func addToRecentlyVisited() {
        if let (webPage, _) = self.webPage {
            let _ = addRecentlyVisitedLink(engine: self.context.engine, webPage: webPage).startStandalone()
        }
    }
    
    func makeContentSnapshotView() -> UIView? {
        return nil
    }
}

private final class BrowserInstantPageLinkContextLocationContentSource: ContextLocationContentSource {
    private let location: CGPoint
    
    init(location: CGPoint) {
        self.location = location
    }
    
    func transitionInfo() -> ContextControllerLocationViewInfo? {
        return ContextControllerLocationViewInfo(location: self.location, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

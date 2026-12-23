import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import Display
import TelegramPresentationData
import SearchBarNode

public enum SearchDisplayControllerMode {
    case list
    case navigation
}

/// The search bar's frame in `.list` mode. With no status bar height the bar starts 20pt above the top, which suits the
/// legacy fields, drawn at the bar's bottom. A glass field is drawn at the top of its frame, in a search row already
/// placed below the status bar, so its frame starts at the row's top instead (offset, the field sat 20pt above the row:
/// iPhone Duo's unfolded landscape, whose list pane has no status bar). The frame's bottom stays where it was.
private func listSearchBarFrame(navigationBarFrame: CGRect, fieldStyle: SearchBarStyle) -> CGRect {
    if case .glass = fieldStyle, navigationBarFrame.minY < 0.0 {
        return CGRect(x: navigationBarFrame.minX, y: 0.0, width: navigationBarFrame.width, height: navigationBarFrame.maxY)
    }
    return navigationBarFrame
}

public final class SearchDisplayController {
    private final class BackgroundNode: ASDisplayNode {
        var isTransparent: Bool = false
        
        override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let result = self.view.hitTest(point, with: event)
            if self.isTransparent, result === self.view {
                return nil
            } else {
                return result
            }
        }
    }
    
    private var searchBar: SearchBarNode?
    private let searchBarIsExternal: Bool
    private let mode: SearchDisplayControllerMode
    private let backgroundNode: BackgroundNode
    public let contentNode: SearchDisplayControllerContentNode
    private var hasSeparator: Bool
    private let inline: Bool
    private let cancel: () -> Void
    
    private var containerLayout: (ContainerViewLayout, CGFloat)?
    
    public var isDeactivating = false
    
    /// Activated and deactivated without a placeholder, the search bar's glass close (X) grows its icon in after a
    /// delay and shrinks it on dismissal, so a screen whose own glass button the close covers can swap that button's
    /// icon out and back with it, one icon at a time (`SearchBarCloseIconSwap`).
    public var closeReplacesScreenButton = false
    
    private var isSearchingDisposable: Disposable?
    
    public init(
        presentationData: PresentationData,
        mode: SearchDisplayControllerMode = .navigation,
        placeholder: String? = nil,
        hasBackground: Bool = false,
        hasSeparator: Bool = false,
        contentNode: SearchDisplayControllerContentNode,
        inline: Bool = false,
        cancel: @escaping () -> Void,
        fieldStyle: SearchBarStyle = .modern,
        searchBarIsExternal: Bool = false
    ) {
        self.inline = inline
        self.cancel = cancel
        self.searchBarIsExternal = searchBarIsExternal

        if !searchBarIsExternal {
            self.searchBar = SearchBarNode(theme: SearchBarNodeTheme(theme: presentationData.theme, hasBackground: hasBackground, hasSeparator: hasSeparator, inline: inline), presentationTheme: presentationData.theme, strings: presentationData.strings, fieldStyle: fieldStyle, forceSeparator: hasSeparator, displayBackground: hasBackground)
        }
        self.backgroundNode = BackgroundNode()
        self.backgroundNode.allowsGroupOpacity = true
        
        self.mode = mode
        self.contentNode = contentNode
        self.hasSeparator = hasSeparator

        if let searchBar = self.searchBar {
            self.setSearchBar(searchBar)
        }
        
        self.contentNode.cancel = { [weak self] in
            self?.isDeactivating = true
            cancel()
        }
        self.contentNode.dismissInput = { [weak self] in
            self?.searchBar?.deactivate(clear: false)
        }
        
        var isFirstTime = true
        self.contentNode.setQuery = { [weak self] prefix, tokens, query in
            if let strongSelf = self, let searchBar = strongSelf.searchBar {
                searchBar.prefixString = prefix
                let previousTokens = searchBar.tokens
                searchBar.tokens = tokens
                searchBar.text = query
                if previousTokens.count < tokens.count && !isFirstTime {
                    if let lastToken = tokens.last, !lastToken.permanent {
                        searchBar.selectLastToken()
                    }
                }
                isFirstTime = false
            }
        }
        if let placeholder = placeholder {
            self.searchBar?.placeholderString = NSAttributedString(string: placeholder, font: Font.regular(17.0), textColor: presentationData.theme.rootController.navigationSearchBar.inputPlaceholderTextColor)
        }
        self.contentNode.setPlaceholder = { [weak self] string in
            guard string != self?.searchBar?.placeholderString?.string else {
                return
            }
            if let mutableAttributedString = self?.searchBar?.placeholderString?.mutableCopy() as? NSMutableAttributedString {
                mutableAttributedString.mutableString.setString(string)
                self?.searchBar?.placeholderString = mutableAttributedString
            }
        }
        
        self.isSearchingDisposable = (contentNode.isSearching
        |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.searchBar?.activity = value
        })
        
        if self.contentNode.hasDim {
            self.backgroundNode.backgroundColor = .clear
            self.backgroundNode.isTransparent = true
        } else {
            self.backgroundNode.backgroundColor = presentationData.theme.chatList.backgroundColor
            self.backgroundNode.isTransparent = false
        }
    }

    public func setSearchBar(_ searchBar: SearchBarNode) {
        self.searchBar = searchBar

        searchBar.textUpdated = { [weak contentNode] text, _ in
            contentNode?.searchTextUpdated(text: text)
        }
        searchBar.tokensUpdated = { [weak contentNode] tokens in
            contentNode?.searchTokensUpdated(tokens: tokens)
        }
        searchBar.textReturned = { [weak contentNode] text in
            contentNode?.searchTextReturned(text: text)
        }
        searchBar.cancel = { [weak self] in
            self?.isDeactivating = true
            self?.cancel()
        }
        searchBar.clearPrefix = { [weak contentNode] in
            contentNode?.searchTextClearPrefix()
        }
        searchBar.clearTokens = { [weak contentNode] in
            contentNode?.searchTextClearTokens()
        }
    }
    
    public func updatePresentationData(_ presentationData: PresentationData) {
        if !self.searchBarIsExternal {
            self.searchBar?.updateThemeAndStrings(theme: SearchBarNodeTheme(theme: presentationData.theme, hasSeparator: self.hasSeparator, inline: self.inline), presentationTheme: presentationData.theme, strings: presentationData.strings)
        }
        self.contentNode.updatePresentationData(presentationData)
        
        if self.contentNode.hasDim {
            self.backgroundNode.backgroundColor = .clear
            self.backgroundNode.isTransparent = true
        } else {
            self.backgroundNode.backgroundColor = presentationData.theme.chatList.backgroundColor
            self.backgroundNode.isTransparent = false
        }
    }
    
    private func updateSearchBarLayout(_ searchBar: SearchBarNode, size: CGSize, layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        #if targetEnvironment(macCatalyst)
        let controlsInset = searchBar.isNodeLoaded ? catalystWindowControlsInset(in: searchBar.view) : 0.0
        let leftInset = max(layout.safeInsets.left, controlsInset)
        #else
        let leftInset = layout.safeInsets.left
        #endif
        searchBar.updateLayout(boundingSize: size, leftInset: leftInset, rightInset: layout.safeInsets.right + layout.navigationBarTrailingButtonsInset, transition: transition)
    }

    public func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        let defaultNavigationBarHeight = navigationBarHeight
        
        // The status height a navigation bar sits under (compact beside iPhone Duo's status island, which the
        // search bar's trailing inset then clears).
        let statusBarHeight: CGFloat = layout.navigationBarStatusBarHeight ?? 0.0
        let searchBarHeight: CGFloat = max(20.0, statusBarHeight) + 44.0
        let navigationBarOffset: CGFloat
        if statusBarHeight.isZero {
            navigationBarOffset = -20.0
        } else {
            navigationBarOffset = 0.0
        }
        var navigationBarFrame = CGRect(origin: CGPoint(x: 0.0, y: navigationBarOffset), size: CGSize(width: layout.size.width, height: searchBarHeight))
        if self.searchBarIsExternal {
            navigationBarFrame.size.height -= 50.0
        }
        if layout.statusBarHeight == nil {
            navigationBarFrame.size.height = 64.0
        }
        navigationBarFrame.size.height += 10.0
        var navigationBarHeight = navigationBarFrame.maxY
        
        if !self.searchBarIsExternal, let searchBar = self.searchBar {
            let searchBarFrame: CGRect
            if case .navigation = self.mode {
                if case .glass = searchBar.fieldStyle {
                    navigationBarHeight = defaultNavigationBarHeight
                    searchBarFrame = CGRect(x: 0.0, y: 0.0, width: layout.size.width, height: 44.0)
                } else {
                    searchBarFrame = CGRect(x: 0.0, y: 0.0, width: layout.size.width, height: 54.0)
                }
            } else {
                searchBarFrame = listSearchBarFrame(navigationBarFrame: navigationBarFrame, fieldStyle: searchBar.fieldStyle)
                navigationBarHeight = navigationBarFrame.maxY + 8.0
            }
            transition.updateFrame(node: searchBar, frame: searchBarFrame)
            self.updateSearchBarLayout(searchBar, size: searchBarFrame.size, layout: layout, transition: transition)
        }
        
        self.containerLayout = (layout, navigationBarHeight)
        
        let bounds = CGRect(origin: CGPoint(), size: layout.size)
        transition.updateFrame(node: self.backgroundNode, frame: bounds)//.insetBy(dx: -20.0, dy: -20.0))
        
        let size = layout.size
        //size.width += 20.0 * 2.0
        transition.updateFrame(node: self.contentNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: size))
                               
        let safeInsets = layout.safeInsets
        //safeInsets.left += 20.0
        //safeInsets.right += 20.0
        
        self.contentNode.containerLayoutUpdated(ContainerViewLayout(size: size, metrics: LayoutMetrics(), deviceMetrics: layout.deviceMetrics, intrinsicInsets: layout.intrinsicInsets, safeInsets: safeInsets, reservedCorners: layout.reservedCorners, division: layout.division, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: layout.inputHeight, inputHeightIsInteractivellyChanging: layout.inputHeightIsInteractivellyChanging, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: layout.presentedInFormSheet), navigationBarHeight: navigationBarHeight, transition: transition)
    }
    
    public func activate(insertSubnode: @escaping (ASDisplayNode, Bool) -> Void, placeholder: SearchBarPlaceholderNode?, focus: Bool = true) {
        guard let (layout, navigationBarHeight) = self.containerLayout else {
            return
        }
        
        insertSubnode(self.backgroundNode, false)
        self.backgroundNode.addSubnode(self.contentNode)
        
        if self.contentNode.hasDim {
            self.backgroundNode.backgroundColor = .clear
            self.backgroundNode.isTransparent = true
        } else {
            self.backgroundNode.alpha = 0.0
            self.backgroundNode.isTransparent = false
        }
        
        let size = layout.size
        //size.width += 20.0 * 2.0
        
        self.contentNode.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: size)
        
        let safeInsets = layout.safeInsets
        //safeInsets.left += 20.0
        //safeInsets.right += 20.0
        self.contentNode.containerLayoutUpdated(ContainerViewLayout(size: size, metrics: LayoutMetrics(), deviceMetrics: layout.deviceMetrics, intrinsicInsets: UIEdgeInsets(), safeInsets: safeInsets, reservedCorners: layout.reservedCorners, division: layout.division, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false), navigationBarHeight: navigationBarHeight, transition: .immediate)
        
        var contentNavigationBarHeight = navigationBarHeight
        if layout.statusBarHeight == nil {
            contentNavigationBarHeight += 28.0
        }
                
        if !self.contentNode.hasDim {
            self.backgroundNode.alpha = 1.0
            self.backgroundNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue)
        }
        
        if !self.searchBarIsExternal {
            if !self.contentNode.hasDim {
                if let placeholder = placeholder {
                    self.searchBar?.placeholderString = placeholder.placeholderString
                }
            } else {
                if let placeholder = placeholder {
                    let initialTextBackgroundFrame = placeholder.convert(placeholder.backgroundView.frame, to: nil)
                    let contentNodePosition = self.backgroundNode.layer.position
                    if contentNode.animateBackgroundAppearance {
                        self.backgroundNode.layer.animatePosition(from: CGPoint(x: contentNodePosition.x, y: contentNodePosition.y + (initialTextBackgroundFrame.maxY + 8.0 - contentNavigationBarHeight)), to: contentNodePosition, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring)
                    }
                    self.searchBar?.placeholderString = placeholder.placeholderString
                }
            }
        }
        
        let navigationBarFrame: CGRect
        switch self.mode {
            case .list:
                let statusBarHeight: CGFloat = layout.navigationBarStatusBarHeight ?? 0.0
                let searchBarHeight: CGFloat = max(20.0, statusBarHeight) + 44.0
                let navigationBarOffset: CGFloat
                if statusBarHeight.isZero {
                    navigationBarOffset = -20.0
                } else {
                    navigationBarOffset = 0.0
                }
                var frame = CGRect(origin: CGPoint(x: 0.0, y: navigationBarOffset), size: CGSize(width: layout.size.width, height: searchBarHeight))
                if layout.statusBarHeight == nil {
                    frame.size.height = 64.0
                }
                navigationBarFrame = frame
            case .navigation:
                navigationBarFrame = CGRect(x: 0.0, y: 0.0, width: layout.size.width, height: 54.0)
        }
        
        if !self.searchBarIsExternal, let searchBar = self.searchBar {
            if case .list = self.mode {
                searchBar.frame = listSearchBarFrame(navigationBarFrame: navigationBarFrame, fieldStyle: searchBar.fieldStyle)
            } else {
                searchBar.frame = navigationBarFrame
            }
            insertSubnode(searchBar, true)
            #if targetEnvironment(macCatalyst)
            // The first layout runs before the field knows which column of the window it occupies.
            if catalystWindowControlsInset(in: searchBar.view) > 0.0 {
                self.updateSearchBarLayout(searchBar, size: searchBar.frame.size, layout: layout, transition: .immediate)
            }
            #endif
            searchBar.layout()
            
            if focus {
                searchBar.activate()
            }
        }

        if let placeholder = placeholder {
            if !self.searchBarIsExternal, let searchBar = self.searchBar {
                searchBar.animateIn(from: placeholder, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring)
            }
            if self.contentNode.hasDim {
                self.contentNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
            }
        } else {
            if !self.searchBarIsExternal, let searchBar = self.searchBar {
                searchBar.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
                if self.closeReplacesScreenButton {
                    searchBar.animateCloseIcon(isVisible: true)
                }
            }
            self.contentNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
        }
    }
    
    public func deactivate(placeholder: SearchBarPlaceholderNode?, animated: Bool = true, completion: (() -> Void)? = nil) {
        if let searchBar = self.searchBar {
            searchBar.deactivate(clear: false)
        }
        if !self.searchBarIsExternal, let searchBar = self.searchBar {
            searchBar.isUserInteractionEnabled = false
        }
        self.backgroundNode.isUserInteractionEnabled = false
        self.contentNode.isUserInteractionEnabled = false
        
        if !self.searchBarIsExternal, let searchBar = self.searchBar {
            if let placeholder = placeholder {
                searchBar.transitionOut(to: placeholder, transition: animated ? .animated(duration: 0.5, curve: .spring) : .immediate, completion: {
                    [weak searchBar] in
                    searchBar?.removeFromSupernode()
                })
            } else {
                if self.closeReplacesScreenButton && animated {
                    searchBar.animateCloseIcon(isVisible: false)
                }
                searchBar.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak searchBar] finished in
                    if finished {
                        searchBar?.removeFromSupernode()
                    }
                })
            }
        }
        
        let backgroundNode = self.backgroundNode
        let contentNode = self.contentNode
        if animated {
            backgroundNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak backgroundNode] finished in
                if finished {
                    backgroundNode?.removeFromSupernode()
                }
                completion?()
            })
        } else {
            backgroundNode.removeFromSupernode()
            contentNode.removeFromSupernode()
            completion?()
        }
    }
    
    public func previewViewAndActionAtLocation(_ location: CGPoint) -> (UIView, CGRect, Any)? {
        return self.contentNode.previewViewAndActionAtLocation(location)
    }
}

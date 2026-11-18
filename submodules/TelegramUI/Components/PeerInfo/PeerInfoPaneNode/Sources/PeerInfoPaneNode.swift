import SwiftSignalKit
import TelegramCore
import AsyncDisplayKit
import UIKit
import Display
import TelegramPresentationData
import CoreList

public enum PeerInfoPaneKey: Int32 {
    case botPreview
    case members
    case stories
    case gifts
    case media
    case savedMessagesChats
    case savedMessages
    case files
    case music
    case voice
    case links
    case gifs
    case polls
    case groupsInCommon
    case similarChannels
    case similarBots
    case storyArchive
    
    public init(tab: TelegramProfileTab) {
        switch tab {
        case .files:
            self = .files
        case .gifs:
            self = .gifs
        case .gifts:
            self = .gifts
        case .links:
            self = .links
        case .media:
            self = .media
        case .music:
            self = .music
        case .posts:
            self = .stories
        case .voice:
            self = .voice
        }
    }
    
    public var tab: TelegramProfileTab? {
        switch self {
        case .stories:
            return .posts
        case .gifts:
            return .gifts
        case .media:
            return .media
        case .files:
            return .files
        case .music:
            return .music
        case .voice:
            return .voice
        case .links:
            return .links
        case .gifs:
            return .gifs
        default:
            return nil
        }
    }
}

public struct PeerInfoStatusData: Equatable {
    public var text: String
    public var isActivity: Bool
    public var isHiddenStatus: Bool
    public var hasHiddenCommunityPrefix: Bool
    public var key: PeerInfoPaneKey?
    
    public init(
        text: String,
        isActivity: Bool,
        isHiddenStatus: Bool = false,
        hasHiddenCommunityPrefix: Bool = false,
        key: PeerInfoPaneKey?
    ) {
        self.text = text
        self.isActivity = isActivity
        self.isHiddenStatus = isHiddenStatus
        self.hasHiddenCommunityPrefix = hasHiddenCommunityPrefix
        self.key = key
    }
}

public protocol PeerInfoPanelNodeNavigationContentNode: ASDisplayNode {
    func update(width: CGFloat, defaultHeight: CGFloat, insets: UIEdgeInsets, transition: ContainedViewLayoutTransition) -> CGFloat
}

public protocol PeerInfoPaneNode: ASDisplayNode {
    var isReady: Signal<Bool, NoError> { get }
    
    var parentController: ViewController? { get set }

    var status: Signal<PeerInfoStatusData?, NoError> { get }
    var tabBarOffsetUpdated: ((ContainedViewLayoutTransition) -> Void)? { get set }
    var tabBarOffset: CGFloat { get }
    
    var navigationContentNode: PeerInfoPanelNodeNavigationContentNode? { get }
    var externalDataUpdated: ((ContainedViewLayoutTransition) -> Void)? { get set }
    
    func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition)
    func scrollToTop() -> Bool
    func transferVelocity(_ velocity: CGFloat)
    func cancelPreviewGestures()
    func findLoadedMessage(id: EngineMessage.Id) -> EngineMessage?
    func transitionNodeForGallery(messageId: EngineMessage.Id, media: EngineMedia) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))?
    func addToTransitionSurface(view: UIView)
    func updateHiddenMedia()
    func updateSelectedMessages(animated: Bool)
    func ensureMessageIsVisible(id: EngineMessage.Id)

    /// The tab's scrolling on CoreList's engine, if it has one (the profile page links to it: a pinned tab dragged
    /// down past its top moves the page, render-server motion plan 2). Nil: the tab keeps every drag.
    var scrollEngine: PhysicsScrollEngine? { get }
}

public extension PeerInfoPaneNode {
    var navigationContentNode: PeerInfoPanelNodeNavigationContentNode? {
        return nil
    }
    var scrollEngine: PhysicsScrollEngine? {
        return nil
    }
    /// The tab's content springs back onto its top on its own (on CoreList's engine: `isSpringingBackOntoMinEdge`).
    /// Today's profile screen hands a touch there to its own scroll view, so that a pinned tab can be dragged back down,
    /// as it does for a `UIScrollView` decelerating above its top (`PeerInfoScreen.hitTest`).
    var isSpringingBackOntoTop: Bool {
        return self.scrollEngine?.isSpringingBackOntoMinEdge ?? false
    }
    /// Today's profile screen: a drag down that begins with the tab at its top is the page's (on CoreList's engine:
    /// `yieldsDownwardDragsAtMinEdge`), so the pinned tabs come back down in one gesture.
    func setYieldsDownwardDragsAtTop(_ value: Bool) {
        if let engine = self.scrollEngine, engine.yieldsDownwardDragsAtMinEdge != value {
            engine.yieldsDownwardDragsAtMinEdge = value
        }
    }
    var externalDataUpdated: ((ContainedViewLayoutTransition) -> Void)? {
        get {
            return nil
        } set(value) {
        }
    }
}

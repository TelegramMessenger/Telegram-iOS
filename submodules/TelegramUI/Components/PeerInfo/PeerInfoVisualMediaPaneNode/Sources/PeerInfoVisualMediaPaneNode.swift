import AsyncDisplayKit
import AVFoundation
import UIKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import ContextUI
import PhotoResources
import RadialStatusNode
import TelegramStringFormatting
import GridMessageSelectionNode
import UniversalMediaPlayer
import ListMessageItem
import ChatMessageInteractiveMediaBadge
import SparseItemGrid
import CoreList
import ShimmerEffect
import QuartzCore
import DirectMediaImageCache
import ComponentFlow
import TelegramNotices
import TelegramUIPreferences
import CheckNode
import AppBundle
import ChatControllerInteraction
import InvisibleInkDustNode
import MediaPickerUI
import ChatControllerInteraction
import UIKitRuntimeUtils
import PeerInfoPaneNode

private final class FrameSequenceThumbnailNode: ASDisplayNode {
    private let context: AccountContext
    private let file: FileMediaReference
    private let imageNode: ASImageNode
    
    private var isPlaying: Bool = false
    private var isPlayingInternal: Bool = false
    
    private var frames: [Int: UIImage] = [:]
    
    private var frameTimes: [Double] = []
    private var sources: [UniversalSoftwareVideoSource] = []
    private var disposables: [Int: Disposable] = [:]
    
    private var currentFrameIndex: Int = 0
    private var timer: SwiftSignalKit.Timer?
    
    init(
        context: AccountContext,
        userLocation: MediaResourceUserLocation,
        file: FileMediaReference
    ) {
        self.context = context
        self.file = file
        
        self.imageNode = ASImageNode()
        self.imageNode.isUserInteractionEnabled = false
        self.imageNode.contentMode = .scaleAspectFill
        self.imageNode.clipsToBounds = true
        
        if let duration = file.media.duration {
            let frameCount = 5
            let frameInterval: Double = Double(duration) / Double(frameCount)
            for i in 0 ..< frameCount {
                self.frameTimes.append(Double(i) * frameInterval)
            }
        }
        
        super.init()
        
        self.addSubnode(self.imageNode)
        
        for i in 0 ..< self.frameTimes.count {
            let framePts = self.frameTimes[i]
            let index = i
            
            let source = UniversalSoftwareVideoSource(
                mediaBox: self.context.account.postbox.mediaBox,
                source: .file(
                    userLocation: userLocation,
                    userContentType: .other,
                    fileReference: self.file
                ),
                automaticallyFetchHeader: true
            )
            self.sources.append(source)
            self.disposables[index] = (source.takeFrame(at: framePts)
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let strongSelf = self else {
                    return
                }
                if case let .image(image) = result {
                    if let image = image {
                        strongSelf.frames[index] = image
                    }
                }
            })
        }
    }
    
    deinit {
        for (_, disposable) in self.disposables {
            disposable.dispose()
        }
        self.timer?.invalidate()
    }
    
    func updateIsPlaying(_ isPlaying: Bool) {
        if self.isPlaying == isPlaying {
            return
        }
        self.isPlaying = isPlaying
    }
    
    func updateLayout(size: CGSize) {
        self.imageNode.frame = CGRect(origin: CGPoint(), size: size)
    }
    
    func tick() {
        let isPlayingInternal = self.isPlaying && self.frames.count == self.frameTimes.count
        if isPlayingInternal {
            self.currentFrameIndex = (self.currentFrameIndex + 1) % self.frames.count
            
            if self.currentFrameIndex < self.frames.count {
                self.imageNode.image = self.frames[self.currentFrameIndex]
            }
        }
    }
}

private let mediaBadgeBackgroundColor = UIColor(white: 0.0, alpha: 0.6)
private let mediaBadgeTextColor = UIColor.white

private final class VisualMediaItemInteraction {
    let openMessage: (EngineMessage) -> Void
    let openMessageContextActions: (EngineMessage, ASDisplayNode, CGRect, ContextGesture?) -> Void
    let toggleSelection: (EngineMessage.Id, Bool) -> Void
    
    var hiddenMedia: [EngineMessage.Id: [EngineMedia]] = [:]
    var selectedMessageIds: Set<EngineMessage.Id>?
    
    init(
        openMessage: @escaping (EngineMessage) -> Void,
        openMessageContextActions: @escaping (EngineMessage, ASDisplayNode, CGRect, ContextGesture?) -> Void,
        toggleSelection: @escaping (EngineMessage.Id, Bool) -> Void
    ) {
        self.openMessage = openMessage
        self.openMessageContextActions = openMessageContextActions
        self.toggleSelection = toggleSelection
    }
}

private final class VisualMediaHoleAnchor: SparseItemGrid.HoleAnchor {
    let messageId: EngineMessage.Id
    override var id: AnyHashable {
        return AnyHashable(self.messageId)
    }

    let indexValue: Int
    override var index: Int {
        return self.indexValue
    }

    let localMonthTimestamp: Int32
    override var tag: Int32 {
        return self.localMonthTimestamp
    }

    init(index: Int, messageId: EngineMessage.Id, localMonthTimestamp: Int32) {
        self.indexValue = index
        self.messageId = messageId
        self.localMonthTimestamp = localMonthTimestamp
    }
}

/// VoiceOver: a media tile's label, its kind in the words the chat list uses for media, and value, a video's duration
/// (the tile shows it) and the date, which tells otherwise identical tiles apart (the scroller shows it while scrolling).
func visualMediaAccessibilityText(message: EngineMessage, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat) -> (label: String, value: String) {
    let message = message._asMessage()
    var label = strings.Message_Photo
    var value: String?
    for media in message.effectiveMedia {
        if media is TelegramMediaImage {
            break
        } else if let file = media as? TelegramMediaFile {
            if file.isAnimated {
                label = strings.Message_Animation
            } else if file.isInstantVideo {
                label = strings.Message_VideoMessage
            } else if file.isVideo {
                label = strings.Message_Video
                if let duration = file.duration {
                    value = stringForDuration(Int32(floor(duration)))
                }
            } else {
                label = strings.Message_File
            }
            break
        }
    }
    let date = stringForMediumDate(timestamp: message.timestamp, strings: strings, dateTimeFormat: dateTimeFormat, withTime: false)
    return (label, [value, date].compactMap { $0 }.joined(separator: ", "))
}

private final class VisualMediaItem: SparseItemGrid.Item {
    let indexValue: Int
    override var index: Int {
        return self.indexValue
    }
    let localMonthTimestamp: Int32
    let message: EngineMessage

    override var id: AnyHashable {
        return AnyHashable(self.message.stableId)
    }

    override var tag: Int32 {
        return self.localMonthTimestamp
    }

    override var holeAnchor: SparseItemGrid.HoleAnchor {
        return VisualMediaHoleAnchor(index: self.index, messageId: self.message.id, localMonthTimestamp: self.localMonthTimestamp)
    }
    
    init(index: Int, message: EngineMessage, localMonthTimestamp: Int32) {
        self.indexValue = index
        self.message = message
        self.localMonthTimestamp = localMonthTimestamp
    }
}

struct VisualMediaMonth: Equatable {
    var packedValue: Int32

    init(packedValue: Int32) {
        self.packedValue = packedValue
    }

    init(localTimestamp: Int32) {
        var time: time_t = time_t(localTimestamp)
        var timeinfo: tm = tm()
        gmtime_r(&time, &timeinfo)

        let year = UInt32(timeinfo.tm_year)
        let month = UInt32(timeinfo.tm_mon)

        self.packedValue = Int32(bitPattern: year | (month << 16))
    }

    var year: Int32 {
        return Int32(bitPattern: (UInt32(bitPattern: self.packedValue) >> 0) & 0xffff)
    }

    var month: Int32 {
        return Int32(bitPattern: (UInt32(bitPattern: self.packedValue) >> 16) & 0xffff)
    }
}

let visualMediaDurationFont = Font.semibold(11.0)
let visualMediaMinDurationImage: UIImage = {
    let image = generateImage(CGSize(width: 20.0, height: 20.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setFillColor(UIColor(white: 0.0, alpha: 0.5).cgColor)
        context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))
        if let image = UIImage(bundleImageName: "Chat/GridPlayIcon") {
            UIGraphicsPushContext(context)
            image.draw(in: CGRect(origin: CGPoint(x: (size.width - image.size.width) / 2.0, y: (size.height - image.size.height) / 2.0), size: image.size))
            UIGraphicsPopContext()
        }
    })
    return image!
}()

let visualMediaRightShadowImage: UIImage = {
    let baseImage = UIImage(bundleImageName: "Peer Info/MediaGridShadow")!
    let image = generateImage(baseImage.size, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        
        UIGraphicsPushContext(context)
        baseImage.draw(in: CGRect(origin: CGPoint(), size: size))
        UIGraphicsPopContext()
    })
    return image!
}()

final class VisualMediaDurationLayer: CALayer {
    override init() {
        super.init()

        self.contentsGravity = .topRight
        self.contentsScale = UIScreenScale
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func action(forKey event: String) -> CAAction? {
        return nullAction
    }

    func update(duration: Int32, isMin: Bool) {
        if isMin {
            self.contents = visualMediaMinDurationImage.cgImage
        } else {
            let string = NSAttributedString(string: stringForDuration(duration), font: visualMediaDurationFont, textColor: .white)
            let bounds = string.boundingRect(with: CGSize(width: 100.0, height: 100.0), options: .usesLineFragmentOrigin, context: nil)
            let textSize = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
            let sideInset: CGFloat = 6.0
            let verticalInset: CGFloat = 2.0
            let image = generateImage(CGSize(width: textSize.width + sideInset * 2.0, height: textSize.height + verticalInset * 2.0), rotatedContext: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                
                context.setBlendMode(.normal)
                
                context.setShadow(offset: CGSize(width: 0.0, height: 0.0), blur: 2.5, color: UIColor(rgb: 0x000000, alpha: 0.22).cgColor)
                
                UIGraphicsPushContext(context)
                string.draw(in: bounds.offsetBy(dx: sideInset, dy: verticalInset))
                UIGraphicsPopContext()
            })
            self.contents = image?.cgImage
        }
    }
}

private protocol ItemLayer: SparseItemGridLayer {
    var item: VisualMediaItem? { get set }
    var durationLayer: VisualMediaDurationLayer? { get set }
    var minFactor: CGFloat { get set }
    var selectionLayer: GridMessageSelectionLayer? { get set }
    var disposable: Disposable? { get set }

    var hasContents: Bool { get set }
    func setSpoilerContents(_ contents: Any?)
    
    func updateDuration(duration: Int32?, isLivePhoto: Bool, isMin: Bool, minFactor: CGFloat)
    func updateSelection(theme: CheckNodeTheme, isSelected: Bool?, animated: Bool)
    func updateHasSpoiler(hasSpoiler: Bool)
    
    func bind(item: VisualMediaItem)
    func unbind()
}

private final class GenericItemLayer: CALayer, ItemLayer {
    var item: VisualMediaItem?
    var livePhotoLayer: SimpleLayer?
    var durationLayer: VisualMediaDurationLayer?
    var rightShadowLayer: SimpleLayer?
    var minFactor: CGFloat = 1.0
    var selectionLayer: GridMessageSelectionLayer?
    var dustLayer: MediaDustLayer?
    var disposable: Disposable?

    var hasContents: Bool = false

    override init() {
        super.init()

        self.contentsGravity = .resize
    }
    
    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.disposable?.dispose()
    }
    
    func getContents() -> Any? {
        return self.contents
    }
    
    func setContents(_ contents: Any?) {
        if let image = contents as? UIImage {
            self.contents = image.cgImage
        }
    }
    
    func setSpoilerContents(_ contents: Any?) {
        if let image = contents as? UIImage {
            self.dustLayer?.contents = image.cgImage
        }
    }

    override func action(forKey event: String) -> CAAction? {
        return nullAction
    }

    func bind(item: VisualMediaItem) {
        self.item = item
    }

    func updateDuration(duration: Int32?, isLivePhoto: Bool, isMin: Bool, minFactor: CGFloat) {
        self.minFactor = minFactor

        if isLivePhoto && !isMin {
            if let _ = self.livePhotoLayer {
                
            } else {
                let livePhotoLayer = SimpleLayer()
                livePhotoLayer.contentsGravity = .topLeft
                livePhotoLayer.contentsScale = UIScreenScale
                livePhotoLayer.contents = visualMediaLivePhotoImage.cgImage
                self.addSublayer(livePhotoLayer)
                livePhotoLayer.frame = CGRect(origin: CGPoint(x: 3.0, y: 3.0), size: visualMediaLivePhotoImage.size)
                livePhotoLayer.transform = CATransform3DMakeScale(minFactor, minFactor, 1.0)
                self.livePhotoLayer = livePhotoLayer
            }
        } else if let livePhotoLayer = self.livePhotoLayer {
            self.livePhotoLayer = nil
            livePhotoLayer.removeFromSuperlayer()
        }
        
        if let duration {
            if let durationLayer = self.durationLayer {
                durationLayer.update(duration: duration, isMin: isMin)
            } else {
                let durationLayer = VisualMediaDurationLayer()
                durationLayer.update(duration: duration, isMin: isMin)
                self.addSublayer(durationLayer)
                durationLayer.frame = CGRect(origin: CGPoint(x: self.bounds.width - 3.0, y: self.bounds.height - 3.0), size: CGSize())
                durationLayer.transform = CATransform3DMakeScale(minFactor, minFactor, 1.0)
                self.durationLayer = durationLayer
            }
        } else if let durationLayer = self.durationLayer {
            self.durationLayer = nil
            durationLayer.removeFromSuperlayer()
        }
        
        let size = self.bounds.size
        
        if self.durationLayer != nil {
            if self.rightShadowLayer == nil {
                let rightShadowLayer = SimpleLayer()
                self.rightShadowLayer = rightShadowLayer
                self.insertSublayer(rightShadowLayer, at: 0)
                rightShadowLayer.contents = visualMediaRightShadowImage.cgImage
                let shadowSize = CGSize(width: min(size.width, visualMediaRightShadowImage.size.width), height: min(size.height, visualMediaRightShadowImage.size.height))
                rightShadowLayer.frame = CGRect(origin: CGPoint(x: size.width - shadowSize.width, y: size.height - shadowSize.height), size: shadowSize)
            }
        } else {
            if let rightShadowLayer = self.rightShadowLayer {
                self.rightShadowLayer = nil
                rightShadowLayer.removeFromSuperlayer()
            }
        }
    }

    func updateSelection(theme: CheckNodeTheme, isSelected: Bool?, animated: Bool) {
        if let isSelected = isSelected {
            if let selectionLayer = self.selectionLayer {
                selectionLayer.updateSelected(isSelected, animated: animated)
            } else {
                let selectionLayer = GridMessageSelectionLayer(theme: theme)
                selectionLayer.updateSelected(isSelected, animated: false)
                self.selectionLayer = selectionLayer
                self.addSublayer(selectionLayer)
                if !self.bounds.isEmpty {
                    selectionLayer.frame = CGRect(origin: CGPoint(), size: self.bounds.size)
                    selectionLayer.updateLayout(size: self.bounds.size)
                    if animated {
                        selectionLayer.animateIn()
                    }
                }
            }
        } else if let selectionLayer = self.selectionLayer {
            self.selectionLayer = nil
            if animated {
                selectionLayer.animateOut { [weak selectionLayer] in
                    selectionLayer?.removeFromSuperlayer()
                }
            } else {
                selectionLayer.removeFromSuperlayer()
            }
        }
    }
    
    func updateHasSpoiler(hasSpoiler: Bool) {
        if hasSpoiler {
            if let _ = self.dustLayer {
            } else {
                let dustLayer = MediaDustLayer()
                self.dustLayer = dustLayer
                self.addSublayer(dustLayer)
                if !self.bounds.isEmpty {
                    dustLayer.frame = CGRect(origin: CGPoint(), size: self.bounds.size)
                    dustLayer.updateLayout(size: self.bounds.size)
                }
            }
        } else if let dustLayer = self.dustLayer {
            self.dustLayer = nil
            dustLayer.removeFromSuperlayer()
        }
    }

    func unbind() {
        self.item = nil
    }

    func needsShimmer() -> Bool {
        return !self.hasContents
    }

    func update(size: CGSize, insets: UIEdgeInsets, displayItem: SparseItemGridDisplayItem, binding: SparseItemGridBinding, item: SparseItemGrid.Item?) {
        if let durationLayer = self.durationLayer {
            durationLayer.frame = CGRect(origin: CGPoint(x: size.width - 3.0, y: size.height - 3.0), size: CGSize())
        }
        
        if let rightShadowLayer = self.rightShadowLayer {
            let shadowSize = CGSize(width: min(size.width, visualMediaRightShadowImage.size.width), height: min(size.height, visualMediaRightShadowImage.size.height))
            rightShadowLayer.frame = CGRect(origin: CGPoint(x: size.width - shadowSize.width, y: size.height - shadowSize.height), size: shadowSize)
        }
    }
}

private final class ItemView: UIView, SparseItemGridView {
    var item: VisualMediaItem?
    var disposable: Disposable?

    var messageItem: ListMessageItem?
    var messageItemNode: ListViewItemNode?
    var interaction: ListMessageItemInteraction?
    let buttonNode: HighlightTrackingButtonNode

    override init(frame: CGRect) {
        self.buttonNode = HighlightTrackingButtonNode()

        super.init(frame: frame)

        self.addSubnode(self.buttonNode)
        self.buttonNode.addTarget(self, action: #selector(self.pressed), forControlEvents: .touchUpInside)

        self.buttonNode.highligthedChanged = { [weak self] highlighted in
            guard let strongSelf = self else {
                return
            }
            strongSelf.messageItemNode?.setHighlighted(highlighted, at: CGPoint(), animated: !highlighted)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.disposable?.dispose()
    }

    // VoiceOver: the row is one element that reads as the list row it hosts (`ListMessageNode`) and activates as its
    // tap does; the full-size button around that row would otherwise be an unlabelled element hiding it.
    override var isAccessibilityElement: Bool {
        get {
            return self.messageItemNode != nil
        } set(value) {
        }
    }
    
    override var accessibilityLabel: String? {
        get {
            return self.messageItemNode?.accessibilityLabel
        } set(value) {
        }
    }
    
    override var accessibilityValue: String? {
        get {
            return self.messageItemNode?.accessibilityValue
        } set(value) {
        }
    }
    
    override var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits: UIAccessibilityTraits = self.messageItemNode?.accessibilityTraits ?? .button
            if let messageItem = self.messageItem, case .selectable(true, _) = messageItem.selection {
                traits.insert(.selected)
            }
            return traits
        } set(value) {
        }
    }
    
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            return self.messageItemNode?.view.accessibilityCustomActions
        } set(value) {
        }
    }
    
    override func accessibilityActivate() -> Bool {
        guard self.messageItemNode != nil else {
            return false
        }
        self.pressed()
        return true
    }
    
    var accessibilityFocused: ((UIView) -> Void)?
    
    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        self.accessibilityFocused?(self)
    }
    
    @objc func pressed() {
        guard let itemNode = self.messageItemNode else {
            return
        }

        if let item = self.item, let messageItem = self.messageItem, let itemNode = itemNode as? ListMessageFileItemNode {
            if case let .selectable(selected, _) = messageItem.selection {
                self.interaction?.toggleMessagesSelection([item.message.id], !selected)
            } else {
                itemNode.activateMedia()
            }
        }
    }

    func bind(
        item: VisualMediaItem,
        presentationData: ChatPresentationData,
        context: AccountContext,
        chatLocation: ChatLocation,
        interaction: ListMessageItemInteraction,
        isSelected: Bool?,
        size: CGSize,
        insets: UIEdgeInsets,
        tintsText: Bool,
        baseTheme: PresentationTheme?,
        tintTransition: ComponentTransition?
    ) {
        self.item = item
        self.interaction = interaction

        let messageItem = ListMessageItem(
            presentationData: presentationData,
            context: context,
            chatLocation: chatLocation,
            interaction: interaction,
            message: item.message._asMessage(),
            selection: isSelected.flatMap { isSelected in
                return .selectable(selected: isSelected, num: nil)
            } ?? .none,
            displayHeader: false
        )
        // v2: the row's colours animate as layer properties on a theme change (`ListMessageItem.tintsText`).
        messageItem.tintsText = tintsText
        messageItem.baseTheme = baseTheme
        self.messageItem = messageItem

        let messageItemNode: ListViewItemNode
        if let current = self.messageItemNode {
            messageItemNode = current
            if let tintTransition {
                (current as? ListMessageFileItemNode)?.pendingTintTransition = tintTransition
            }
            messageItem.updateNode(async: { f in f() }, node: { return current }, params: ListViewItemLayoutParams(width: size.width, leftInset: insets.left, rightInset: insets.right, availableHeight: 0.0), neighbors: .none, animation: .System(duration: 0.2, transition: ControlledTransition(duration: 0.2, curve: .spring, interactive: false)), completion: { layout, apply in
                current.contentSize = layout.contentSize
                current.insets = layout.insets

                apply(ListViewItemApply())
            })
        } else {
            var itemNode: ListViewItemNode?
            messageItem.nodeConfiguredForParams(async: { f in f() }, params: ListViewItemLayoutParams(width: size.width, leftInset: insets.left, rightInset: insets.right, availableHeight: 0.0), synchronousLoads: false, neighbors: .none, completion: { node, apply in
                itemNode = node
                apply().1(ListViewItemApply())
            })
            messageItemNode = itemNode!
            self.messageItemNode = messageItemNode
            self.buttonNode.addSubnode(messageItemNode)
        }
        messageItemNode.visibility = .visible(1.0, .infinite)
        
        messageItemNode.frame = CGRect(origin: CGPoint(), size: size)
        self.buttonNode.frame = CGRect(origin: CGPoint(), size: size)
    }
    
    func unbind() {
        self.item = nil
    }

    func needsShimmer() -> Bool {
        return false
    }

    func update(size: CGSize, insets: UIEdgeInsets) {
        if let messageItem = self.messageItem, let messageItemNode = self.messageItemNode {
            messageItem.updateNode(async: { f in f() }, node: { return messageItemNode }, params: ListViewItemLayoutParams(width: size.width, leftInset: insets.left, rightInset: insets.right, availableHeight: 0.0), neighbors: .none, animation: .System(duration: 0.2, transition: ControlledTransition(duration: 0.2, curve: .spring, interactive: false)), completion: { layout, apply in
                messageItemNode.contentSize = layout.contentSize
                messageItemNode.insets = layout.insets

                apply(ListViewItemApply())
            })
            
            messageItemNode.frame = CGRect(origin: CGPoint(), size: size)
            self.buttonNode.frame = CGRect(origin: CGPoint(), size: size)
        }
    }
}

protocol ListShimmerLayerImageProvider: AnyObject {
    func getListShimmerImage(height: CGFloat) -> UIImage
    func getSeparatorColor() -> UIColor
}

private final class ListShimmerLayer: CALayer, SparseItemGridShimmerLayer {
    final class OverlayLayer: CALayer {
        override func action(forKey event: String) -> CAAction? {
            return nullAction
        }
    }

    let imageProvider: ListShimmerLayerImageProvider
    let shimmerOverlay: OverlayLayer
    let separatorLayer: OverlayLayer

    private var validHeight: CGFloat?

    init(imageProvider: ListShimmerLayerImageProvider) {
        self.imageProvider = imageProvider
        self.shimmerOverlay = OverlayLayer()
        self.separatorLayer = OverlayLayer()

        super.init()

        self.addSublayer(self.shimmerOverlay)
        self.addSublayer(self.separatorLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func action(forKey event: String) -> CAAction? {
        return nullAction
    }

    func update(size: CGSize) {
        if self.validHeight != size.height {
            self.validHeight = size.height
            ASDisplayNodeSetResizableContents(self.shimmerOverlay, self.imageProvider.getListShimmerImage(height: size.height))
            self.separatorLayer.backgroundColor = self.imageProvider.getSeparatorColor().cgColor
        }
        self.shimmerOverlay.frame = CGRect(origin: CGPoint(), size: size)
        self.separatorLayer.frame = CGRect(origin: CGPoint(x: 65.0, y: size.height - UIScreenPixel), size: CGSize(width: size.width - 65.0, height: UIScreenPixel))
    }
}

private final class SparseItemGridBindingImpl: SparseItemGridBinding, ListShimmerLayerImageProvider {
    let context: AccountContext
    let chatLocation: ChatLocation
    let directMediaImageCache: DirectMediaImageCache
    let captureProtected: Bool
    var strings: PresentationStrings
    let useListItems: Bool
    let roundListThumbnails: Bool
    let listItemInteraction: ListMessageItemInteraction
    let chatControllerInteraction: ChatControllerInteraction
    var chatPresentationData: ChatPresentationData
    var checkNodeTheme: CheckNodeTheme
    /// v2 (`PeerInfoVisualMediaPaneNode.followsLayoutPresentationData`): the list rows' colours animate as layer
    /// properties (`ListMessageItem.tintsText`), drawn once in the theme of every look (`baseTheme`).
    var tintsListItems = false
    var baseTheme: (() -> PresentationTheme?)?

    var loadHoleImpl: ((SparseItemGrid.HoleAnchor, SparseItemGrid.HoleLocation) -> Signal<Never, NoError>)?
    var onTapImpl: ((VisualMediaItem) -> Void)?
    var onTagTapImpl: (() -> Void)?
    var didScrollImpl: (() -> Void)?
    var coveringInsetOffsetUpdatedImpl: ((ContainedViewLayoutTransition) -> Void)?
    var scrollingOffsetUpdatedImpl: ((ContainedViewLayoutTransition) -> Void)?
    var onBeginFastScrollingImpl: (() -> Void)?
    var getShimmerColorsImpl: (() -> SparseItemGrid.ShimmerColors)?
    var updateShimmerLayersImpl: ((SparseItemGridDisplayItem) -> Void)?
    
    var revealedSpoilerMessageIds = Set<EngineMessage.Id>()

    private var shimmerImages: [CGFloat: UIImage] = [:]

    init(context: AccountContext, chatLocation: ChatLocation, useListItems: Bool, roundListThumbnails: Bool, listItemInteraction: ListMessageItemInteraction, chatControllerInteraction: ChatControllerInteraction, directMediaImageCache: DirectMediaImageCache, captureProtected: Bool) {
        self.context = context
        self.chatLocation = chatLocation
        self.useListItems = useListItems
        self.roundListThumbnails = roundListThumbnails
        self.listItemInteraction = listItemInteraction
        self.chatControllerInteraction = chatControllerInteraction
        self.directMediaImageCache = directMediaImageCache
        self.captureProtected = false //captureProtected

        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        self.strings = presentationData.strings

        let themeData = ChatPresentationThemeData(theme: presentationData.theme, wallpaper: presentationData.chatWallpaper)
        self.chatPresentationData = ChatPresentationData(theme: themeData, fontSize: presentationData.chatFontSize, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, disableAnimations: true, largeEmoji: presentationData.largeEmoji, chatBubbleCorners: presentationData.chatBubbleCorners, animatedEmojiScale: 1.0)

        self.checkNodeTheme = CheckNodeTheme(theme: presentationData.theme, style: .overlay, hasInset: true)
    }

    func clearListPlaceholders() {
        self.shimmerImages.removeAll()
    }

    func updatePresentationData(presentationData: PresentationData) {
        self.strings = presentationData.strings

        let themeData = ChatPresentationThemeData(theme: presentationData.theme, wallpaper: presentationData.chatWallpaper)
        self.chatPresentationData = ChatPresentationData(theme: themeData, fontSize: presentationData.chatFontSize, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, disableAnimations: true, largeEmoji: presentationData.largeEmoji, chatBubbleCorners: presentationData.chatBubbleCorners, animatedEmojiScale: 1.0)

        self.checkNodeTheme = CheckNodeTheme(theme: presentationData.theme, style: .overlay, hasInset: true)
    }

    func getListShimmerImage(height: CGFloat) -> UIImage {
        if let image = self.shimmerImages[height] {
            return image
        } else {
            let fakeFile = TelegramMediaFile(
                fileId: EngineMedia.Id(namespace: 0, id: 1),
                partialReference: nil,
                resource: EmptyMediaResource(),
                previewRepresentations: [],
                videoThumbnails: [],
                immediateThumbnailData: nil,
                mimeType: "image/jpeg",
                size: nil,
                attributes: [.FileName(fileName: "file")],
                alternativeRepresentations: []
            )
            let fakeMessage = EngineMessage(
                stableId: 1,
                stableVersion: 1,
                id: EngineMessage.Id(peerId: EnginePeer.Id(namespace: EnginePeer.Id.Namespace._internalFromInt32Value(0), id: EnginePeer.Id.Id._internalFromInt64Value(1)), namespace: 0, id: 1),
                globallyUniqueId: nil,
                groupingKey: nil,
                groupInfo: nil,
                threadId: nil,
                timestamp: 1, flags: [],
                tags: [],
                globalTags: [],
                localTags: [],
                customTags: [],
                forwardInfo: nil,
                author: nil,
                text: "",
                attributes: [],
                media: [.file(fakeFile)],
                peers: [:],
                associatedMessages: [:],
                associatedMessageIds: [],
                associatedMedia: [:],
                associatedThreadInfo: nil,
                associatedStories: [:]
            )
            let messageItem = ListMessageItem(
                presentationData: self.chatPresentationData,
                context: self.context,
                chatLocation: self.chatLocation,
                interaction: self.listItemInteraction,
                message: fakeMessage._asMessage(),
                selection: .none,
                displayHeader: false
            )

            var itemNode: ListViewItemNode?
            messageItem.nodeConfiguredForParams(async: { f in f() }, params: ListViewItemLayoutParams(width: 400.0, leftInset: 0.0, rightInset: 0.0, availableHeight: 0.0), synchronousLoads: false, neighbors: .none, completion: { node, apply in
                itemNode = node
                apply().1(ListViewItemApply())
            })

            guard let fileItemNode = itemNode as? ListMessageFileItemNode else {
                return UIImage()
            }

            let image = generateImage(CGSize(width: 320.0, height: height), rotatedContext: { size, context in
                UIGraphicsPushContext(context)

                context.setFillColor(self.chatPresentationData.theme.theme.list.plainBackgroundColor.cgColor)
                context.fill(CGRect(origin: CGPoint(), size: size))

                context.setBlendMode(.copy)
                context.setFillColor(UIColor.clear.cgColor)

                func fillRoundedRect(rect: CGRect, radius: CGFloat) {
                    UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight, .bottomLeft, .bottomRight], cornerRadii: CGSize(width: radius, height: radius)).fill()
                }

                let lineHeight: CGFloat = 8.0
                let titleOrigin = CGPoint(x: fileItemNode.titleNode.frame.minX, y: fileItemNode.titleNode.frame.midY)
                let dateOrigin = CGPoint(x: fileItemNode.descriptionNode.frame.minX, y: fileItemNode.descriptionNode.frame.midY)

                fillRoundedRect(rect: CGRect(origin: CGPoint(x: titleOrigin.x, y: titleOrigin.y - lineHeight / 2.0), size: CGSize(width: 160.0, height: lineHeight)), radius: lineHeight / 2.0)
                fillRoundedRect(rect: CGRect(origin: CGPoint(x: dateOrigin.x, y: dateOrigin.y - lineHeight / 2.0), size: CGSize(width: 220.0, height: lineHeight)), radius: lineHeight / 2.0)

                if self.roundListThumbnails {
                    context.fillEllipse(in: fileItemNode.extensionIconNode.frame)
                } else {
                    fillRoundedRect(rect: fileItemNode.extensionIconNode.frame, radius: 6.0)
                }

                UIGraphicsPopContext()
            })!.stretchableImage(withLeftCapWidth: 299, topCapHeight: 0)
            self.shimmerImages[height] = image
            return image
        }
    }

    func getSeparatorColor() -> UIColor {
        return self.chatPresentationData.theme.theme.list.itemPlainSeparatorColor
    }

    func createLayer(item: SparseItemGrid.Item) -> SparseItemGridLayer? {
        if self.useListItems {
            return nil
        }
        if self.captureProtected {
            let layer = GenericItemLayer()
            setLayerDisableScreenshots(layer, true)
            return layer
        } else {
            return GenericItemLayer()
        }
    }

    func createView() -> SparseItemGridView? {
        if !self.useListItems {
            return nil
        }
        let view = ItemView()
        view.accessibilityFocused = { [weak self] view in
            self?.accessibilityViewFocusedImpl?(view)
        }
        return view
    }
    
    var accessibilityViewFocusedImpl: ((UIView) -> Void)?

    func createShimmerLayer() -> SparseItemGridShimmerLayer? {
        if self.useListItems {
            let layer = ListShimmerLayer(imageProvider: self)
            return layer
        }
        return nil
    }

    private static let widthSpecs: ([Int], [Int]) = {
        let list: [(Int, Int)] = [
            (50, 64),
            (100, 150),
            (140, 200),
            (Int.max, 280)
        ]
        return (list.map(\.0), list.map(\.1))
    }()

    func bindLayers(items: [SparseItemGrid.Item], layers: [SparseItemGridDisplayItem], size: CGSize, insets: UIEdgeInsets, synchronous: SparseItemGrid.Synchronous) {
        for i in 0 ..< items.count {
            guard let item = items[i] as? VisualMediaItem else {
                continue
            }

            let displayItem = layers[i]

            if self.useListItems {
                guard let view = displayItem.view as? ItemView else {
                    continue
                }
                view.bind(
                    item: item,
                    presentationData: chatPresentationData,
                    context: self.context,
                    chatLocation: self.chatLocation,
                    interaction: self.listItemInteraction,
                    isSelected: self.chatControllerInteraction.selectionState?.selectedIds.contains(item.message.id),
                    size: CGSize(width: size.width, height: view.bounds.height),
                    insets: insets,
                    tintsText: self.tintsListItems,
                    baseTheme: self.baseTheme?(),
                    tintTransition: nil
                )
            } else {
                guard let layer = displayItem.layer as? ItemLayer else {
                    continue
                }
                if layer.bounds.isEmpty {
                    continue
                }

                var imageWidthSpec: Int = SparseItemGridBindingImpl.widthSpecs.1[0]
                for i in 0 ..< SparseItemGridBindingImpl.widthSpecs.0.count {
                    if Int(layer.bounds.width) <= SparseItemGridBindingImpl.widthSpecs.0[i] {
                        imageWidthSpec = SparseItemGridBindingImpl.widthSpecs.1[i]
                        break
                    }
                }

                let message = item.message._asMessage()
                var hasSpoiler = message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) && !self.revealedSpoilerMessageIds.contains(message.id)
                if message.isSensitiveContent(platform: "ios", contentSettings: self.context.currentContentSettings.with { $0 }) {
                    hasSpoiler = true
                }
                layer.updateHasSpoiler(hasSpoiler: hasSpoiler)
                
                var selectedMedia: EngineMedia?
                for media in message.effectiveMedia {
                    if let image = media as? TelegramMediaImage {
                        selectedMedia = .image(image)
                        break
                    } else if let file = media as? TelegramMediaFile {
                        if let cover = file.videoCover {
                            selectedMedia = .image(cover)
                        } else {
                            selectedMedia = .file(file)
                        }
                        break
                    }
                }

                if let selectedMedia = selectedMedia?._asMedia() {
                    if let result = directMediaImageCache.getImage(message: message, media: selectedMedia, width: imageWidthSpec, possibleWidths: SparseItemGridBindingImpl.widthSpecs.1, includeBlurred: hasSpoiler, synchronous: synchronous == .full) {
                        if let image = result.image {
                            layer.setContents(image)
                            switch synchronous {
                            case .none:
                                layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2, completion: { [weak self, weak layer, weak displayItem] _ in
                                    layer?.hasContents = true
                                    if let displayItem = displayItem {
                                        self?.updateShimmerLayersImpl?(displayItem)
                                    }
                                })
                            default:
                                layer.hasContents = true
                            }
                        }
                        if let image = result.blurredImage {
                            layer.setSpoilerContents(image)
                        }
                        if let loadSignal = result.loadSignal {
                            layer.disposable?.dispose()
                            let startTimestamp = CFAbsoluteTimeGetCurrent()
                            layer.disposable = (loadSignal
                            |> deliverOnMainQueue).start(next: { [weak self, weak layer, weak displayItem] image in
                                guard let layer = layer else {
                                    return
                                }
                                let deltaTime = CFAbsoluteTimeGetCurrent() - startTimestamp
                                let synchronousValue: Bool
                                switch synchronous {
                                case .none, .full:
                                    synchronousValue = false
                                case .semi:
                                    synchronousValue = deltaTime < 0.1
                                }

                                if let contents = layer.getContents(), !synchronousValue {
                                    let copyLayer = GenericItemLayer()
                                    copyLayer.contents = contents
                                    copyLayer.contentsRect = layer.contentsRect
                                    copyLayer.frame = layer.bounds
                                    if let durationLayer = layer.durationLayer {
                                        layer.insertSublayer(copyLayer, below: durationLayer)
                                    } else {
                                        layer.addSublayer(copyLayer)
                                    }
                                    copyLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak copyLayer] _ in
                                        copyLayer?.removeFromSuperlayer()
                                    })

                                    layer.setContents(image)
                                    layer.hasContents = true
                                    if let displayItem = displayItem {
                                        self?.updateShimmerLayersImpl?(displayItem)
                                    }
                                } else {
                                    layer.setContents(image)

                                    if !synchronousValue {
                                        layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2, completion: { [weak layer] _ in
                                            layer?.hasContents = true
                                            if let displayItem = displayItem {
                                                self?.updateShimmerLayersImpl?(displayItem)
                                            }
                                        })
                                    } else {
                                        layer.hasContents = true
                                        if let displayItem = displayItem {
                                            self?.updateShimmerLayersImpl?(displayItem)
                                        }
                                    }
                                }
                            })
                        }
                    }

                    var duration: Int32?
                    var isLivePhoto = false
                    var isMin: Bool = false
                    if let image = selectedMedia as? TelegramMediaImage, let _ = image.video {
                        isLivePhoto = true
                    } else if let file = selectedMedia as? TelegramMediaFile, !file.isAnimated {
                        duration = file.duration.flatMap { Int32(floor($0)) }
                        isMin = layer.bounds.width < 80.0
                    }
                    layer.updateDuration(duration: duration, isLivePhoto: isLivePhoto, isMin: isMin, minFactor: min(1.0, layer.bounds.height / 74.0))
                }

                if let selectionState = self.chatControllerInteraction.selectionState {
                    layer.updateSelection(theme: self.checkNodeTheme, isSelected: selectionState.selectedIds.contains(message.id), animated: false)
                } else {
                    layer.updateSelection(theme: self.checkNodeTheme, isSelected: nil, animated: false)
                }
                
                layer.bind(item: item)
            }
        }
    }

    func unbindLayer(layer: SparseItemGridLayer) {
        guard let layer = layer as? ItemLayer else {
            return
        }
        layer.unbind()
    }

    func scrollerTextForTag(tag: Int32) -> String? {
        let month = VisualMediaMonth(packedValue: tag)
        return stringForMonth(strings: self.strings, month: month.month, ofYear: month.year)
    }

    func loadHole(anchor: SparseItemGrid.HoleAnchor, at location: SparseItemGrid.HoleLocation) -> Signal<Never, NoError> {
        if let loadHoleImpl = self.loadHoleImpl {
            return loadHoleImpl(anchor, location)
        } else {
            return .never()
        }
    }
    
    func reorderIfPossible(item: SparseItemGrid.Item, toIndex: Int) {
    }

    func onTap(item: SparseItemGrid.Item, itemLayer: CALayer, point: CGPoint) {
        guard let item = item as? VisualMediaItem else {
            return
        }
        self.onTapImpl?(item)
    }
    
    var accessibilityContextActionImpl: ((VisualMediaItem, CALayer) -> Bool)?
    
    /// VoiceOver: a tile reads its kind (the same words the chat list uses for media), then a video's duration (the
    /// tile shows it) and the date; selection is `.selected`; the long-press menu is "More" while the gesture is on (grid mode).
    func accessibilityItem(item: SparseItemGrid.Item) -> SparseItemGrid.AccessibilityItem? {
        guard let item = item as? VisualMediaItem else {
            return nil
        }
        let message = item.message._asMessage()
        let (label, value) = visualMediaAccessibilityText(message: item.message, strings: self.strings, dateTimeFormat: self.chatPresentationData.dateTimeFormat)
        var traits: UIAccessibilityTraits = .button
        if let selectionState = self.chatControllerInteraction.selectionState, selectionState.selectedIds.contains(message.id) {
            traits.insert(.selected)
        }
        return SparseItemGrid.AccessibilityItem(label: label, value: value, traits: traits, contextActionName: self.useListItems ? nil : self.strings.Common_More)
    }
    
    func accessibilityPerformContextAction(item: SparseItemGrid.Item, itemLayer: CALayer) -> Bool {
        guard let item = item as? VisualMediaItem else {
            return false
        }
        return self.accessibilityContextActionImpl?(item, itemLayer) ?? false
    }

    func onTagTap() {
        self.onTagTapImpl?()
    }

    func didScroll() {
        self.didScrollImpl?()
    }

    func coveringInsetOffsetUpdated(transition: ContainedViewLayoutTransition) {
        self.coveringInsetOffsetUpdatedImpl?(transition)
    }
    
    func scrollingOffsetUpdated(transition: ContainedViewLayoutTransition) {
        self.scrollingOffsetUpdatedImpl?(transition)
    }

    func onBeginFastScrolling() {
        self.onBeginFastScrollingImpl?()
    }

    func getShimmerColors() -> SparseItemGrid.ShimmerColors {
        if let getShimmerColorsImpl = self.getShimmerColorsImpl {
            return getShimmerColorsImpl()
        } else {
            return SparseItemGrid.ShimmerColors(background: 0xffffff, foreground: 0xffffff)
        }
    }
}

func tagMaskForType(_ type: PeerInfoVisualMediaPaneNode.ContentType) -> EngineMessage.Tags {
    switch type {
    case .photoOrVideo:
        return .photoOrVideo
    case .photo:
        return .photo
    case .video:
        return .video
    case .gifs:
        return .gif
    case .files:
        return .file
    case .voiceAndVideoMessages:
        return .voiceOrInstantVideo
    case .music:
        return .music
    }
}

public protocol PeerInfoScreenNodeProtocol: AnyObject {
    func displaySharedMediaFastScrollingTooltip()
}

private final class VisualMediaGridAccessibilityElement: UIAccessibilityElement {
    var activate: () -> Bool = {
        return false
    }
    var openContextMenu: () -> Bool = {
        return false
    }

    override init(accessibilityContainer container: Any) {
        super.init(accessibilityContainer: container)
    }

    override func accessibilityActivate() -> Bool {
        return self.activate()
    }

    @objc func accessibilityOpenContextMenu(_ action: UIAccessibilityCustomAction) -> Bool {
        return self.openContextMenu()
    }
}

public final class PeerInfoVisualMediaPaneNode: ASDisplayNode, PeerInfoPaneNode, PeerInfoIslandPane, ASScrollViewDelegate, ASGestureRecognizerDelegate {
    public enum ContentType {
        case photoOrVideo
        case photo
        case video
        case gifs
        case files
        case voiceAndVideoMessages
        case music
    }

    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let chatLocation: ChatLocation
    private let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>
    private let chatControllerInteraction: ChatControllerInteraction
    public private(set) var contentType: ContentType
    private var contentTypePromise: ValuePromise<ContentType>
    
    public weak var parentController: ViewController?

    private let contextGestureContainerNode: ContextControllerSourceNode
    private let itemGrid: SparseItemGrid
    private let itemGridBinding: SparseItemGridBindingImpl
    private var gridAccessibilityElements: [EngineMessage.Id: VisualMediaGridAccessibilityElement] = [:]
    private let listBackgroundView: UIImageView
    /// v2's coloured profile: the island showing the profile's card colours (a portal), over `listBackgroundView`.
    private let islandView = PeerInfoIslandView(cornerRadius: 26.0)
    /// v2: the page's colour around the island (`PeerInfoIslandPane.updateIslandMaskColor`).
    private var islandMaskColor: UIColor?
    private let listMaskView: UIImageView
    /// The list background with its island, and the corner masks above the grid, follow the content: each rides it in a
    /// content motion mirror (`SparseItemGrid.addContentMotionMirror`), at its place among the pane's views, framed at
    /// the content's rect with the grid at offset 0.
    private let listBackgroundMirror = SparseItemGridContentMirrorView()
    private let listMaskMirror = SparseItemGridContentMirrorView()
    private let directMediaImageCache: DirectMediaImageCache
    private var items: SparseItemGrid.Items?
    private var didUpdateItemsOnce: Bool = false
    private var initialMessageIndex: EngineMessage.Index?

    private var isDeceleratingAfterTracking = false
    
    private var _itemInteraction: VisualMediaItemInteraction?
    private var itemInteraction: VisualMediaItemInteraction {
        return self._itemInteraction!
    }
    
    private var currentParams: (size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData)?
    
    private let ready = Promise<Bool>()
    private var didSetReady: Bool = false
    public var isReady: Signal<Bool, NoError> {
        return self.ready.get()
    }

    private let statusPromise = Promise<PeerInfoStatusData?>(nil)
    public var status: Signal<PeerInfoStatusData?, NoError> {
        self.statusPromise.get()
    }

    public var tabBarOffsetUpdated: ((ContainedViewLayoutTransition) -> Void)?
    public var tabBarOffset: CGFloat {
        return self.itemGrid.coveringInsetOffset
    }
        
    private let listDisposable = MetaDisposable()
    private var hiddenMediaDisposable: Disposable?
    
    private var numberOfItemsToRequest: Int = 50
    private var isRequestingView: Bool = false
    private var isFirstHistoryView: Bool = true
    
    private var decelerationAnimator: ConstantDisplayLinkAnimator?
    
    private var animationTimer: SwiftSignalKit.Timer?

    public private(set) var calendarSource: SparseMessageCalendar?
    private var listSource: SparseMessageList

    public var openCurrentDate: (() -> Void)?
    public var paneDidScroll: (() -> Void)?
    /// Brings a rect of the pane on screen (the profile scrolls the pane up). Used for VoiceOver focus.
    public var ensureRectVisible: ((UIView, CGRect) -> Void)?

    private let stateTag: EngineMessage.Tags
    private var storedStateDisposable: Disposable?

    private weak var currentGestureItem: SparseItemGridDisplayItem?

    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    /// v2: the theme comes with each layout (`update(…presentationData:…)`, the profile's colours) instead of the app's,
    /// and a change applied by an animated layout animates. Set before the first layout.
    public var followsLayoutPresentationData = false {
        didSet {
            self.itemGridBinding.tintsListItems = self.followsLayoutPresentationData
        }
    }
    /// v2: the theme every look derives from (`PeerInfoPaneContainerNode.paneBaseTheme`), for what a list row draws once.
    public var baseTheme: (() -> PresentationTheme?)? {
        didSet {
            self.itemGridBinding.baseTheme = self.baseTheme
        }
    }
    /// The layout's presentation data last applied (`followsLayoutPresentationData`).
    private var appliedLayoutPresentationData: PresentationData?
        
    public init(context: AccountContext, chatControllerInteraction: ChatControllerInteraction, peerId: EnginePeer.Id, chatLocation: ChatLocation, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>, contentType: ContentType, captureProtected: Bool, initialFocusMessageIndex: EngineMessage.Index?) {
        self.context = context
        self.peerId = peerId
        self.chatLocation = chatLocation
        self.chatLocationContextHolder = chatLocationContextHolder
        self.chatControllerInteraction = chatControllerInteraction
        self.contentType = contentType
        self.contentTypePromise = ValuePromise<ContentType>(contentType)
        self.stateTag = tagMaskForType(contentType)
        self.initialMessageIndex = initialFocusMessageIndex

        self.presentationData = self.context.sharedContext.currentPresentationData.with { $0 }

        self.contextGestureContainerNode = ContextControllerSourceNode()
        self.itemGrid = SparseItemGrid(theme: self.presentationData.theme)
        self.directMediaImageCache = DirectMediaImageCache(account: context.account)

        let useListItems: Bool
        let roundListThumbnails: Bool
        if case .voiceAndVideoMessages = contentType {
            roundListThumbnails = true
        } else {
            roundListThumbnails = false
        }
        switch contentType {
        case .files, .voiceAndVideoMessages, .music:
            useListItems = true
        default:
            useListItems = false
        }

        let listItemInteraction = ListMessageItemInteraction(
            openMessage: { message, mode in
                return chatControllerInteraction.openMessage(message, OpenMessageParams(mode: mode))
            },
            openMessageContextMenu: { message, bool, node, rect, gesture in
                chatControllerInteraction.openMessageContextMenu(message, bool, node, rect, gesture, nil)
            },
            toggleMediaPlayback: nil,
            toggleMessagesSelection: { messageId, selected in
                chatControllerInteraction.toggleMessagesSelection(messageId, selected)
            },
            openUrl: { url, concealed, external, message in
                chatControllerInteraction.openUrl(ChatControllerInteraction.OpenUrl(url: url, concealed: concealed, external: external, message: message, progress: Promise()))
            },
            openInstantPage: { message, data in
                chatControllerInteraction.openInstantPage(message, data)
            },
            longTap: { action, message in
                chatControllerInteraction.longTap(action, ChatControllerInteraction.LongTapParams(message: message))
            },
            getHiddenMedia: {
                return chatControllerInteraction.hiddenMedia
            }
        )

        self.itemGridBinding = SparseItemGridBindingImpl(
            context: context,
            chatLocation: .peer(id: peerId),
            useListItems: useListItems,
            roundListThumbnails: roundListThumbnails,
            listItemInteraction: listItemInteraction,
            chatControllerInteraction: chatControllerInteraction,
            directMediaImageCache: self.directMediaImageCache,
            captureProtected: captureProtected
        )
        
        var threadId: Int64?
        if case let .replyThread(message) = chatLocation {
            threadId = message.threadId
        }

        self.listSource = self.context.engine.messages.sparseMessageList(peerId: self.peerId, threadId: threadId, tag: tagMaskForType(self.contentType), initialMessageIndex: initialFocusMessageIndex)
        if threadId == nil {
            switch contentType {
            case .photoOrVideo, .photo, .video:
                self.calendarSource = self.context.engine.messages.sparseMessageCalendar(peerId: self.peerId, threadId: threadId, tag: tagMaskForType(self.contentType), displayMedia: true)
            default:
                self.calendarSource = nil
            }
        } else {
            self.calendarSource = nil
        }
        
        self.listBackgroundView = UIImageView()
        self.listBackgroundView.image = generateStretchableFilledCircleImage(diameter: 26.0 * 2.0, color: .white)?.withRenderingMode(.alwaysTemplate)
        self.listMaskView = UIImageView()
        // The rounded list background and its mask are decoration.
        self.listBackgroundView.accessibilityElementsHidden = true
        self.listMaskView.accessibilityElementsHidden = true
        self.listMaskView.image = generateImage(CGSize(width: 16.0 + 26.0 * 2.0 + 16.0, height: 26.0 * 2.0), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor.clear.cgColor)
            context.setBlendMode(.copy)
            context.fillEllipse(in: CGRect(origin: CGPoint(x: 16.0, y: 0.0), size: CGSize(width: 26.0 * 2.0, height: 26.0 * 2.0)))
        })?.stretchableImage(withLeftCapWidth: 16 + 26, topCapHeight: 26).withRenderingMode(.alwaysTemplate)
        self.listMaskView.image = nil
        self.listBackgroundView.isHidden = true
        self.listMaskView.isHidden = true

        super.init()

        if self.initialMessageIndex != nil {
            self.didSetReady = true
            self.ready.set(.single(true))
        }

        let _ = (ApplicationSpecificNotice.getSharedMediaScrollingTooltip(accountManager: context.sharedContext.accountManager)
        |> deliverOnMainQueue).start(next: { [weak self] count in
            guard let strongSelf = self else {
                return
            }
            if count < 1 {
                strongSelf.itemGrid.updateScrollingAreaTooltip(tooltip: SparseItemGridScrollingArea.DisplayTooltip(animation: "anim_infotip", text: strongSelf.itemGridBinding.chatPresentationData.strings.SharedMedia_FastScrollTooltip, completed: {
                    guard let strongSelf = self else {
                        return
                    }
                    let _ = ApplicationSpecificNotice.incrementSharedMediaScrollingTooltip(accountManager: strongSelf.context.sharedContext.accountManager, count: 1).start()
                }))
            }
        })

        self.itemGridBinding.loadHoleImpl = { [weak self] hole, location in
            guard let strongSelf = self else {
                return .never()
            }
            return strongSelf.loadHole(anchor: hole, at: location)
        }

        self.itemGridBinding.onTapImpl = { [weak self] item in
            guard let strongSelf = self else {
                return
            }
            if let selectionState = strongSelf.chatControllerInteraction.selectionState {
                var toggledValue = true
                if selectionState.selectedIds.contains(item.message.id) {
                    toggledValue = false
                }
                strongSelf.chatControllerInteraction.toggleMessagesSelection([item.message.id], toggledValue)
            } else {
                if item.message._asMessage().isSensitiveContent(platform: "ios", contentSettings: strongSelf.context.currentContentSettings.with { $0 }) {
//                    strongSelf.context.currentContentSettings.with { $0 }.ignoreContentRestrictionReasons
                } else {
                    let _ = strongSelf.chatControllerInteraction.openMessage(item.message._asMessage(), OpenMessageParams(mode: .default))
                }
            }
        }

        self.itemGridBinding.onTagTapImpl = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.openCurrentDate?()
        }

        self.itemGridBinding.didScrollImpl = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.paneDidScroll?()

            strongSelf.cancelPreviewGestures()
            strongSelf.updateGridAccessibilityElements()
        }

        self.itemGridBinding.coveringInsetOffsetUpdatedImpl = { [weak self] transition in
            guard let strongSelf = self else {
                return
            }
            strongSelf.tabBarOffsetUpdated?(transition)
        }

        self.itemGridBinding.scrollingOffsetUpdatedImpl = { [weak self] transition in
            guard let strongSelf = self else {
                return
            }
            strongSelf.updateListBackground(transition: transition)
        }

        var processedOnBeginFastScrolling = false
        self.itemGridBinding.onBeginFastScrollingImpl = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            // The tooltip points to the calendar, which a pane without one (a thread) does not
            // offer; showing it anyway would also spend the one-time notice.
            if strongSelf.calendarSource == nil {
                return
            }
            if processedOnBeginFastScrolling {
                return
            }
            processedOnBeginFastScrolling = true

            let _ = (ApplicationSpecificNotice.getSharedMediaFastScrollingTooltip(accountManager: strongSelf.context.sharedContext.accountManager)
            |> deliverOnMainQueue).start(next: { count in
                guard let strongSelf = self else {
                    return
                }
                if count < 1 {
                    let _ = ApplicationSpecificNotice.incrementSharedMediaFastScrollingTooltip(accountManager: strongSelf.context.sharedContext.accountManager).start()

                    var currentNode: ASDisplayNode = strongSelf
                    var result: PeerInfoScreenNodeProtocol?
                    while true {
                        if let currentNode = currentNode as? PeerInfoScreenNodeProtocol {
                            result = currentNode
                            break
                        } else if let supernode = currentNode.supernode {
                            currentNode = supernode
                        } else {
                            break
                        }
                    }
                    if let result = result {
                        result.displaySharedMediaFastScrollingTooltip()
                    }
                }
            })
        }

        self.itemGridBinding.getShimmerColorsImpl = { [weak self] in
            guard let strongSelf = self, let presentationData = strongSelf.currentParams?.presentationData else {
                return SparseItemGrid.ShimmerColors(background: 0xffffff, foreground: 0xffffff)
            }

            let backgroundColor = presentationData.theme.list.mediaPlaceholderColor
            let foregroundColor = presentationData.theme.list.itemBlocksBackgroundColor.withAlphaComponent(0.6)

            return SparseItemGrid.ShimmerColors(background: backgroundColor.argb, foreground: foregroundColor.argb)
        }

        self.itemGridBinding.updateShimmerLayersImpl = { [weak self] layer in
            self?.itemGrid.updateShimmerLayers(item: layer)
        }

        self._itemInteraction = VisualMediaItemInteraction(
            openMessage: { [weak self] message in
                let _ = self?.chatControllerInteraction.openMessage(message._asMessage(), OpenMessageParams(mode: .default))
            },
            openMessageContextActions: { [weak self] message, sourceNode, sourceRect, gesture in
                self?.chatControllerInteraction.openMessageContextActions(message._asMessage(), sourceNode, sourceRect, gesture)
            },
            toggleSelection: { [weak self] id, value in
                self?.chatControllerInteraction.toggleMessagesSelection([id], value)
            }
        )
        self.itemInteraction.selectedMessageIds = chatControllerInteraction.selectionState.flatMap { $0.selectedIds }

        self.contextGestureContainerNode.isGestureEnabled = !useListItems
        self.contextGestureContainerNode.addSubnode(self.itemGrid)
        self.addSubnode(self.contextGestureContainerNode)
        self.view.insertSubview(self.listBackgroundMirror, at: 0)
        self.listBackgroundMirror.addSubview(self.listBackgroundView)
        self.listBackgroundMirror.addSubview(self.islandView)
        self.view.addSubview(self.listMaskMirror)
        self.listMaskMirror.addSubview(self.listMaskView)
        self.itemGrid.addContentMotionMirror(self.listBackgroundMirror)
        self.itemGrid.addContentMotionMirror(self.listMaskMirror)

        self.contextGestureContainerNode.shouldBegin = { [weak self] point in
            guard let strongSelf = self else {
                return false
            }
            guard let item = strongSelf.itemGrid.item(at: point) else {
                return false
            }

            if let result = strongSelf.view.hitTest(point, with: nil) {
                if result.asyncdisplaykit_node is SparseItemGridScrollingArea {
                    return false
                }
            }

            strongSelf.currentGestureItem = item

            return true
        }

        self.contextGestureContainerNode.customActivationProgress = { [weak self] progress, update in
            guard let strongSelf = self, let currentGestureItem = strongSelf.currentGestureItem else {
                return
            }
            guard let itemLayer = currentGestureItem.layer else {
                return
            }

            let targetContentRect = CGRect(origin: CGPoint(), size: itemLayer.bounds.size)

            let scaleSide = itemLayer.bounds.width
            let minScale: CGFloat = max(0.7, (scaleSide - 15.0) / scaleSide)
            let currentScale = 1.0 * (1.0 - progress) + minScale * progress

            let originalCenterOffsetX: CGFloat = itemLayer.bounds.width / 2.0 - targetContentRect.midX
            let scaledCenterOffsetX: CGFloat = originalCenterOffsetX * currentScale

            let originalCenterOffsetY: CGFloat = itemLayer.bounds.height / 2.0 - targetContentRect.midY
            let scaledCenterOffsetY: CGFloat = originalCenterOffsetY * currentScale

            let scaleMidX: CGFloat = scaledCenterOffsetX - originalCenterOffsetX
            let scaleMidY: CGFloat = scaledCenterOffsetY - originalCenterOffsetY

            switch update {
            case .update:
                let sublayerTransform = CATransform3DTranslate(CATransform3DScale(CATransform3DIdentity, currentScale, currentScale, 1.0), scaleMidX, scaleMidY, 0.0)
                itemLayer.transform = sublayerTransform
            case .begin:
                let sublayerTransform = CATransform3DTranslate(CATransform3DScale(CATransform3DIdentity, currentScale, currentScale, 1.0), scaleMidX, scaleMidY, 0.0)
                itemLayer.transform = sublayerTransform
            case .ended:
                let sublayerTransform = CATransform3DTranslate(CATransform3DScale(CATransform3DIdentity, currentScale, currentScale, 1.0), scaleMidX, scaleMidY, 0.0)
                let previousTransform = itemLayer.transform
                itemLayer.transform = sublayerTransform

                itemLayer.animate(from: NSValue(caTransform3D: previousTransform), to: NSValue(caTransform3D: sublayerTransform), keyPath: "transform", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: 0.2)
            }
        }

        self.itemGrid.accessibilityItemFocused = { [weak self] rect in
            guard let self else {
                return
            }
            self.ensureRectVisible?(self.itemGrid.view, rect)
        }
        self.itemGridBinding.accessibilityViewFocusedImpl = { [weak self] view in
            self?.ensureRectVisible?(view, view.bounds)
        }
        self.itemGridBinding.accessibilityContextActionImpl = { [weak self] item, itemLayer in
            guard let self, let itemLayer = itemLayer as? ItemLayer else {
                return false
            }
            let rect = self.itemGrid.frameForItem(layer: itemLayer)
            self.chatControllerInteraction.openMessageContextActions(item.message._asMessage(), self, rect, nil)
            return true
        }
        
        self.contextGestureContainerNode.activated = { [weak self] gesture, _ in
            guard let strongSelf = self, let currentGestureItem = strongSelf.currentGestureItem else {
                return
            }
            strongSelf.currentGestureItem = nil

            guard let itemLayer = currentGestureItem.layer as? ItemLayer else {
                return
            }
            guard let message = itemLayer.item?.message else {
                return
            }
            let rect = strongSelf.itemGrid.frameForItem(layer: itemLayer)

            strongSelf.chatControllerInteraction.openMessageContextActions(message._asMessage(), strongSelf, rect, gesture)

            strongSelf.itemGrid.cancelGestures()
        }

        self.storedStateDisposable = (visualMediaStoredState(engine: context.engine, peerId: peerId, messageTag: self.stateTag)
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let strongSelf = self else {
                return
            }
            if let value = value {
                // No zoom on this pane (the user's call, 2026-11-16): it opens at the level it has stored, which it
                // keeps (the shared-media grid v2 stores 3, 5 or 15; this grid clamps to its own range).
                strongSelf.itemGrid.setZoomLevel(level: SparseItemGrid.ZoomLevel(rawValue: Int(legacyGridLevelColumns(storedColumns: value.zoomLevel))))
            }
            strongSelf.requestHistoryAroundVisiblePosition(synchronous: false, reloadAtTop: false)
        })
        
        self.hiddenMediaDisposable = context.sharedContext.mediaManager.galleryHiddenMediaManager.hiddenIds().start(next: { [weak self] ids in
            guard let strongSelf = self else {
                return
            }
            var hiddenMedia: [EngineMessage.Id: [EngineMedia]] = [:]
            for id in ids {
                if case let .chat(accountId, messageId, media) = id, accountId == strongSelf.context.account.id {
                    hiddenMedia[messageId] = [EngineMedia(media)]
                }
            }
            strongSelf.itemInteraction.hiddenMedia = hiddenMedia

            if let items = strongSelf.items {
                for item in items.items {
                    if let item = item as? VisualMediaItem {
                        if hiddenMedia[item.message.id] != nil {
                            strongSelf.itemGrid.ensureItemVisible(index: item.index)
                            break
                        }
                    }
                }
            }

            strongSelf.updateHiddenMedia()
        })
        
        /*let animationTimer = SwiftSignalKit.Timer(timeout: 0.3, repeat: true, completion: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            for (_, itemNode) in strongSelf.visibleMediaItems {
                itemNode.tick()
            }
        }, queue: .mainQueue())
        self.animationTimer = animationTimer
        animationTimer.start()*/

        self.statusPromise.set((self.contentTypePromise.get()
        |> distinctUntilChanged
        |> mapToSignal { contentType -> Signal<(ContentType, [EngineMessage.Tags: Int32]), NoError> in
            var summaries: [EngineMessage.Tags] = []
            switch contentType {
            case .photoOrVideo:
                summaries.append(.photo)
                summaries.append(.video)
            case .photo:
                summaries.append(.photo)
            case .video:
                summaries.append(.video)
            case .gifs:
                summaries.append(.gif)
            case .files:
                summaries.append(.file)
            case .voiceAndVideoMessages:
                summaries.append(.voiceOrInstantVideo)
            case .music:
                summaries.append(.music)
            }
            
            return context.engine.data.subscribe(EngineDataMap(
                summaries.map { TelegramEngine.EngineData.Item.Messages.MessageCount(peerId: peerId, threadId: chatLocation.threadId, tag: $0) }
            ))
            |> map { summaries -> (ContentType, [EngineMessage.Tags: Int32]) in
                var result: [EngineMessage.Tags: Int32] = [:]
                for (key, count) in summaries {
                    result[key.tag] = count.flatMap(Int32.init) ?? 0
                }
                return (contentType, result)
            }
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            if lhs.0 != rhs.0 {
                return false
            }
            if lhs.1 != rhs.1 {
                return false
            }
            return true
        })
        |> map { contentType, dict -> PeerInfoStatusData? in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }

            switch contentType {
            case .photoOrVideo:
                let photoCount: Int32 = dict[.photo] ?? 0
                let videoCount: Int32 = dict[.video] ?? 0

                if photoCount != 0 && videoCount != 0 {
                    return PeerInfoStatusData(text: "\(presentationData.strings.SharedMedia_PhotoCount(Int32(photoCount))), \(presentationData.strings.SharedMedia_VideoCount(Int32(videoCount)))", isActivity: false, key: .media)
                } else if photoCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_PhotoCount(Int32(photoCount)), isActivity: false, key: .media)
                } else if videoCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_VideoCount(Int32(videoCount)), isActivity: false, key: .media)
                } else {
                    return nil
                }
            case .photo:
                let photoCount: Int32 = dict[.photo] ?? 0

                if photoCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_PhotoCount(Int32(photoCount)), isActivity: false, key: .media)
                } else {
                    return nil
                }
            case .video:
                let videoCount: Int32 = dict[.video] ?? 0

                if videoCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_VideoCount(Int32(videoCount)), isActivity: false, key: .media)
                } else {
                    return nil
                }
            case .gifs:
                let gifCount: Int32 = dict[.gif] ?? 0

                if gifCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_GifCount(Int32(gifCount)), isActivity: false, key: .gifs)
                } else {
                    return nil
                }
            case .files:
                let fileCount: Int32 = dict[.file] ?? 0

                if fileCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_FileCount(Int32(fileCount)), isActivity: false, key: .files)
                } else {
                    return nil
                }
            case .voiceAndVideoMessages:
                let itemCount: Int32 = dict[.voiceOrInstantVideo] ?? 0

                if itemCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_VoiceMessageCount(Int32(itemCount)), isActivity: false, key: .voice)
                } else {
                    return nil
                }
            case .music:
                let itemCount: Int32 = dict[.music] ?? 0

                if itemCount != 0 {
                    return PeerInfoStatusData(text: presentationData.strings.SharedMedia_MusicCount(Int32(itemCount)), isActivity: false, key: .music)
                } else {
                    return nil
                }
            }
        }))

        self.presentationDataDisposable = (self.context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] presentationData in
            guard let self, !self.followsLayoutPresentationData else {
                return
            }
            self.applyPresentationData(presentationData, transition: .immediate)
        })
    }

    /// The binding, the grid and every visible item (re-bound) take `presentationData`'s theme. Under an animated
    /// transition (v2's animated theme update) each visible row's colours animate as layer properties
    /// (`ListMessageItem.tintsText`), with no cross-fade.
    private func applyPresentationData(_ presentationData: PresentationData, transition: ContainedViewLayoutTransition) {
        guard let (size, topInset, sideInset, bottomInset, _, _, _, _, _, _) = self.currentParams else {
            return
        }
        self.itemGridBinding.updatePresentationData(presentationData: presentationData)
        self.itemGrid.updatePresentationData(theme: presentationData.theme)

        var isList = false
        switch self.contentType {
        case .files, .music, .voiceAndVideoMessages:
            isList = true
        default:
            break
        }
        let listSideInset = isList ? (sideInset + 16.0) : sideInset
        self.itemGrid.forEachVisibleItem { item in
            guard let itemView = item.view as? ItemView, let item = itemView.item else {
                return
            }
            itemView.bind(
                item: item,
                presentationData: self.itemGridBinding.chatPresentationData,
                context: self.itemGridBinding.context,
                chatLocation: self.itemGridBinding.chatLocation,
                interaction: self.itemGridBinding.listItemInteraction,
                isSelected: self.chatControllerInteraction.selectionState?.selectedIds.contains(item.message.id),
                size: CGSize(width: size.width, height: itemView.bounds.height),
                insets: UIEdgeInsets(top: topInset, left: listSideInset, bottom: bottomInset, right: listSideInset),
                tintsText: self.itemGridBinding.tintsListItems,
                baseTheme: self.itemGridBinding.baseTheme?(),
                tintTransition: transition.isAnimated ? ComponentTransition(transition) : nil
            )
        }
    }
    
    deinit {
        self.listDisposable.dispose()
        self.hiddenMediaDisposable?.dispose()
        self.animationTimer?.invalidate()
        self.presentationDataDisposable?.dispose()
    }

    public func loadHole(anchor: SparseItemGrid.HoleAnchor, at location: SparseItemGrid.HoleLocation) -> Signal<Never, NoError> {
        guard let anchor = anchor as? VisualMediaHoleAnchor else {
            return .never()
        }
        let mappedDirection: SparseMessageList.LoadHoleDirection
        switch location {
        case .around:
            mappedDirection = .around
        case .toLower:
            mappedDirection = .later
        case .toUpper:
            mappedDirection = .earlier
        }
        let listSource = self.listSource
        return Signal { subscriber in
            listSource.loadHole(anchor: anchor.messageId, direction: mappedDirection, completion: {
                subscriber.putCompletion()
            })

            return EmptyDisposable
        }
    }

    public func updateContentType(contentType: ContentType) {
        if self.contentType == contentType {
            return
        }
        self.contentType = contentType
        self.contentTypePromise.set(contentType)

        self.itemGrid.hideScrollingArea()
        
        var threadId: Int64?
        if case let .replyThread(message) = chatLocation {
            threadId = message.threadId
        }

        self.listSource = self.context.engine.messages.sparseMessageList(peerId: self.peerId, threadId: threadId, tag: tagMaskForType(self.contentType))
        self.isRequestingView = false
        self.requestHistoryAroundVisiblePosition(synchronous: true, reloadAtTop: true)
    }

    public func ensureMessageIsVisible(id: EngineMessage.Id) {
    }
    
    private func requestHistoryAroundVisiblePosition(synchronous: Bool, reloadAtTop: Bool) {
        if self.isRequestingView {
            return
        }
        self.isRequestingView = true
        var firstTime = true
        var firstTimeRealData = true
        let queue = Queue()

        self.listDisposable.set((self.listSource.state
        |> deliverOn(queue)).start(next: { [weak self] list in
            let timezoneOffset = Int32(TimeZone.current.secondsFromGMT())

            var mappedItems: [SparseItemGrid.Item] = []
            var mappedHoles: [SparseItemGrid.HoleAnchor] = []
            var totalCount = list.totalCount
            if list.items.isEmpty && list.isLoading && list.totalCount == 0 {
                totalCount = 100
            } else {
                for item in list.items {
                    switch item.content {
                    case let .message(message, isLocal):
                        mappedItems.append(VisualMediaItem(index: item.index, message: EngineMessage(message), localMonthTimestamp: VisualMediaMonth(localTimestamp: message.timestamp + timezoneOffset).packedValue))
                        if !isLocal {
                            mappedHoles.append(VisualMediaHoleAnchor(index: item.index, messageId: message.id, localMonthTimestamp: VisualMediaMonth(localTimestamp: message.timestamp + timezoneOffset).packedValue))
                        }
                    case let .placeholder(id, timestamp):
                        mappedHoles.append(VisualMediaHoleAnchor(index: item.index, messageId: id, localMonthTimestamp: VisualMediaMonth(localTimestamp: timestamp + timezoneOffset).packedValue))
                    }
                }
            }

            Queue.mainQueue().async {
                guard let strongSelf = self else {
                    return
                }

                let items = SparseItemGrid.Items(
                    items: mappedItems,
                    holeAnchors: mappedHoles,
                    count: totalCount,
                    itemBinding: strongSelf.itemGridBinding,
                    headerText: nil,
                    snapTopInset: true
                )

                let currentSynchronous = synchronous && firstTime
                let currentReloadAtTop = reloadAtTop && firstTime
                
                var crossfade = currentReloadAtTop
                if firstTimeRealData && !list.isLoading {
                    firstTimeRealData = false
                    if !firstTime {
                        crossfade = true
                    }
                }
                
                firstTime = false
                strongSelf.updateHistory(items: items, synchronous: currentSynchronous, crossfade: crossfade)
                strongSelf.isRequestingView = false
            }
        }))
    }
    
    private func updateHistory(items: SparseItemGrid.Items, synchronous: Bool, crossfade: Bool) {
        self.items = items

        if let (size, topInset, sideInset, bottomInset, deviceMetrics, visibleHeight, isScrollingLockedAtTop, expandProgress, navigationHeight, presentationData) = self.currentParams {
            var gridSnapshot: UIView?
            if crossfade {
                gridSnapshot = self.itemGrid.view.snapshotView(afterScreenUpdates: false)
            }
            self.update(size: size, topInset: topInset, sideInset: sideInset, bottomInset: bottomInset, deviceMetrics: deviceMetrics, visibleHeight: visibleHeight, isScrollingLockedAtTop: isScrollingLockedAtTop, expandProgress: expandProgress, navigationHeight: navigationHeight, presentationData: presentationData, synchronous: false, transition: .immediate)
            if let gridSnapshot = gridSnapshot {
                self.view.addSubview(gridSnapshot)
                self.itemGrid.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                gridSnapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak gridSnapshot] _ in
                    gridSnapshot?.removeFromSuperview()
                })
            }
        }

        if !self.didSetReady {
            self.didSetReady = true
            self.ready.set(.single(true))
        }
    }
    
    public func scrollToTop() -> Bool {
        return self.itemGrid.scrollToTop()
    }

    public func hitTestResultForScrolling() -> UIView? {
        return self.itemGrid.hitTestResultForScrolling()
    }

    /// The grid's engine: the profile page links to it (the scroll chain), as the Media tab's.
    public var scrollEngine: PhysicsScrollEngine? {
        return self.itemGrid.scrollEngine
    }

    public func brieflyDisableTouchActions() {
        self.itemGrid.brieflyDisableTouchActions()
    }
    
    public func findLoadedMessage(id: EngineMessage.Id) -> EngineMessage? {
        guard let items = self.items else {
            return nil
        }
        for item in items.items {
            guard let item = item as? VisualMediaItem else {
                continue
            }
            if item.message.id == id {
                return item.message
            }
        }
        return nil
    }

    private func updateGridAccessibilityElements() {
        switch self.contentType {
        case .files, .voiceAndVideoMessages, .music:
            self.gridAccessibilityElements.removeAll()
            self.itemGrid.view.accessibilityElements = nil
            return
        case .photo, .video, .photoOrVideo, .gifs:
            break
        }

        var accessibilityElements: [UIAccessibilityElement] = []
        var validMessageIds: Set<EngineMessage.Id> = []
        self.itemGrid.forEachVisibleItem { [weak self] displayItem in
            guard let self, let itemLayer = displayItem.layer as? GenericItemLayer, let item = itemLayer.item, !itemLayer.isHidden else {
                return
            }
            validMessageIds.insert(item.message.id)

            let accessibilityElement: VisualMediaGridAccessibilityElement
            if let current = self.gridAccessibilityElements[item.message.id] {
                accessibilityElement = current
            } else {
                accessibilityElement = VisualMediaGridAccessibilityElement(accessibilityContainer: self.itemGrid.view)
                self.gridAccessibilityElements[item.message.id] = accessibilityElement
            }
            accessibilityElement.activate = { [weak self, weak itemLayer] in
                guard let self, let itemLayer else {
                    return false
                }
                self.itemGridBinding.onTap(item: item, itemLayer: itemLayer, point: CGPoint(x: itemLayer.bounds.midX, y: itemLayer.bounds.midY))
                return true
            }
            accessibilityElement.openContextMenu = { [weak self, weak itemLayer] in
                guard let self, let itemLayer else {
                    return false
                }
                let rect = self.itemGrid.frameForItem(layer: itemLayer)
                self.chatControllerInteraction.openMessageContextActions(item.message._asMessage(), self, rect, nil)
                return true
            }

            var isVideo = false
            for media in item.message.effectiveMedia {
                if let image = media as? TelegramMediaImage, image.video != nil {
                    isVideo = true
                    break
                } else if let file = media as? TelegramMediaFile, file.isVideo || file.isAnimated {
                    isVideo = true
                    break
                }
            }
            accessibilityElement.accessibilityLabel = isVideo ? self.presentationData.strings.VoiceOver_Chat_Video : self.presentationData.strings.VoiceOver_Chat_Photo
            accessibilityElement.accessibilityValue = item.message.text.isEmpty ? nil : item.message.text
            accessibilityElement.accessibilityTraits = [.button, .image]
            accessibilityElement.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: self.presentationData.strings.VoiceOver_MessageContextOpenMessageMenu, target: accessibilityElement, selector: #selector(VisualMediaGridAccessibilityElement.accessibilityOpenContextMenu(_:)))
            ]
            if self.chatControllerInteraction.selectionState?.selectedIds.contains(item.message.id) == true {
                accessibilityElement.accessibilityTraits.insert(.selected)
            }
            accessibilityElement.accessibilityFrameInContainerSpace = self.itemGrid.frameForItem(layer: itemLayer)
            accessibilityElements.append(accessibilityElement)
        }
        accessibilityElements.sort { lhs, rhs in
            let lhsFrame = lhs.accessibilityFrameInContainerSpace
            let rhsFrame = rhs.accessibilityFrameInContainerSpace
            if abs(lhsFrame.minY - rhsFrame.minY) > UIScreenPixel {
                return lhsFrame.minY < rhsFrame.minY
            } else {
                return lhsFrame.minX < rhsFrame.minX
            }
        }
        self.gridAccessibilityElements = self.gridAccessibilityElements.filter { validMessageIds.contains($0.key) }
        self.itemGrid.view.isAccessibilityElement = false
        self.itemGrid.view.accessibilityElements = accessibilityElements
    }
    
    public func updateHiddenMedia() {
        self.itemGrid.forEachVisibleItem { item in
            guard let itemLayer = item.layer as? ItemLayer else {
                return
            }
            if let item = itemLayer.item {
                if self.itemInteraction.hiddenMedia[item.message.id] != nil {
                    itemLayer.isHidden = true
                    itemLayer.updateHasSpoiler(hasSpoiler: false)
                    self.itemGridBinding.revealedSpoilerMessageIds.insert(item.message.id)
                } else {
                    itemLayer.isHidden = false
                }
            } else {
                itemLayer.isHidden = false
            }
        }
        self.updateGridAccessibilityElements()
    }
    
    /// No hand-off: the grid scrolls on CoreList's engine, chained to the profile's page (the user's call, 2026-11-16:
    /// today's profile screen behind the killswitch loses its velocity hand-off into this tab).
    public func transferVelocity(_ velocity: CGFloat) {
    }
    
    public func cancelPreviewGestures() {
        self.itemGrid.forEachVisibleItem { item in
            guard let itemView = item.view as? ItemView else {
                return
            }
            if let messageItemNode = itemView.messageItemNode as? ListMessageFileItemNode {
                messageItemNode.cancelPreviewGesture()
            }
        }
    }
    
    public func transitionNodeForGallery(messageId: EngineMessage.Id, media: EngineMedia) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        var foundItemLayer: SparseItemGridLayer?
        self.itemGrid.forEachVisibleItem { item in
            guard let itemLayer = item.layer as? ItemLayer else {
                return
            }
            if let item = itemLayer.item, item.message.id == messageId {
                foundItemLayer = itemLayer
            }
        }
        if let itemLayer = foundItemLayer {
            let itemFrame = self.view.convert(self.itemGrid.frameForItem(layer: itemLayer), from: self.itemGrid.view)
            let proxyNode = ASDisplayNode()
            proxyNode.frame = itemFrame
            if let contents = itemLayer.getContents() {
                if let image = contents as? UIImage {
                    proxyNode.contents = image.cgImage
                } else {
                    proxyNode.contents = contents
                }
            }
            proxyNode.isHidden = true
            self.addSubnode(proxyNode)

            let escapeNotification = EscapeNotification {
                proxyNode.removeFromSupernode()
            }

            return (proxyNode, proxyNode.bounds, {
                let view = UIView()
                view.frame = proxyNode.frame
                view.layer.contents = proxyNode.layer.contents
                escapeNotification.keep()
                return (view, nil)
            })
        }
        return nil
    }
    
    public func addToTransitionSurface(view: UIView) {
        self.itemGrid.addToTransitionSurface(view: view)
    }
    
    private var gridSelectionGesture: MediaPickerGridSelectionGesture<EngineMessage.Id>?
    private var listSelectionGesture: MediaListSelectionRecognizer?
    
    override public func didLoad() {
        super.didLoad()
        
        let selectionRecognizer = MediaListSelectionRecognizer(target: self, action: #selector(self.selectionPanGesture(_:)))
        selectionRecognizer.shouldBegin = {
            return true
        }
        self.view.addGestureRecognizer(selectionRecognizer)
    }
    
    private var selectionPanState: (selecting: Bool, initialMessageId: EngineMessage.Id, toggledMessageIds: [[EngineMessage.Id]])?
    private var selectionScrollActivationTimer: SwiftSignalKit.Timer?
    private var selectionScrollDisplayLink: ConstantDisplayLinkAnimator?
    private var selectionScrollDelta: CGFloat?
    private var selectionLastLocation: CGPoint?
    
    private func messageAtPoint(_ location: CGPoint) -> EngineMessage? {
        if let itemView = self.itemGrid.item(at: location)?.view as? ItemView, let message = itemView.item?.message {
            return message
        }
        return nil
    }
    
    @objc private func selectionPanGesture(_ recognizer: UIGestureRecognizer) -> Void {
        let location = recognizer.location(in: self.view)
        switch recognizer.state {
            case .began:
                if let message = self.messageAtPoint(location) {
                    let selecting = !(self.chatControllerInteraction.selectionState?.selectedIds.contains(message.id) ?? false)
                    self.selectionPanState = (selecting, message.id, [])
                    self.chatControllerInteraction.toggleMessagesSelection([message.id], selecting)
                }
            case .changed:
                self.handlePanSelection(location: location)
                self.selectionLastLocation = location
            case .ended, .failed, .cancelled:
                self.selectionPanState = nil
                self.selectionScrollDisplayLink = nil
                self.selectionScrollActivationTimer?.invalidate()
                self.selectionScrollActivationTimer = nil
                self.selectionScrollDelta = nil
                self.selectionLastLocation = nil
                self.selectionScrollSkipUpdate = false
            case .possible:
                break
            @unknown default:
                fatalError()
        }
    }
    
    private func handlePanSelection(location: CGPoint) {
        var location = location
        if location.y < 0.0 {
            location.y = 5.0
        } else if location.y > self.frame.height {
            location.y = self.frame.height - 5.0
        }
        
        var hasState = false
        if let state = self.selectionPanState {
            hasState = true
            if let message = self.messageAtPoint(location) {
                if message.id == state.initialMessageId {
                    if !state.toggledMessageIds.isEmpty {
                        self.chatControllerInteraction.toggleMessagesSelection(state.toggledMessageIds.flatMap { $0.compactMap({ $0 }) }, !state.selecting)
                        self.selectionPanState = (state.selecting, state.initialMessageId, [])
                    }
                } else if state.toggledMessageIds.last?.first != message.id {
                    var updatedToggledMessageIds: [[EngineMessage.Id]] = []
                    var previouslyToggled = false
                    for i in (0 ..< state.toggledMessageIds.count) {
                        if let messageId = state.toggledMessageIds[i].first {
                            if messageId == message.id {
                                previouslyToggled = true
                                updatedToggledMessageIds = Array(state.toggledMessageIds.prefix(i + 1))
                                
                                let messageIdsToToggle = Array(state.toggledMessageIds.suffix(state.toggledMessageIds.count - i - 1)).flatMap { $0 }
                                self.chatControllerInteraction.toggleMessagesSelection(messageIdsToToggle, !state.selecting)
                                break
                            }
                        }
                    }
                    
                    if !previouslyToggled {
                        updatedToggledMessageIds = state.toggledMessageIds
                        let isSelected = self.chatControllerInteraction.selectionState?.selectedIds.contains(message.id) ?? false
                        if state.selecting != isSelected {
                            updatedToggledMessageIds.append([message.id])
                            self.chatControllerInteraction.toggleMessagesSelection([message.id], state.selecting)
                        }
                    }
                    
                    self.selectionPanState = (state.selecting, state.initialMessageId, updatedToggledMessageIds)
                }
            }
        }
        guard hasState else {
            return
        }
        let scrollingAreaHeight: CGFloat = 50.0
        if location.y < scrollingAreaHeight || location.y > self.frame.height - scrollingAreaHeight {
            if location.y < self.frame.height / 2.0 {
                self.selectionScrollDelta = (scrollingAreaHeight - location.y) / scrollingAreaHeight
            } else {
                self.selectionScrollDelta = -(scrollingAreaHeight - min(scrollingAreaHeight, max(0.0, (self.frame.height - location.y)))) / scrollingAreaHeight
            }
            if let displayLink = self.selectionScrollDisplayLink {
                displayLink.isPaused = false
            } else {
                if let _ = self.selectionScrollActivationTimer {
                } else {
                    let timer = SwiftSignalKit.Timer(timeout: 0.45, repeat: false, completion: { [weak self] in
                        self?.setupSelectionScrolling()
                    }, queue: .mainQueue())
                    timer.start()
                    self.selectionScrollActivationTimer = timer
                }
            }
        } else {
            self.selectionScrollDisplayLink?.isPaused = true
            self.selectionScrollActivationTimer?.invalidate()
            self.selectionScrollActivationTimer = nil
        }
    }
    
    private var selectionScrollSkipUpdate = false
    private func setupSelectionScrolling() {
        self.selectionScrollDisplayLink = ConstantDisplayLinkAnimator(update: { [weak self] in
            self?.selectionScrollActivationTimer = nil
            if let strongSelf = self, let delta = strongSelf.selectionScrollDelta {
                let distance: CGFloat = 15.0 * min(1.0, 0.15 + abs(delta * delta))
                let direction: ListViewScrollDirection = delta > 0.0 ? .up : .down
                let _ = strongSelf.itemGrid.scrollWithDelta(direction == .up ? -distance : distance)
                
                if let location = strongSelf.selectionLastLocation {
                    if !strongSelf.selectionScrollSkipUpdate {
                        strongSelf.handlePanSelection(location: location)
                    }
                    strongSelf.selectionScrollSkipUpdate = !strongSelf.selectionScrollSkipUpdate
                }
            }
        })
        self.selectionScrollDisplayLink?.isPaused = false
    }
    
    override public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let location = gestureRecognizer.location(in: gestureRecognizer.view)
        if location.x < 44.0 {
            return false
        }
        return true
    }
    
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer.state != .failed, let otherGestureRecognizer = otherGestureRecognizer as? UIPanGestureRecognizer {
            // Under the scroll chain the pan that drives the grid is the page's: cancelling it would release the page with
            // its velocity. The selection turns the grid's wish off instead (`updateIsScrollEnabled`), which ends the page's
            // drag at rest.
            let engine = self.itemGrid.scrollEngine
            if !(engine.isChainedTrailer && otherGestureRecognizer === engine.drivingPanGestureRecognizer) {
                otherGestureRecognizer.isEnabled = false
                otherGestureRecognizer.isEnabled = true
            }
            return true
        } else {
            return false
        }
    }
    
    public func updateSelectedMessages(animated: Bool) {
        switch self.contentType {
        case .files, .music, .voiceAndVideoMessages:
            self.itemGrid.forEachVisibleItem { item in
                guard let itemView = item.view as? ItemView, let (size, topInset, sideInset, bottomInset, _, _, _, _, _, _) = self.currentParams else {
                    return
                }
                var isList = false
                switch self.contentType {
                case .files, .music, .voiceAndVideoMessages:
                    isList = true
                default:
                    break
                }
                let listSideInset = isList ? (sideInset + 16.0) : sideInset
                if let item = itemView.item {
                    itemView.bind(
                        item: item,
                        presentationData: self.itemGridBinding.chatPresentationData,
                        context: self.itemGridBinding.context,
                        chatLocation: self.itemGridBinding.chatLocation,
                        interaction: self.itemGridBinding.listItemInteraction,
                        isSelected: self.chatControllerInteraction.selectionState?.selectedIds.contains(item.message.id),
                        size: CGSize(width: size.width, height: itemView.bounds.height),
                        insets: UIEdgeInsets(top: topInset, left: listSideInset, bottom: bottomInset, right: listSideInset),
                        tintsText: self.itemGridBinding.tintsListItems,
                        baseTheme: self.itemGridBinding.baseTheme?(),
                        tintTransition: nil
                    )
                }
            }
        case .photo, .video, .photoOrVideo, .gifs:
            self.itemGrid.forEachVisibleItem { item in
                guard let itemLayer = item.layer as? ItemLayer, let item = itemLayer.item else {
                    return
                }
                itemLayer.updateSelection(theme: self.itemGridBinding.checkNodeTheme, isSelected: self.chatControllerInteraction.selectionState?.selectedIds.contains(item.message.id), animated: animated)
            }
            self.updateGridAccessibilityElements()

            let isSelecting = self.chatControllerInteraction.selectionState != nil
            
            if isSelecting {
                if self.gridSelectionGesture == nil {
                    let selectionGesture = MediaPickerGridSelectionGesture<EngineMessage.Id>()
                    selectionGesture.delegate = self.wrappedGestureRecognizerDelegate
                    selectionGesture.sideInset = 44.0
                    selectionGesture.updateIsScrollEnabled = { [weak self] isEnabled in
                        self?.itemGrid.isScrollEnabled = isEnabled
                    }
                    selectionGesture.itemAt = { [weak self] point in
                        if let strongSelf = self, let itemLayer = strongSelf.itemGrid.item(at: point)?.layer as? ItemLayer, let messageId = itemLayer.item?.message.id {
                            return (messageId, strongSelf.chatControllerInteraction.selectionState?.selectedIds.contains(messageId) ?? false)
                        } else {
                            return nil
                        }
                    }
                    selectionGesture.updateSelection = { [weak self] messageId, selected in
                        if let strongSelf = self {
                            strongSelf.chatControllerInteraction.toggleMessagesSelection([messageId], selected)
                        }
                    }
                    self.itemGrid.view.addGestureRecognizer(selectionGesture)
                    self.gridSelectionGesture = selectionGesture
                }
            } else if let gridSelectionGesture = self.gridSelectionGesture {
                self.itemGrid.view.removeGestureRecognizer(gridSelectionGesture)
                self.gridSelectionGesture = nil
            }
        }
    }
    
    public func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        self.currentParams = (size, topInset, sideInset, bottomInset, deviceMetrics, visibleHeight, isScrollingLockedAtTop, expandProgress, navigationHeight, presentationData)
        if self.followsLayoutPresentationData, presentationData !== self.appliedLayoutPresentationData {
            self.appliedLayoutPresentationData = presentationData
            // The list placeholders are drawn in the theme's colours.
            self.itemGridBinding.clearListPlaceholders()
            self.applyPresentationData(presentationData, transition: transition)
        }

        transition.updateFrame(node: self.contextGestureContainerNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: size.width, height: size.height)))

        transition.updateFrame(node: self.itemGrid, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: size.width, height: size.height)))
        // The mirrors take the grid's frame (`frame` keeps the origin of their bounds, which is the content's offset).
        self.listBackgroundMirror.frame = CGRect(origin: CGPoint(), size: size)
        self.listMaskMirror.frame = CGRect(origin: CGPoint(), size: size)
        if let items = self.items {
            let wasFirstTime = !self.didUpdateItemsOnce
            self.didUpdateItemsOnce = true
            let fixedItemHeight: CGFloat?
            var isList = false
            switch self.contentType {
            case .files, .music, .voiceAndVideoMessages:
                let fakeFile = TelegramMediaFile(
                    fileId: EngineMedia.Id(namespace: 0, id: 1),
                    partialReference: nil,
                    resource: EmptyMediaResource(),
                    previewRepresentations: [],
                    videoThumbnails: [],
                    immediateThumbnailData: nil,
                    mimeType: "image/jpeg",
                    size: nil,
                    attributes: [.FileName(fileName: "file")],
                    alternativeRepresentations: []
                )
                let fakeMessage = EngineMessage(
                    stableId: 1,
                    stableVersion: 1,
                    id: EngineMessage.Id(peerId: EnginePeer.Id(namespace: EnginePeer.Id.Namespace._internalFromInt32Value(0), id: EnginePeer.Id.Id._internalFromInt64Value(1)), namespace: 0, id: 1),
                    globallyUniqueId: nil,
                    groupingKey: nil,
                    groupInfo: nil,
                    threadId: nil,
                    timestamp: 1, flags: [],
                    tags: [],
                    globalTags: [],
                    localTags: [],
                    customTags: [],
                    forwardInfo: nil,
                    author: nil,
                    text: "",
                    attributes: [],
                    media: [.file(fakeFile)],
                    peers: [:],
                    associatedMessages: [:],
                    associatedMessageIds: [],
                    associatedMedia: [:],
                    associatedThreadInfo: nil,
                    associatedStories: [:]
                )
                let messageItem = ListMessageItem(
                    presentationData: self.itemGridBinding.chatPresentationData,
                    context: self.itemGridBinding.context,
                    chatLocation: self.itemGridBinding.chatLocation,
                    interaction: self.itemGridBinding.listItemInteraction,
                    message: fakeMessage._asMessage(),
                    selection: .none,
                    displayHeader: false
                )

                var itemNode: ListViewItemNode?
                messageItem.nodeConfiguredForParams(async: { f in f() }, params: ListViewItemLayoutParams(width: size.width, leftInset: 0.0, rightInset: 0.0, availableHeight: 0.0), synchronousLoads: false, neighbors: .none, completion: { node, apply in
                    itemNode = node
                    apply().1(ListViewItemApply())
                })

                if let itemNode = itemNode {
                    fixedItemHeight = itemNode.contentSize.height
                } else {
                    preconditionFailure()
                }
                isList = true
            default:
                fixedItemHeight = nil
            }
         
            let listSideInset = isList ? sideInset + 16.0 : sideInset
            self.itemGrid.update(size: size, insets: UIEdgeInsets(top: topInset, left: listSideInset, bottom: bottomInset, right: listSideInset), useSideInsets: !isList, scrollIndicatorInsets: UIEdgeInsets(top: 0.0, left: sideInset, bottom: bottomInset, right: sideInset), lockScrollingAtTop: isScrollingLockedAtTop, fixedItemHeight: fixedItemHeight, fixedItemAspect: nil, items: items, theme: self.itemGridBinding.chatPresentationData.theme.theme, synchronous: wasFirstTime ? .full : .none)
            DispatchQueue.main.async { [weak self] in
                self?.updateGridAccessibilityElements()
            }
            if let initialMessageIndexValue = self.initialMessageIndex, items.items.contains(where: { item in
                if let _ = item as? VisualMediaItem {
                    return true
                } else {
                    return false
                }
            }) {
                self.initialMessageIndex = nil
                for item in items.items {
                    if let item = item as? VisualMediaItem {
                        if item.message.index <= initialMessageIndexValue {
                            self.itemGrid.scrollToItem(at: item.index, force: true)
                            break
                        }
                    }
                }
            }

            self.listBackgroundView.isHidden = !isList
            self.islandView.isHidden = !isList
            self.listMaskView.isHidden = !isList
            if isList {
                if self.followsLayoutPresentationData {
                    transition.updateTintColor(view: self.listBackgroundView, color: presentationData.theme.list.itemBlocksBackgroundColor)
                } else {
                    self.listBackgroundView.tintColor = presentationData.theme.list.itemBlocksBackgroundColor
                }
                // The corner masks follow a theme change as the list background does: a template image whose tint animates (v2's
                // coloured profile switching to the plain page as its tabs pin); today's sets it.
                let maskColor = self.islandMaskColor ?? presentationData.theme.list.blocksBackgroundColor
                if self.followsLayoutPresentationData {
                    peerInfoApplyPageTint(view: self.listMaskView, color: maskColor, transition: transition)
                } else {
                    self.listMaskView.tintColor = maskColor
                }
                self.updateListBackground(transition: transition)
            }
        }
    }

    public func updateIslandBackgroundSource(_ source: PortalSourceView?, transition: ContainedViewLayoutTransition) {
        self.islandView.update(source: source, transition: transition)
    }

    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {
        self.islandMaskColor = color
        // v2 (its theme follows the page): only stored; the layout that follows in the same pass applies it with its
        // transition and the new theme. Applied here, nil resolved against the previous theme: unpinning a coloured
        // profile faded the masks to the pinned theme's grouped grey before they cleared (review of 3035f543cb, I1).
        if self.followsLayoutPresentationData {
            return
        }
        if let presentationData = self.currentParams?.presentationData {
            transition.updateTintColor(view: self.listMaskView, color: color ?? presentationData.theme.list.blocksBackgroundColor)
        }
    }

    private func updateListBackground(transition: ContainedViewLayoutTransition) {
        guard let (size, topInset, _, bottomInset, _, _, _, _, _, _) = self.currentParams else {
            return
        }
        let _ = bottomInset
        guard size.width != 0.0 else {
            return
        }

        // The content's rect with the grid at offset 0, in the mirrors (the clamps 100 pt off screen that kept the views
        // near the screen's size are gone: the background and the masks are stretchable images, the island a portal).
        let contentTop = topInset
        let contentBottom = self.itemGrid.contentBottomAtTop

        let listBackgroundFrame = CGRect(origin: CGPoint(x: 16.0, y: contentTop), size: CGSize(width: max(1.0, size.width - 16.0 * 2.0), height: max(1.0, contentBottom - contentTop)))
        let listMaskFrame = CGRect(origin: CGPoint(x: 0.0, y: listBackgroundFrame.minY), size: CGSize(width: listBackgroundFrame.width + 16.0 * 2.0, height: listBackgroundFrame.height))
        transition.updateFrame(view: self.listBackgroundView, frame: listBackgroundFrame)
        transition.updateFrame(view: self.listMaskView, frame: listMaskFrame)
        transition.updateFrame(view: self.islandView, frame: listBackgroundFrame)
    }

    public func currentTopTimestamp() -> Int32? {
        var timestamp: Int32?
        self.itemGrid.forEachVisibleItem { item in
            guard let itemLayer = item.layer as? ItemLayer else {
                return
            }
            if let item = itemLayer.item {
                if let timestampValue = timestamp {
                    timestamp = max(timestampValue, item.message.timestamp)
                } else {
                    timestamp = item.message.timestamp
                }
            }
        }
        return timestamp
    }

    public func scrollToTimestamp(timestamp: Int32) {
        if let items = self.items, !items.items.isEmpty {
            var previousIndex: Int?
            for item in items.items {
                guard let item = item as? VisualMediaItem else {
                    continue
                }
                if item.message.timestamp <= timestamp {
                    break
                }
                previousIndex = item.index
            }
            if previousIndex == nil {
                previousIndex = (items.items[0] as? VisualMediaItem)?.index
            }
            if let index = previousIndex {
                self.itemGrid.scrollToItem(at: index)

                if let item = self.itemGrid.item(at: index) {
                    if let layer = item.layer as? ItemLayer {
                        Queue.mainQueue().after(0.1, { [weak layer] in
                            guard let layer = layer else {
                                return
                            }

                            let overlayLayer = ListShimmerLayer.OverlayLayer()
                            overlayLayer.backgroundColor = UIColor(white: 1.0, alpha: 0.6).cgColor
                            overlayLayer.frame = layer.bounds
                            layer.addSublayer(overlayLayer)
                            overlayLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.8, delay: 0.3, removeOnCompletion: false, completion: { [weak overlayLayer] _ in
                                overlayLayer?.removeFromSuperlayer()
                            })
                        })
                    }
                }
            }
        }
    }

    public func scrollToItem(index: Int) {
        guard let _ = self.items else {
            return
        }
        self.itemGrid.scrollToItem(at: index)
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        /*if self.decelerationAnimator != nil {
            self.decelerationAnimator?.isPaused = true
            self.decelerationAnimator = nil
            
            return self.scrollNode.view
        }*/
        return result
    }

}

public final class VisualMediaStoredState: Codable {
    public let zoomLevel: Int32

    public init(zoomLevel: Int32) {
        self.zoomLevel = zoomLevel
    }
}

public func visualMediaStoredState(engine: TelegramEngine, peerId: EnginePeer.Id, messageTag: EngineMessage.Tags) -> Signal<VisualMediaStoredState?, NoError> {
    let key = EngineDataBuffer(length: 8 + 4)
    key.setInt64(0, value: peerId.toInt64())
    key.setUInt32(8, value: messageTag.rawValue)
    
    return engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.visualMediaStoredState, id: key))
    |> map { entry -> VisualMediaStoredState? in
        return entry?.get(VisualMediaStoredState.self)
    }
}

public func updateVisualMediaStoredState(engine: TelegramEngine, peerId: EnginePeer.Id, messageTag: EngineMessage.Tags, state: VisualMediaStoredState?) -> Signal<Never, NoError> {
    let key = EngineDataBuffer(length: 8 + 4)
    key.setInt64(0, value: peerId.toInt64())
    key.setUInt32(8, value: messageTag.rawValue)
    
    if let state = state {
        return engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.visualMediaStoredState, id: key, item: state)
    } else {
        return engine.itemCache.remove(collectionId: ApplicationSpecificItemCacheCollectionId.visualMediaStoredState, id: key)
    }
}

private class MediaListSelectionRecognizer: UIPanGestureRecognizer {
    private let selectionGestureActivationThreshold: CGFloat = 5.0
    
    var recognized: Bool? = nil
    var initialLocation: CGPoint = CGPoint()
    
    public var shouldBegin: (() -> Bool)?
    
    public override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        
        self.minimumNumberOfTouches = 2
        self.maximumNumberOfTouches = 2
    }
    
    public override func reset() {
        super.reset()
        
        self.recognized = nil
    }
    
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        
        if let shouldBegin = self.shouldBegin, !shouldBegin() {
            self.state = .failed
        } else {
            let touch = touches.first!
            self.initialLocation = touch.location(in: self.view)
        }
    }
    
    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        let location = touches.first!.location(in: self.view)
        let translation = location.offsetBy(dx: -self.initialLocation.x, dy: -self.initialLocation.y)
        
        let touchesArray = Array(touches)
        if self.recognized == nil, touchesArray.count == 2 {
            if let firstTouch = touchesArray.first, let secondTouch = touchesArray.last {
                let firstLocation = firstTouch.location(in: self.view)
                let secondLocation = secondTouch.location(in: self.view)
                
                func distance(_ v1: CGPoint, _ v2: CGPoint) -> CGFloat {
                    let dx = v1.x - v2.x
                    let dy = v1.y - v2.y
                    return sqrt(dx * dx + dy * dy)
                }
                if distance(firstLocation, secondLocation) > 200.0 {
                    self.state = .failed
                }
            }
            if self.state != .failed && (abs(translation.y) >= selectionGestureActivationThreshold) {
                self.recognized = true
            }
        }
        
        if let recognized = self.recognized, recognized {
            super.touchesMoved(touches, with: event)
        }
    }
}

let visualMediaLivePhotoImage: UIImage = {
    let baseImage = UIImage(bundleImageName: "Chat/Message/LivePhoto")!
    let image = generateImage(baseImage.size, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        
        UIGraphicsPushContext(context)
        baseImage.draw(in: CGRect(origin: CGPoint(), size: size))
        UIGraphicsPopContext()
    })
    return image!
}()

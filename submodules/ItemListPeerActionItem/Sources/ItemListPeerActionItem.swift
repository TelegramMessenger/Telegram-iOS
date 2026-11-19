import Foundation
import UIKit
import Display
import ComponentFlow
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils

public enum ItemListPeerActionItemHeight {
    case generic
    case compactPeerList
    case peerList
}

public enum ItemListPeerActionItemColor {
    case accent
    case destructive
    case disabled
}

/// The title's width: from `leftInset` (the icon column, the row's left inset included) to 12pt before the row's right
/// inset (a card's edge, a safe area, iPhone Duo's strip), where `ItemListPeerItem`'s titles end; a longer title truncates.
func itemListPeerActionTitleConstrainedWidth(params: ListViewItemLayoutParams, leftInset: CGFloat, editingOffset: CGFloat) -> CGFloat {
    return params.width - leftInset - editingOffset - params.rightInset - 12.0
}

public class ItemListPeerActionItem: ListViewItem, ItemListItem {
    /// The title's and the icon's colour (and the separators', the background's) animate as layer properties: the title
    /// white, its layer tinted (its emoji in an untinted twin), the icon white and tinted. The icon must be one colour, the
    /// title's: it is whitened whole and takes the title's tint. The host sets the change's transition on the node
    /// (`pendingTintTransition`) before updating it, and should pass an icon that does not change between its themes (it
    /// is whitened again for a new image). For a theme update that must not cross-fade (Profile v2's look switch). Off:
    /// the item draws as it always has.
    public var tintsText = false

    let presentationData: ItemListPresentationData
    let style: ItemListStyle
    let systemStyle: ItemListSystemStyle
    let icon: UIImage?
    let iconSignal: Signal<UIImage?, NoError>?
    let title: String
    let additionalBadgeIcon: UIImage?
    public let alwaysPlain: Bool
    let hasSeparator: Bool
    let editing: Bool
    let height: ItemListPeerActionItemHeight
    let color: ItemListPeerActionItemColor
    let noInsets: Bool
    public let sectionId: ItemListSectionId
    public let action: (() -> Void)?
    public let tag: Any?
    
    public init(presentationData: ItemListPresentationData, style: ItemListStyle = .blocks, systemStyle: ItemListSystemStyle = .legacy, icon: UIImage?, iconSignal: Signal<UIImage?, NoError>? = nil, title: String, additionalBadgeIcon: UIImage? = nil, alwaysPlain: Bool = false, hasSeparator: Bool = true, sectionId: ItemListSectionId, height: ItemListPeerActionItemHeight = .peerList, color: ItemListPeerActionItemColor = .accent, noInsets: Bool = false, editing: Bool = false, action: (() -> Void)?, tag: Any? = nil) {
        self.presentationData = presentationData
        self.style = style
        self.systemStyle = systemStyle
        self.icon = icon
        self.iconSignal = iconSignal
        self.title = title
        self.additionalBadgeIcon = additionalBadgeIcon
        self.alwaysPlain = alwaysPlain
        self.hasSeparator = hasSeparator
        self.editing = editing
        self.height = height
        self.noInsets = noInsets
        self.color = color
        self.sectionId = sectionId
        self.action = action
        self.tag = tag
    }
    
    public func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = ItemListPeerActionItemNode()
            var itemNeighbors = itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self))
            if self.alwaysPlain {
                itemNeighbors.top = .sameSection(alwaysPlain: false)
            }
            if self.alwaysPlain {
                itemNeighbors.bottom = .sameSection(alwaysPlain: false)
            }
            let (layout, apply) = node.asyncLayout()(self, params, itemNeighbors)
            
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply(false) })
                })
            }
        }
    }
    
    public func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? ItemListPeerActionItemNode {
                let makeLayout = nodeValue.asyncLayout()
                
                var animated = true
                if case .None = animation {
                    animated = false
                }
                
                async {
                    var itemNeighbors = itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self))
                    if self.alwaysPlain {
                        itemNeighbors.top = .sameSection(alwaysPlain: false)
                    }
                    if self.alwaysPlain {
                        itemNeighbors.bottom = .sameSection(alwaysPlain: false)
                    }
                    let (layout, apply) = makeLayout(self, params, itemNeighbors)
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply(animated)
                        })
                    }
                }
            }
        }
    }
    
    public var selectable: Bool {
        return self.action != nil
    }
    
    public func selected(listView: ListView){
        listView.clearHighlightAnimated(true)
        self.action?()
    }
}

public final class ItemListPeerActionItemNode: ListViewItemNode, ItemListItemNode {
    private let backgroundNode: ASDisplayNode
    private let highlightNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let highlightedBackgroundNode: ASDisplayNode
    private let maskNode: ASImageNode
    
    private let iconNode: ASImageNode
    private let titleNode: TextNode
    /// `tintsText`: the title's tint and emoji twin (`TextNodeTint`).
    private let titleTint = TextNodeTint()
    /// The transition the next update applies a change of the tints with (`ItemListPeerActionItem.tintsText`); used once.
    public var pendingTintTransition: ComponentTransition?
    /// `tintsText`: the icon drawn white, for the source image it came from.
    private var whiteIcon: (source: UIImage, white: UIImage)?
    /// `tintsText`: whether the icon's layer holds a tint set here (a layer's multiply colour is opaque white until set,
    /// never nil, and white is a real tint).
    private var iconHasTint = false
    private var additionalLabelBadgeNode: ASImageNode?
    
    private let activateArea: AccessibilityAreaNode
    
    private var item: ItemListPeerActionItem?
    
    private let iconDisposable = MetaDisposable()
    
    public var tag: ItemListItemTag? {
        return self.item?.tag as? ItemListItemTag
    }
    
    public init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        
        self.highlightNode = ASDisplayNode()
        self.highlightNode.isLayerBacked = true
        
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        
        self.maskNode = ASImageNode()
        
        self.iconNode = ASImageNode()
        self.iconNode.isLayerBacked = true
        self.iconNode.displayWithoutProcessing = true
        self.iconNode.displaysAsynchronously = false
        
        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.contentMode = .left
        self.titleNode.contentsScale = UIScreen.main.scale
        
        self.highlightedBackgroundNode = ASDisplayNode()
        self.highlightedBackgroundNode.isLayerBacked = true
        
        self.activateArea = AccessibilityAreaNode()
        
        super.init(layerBacked: false)
        
        self.addSubnode(self.iconNode)
        self.addSubnode(self.titleNode)
        
        self.addSubnode(self.activateArea)
    }
    
    deinit {
        self.iconDisposable.dispose()
    }
    
    public func displayHighlight() {
        if self.backgroundNode.supernode != nil {
            self.insertSubnode(self.highlightNode, aboveSubnode: self.backgroundNode)
        } else {
            self.insertSubnode(self.highlightNode, at: 0)
        }
        
        Queue.mainQueue().after(1.2, {
            self.highlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { _ in
                self.highlightNode.removeFromSupernode()
            })
        })
    }
    
    public func asyncLayout() -> (_ item: ItemListPeerActionItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, (Bool) -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeTitleEmojiLayout = TextNode.asyncLayout(self.titleTint.twin as? TextNode)

        let currentItem = self.item
        
        return { [weak self] item, params, neighbors in
            var updatedTheme: PresentationTheme?
            
            let titleFont = Font.regular(item.presentationData.fontSize.itemListBaseFontSize)
            
            if currentItem?.presentationData.theme !== item.presentationData.theme {
                updatedTheme = item.presentationData.theme
            }
            let leftInset: CGFloat
            let iconOffset: CGFloat
            let verticalInset: CGFloat
            switch item.height {
                case .generic:
                    iconOffset = 1.0
                    switch item.systemStyle {
                    case .glass:
                        verticalInset = 15.0
                    case .legacy:
                        verticalInset = 12.0
                    }
                    leftInset = (item.icon == nil && item.iconSignal == nil ? 16.0 : 59.0) + params.leftInset
                case .peerList:
                    iconOffset = 3.0
                    switch item.systemStyle {
                    case .glass:
                        verticalInset = 15.0
                    case .legacy:
                        verticalInset = 14.0
                    }
                    leftInset = 65.0 + params.leftInset
                case .compactPeerList:
                    iconOffset = 3.0
                    switch item.systemStyle {
                    case .glass:
                        verticalInset = 15.0
                    case .legacy:
                        verticalInset = 11.0
                    }
                    leftInset = 65.0 + params.leftInset
            }
            
            let editingOffset: CGFloat = (item.editing ? 38.0 : 0.0)
            
            let textColor: UIColor
            switch item.color {
                case .accent:
                    textColor = item.presentationData.theme.list.itemAccentColor
                case .destructive:
                    textColor = item.presentationData.theme.list.itemDestructiveColor
                case .disabled:
                    textColor = item.presentationData.theme.list.itemDisabledTextColor
            }
            
            // `tintsText`: the title white, its colour the layer's tint.
            let titleArguments = TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.title, font: titleFont, textColor: item.tintsText ? .white : textColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: itemListPeerActionTitleConstrainedWidth(params: params, leftInset: leftInset, editingOffset: editingOffset), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets())
            let (titleLayout, titleApply) = makeTitleLayout(titleArguments)
            let titleEmojiApply = item.tintsText && titleLayout.hasEmojiContent ? makeTitleEmojiLayout(TextNodeTint.twinArguments(titleArguments)).1 : nil
            
            let separatorHeight = UIScreenPixel
            let separatorRightInset: CGFloat = item.systemStyle == .glass ? 16.0 : 0.0
            
            var insets = itemListNeighborsGroupedInsets(neighbors, params)
            if item.noInsets {
                insets.top = 0.0
                insets.bottom = 0.0
            }
            let contentSize = CGSize(width: params.width, height: titleLayout.size.height + verticalInset * 2.0)
            
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            let layoutSize = layout.size
            
            return (layout, { [weak self] animated in
                if let strongSelf = self {
                    strongSelf.item = item
                    
                    strongSelf.activateArea.frame = CGRect(origin: CGPoint(x: params.leftInset, y: 0.0), size: CGSize(width: params.width - params.leftInset - params.rightInset, height: layout.contentSize.height))
                    strongSelf.activateArea.accessibilityLabel = item.title
                    strongSelf.activateArea.accessibilityTraits = item.action == nil ? [.button, .notEnabled] : .button
                    
                    let tintTransition = strongSelf.pendingTintTransition ?? .immediate
                    strongSelf.pendingTintTransition = nil
                    if item.tintsText {
                        // The separators and backgrounds through the tint transition (first colours at once).
                        let separatorColor = item.style == .blocks ? item.presentationData.theme.list.itemBlocksSeparatorColor : item.presentationData.theme.list.itemPlainSeparatorColor
                        var colored: [(CALayer, UIColor)] = [(strongSelf.topStripeNode.layer, separatorColor), (strongSelf.bottomStripeNode.layer, separatorColor), (strongSelf.highlightedBackgroundNode.layer, item.presentationData.theme.list.itemHighlightedBackgroundColor)]
                        if !item.alwaysPlain {
                            colored.append((strongSelf.backgroundNode.layer, item.style == .blocks ? item.presentationData.theme.list.itemBlocksBackgroundColor : item.presentationData.theme.list.plainBackgroundColor))
                        }
                        for (layer, color) in colored {
                            (layer.backgroundColor == nil ? .immediate : tintTransition).setBackgroundColor(layer: layer, color: color)
                        }
                        strongSelf.highlightNode.backgroundColor = item.presentationData.theme.list.itemSearchHighlightColor
                    } else if let _ = updatedTheme {
                        switch item.style {
                        case .blocks:
                            strongSelf.topStripeNode.backgroundColor = item.presentationData.theme.list.itemBlocksSeparatorColor
                            strongSelf.bottomStripeNode.backgroundColor = item.presentationData.theme.list.itemBlocksSeparatorColor
                            if !item.alwaysPlain {
                                strongSelf.backgroundNode.backgroundColor = item.presentationData.theme.list.itemBlocksBackgroundColor
                            }
                            strongSelf.highlightedBackgroundNode.backgroundColor = item.presentationData.theme.list.itemHighlightedBackgroundColor
                        case .plain:
                            strongSelf.topStripeNode.backgroundColor = item.presentationData.theme.list.itemPlainSeparatorColor
                            strongSelf.bottomStripeNode.backgroundColor = item.presentationData.theme.list.itemPlainSeparatorColor
                            if !item.alwaysPlain {
                                strongSelf.backgroundNode.backgroundColor = item.presentationData.theme.list.plainBackgroundColor
                            }
                            strongSelf.highlightedBackgroundNode.backgroundColor = item.presentationData.theme.list.itemHighlightedBackgroundColor
                        }
                        strongSelf.highlightNode.backgroundColor = item.presentationData.theme.list.itemSearchHighlightColor
                    }
                    
                    let _ = titleApply()
                    let titleTwin = titleEmojiApply?()
                    strongSelf.titleTint.apply(node: strongSelf.titleNode, twin: titleTwin, twinTextNode: titleTwin, enabled: item.tintsText, tint: item.tintsText ? textColor : nil, size: titleLayout.size, transition: tintTransition)

                    let transition: ContainedViewLayoutTransition
                    if animated {
                        transition = ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring)
                    } else {
                        transition = .immediate
                    }
                    
                    if item.tintsText, let icon = item.icon {
                        // The icon (drawn in the title's colour) white, its colour the layer's tint.
                        let white: UIImage
                        if let current = strongSelf.whiteIcon, current.source === icon {
                            white = current.white
                        } else {
                            white = generateTintedImage(image: icon, color: .white) ?? icon
                            strongSelf.whiteIcon = (icon, white)
                        }
                        strongSelf.iconNode.image = white
                        (strongSelf.iconHasTint ? tintTransition : .immediate).setTintColor(layer: strongSelf.iconNode.layer, color: textColor)
                        strongSelf.iconHasTint = true
                    } else {
                        strongSelf.iconNode.image = item.icon
                        if strongSelf.iconHasTint {
                            strongSelf.iconNode.layer.removeAnimation(forKey: "contentsMultiplyColor")
                            strongSelf.iconNode.layer.layerTintColor = nil
                            strongSelf.iconHasTint = false
                        }
                    }
                    if let image = item.icon {
                        transition.updateFrame(node: strongSelf.iconNode, frame: CGRect(origin: CGPoint(x: params.leftInset + editingOffset + floor((leftInset - params.leftInset - image.size.width) / 2.0) + iconOffset, y: floorToScreenPixels((contentSize.height - image.size.height) / 2.0)), size: image.size))
                    } else if let iconSignal = item.iconSignal {
                        let imageSize = CGSize(width: 28.0, height: 28.0)
                        strongSelf.iconDisposable.set((iconSignal
                        |> deliverOnMainQueue).start(next: { [weak self] image in
                            if let strongSelf = self, let image {
                                strongSelf.iconNode.image = image
                            }
                        }))
                        transition.updateFrame(node: strongSelf.iconNode, frame: CGRect(origin: CGPoint(x: params.leftInset + editingOffset + floor((leftInset - params.leftInset - imageSize.width) / 2.0) + iconOffset, y: floor((contentSize.height - imageSize.height) / 2.0)), size: imageSize))
                    }
                    
                    switch item.style {
                    case .plain:
                        if strongSelf.backgroundNode.supernode != nil {
                            strongSelf.backgroundNode.removeFromSupernode()
                        }
                        if strongSelf.topStripeNode.supernode != nil {
                            strongSelf.topStripeNode.removeFromSupernode()
                        }
                        if strongSelf.bottomStripeNode.supernode == nil {
                            strongSelf.insertSubnode(strongSelf.bottomStripeNode, at: 0)
                        }
                        if strongSelf.maskNode.supernode != nil {
                            strongSelf.maskNode.removeFromSupernode()
                        }
                        strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: leftInset, y: contentSize.height - separatorHeight), size: CGSize(width: params.width - leftInset - params.rightInset - separatorRightInset, height: separatorHeight))
                    case .blocks:
                        if strongSelf.backgroundNode.supernode == nil {
                            strongSelf.insertSubnode(strongSelf.backgroundNode, at: 0)
                        }
                        if strongSelf.topStripeNode.supernode == nil {
                            strongSelf.insertSubnode(strongSelf.topStripeNode, at: 1)
                        }
                        if strongSelf.bottomStripeNode.supernode == nil {
                            strongSelf.insertSubnode(strongSelf.bottomStripeNode, at: 2)
                        }
                        if strongSelf.maskNode.supernode == nil {
                            strongSelf.insertSubnode(strongSelf.maskNode, at: 3)
                        }
                        
                        let hasCorners = itemListHasRoundedBlockLayout(params)
                        var hasTopCorners = false
                        var hasBottomCorners = false
                        switch neighbors.top {
                            case .sameSection(false):
                                strongSelf.topStripeNode.isHidden = true
                            default:
                                hasTopCorners = true
                                strongSelf.topStripeNode.isHidden = hasCorners
                        }
                        
                        let bottomStripeInset: CGFloat
                        let bottomStripeOffset: CGFloat
                        switch neighbors.bottom {
                            case .sameSection(false):
                                bottomStripeInset = leftInset + editingOffset
                                bottomStripeOffset = -separatorHeight
                                strongSelf.bottomStripeNode.isHidden = !item.hasSeparator
                            default:
                                bottomStripeInset = 0.0
                                bottomStripeOffset = 0.0
                                hasBottomCorners = true
                                strongSelf.bottomStripeNode.isHidden = hasCorners || !item.hasSeparator
                        }
                            
                        strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.presentationData.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil
                        
                        strongSelf.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                        strongSelf.highlightNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                        // Per side: the margins differ beside iPhone Duo's strip; equal margins give the symmetric frame.
                        let backgroundFrame = strongSelf.backgroundNode.frame
                        strongSelf.maskNode.frame = CGRect(x: backgroundFrame.minX + params.leftInset, y: backgroundFrame.minY, width: backgroundFrame.width - params.leftInset - params.rightInset, height: backgroundFrame.height)
                        strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight))
                        transition.updateFrame(node: strongSelf.bottomStripeNode, frame: CGRect(origin: CGPoint(x: bottomStripeInset, y: contentSize.height + bottomStripeOffset), size: CGSize(width: layoutSize.width - bottomStripeInset - separatorRightInset - params.rightInset, height: separatorHeight)))
                    }
                    
                    let titleFrame = CGRect(origin: CGPoint(x: leftInset + editingOffset, y: floorToScreenPixels((contentSize.height - titleLayout.size.height) / 2.0) + 1.0), size: titleLayout.size)
                    transition.updateFrame(node: strongSelf.titleNode, frame: titleFrame)
                    
                    // Plain style: the highlight spans the full-width separator's extent (ChatListItem's rule), out of the
                    // side safe areas and ending where the separators end when there is a right inset (iPhone Duo's strip).
                    let highlightLeftInset: CGFloat = item.style == .plain ? params.leftInset : 0.0
                    let highlightRightInset: CGFloat = item.style == .plain && !params.rightInset.isZero ? params.rightInset + separatorRightInset : 0.0
                    strongSelf.highlightedBackgroundNode.frame = CGRect(origin: CGPoint(x: highlightLeftInset, y: -UIScreenPixel), size: CGSize(width: params.width - highlightLeftInset - highlightRightInset, height: layout.contentSize.height + UIScreenPixel + UIScreenPixel))
                    
                    if let additionalBadgeIcon = item.additionalBadgeIcon {
                        let additionalLabelBadgeNode: ASImageNode
                        if let current = strongSelf.additionalLabelBadgeNode {
                            additionalLabelBadgeNode = current
                        } else {
                            additionalLabelBadgeNode = ASImageNode()
                            additionalLabelBadgeNode.isUserInteractionEnabled = false
                            strongSelf.additionalLabelBadgeNode = additionalLabelBadgeNode
                            strongSelf.addSubnode(additionalLabelBadgeNode)
                        }
                        additionalLabelBadgeNode.image = additionalBadgeIcon
                        
                        let additionalLabelSize = additionalBadgeIcon.size
                        additionalLabelBadgeNode.frame = CGRect(origin: CGPoint(x: titleFrame.maxX + 6.0, y: floor((contentSize.height - additionalLabelSize.height) / 2.0)), size: additionalLabelSize)
                    } else {
                        if let additionalLabelBadgeNode = strongSelf.additionalLabelBadgeNode {
                            strongSelf.additionalLabelBadgeNode = nil
                            additionalLabelBadgeNode.removeFromSupernode()
                        }
                    }
                }
            })
        }
    }
    
    public override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        super.setHighlighted(highlighted, at: point, animated: animated)
        
        if highlighted {
            self.highlightedBackgroundNode.alpha = 1.0
            if self.highlightedBackgroundNode.supernode == nil {
                var anchorNode: ASDisplayNode?
                if self.bottomStripeNode.supernode != nil {
                    anchorNode = self.bottomStripeNode
                } else if self.topStripeNode.supernode != nil {
                    anchorNode = self.topStripeNode
                } else if self.backgroundNode.supernode != nil {
                    anchorNode = self.backgroundNode
                }
                if let anchorNode = anchorNode {
                    self.insertSubnode(self.highlightedBackgroundNode, aboveSubnode: anchorNode)
                } else {
                    self.addSubnode(self.highlightedBackgroundNode)
                }
            }
        } else {
            if self.highlightedBackgroundNode.supernode != nil {
                if animated {
                    self.highlightedBackgroundNode.layer.animateAlpha(from: self.highlightedBackgroundNode.alpha, to: 0.0, duration: 0.4, completion: { [weak self] completed in
                        if let strongSelf = self {
                            if completed {
                                strongSelf.highlightedBackgroundNode.removeFromSupernode()
                            }
                        }
                        })
                    self.highlightedBackgroundNode.alpha = 0.0
                } else {
                    self.highlightedBackgroundNode.removeFromSupernode()
                }
            }
        }
    }
    
    public override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
    }
    
    public override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
}

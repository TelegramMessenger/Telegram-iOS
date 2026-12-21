import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import UniversalMediaPlayer
import AccountContext

/// What the round video's picture is cut to.
public enum ChatBubbleInstantVideoContentShape {
    /// The bubble's circle.
    case circle
    /// A canvas `scale`× the bubble around its centre, cut to `path` (in the canvas's coordinates, y down), or not cut
    /// when nil: a dual round video's layers draw their own shapes on it. The bubble's plate is hidden either way.
    case canvas(path: CGPath?, scale: CGFloat)
}

public final class ChatBubbleInstantVideoDecoration: UniversalVideoDecoration {
    public let backgroundNode: ASDisplayNode?
    public let contentContainerNode: ASDisplayNode
    public let foregroundNode: ASDisplayNode?
    
    private let tapped: () -> Void
    
    private var contentNode: (ASDisplayNode & UniversalVideoContentNode)?
    private let inset: CGFloat
    
    private var validLayout: (size: CGSize, actualSize: CGSize)?
    private var contentShape: ChatBubbleInstantVideoContentShape = .circle
    private var contentMaskLayer: CAShapeLayer?
    
    public init(inset: CGFloat, backgroundImage: UIImage?, tapped: @escaping () -> Void) {
        self.inset = inset
        self.tapped = tapped
        
        let backgroundNode = ASImageNode()
        backgroundNode.isLayerBacked = true
        backgroundNode.displaysAsynchronously = false
        backgroundNode.displayWithoutProcessing = true
        backgroundNode.image = backgroundImage
        self.backgroundNode = backgroundNode
        
        self.contentContainerNode = ASDisplayNode()
        self.contentContainerNode.clipsToBounds = true
        
        let foregroundNode = ASDisplayNode()
        self.foregroundNode = foregroundNode
        //foregroundNode.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }
    
    public func updateContentNode(_ contentNode: (UniversalVideoContentNode & ASDisplayNode)?) {
        if self.contentNode !== contentNode {
            let previous = self.contentNode
            self.contentNode = contentNode
            
            if let previous = previous {
                if previous.supernode === self.contentContainerNode {
                    previous.removeFromSupernode()
                }
            }
            
            if let contentNode = contentNode {
                if contentNode.supernode !== self.contentContainerNode {
                    self.contentContainerNode.addSubnode(contentNode)
                    if let validLayout = self.validLayout, self.canvasScale != nil {
                        self.updateLayout(size: validLayout.size, actualSize: validLayout.actualSize, transition: .immediate)
                    } else if let validLayout = self.validLayout {
                        contentNode.frame = CGRect(origin: CGPoint(), size: validLayout.size)
                        contentNode.updateLayout(size: validLayout.size, actualSize: validLayout.actualSize, transition: .immediate)
                    }
                }
            }
        }
    }
    
    public func updateContentNodeSnapshot(_ snapshot: UIView?) {
    }

    private var canvasScale: CGFloat? {
        if case let .canvas(_, scale) = self.contentShape {
            return scale
        } else {
            return nil
        }
    }

    /// Switches between the circle and a clipped canvas, or moves the canvas's clip (without implicit animation:
    /// it is set on every displayed frame).
    public func updateContentShape(_ shape: ChatBubbleInstantVideoContentShape) {
        let previousScale = self.canvasScale
        self.contentShape = shape
        switch shape {
        case .circle:
            if self.contentMaskLayer != nil {
                self.contentMaskLayer = nil
                self.contentContainerNode.layer.mask = nil
            }
            self.backgroundNode?.isHidden = false
        case .canvas(nil, _):
            if self.contentMaskLayer != nil {
                self.contentMaskLayer = nil
                self.contentContainerNode.layer.mask = nil
            }
            self.backgroundNode?.isHidden = true
        case let .canvas(path?, _):
            let maskLayer: CAShapeLayer
            if let current = self.contentMaskLayer {
                maskLayer = current
            } else {
                maskLayer = CAShapeLayer()
                self.contentMaskLayer = maskLayer
                self.contentContainerNode.layer.mask = maskLayer
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            maskLayer.frame = CGRect(origin: CGPoint(), size: self.contentContainerNode.bounds.size)
            maskLayer.path = path
            CATransaction.commit()
            self.backgroundNode?.isHidden = true
        }
        if previousScale != self.canvasScale, let validLayout = self.validLayout {
            self.updateLayout(size: validLayout.size, actualSize: validLayout.actualSize, transition: .immediate)
        }
    }
    
    public func updateLayout(size: CGSize, actualSize: CGSize, transition: ContainedViewLayoutTransition) {
        self.validLayout = (size, actualSize)
        
        if let backgroundNode = self.backgroundNode {
            transition.updateFrame(node: backgroundNode, frame: CGRect(origin: CGPoint(), size: size))
        }
        if let foregroundNode = self.foregroundNode {
            transition.updateFrame(node: foregroundNode, frame: CGRect(origin: CGPoint(), size: size))
        }

        if let scale = self.canvasScale {
            let canvasSize = CGSize(width: size.width * scale, height: size.height * scale)
            let canvasFrame = CGRect(origin: CGPoint(x: (size.width - canvasSize.width) / 2.0, y: (size.height - canvasSize.height) / 2.0), size: canvasSize)
            self.contentContainerNode.cornerRadius = 0.0
            transition.updateFrame(node: self.contentContainerNode, frame: canvasFrame)
            self.contentContainerNode.subnodeTransform = CATransform3DIdentity
            if let contentMaskLayer = self.contentMaskLayer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                contentMaskLayer.frame = CGRect(origin: CGPoint(), size: canvasSize)
                CATransaction.commit()
            }
            if let contentNode = self.contentNode {
                let actualCanvasSize = CGSize(width: actualSize.width * scale, height: actualSize.height * scale)
                transition.updateFrame(node: contentNode, frame: CGRect(origin: CGPoint(), size: canvasSize))
                contentNode.updateLayout(size: canvasSize, actualSize: actualCanvasSize, transition: transition)
            }
            return
        }

        let diameter = size.width + inset
        self.contentContainerNode.cornerRadius = (diameter - 3.0) / 2.0

        let contentFrame = CGRect(origin: CGPoint(x: 1.5, y: 1.5), size: CGSize(width: size.width - 3.0, height: size.height - 3.0))
        transition.updateFrame(node: self.contentContainerNode, frame: contentFrame)
        self.contentContainerNode.subnodeTransform = CATransform3DMakeScale((contentFrame.width + 2.0) / contentFrame.width, (contentFrame.width + 2.0) / contentFrame.width, 1.0)
        if let contentNode = self.contentNode {
            transition.updateFrame(node: contentNode, frame: CGRect(origin: CGPoint(), size: size))
            contentNode.updateLayout(size: size, actualSize: actualSize, transition: transition)
        }
    }
    
    public func setStatus(_ status: Signal<MediaPlayerStatus?, NoError>) {
    }
    
    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            //self.tapped()
        }
    }
    
    public func tap() {
        self.tapped()
    }
}

import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import UniversalMediaPlayer
import AccountContext
import AppBundle
import InstantVideoRadialStatusNode
import DualRoundVideoModel

private let backgroundImage = UIImage(bundleImageName: "Chat/Message/OverlayInstantVideoShadow")?.precomposed()

final class OverlayInstantVideoDecoration: UniversalVideoDecoration {
    private let tapped: () -> Void
    /// A dual round video message: its layers draw their own shapes on a canvas `DualRoundVideoLayout.canvasScale`×
    /// the circle, so the content is not cut to the circle and has no white plate (it would show in every gap of the
    /// shape), and the circle's shadow is hidden. The size it is laid out at is the canvas (`OverlayInstantVideoNode`
    /// asks the overlay for it, so the overlay keeps the whole canvas on screen); the circle is in its middle.
    private let isDual: Bool

    let backgroundNode: ASDisplayNode?
    let contentContainerNode: ASDisplayNode
    let foregroundNode: ASDisplayNode?
    
    private let shadowNode: ASImageNode
    private let foregroundContainerNode: ASDisplayNode
    private let progressNode: InstantVideoRadialStatusNode
    
    private var contentNode: (ASDisplayNode & UniversalVideoContentNode)?
    private var contentNodeSnapshot: UIView?
    
    private var validLayout: (size: CGSize, actualSize: CGSize)?
    
    /// `statusOutline`: a dual message's shape, which the progress ring keeps to over the whole canvas.
    init(isDual: Bool, statusOutline: InstantVideoRadialStatusOutline? = nil, tapped: @escaping () -> Void) {
        self.tapped = tapped
        self.isDual = isDual

        self.shadowNode = ASImageNode()
        self.shadowNode.image = backgroundImage
        self.shadowNode.isHidden = isDual
        self.backgroundNode = self.shadowNode

        self.contentContainerNode = ASDisplayNode()
        if !isDual {
            self.contentContainerNode.backgroundColor = .white
            self.contentContainerNode.clipsToBounds = true
        }
        
        self.foregroundContainerNode = ASDisplayNode()
        self.progressNode = InstantVideoRadialStatusNode(color: UIColor(white: 1.0, alpha: 0.6), hasSeek: false)
        self.progressNode.outline = isDual ? statusOutline : nil
        self.foregroundContainerNode.addSubnode(self.progressNode)
        self.foregroundNode = self.foregroundContainerNode
    }
    
    func updateContentNode(_ contentNode: (UniversalVideoContentNode & ASDisplayNode)?) {
        if self.contentNode !== contentNode {
            let previous = self.contentNode
            self.contentNode = contentNode
            
            if let previous = previous {
                if previous.supernode === self.contentContainerNode {
                    previous.removeFromSupernode()
                }
            }
            
            if let contentNode = contentNode {
                self.progressNode.status = contentNode.status
                if contentNode.supernode !== self.contentContainerNode {
                    self.contentContainerNode.addSubnode(contentNode)
                    if let validLayout = self.validLayout {
                        if self.isDual {
                            self.layoutContentNode(contentNode, size: validLayout.size, actualSize: validLayout.actualSize, transition: .immediate)
                        } else {
                            // As before dual messages: a plain round video takes the size as it is at attach (the
                            // half-point outset comes with the next layout).
                            contentNode.frame = DualRoundVideoOverlayContentFrame.frame(size: validLayout.size, isDual: false, atAttach: true)
                            contentNode.updateLayout(size: validLayout.size, actualSize: validLayout.actualSize, transition: .immediate)
                        }
                    }
                }
            }
        }
    }
    
    func updateContentNodeSnapshot(_ snapshot: UIView?) {
        if self.contentNodeSnapshot !== snapshot {
            self.contentNodeSnapshot?.removeFromSuperview()
            self.contentNodeSnapshot = snapshot
            
            if let snapshot = snapshot {
                self.contentContainerNode.view.addSubview(snapshot)
                if let _ = self.validLayout {
                    snapshot.frame = CGRect(origin: CGPoint(), size: snapshot.frame.size)
                }
            }
        }
    }
    
    func updateLayout(size: CGSize, actualSize: CGSize, transition: ContainedViewLayoutTransition) {
        self.validLayout = (size, actualSize)
        
        if !self.isDual {
            self.contentContainerNode.cornerRadius = size.width / 2.0
        }

        // The circle: the whole size, or the middle of a dual message's canvas.
        let circleFrame = self.isDual ? DualRoundVideoLayout.square(in: CGRect(origin: CGPoint(), size: size)) : CGRect(origin: CGPoint(), size: size)

        let shadowInsets = UIEdgeInsets(top: 2.0, left: 3.0, bottom: 4.0, right: 3.0)
        transition.updateFrame(node: self.shadowNode, frame: CGRect(origin: CGPoint(x: circleFrame.minX - shadowInsets.left, y: circleFrame.minY - shadowInsets.top), size: CGSize(width: circleFrame.width + shadowInsets.left + shadowInsets.right, height: circleFrame.height + shadowInsets.top + shadowInsets.bottom)))

        // The progress ring: on the circle, or over a dual message's canvas when it keeps to the message's shape.
        let foregroundFrame = self.progressNode.outline != nil ? CGRect(origin: CGPoint(), size: size) : circleFrame
        transition.updateFrame(node: self.foregroundContainerNode, frame: foregroundFrame)
        transition.updateFrame(node: self.progressNode, frame: CGRect(origin: CGPoint(), size: foregroundFrame.size))

        transition.updateFrame(node: self.contentContainerNode, frame: CGRect(origin: CGPoint(), size: size))
        if let contentNode = self.contentNode {
            self.layoutContentNode(contentNode, size: size, actualSize: actualSize, transition: transition)
        }

        if let contentNodeSnapshot = self.contentNodeSnapshot {
            transition.updateFrame(layer: contentNodeSnapshot.layer, frame: CGRect(origin: CGPoint(), size: size))
        }
    }
    
    private func layoutContentNode(_ contentNode: ASDisplayNode & UniversalVideoContentNode, size: CGSize, actualSize: CGSize, transition: ContainedViewLayoutTransition) {
        // A dual content draws the whole canvas, as in the chat's bubble (`ChatBubbleInstantVideoDecoration`).
        transition.updateFrame(node: contentNode, frame: DualRoundVideoOverlayContentFrame.frame(size: size, isDual: self.isDual, atAttach: false))
        contentNode.updateLayout(size: size, actualSize: actualSize, transition: transition)
    }

    func tap() {
        self.tapped()
    }
    
    func setStatus(_ status: Signal<MediaPlayerStatus?, NoError>) {
        /*self.controlsNode.status = status |> map { value -> MediaPlayerStatus in
            if let value = value {
                return value
            } else {
                return MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: 0.0, timestamp: 0.0, seekId: 0, status: .paused)
            }
        }*/
    }
}


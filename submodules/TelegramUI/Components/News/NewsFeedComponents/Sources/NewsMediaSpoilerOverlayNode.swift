import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PhotoResources
import InvisibleInkDustNode

/// A spoiler photo or video, concealed, as the chat's media node draws one (`ExtendedMediaOverlayNode`): the picture
/// blurred, under the chat's dust, in a node above the clear picture. A reveal is the dust's: it cuts a growing hole in
/// this node (the dust masks its supernode's view), showing the clear picture beneath, or fades this node with
/// animations off, and then `revealed` runs. The host takes the taps (the row's for a thumbnail, the gallery item's) and
/// calls `reveal(at:)`; this node takes none.
final class NewsMediaSpoilerOverlayNode: ASDisplayNode {
    private let blurredImageNode = TransformImageNode()
    private let dustNode: MediaDustNode
    private var mediaId: EngineMedia.Id?
    /// A tap started the reveal; the dust finishes it.
    private(set) var isRevealing = false
    /// The dust's reveal ended: the host removes this node.
    var revealed: (() -> Void)?

    init(enableAnimations: Bool) {
        self.dustNode = MediaDustNode(enableAnimations: enableAnimations)
        super.init()
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.blurredImageNode.contentAnimations = []
        self.addSubnode(self.blurredImageNode)
        self.addSubnode(self.dustNode)
        self.dustNode.revealOnTap = true
        self.dustNode.revealed = { [weak self] in
            self?.revealed?()
        }
    }

    override func didLoad() {
        super.didLoad()
        self.layer.cornerCurve = .continuous
    }

    /// Draws `media` of `message` blurred at `size` (its picture aspect-filled, as the clear one beneath), with the dust
    /// over it. Not while revealing: the reveal runs on the layout it started on.
    func update(context: AccountContext, message: EngineMessage, media: EngineMedia, dimensions: CGSize, size: CGSize, cornerRadius: CGFloat) {
        guard !self.isRevealing else {
            return
        }
        self.cornerRadius = cornerRadius
        let bounds = CGRect(origin: CGPoint(), size: size)
        if self.mediaId != media.id {
            self.mediaId = media.id
            // At once, as the chat's overlay: drawn later, the clear picture beneath could show first.
            let userLocation: MediaResourceUserLocation = .peer(message.id.peerId)
            let messageReference = MessageReference(message._asMessage())
            switch media {
            case let .image(image):
                self.blurredImageNode.setSignal(mediaGridMessagePhoto(account: context.account, userLocation: userLocation, photoReference: .message(message: messageReference, media: image), fullRepresentationSize: CGSize(width: 60.0, height: 60.0), blurred: true, synchronousLoad: true), attemptSynchronously: true)
            case let .file(file):
                self.blurredImageNode.setSignal(chatMessageVideoThumbnail(account: context.account, userLocation: userLocation, fileReference: .message(message: messageReference, media: file), blurred: true, synchronousLoads: true), attemptSynchronously: true)
            default:
                break
            }
        }
        self.blurredImageNode.frame = bounds
        let apply = self.blurredImageNode.asyncLayout()(TransformImageArguments(corners: ImageCorners(), imageSize: dimensions.aspectFilled(size), boundingSize: size, intrinsicInsets: UIEdgeInsets()))
        apply()
        self.dustNode.frame = bounds
        self.dustNode.update(size: size, color: .white, transition: .immediate)
    }

    /// A tap at `point` (in this node) reveals the picture, once.
    func reveal(at point: CGPoint) {
        guard !self.isRevealing else {
            return
        }
        self.isRevealing = true
        self.dustNode.tap(at: point)
    }
}

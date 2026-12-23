import Foundation
import UIKit
import Display
import RadialStatusNode
import ProfileModel

/// A contact's custom avatar uploading over the header's avatar (slice 3b; today's `PeerInfoEditingAvatarOverlayNode`):
/// the picked image clipped round, a 40 % black disc and a 50 pt white progress ring. Once the upload ends the ring
/// clears and the overlay fades, 0.3 s later (today's), over the avatar that now shows the new photo.
final class ProfileAvatarUploadView: UIView {
    private let imageView = UIImageView()
    private let dimView = UIView()
    private let statusNode = RadialStatusNode(backgroundNodeColor: UIColor(rgb: 0x000000, alpha: 0.6))
    private var isShowing = false
    private var hideToken = 0

    static let ringSide: CGFloat = 50.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.alpha = 0.0
        self.imageView.contentMode = .scaleAspectFill
        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.4)
        self.statusNode.isUserInteractionEnabled = false
        self.addSubview(self.imageView)
        self.addSubview(self.dimView)
        self.addSubview(self.statusNode.view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `size`: the avatar's at rest; the header scales this view with the avatar. `cornerFraction`: the avatar's shape
    /// (0.5 round, 0.25 a forum's rounded square, which `AvatarNode` draws at a whole-point radius).
    func update(image: UIImage?, overlay: ProfileAvatarUploadOverlay?, size: CGSize, cornerFraction: CGFloat) {
        self.bounds = CGRect(origin: CGPoint(), size: size)
        self.layer.cornerRadius = cornerFraction >= 0.5 ? size.width / 2.0 : floor(size.width * cornerFraction)
        self.imageView.frame = self.bounds
        self.dimView.frame = self.bounds
        let ring = ProfileAvatarUploadView.ringSide
        self.statusNode.frame = CGRect(x: floor((size.width - ring) / 2.0), y: floor((size.height - ring) / 2.0), width: ring, height: ring)

        if let image, let overlay {
            self.hideToken += 1
            self.imageView.image = image
            if !self.isShowing {
                self.isShowing = true
                UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveLinear], animations: {
                    self.alpha = 1.0
                })
            }
            // Today's: a cancel mark inside a ring that has a fraction; none while it spins indefinitely.
            self.statusNode.transitionToState(.progress(color: .white, lineWidth: nil, value: overlay.progress, cancelEnabled: overlay.progress != nil, animateRotation: true))
        } else if self.isShowing {
            self.isShowing = false
            self.hideToken += 1
            let token = self.hideToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.hideToken == token else {
                    return
                }
                self.statusNode.transitionToState(.none)
                UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveLinear], animations: {
                    self.alpha = 0.0
                }, completion: { [weak self] _ in
                    guard let self, self.hideToken == token else {
                        return
                    }
                    self.imageView.image = nil
                })
            }
        }
    }
}

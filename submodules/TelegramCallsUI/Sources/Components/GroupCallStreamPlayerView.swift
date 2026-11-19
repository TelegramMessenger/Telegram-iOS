import Foundation
import UIKit
import UniversalMediaPlayer

// Hosts the call's stream player node (broadcast Plan 6) in the stream sheet and RTMP live stories. The player belongs
// to the call, so the node moves between views and outlives them (picture-in-picture, the sheet closed).
final class GroupCallStreamPlayerView: UIView {
    let player: GroupCallStreamPlayer
    // The node's first frame on screen.
    var firstFrameDisplayed: (() -> Void)?

    init(player: GroupCallStreamPlayer) {
        self.player = player

        super.init(frame: CGRect())

        self.clipsToBounds = true
        self.addSubview(player.playerNode.view)
        player.playerNode.hasSentFramesToDisplay = { [weak self] in
            self?.firstFrameDisplayed?()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(size: CGSize) {
        self.player.playerNode.frame = CGRect(origin: CGPoint(), size: size)
    }
}

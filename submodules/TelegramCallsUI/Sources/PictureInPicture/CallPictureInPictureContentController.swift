import Foundation
import UIKit
import AVKit

/// The window's view controller: holds the content view and keeps it at the window's size.
@available(iOS 15.0, *)
final class CallPictureInPictureContentController: AVPictureInPictureVideoCallViewController {
    let contentView: CallPictureInPictureContentView

    init(contentView: CallPictureInPictureContentView) {
        self.contentView = contentView

        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        self.view.addSubview(self.contentView)
        self.contentView.frame = self.view.bounds
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        self.contentView.frame = self.view.bounds
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        coordinator.animate(alongsideTransition: { _ in
            self.contentView.frame = CGRect(origin: CGPoint(), size: size)
        })
    }
}

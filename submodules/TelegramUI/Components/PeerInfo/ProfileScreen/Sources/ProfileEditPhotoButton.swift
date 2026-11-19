import Foundation
import UIKit
import Display

/// Edit mode's photo affordance under the avatar (slice 4b, Decision 2; today's `PeerInfoHeaderEditingContentNode`
/// button): "Set Photo" or "Change Photo" in the accent colour, centred. The page frames it at the name's place and the
/// fields go under it. Kinds that edit their own photo (an own bot; later the account, groups and channels) show it.
final class ProfileEditPhotoButton: UIView {
    static let height: CGFloat = 44.0

    var onTap: (() -> Void)?

    private let button = HighlightTrackingButton()
    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.titleLabel.isUserInteractionEnabled = false
        self.button.addSubview(self.titleLabel)
        self.addSubview(self.button)
        self.button.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        self.button.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            if highlighted {
                self.titleLabel.layer.removeAnimation(forKey: "opacity")
                self.titleLabel.alpha = 0.4
            } else {
                self.titleLabel.alpha = 1.0
                self.titleLabel.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func pressed() {
        self.onTap?()
    }

    /// Lays the title out centred in `size` (the page's frame for it).
    func update(title: String, color: UIColor, fontSize: CGFloat, size: CGSize) {
        self.titleLabel.attributedText = NSAttributedString(string: title, font: Font.regular(fontSize), textColor: color)
        let titleSize = self.titleLabel.sizeThatFits(size)
        let titleFrame = CGRect(x: floor((size.width - ceil(titleSize.width)) / 2.0), y: floor((size.height - ceil(titleSize.height)) / 2.0), width: ceil(titleSize.width), height: ceil(titleSize.height))
        // The button takes the title's width and the row's height, so a touch beside the text falls through.
        self.button.frame = CGRect(x: titleFrame.minX - 12.0, y: 0.0, width: titleFrame.width + 24.0, height: size.height)
        self.titleLabel.frame = titleFrame.offsetBy(dx: -self.button.frame.minX, dy: 0.0)
        self.button.accessibilityLabel = title
        self.button.accessibilityTraits = .button
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }
}

import Foundation
import UIKit
import Display
import ComponentFlow
import AppBundle

/// What a paused video shows over its blurred last frame: a dimming, the pause icon and "Video is paused", centered, as
/// a video chat's participant tile does (`VideoChatParticipantVideoStatusComponent`).
final class VideoPausedOverlayLayer: SimpleLayer {
    private let dimLayer: SimpleLayer
    private let contentLayer: SimpleLayer
    private let iconLayer: SimpleLayer
    private let titleLayer: SimpleLayer

    private var titleParams: (title: String, constrainedWidth: CGFloat)?
    private var titleSize: CGSize = CGSize()

    override init() {
        self.dimLayer = SimpleLayer()
        self.contentLayer = SimpleLayer()
        self.iconLayer = SimpleLayer()
        self.titleLayer = SimpleLayer()

        super.init()

        self.masksToBounds = true
        if #available(iOS 13.0, *) {
            self.cornerCurve = .circular
        }

        self.dimLayer.backgroundColor = UIColor(white: 0.0, alpha: 0.3).cgColor
        self.addSublayer(self.dimLayer)

        if let image = generateTintedImage(image: UIImage(bundleImageName: "Call/Pause"), color: .white) {
            self.iconLayer.contents = image.cgImage
            self.iconLayer.contentsScale = image.scale
            self.iconLayer.bounds = CGRect(origin: CGPoint(), size: image.size)
        }
        self.contentLayer.addSublayer(self.iconLayer)
        self.contentLayer.addSublayer(self.titleLayer)
        self.addSublayer(self.contentLayer)
    }

    override init(layer: Any) {
        self.dimLayer = SimpleLayer()
        self.contentLayer = SimpleLayer()
        self.iconLayer = SimpleLayer()
        self.titleLayer = SimpleLayer()

        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// - Parameters:
    ///   - isCompact: the minimized video: the icon and title are drawn smaller.
    func update(size: CGSize, cornerRadius: CGFloat, title: String, isCompact: Bool, transition: ComponentTransition) {
        let scale: CGFloat = isCompact ? 0.825 : 1.0

        let constrainedWidth = max(1.0, floor((size.width - 8.0 * 2.0) / scale))
        if self.titleParams?.title != title || self.titleParams?.constrainedWidth != constrainedWidth {
            self.titleParams = (title, constrainedWidth)

            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .center
            let attributedTitle = NSAttributedString(string: title, attributes: [
                .font: Font.semibold(14.0),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraphStyle
            ])
            let titleBounds = attributedTitle.boundingRect(with: CGSize(width: constrainedWidth, height: 100.0), options: .usesLineFragmentOrigin, context: nil)
            let titleSize = CGSize(width: ceil(titleBounds.width), height: ceil(titleBounds.height))
            self.titleSize = titleSize

            let image = UIGraphicsImageRenderer(size: titleSize).image { _ in
                attributedTitle.draw(with: CGRect(origin: CGPoint(), size: titleSize), options: .usesLineFragmentOrigin, context: nil)
            }
            self.titleLayer.contents = image.cgImage
            self.titleLayer.contentsScale = image.scale
        }

        transition.setFrame(layer: self.dimLayer, frame: CGRect(origin: CGPoint(), size: size))
        transition.setCornerRadius(layer: self, cornerRadius: cornerRadius)

        let iconSize = self.iconLayer.bounds.size
        let spacing: CGFloat = 18.0
        let contentHeight = iconSize.height + spacing + self.titleSize.height

        transition.setFrame(layer: self.contentLayer, frame: CGRect(origin: CGPoint(), size: size))
        transition.setPosition(layer: self.iconLayer, position: CGPoint(x: size.width * 0.5, y: floor((size.height - contentHeight) * 0.5) + iconSize.height * 0.5))
        let titleFrame = CGRect(origin: CGPoint(x: floor((size.width - self.titleSize.width) * 0.5), y: floor((size.height - contentHeight) * 0.5) + iconSize.height + spacing), size: self.titleSize)
        transition.setFrame(layer: self.titleLayer, frame: titleFrame)
        transition.setSublayerTransform(layer: self.contentLayer, transform: CATransform3DMakeScale(scale, scale, 1.0))
    }
}

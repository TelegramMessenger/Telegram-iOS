import Foundation
import UIKit
import ProfileModel

/// The header's colours over a page in the standard look (`ProfileColorExtent.header`): the coloured look's gradient (its stops at the page's 0, 306 and 437 pt, the top colour on up, so a pull
/// never uncovers the screen above it), masked by a blurred edge into the page behind the first card
/// (`ProfileHeaderColorFade`).
///
/// It lies at the bottom of the page's content, under the photo, so it scrolls and stretches with the header and leaves
/// with it: once the header has collapsed, only the pocket's colour stays under the bar. The page's pass moves it with
/// the expanded photo's content shift. The photo's open fades it out in the look switch that turns the header to the
/// look over the photo, which then fades into the standard page as a standard profile's does, in one switch with the
/// photo's start.
final class ProfileHeaderColorView: UIView {
    /// How far above the page's top the colour reaches (a pull, the photo's stretch).
    static let reachAbove: CGFloat = 2000.0
    /// The mask's stops over the edge.
    private static let edgeStopCount = 13

    /// The colours, under the edge's mask: the photo's open fades them (`updateHeaderColor`, in the look switch), while
    /// the view's own alpha is the chat tabs' reveal.
    let fadeView = UIView()
    private let gradientLayer = CAGradientLayer()
    /// The colours' own opacity: the header's collapse fades them (`profileHeaderColorPresence`, the page's pass).
    var colorLayer: CALayer {
        return self.gradientLayer
    }
    private let maskLayer = CAGradientLayer()
    private var key: (gradient: ProfileGradient, fade: ProfileHeaderColorFade, width: CGFloat)?

    /// The frame at rest (no content shift), in the page's content.
    private(set) var restFrame: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.gradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.maskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.maskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.fadeView.isUserInteractionEnabled = false
        self.addSubview(self.fadeView)
        self.fadeView.layer.addSublayer(self.gradientLayer)
        self.layer.mask = self.maskLayer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Lays the colours out for `gradient` down to `fade`'s end; the parent places the view at `restFrame` (shifted by the
    /// photo's content shift).
    func update(gradient: ProfileGradient, fade: ProfileHeaderColorFade, width: CGFloat) {
        let top = -ProfileHeaderColorView.reachAbove
        let height = max(1.0, fade.endY - top)
        self.restFrame = CGRect(x: 0.0, y: top, width: width, height: height)
        if let key = self.key, key.gradient == gradient, key.fade == fade, key.width == width {
            return
        }
        self.key = (gradient, fade, width)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        let bounds = CGRect(x: 0.0, y: 0.0, width: width, height: height)
        self.fadeView.frame = bounds
        self.gradientLayer.frame = bounds
        self.maskLayer.frame = bounds

        // The gradient is linear between its stops, so its stops above the edge's end draw it exactly.
        var colorStops: [CGFloat] = [top, 0.0, ProfileGradient.midY, ProfileGradient.edgeY].filter { $0 < fade.endY }
        colorStops.append(fade.endY)
        self.gradientLayer.colors = colorStops.map { UIColor(gradient.color(atY: $0)).cgColor }
        self.gradientLayer.locations = colorStops.map { NSNumber(value: Double(($0 - top) / height)) }

        let edge = fade.stops(count: ProfileHeaderColorView.edgeStopCount)
        let maskStops: [(y: CGFloat, alpha: CGFloat)] = [(top, 1.0)] + edge
        self.maskLayer.colors = maskStops.map { UIColor(white: 0.0, alpha: $0.alpha).cgColor }
        self.maskLayer.locations = maskStops.map { NSNumber(value: Double(max(0.0, min(1.0, ($0.y - top) / height)))) }
    }
}

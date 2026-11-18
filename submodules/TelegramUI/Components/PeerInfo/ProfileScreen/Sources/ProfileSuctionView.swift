import Foundation
import UIKit
import Display
import ProfileModel

/// The avatar drawn into the Dynamic Island (F §3.7) on Core Animation layers, so that a baked flight carries it with
/// the avatar (ProfileScreen/CLAUDE.md, "The suck-in into the island"):
/// - the island's capsule and the neck in black (`ProfileSuctionPaths.black`), masked to leave the photo out (`hole`);
/// - over the photo, clipped to it (`avatar`), the darkening and the island's 36 pt shade, stacked (the shader it
///   replaced took the larger of the two).
///
/// It samples nothing: the avatar under it is the live view, clipped and scaled by the header.
final class ProfileSuctionView: UIView {
    /// `1 − smoothstep(0, 36, d)` at d = 0, 9, 18, 27, 36: the shader's shade, as gradient stops.
    private static let shadeFalloff: [CGFloat] = [1.0, 0.84375, 0.5, 0.15625, 0.0]

    private let blackLayer = CAShapeLayer()
    private let holeLayer = CAShapeLayer()
    private let darkContainer = CALayer()
    private let avatarMaskLayer = CAShapeLayer()
    private let darkLayer = CALayer()
    private let shadeLayer = CAGradientLayer()
    private var laidOut: (size: CGSize, islandBottom: CGFloat)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false

        let black = UIColor.black.cgColor
        for shape in [self.blackLayer, self.holeLayer, self.avatarMaskLayer] {
            shape.contentsScale = UIScreenScale
            shape.fillColor = black
        }
        self.holeLayer.fillRule = .evenOdd
        self.blackLayer.mask = self.holeLayer
        self.darkLayer.backgroundColor = black
        self.darkLayer.opacity = 0.0
        self.shadeLayer.opacity = 0.0
        self.shadeLayer.colors = ProfileSuctionView.shadeFalloff.map { UIColor(white: 0.0, alpha: $0).cgColor }
        self.darkContainer.mask = self.avatarMaskLayer
        self.darkContainer.addSublayer(self.darkLayer)
        self.darkContainer.addSublayer(self.shadeLayer)
        self.layer.addSublayer(self.blackLayer)
        self.layer.addSublayer(self.darkContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Everything in this view's coordinates (`size` its bounds' size, fixed per layout). The paths and the two
    /// opacities go through the pass's writer, at every step; the layers' frames and the shade's stops follow the
    /// layout only, so they are set directly when it changes.
    func apply(size: CGSize, paths: ProfileSuctionPaths, darkening: CGFloat, islandShade: CGFloat, islandBottom: CGFloat, writer: ProfileMotionWriter) {
        if self.laidOut?.size != size || self.laidOut?.islandBottom != islandBottom {
            self.laidOut = (size, islandBottom)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let bounds = CGRect(origin: CGPoint(), size: size)
            for layer in [self.blackLayer, self.holeLayer, self.darkContainer, self.avatarMaskLayer, self.darkLayer] as [CALayer] {
                layer.frame = bounds
            }
            // Black down to the island's bottom, then the falloff over 36 pt.
            let height = max(1.0, islandBottom + 36.0)
            self.shadeLayer.frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: height)
            let top = max(0.0, islandBottom) / height
            let falloff = ProfileSuctionView.shadeFalloff
            self.shadeLayer.locations = falloff.indices.map { NSNumber(value: Double(top + (1.0 - top) * CGFloat($0) / CGFloat(falloff.count - 1))) }
            CATransaction.commit()
        }
        writer.path(self.blackLayer, paths.black)
        writer.path(self.holeLayer, paths.hole)
        writer.path(self.avatarMaskLayer, paths.avatar)
        writer.opacity(self.darkLayer, Float(darkening))
        writer.opacity(self.shadeLayer, Float(islandShade))
    }
}

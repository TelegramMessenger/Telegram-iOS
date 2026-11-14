import Foundation
import UIKit
import ComponentFlow
import Display
import ProfileModel

extension UIColor {
    convenience init(_ rgb: ProfileRGB, alpha: CGFloat = 1.0) {
        self.init(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: alpha)
    }
}

/// The page's backdrop: the coloured look's gradient (stops at 0, 306 and 437 pt from the screen's top, the edge colour
/// below; F §2.0), or the theme's page colour. It is fixed to the screen behind the scrolling page, as the prototype's is
/// (G's stills: the same screen y has the same colour at scroll 0, 110 and 166), so a pull never uncovers the window.
final class ProfileBackdropView: UIView {
    private let gradientLayer: CAGradientLayer

    override init(frame: CGRect) {
        self.gradientLayer = CAGradientLayer()
        self.gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.gradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)

        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.layer.addSublayer(self.gradientLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `pageColor` is used by the standard look. An animated `transition` (the switch between the looks as a coloured
    /// profile's tabs pin) animates the gradient's stops and the background as colours; the standard look is the same
    /// gradient in the page colour.
    func update(size: CGSize, look: ProfileLook, pageColor: UIColor, transition: ComponentTransition = .immediate) {
        var animationDuration: Double?
        if case let .curve(duration, _) = transition.animation {
            animationDuration = duration
        }
        // A switch reversed during the previous one's fade starts from what is on screen, not from that fade's end.
        let previousColors = (self.gradientLayer.animation(forKey: "lookSwitch") != nil ? self.gradientLayer.presentation()?.colors : nil) ?? self.gradientLayer.colors
        let previousBackground = (self.layer.animation(forKey: "lookSwitch") != nil ? self.layer.presentation()?.backgroundColor : nil) ?? self.layer.backgroundColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }

        let height = max(size.height, ProfileGradient.edgeY + 1.0)
        self.gradientLayer.frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: height)
        self.gradientLayer.locations = [0.0, NSNumber(value: Double(ProfileGradient.midY / height)), NSNumber(value: Double(ProfileGradient.edgeY / height))]

        switch look {
        case let .colorful(colors):
            let gradient = ProfileGradient(colors)
            self.gradientLayer.colors = [UIColor(gradient.top).cgColor, UIColor(gradient.mid).cgColor, UIColor(gradient.bottom).cgColor]
            self.backgroundColor = UIColor(gradient.bottom)
        case .standard:
            self.gradientLayer.colors = [pageColor.cgColor, pageColor.cgColor, pageColor.cgColor]
            self.backgroundColor = pageColor
        }

        if let animationDuration {
            if let previousColors, let colors = self.gradientLayer.colors {
                let animation = CABasicAnimation(keyPath: "colors")
                animation.fromValue = previousColors
                animation.toValue = colors
                animation.duration = animationDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.gradientLayer.add(animation, forKey: "lookSwitch")
            }
            if let previousBackground, let background = self.layer.backgroundColor {
                let animation = CABasicAnimation(keyPath: "backgroundColor")
                animation.fromValue = previousBackground
                animation.toValue = background
                animation.duration = animationDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.layer.add(animation, forKey: "lookSwitch")
            }
        }
    }
}

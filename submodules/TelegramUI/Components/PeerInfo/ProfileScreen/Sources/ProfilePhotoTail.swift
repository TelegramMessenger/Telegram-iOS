import Foundation
import UIKit
import ImageBlur
import ProfileModel

/// The fade that dissolves the expanded photo into the page (F §2.3, `ProfileMorph.swift:108-240`); the reflection and the
/// blur behind the titles are the photo list's own (`ProfilePhotoView`). Drawn in 8-bit standard range: `blurredImage`
/// reads 8-bit ARGB, and the default extended range comes out as noise (2a's trap). `blurredImage` is a three-pass box
/// blur, a Gaussian of about half its box: the prototype's blur radius 10 is a box of 21 at 1×.
enum ProfilePhotoTail {
    private static func format() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        format.preferredRange = .standard
        return format
    }

    /// The fade (`HeaderFade`): an elliptical gradient, white 1 → 1 at 0.63811 → 0.32 at 0.895151 → 0, its half-axes
    /// 743.6 × 331 about the centre of the rect (−61, −193, 525, 662) it is clipped to, blurred 10; every length scaled by
    /// `width / 402`. The image starts 193·k above the photo's top (`fadeTopInset`), so the blur has room above it.
    static func fade(width: CGFloat) -> UIImage? {
        guard width > 0.0 else {
            return nil
        }
        let scale = width / ProfilePhotoMetrics.referenceWidth
        let topInset = self.fadeTopInset(width: width)
        let size = CGSize(width: width, height: topInset + width + ProfilePhotoMetrics.reflectionHeight)
        let image = UIGraphicsImageRenderer(size: size, format: self.format()).image { context in
            let c = context.cgContext
            c.translateBy(x: 0.0, y: topInset)
            let base = ProfilePhotoMetrics.fadeRect
            let rect = CGRect(x: base.minX * scale, y: base.minY * scale, width: base.width * scale, height: base.height * scale)
            c.clip(to: rect)
            let radiusX = ProfilePhotoMetrics.fadeHalfAxes.width * scale
            let radiusY = ProfilePhotoMetrics.fadeHalfAxes.height * scale
            c.translateBy(x: rect.midX, y: rect.midY)
            c.scaleBy(x: radiusX / radiusY, y: 1.0)
            let colors = [
                UIColor(white: 1.0, alpha: 1.0).cgColor,
                UIColor(white: 1.0, alpha: 1.0).cgColor,
                UIColor(white: 1.0, alpha: 0.32).cgColor,
                UIColor(white: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.63811, 0.895151, 1.0]
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else {
                return
            }
            c.drawRadialGradient(gradient, startCenter: CGPoint(), startRadius: 0.0, endCenter: CGPoint(), endRadius: radiusY, options: [])
        }
        return blurredImage(image, radius: ProfilePhotoMetrics.fadeBlurRadius * 2.0 + 1.0)
    }

    /// How far above the photo's top the fade image begins.
    static func fadeTopInset(width: CGFloat) -> CGFloat {
        return ceil(-ProfilePhotoMetrics.fadeRect.minY * width / ProfilePhotoMetrics.referenceWidth)
    }
}

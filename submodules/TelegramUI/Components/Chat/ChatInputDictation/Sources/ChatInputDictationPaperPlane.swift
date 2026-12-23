import Foundation
import UIKit
import Display

/// The composer's send glyph (`Chat/Input/Text/SendIcon`, a paper plane) as a path in that asset's 30 × 30 box, from its
/// PDF, so that it can be drawn at any size: the asset is a bitmap at the sizes it was made for.
private let chatInputDictationPaperPlanePath: CGPath = {
    // The PDF's points, y up, moved by its (4, 6.437256) translation; flipped into the box, y down.
    let transform = CGAffineTransform(a: 1.0, b: 0.0, c: 0.0, d: -1.0, tx: 4.0, ty: 30.0 - 6.437256)
    let path = CGMutablePath()
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        return CGPoint(x: x, y: y).applying(transform)
    }
    path.move(to: p(1.374896, 9.472263))
    let curves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (1.374896, 9.472263, 9.427943, 12.958834, 12.114815, 14.069384),
        (17.229191, 16.183283, 18.291916, 16.550489, 18.984585, 16.562614),
        (19.136930, 16.565281, 19.477566, 16.527763, 19.698214, 16.349846),
        (19.884525, 16.199615, 19.935787, 15.996675, 19.960318, 15.854240),
        (19.984848, 15.711806, 20.015392, 15.387336, 19.991110, 15.133804),
        (19.713961, 12.240038, 18.514738, 5.217632, 17.904642, 1.976564),
        (17.646488, 0.605147, 17.138172, 0.145317, 16.646065, 0.100317),
        (15.576601, 0.002522, 14.764499, 0.802658, 13.728671, 1.477396),
        (12.107805, 2.533228, 11.192119, 3.190486, 9.618788, 4.220782),
        (7.800531, 5.411469, 8.979231, 6.065889, 10.015450, 7.135397),
        (10.286633, 7.415293, 14.998713, 11.674402, 15.089916, 12.060770),
        (15.101322, 12.109092, 15.111909, 12.289213, 15.004227, 12.384323),
        (14.896544, 12.479433, 14.737615, 12.446909, 14.622927, 12.421043),
        (14.379076, 12.366045, 6.854864, 7.318857, 6.854864, 7.318857),
        (6.854864, 7.318857, 5.752395, 6.566566, 4.857699, 6.585774),
        (4.200145, 6.599892, 2.935277, 6.955233, 1.994976, 7.258969),
        (0.841660, 7.631515, -0.074973, 7.828483, 0.004845, 8.461180),
        (0.067207, 8.955502, 1.374896, 9.472263, 1.374896, 9.472263)
    ]
    for (x1, y1, x2, y2, x, y) in curves {
        path.addCurve(to: p(x, y), control1: p(x1, y1), control2: p(x2, y2))
    }
    path.closeSubpath()
    return path
}()

/// The paper plane, `scale` times as large as on the composer's send button, on a canvas as much larger than that
/// button's image (34 × 34, the glyph's box in its middle), so that it sits on a larger circle as it sits on the button.
public func chatInputDictationPaperPlaneImage(scale: CGFloat, color: UIColor) -> UIImage? {
    let side = ceil(34.0 * scale)
    return generateImage(CGSize(width: side, height: side), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.translateBy(x: (size.width - 30.0 * scale) * 0.5, y: (size.height - 30.0 * scale) * 0.5)
        context.scaleBy(x: scale, y: scale)
        context.addPath(chatInputDictationPaperPlanePath)
        context.setFillColor(color.cgColor)
        context.fillPath(using: .evenOdd)
    })
}

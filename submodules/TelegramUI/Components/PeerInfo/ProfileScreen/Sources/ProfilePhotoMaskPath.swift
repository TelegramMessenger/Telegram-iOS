import CoreGraphics

/// A rectangle with its own top and bottom corner radii (the photo's: it meets the screen's corners at the top while its
/// bottom squares off).
func profilePhotoMaskPath(size: CGSize, topRadius: CGFloat, bottomRadius: CGFloat) -> CGPath {
    let width = size.width
    let height = size.height
    let top = max(0.0, min(topRadius, width / 2.0, height / 2.0))
    let bottom = max(0.0, min(bottomRadius, width / 2.0, height / 2.0))
    let path = CGMutablePath()
    path.move(to: CGPoint(x: top, y: 0.0))
    path.addLine(to: CGPoint(x: width - top, y: 0.0))
    path.addArc(center: CGPoint(x: width - top, y: top), radius: top, startAngle: -CGFloat.pi / 2.0, endAngle: 0.0, clockwise: false)
    path.addLine(to: CGPoint(x: width, y: height - bottom))
    path.addArc(center: CGPoint(x: width - bottom, y: height - bottom), radius: bottom, startAngle: 0.0, endAngle: CGFloat.pi / 2.0, clockwise: false)
    path.addLine(to: CGPoint(x: bottom, y: height))
    path.addArc(center: CGPoint(x: bottom, y: height - bottom), radius: bottom, startAngle: CGFloat.pi / 2.0, endAngle: CGFloat.pi, clockwise: false)
    path.addLine(to: CGPoint(x: 0.0, y: top))
    path.addArc(center: CGPoint(x: top, y: top), radius: top, startAngle: CGFloat.pi, endAngle: CGFloat.pi * 1.5, clockwise: false)
    path.closeSubpath()
    return path
}

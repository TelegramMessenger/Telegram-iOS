import Foundation
import CoreGraphics
import QuartzCore

public enum GridZoomMath {
    public static func targetOffset(anchorFrame: CGRect, pointInView: CGPoint, relativePosition: CGPoint, contentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        let maxOffset = max(0.0, contentHeight - viewportHeight)
        let fraction = min(1.0, max(0.0, relativePosition.y))
        let offset = anchorFrame.minY + fraction * anchorFrame.height - pointInView.y
        guard offset.isFinite else {
            return 0.0
        }
        return min(max(0.0, offset), maxOffset)
    }

    public static func transform(scaleX: CGFloat, scaleY: CGFloat, about point: CGPoint, layerPosition: CGPoint) -> CATransform3D {
        let dx = point.x - layerPosition.x
        let dy = point.y - layerPosition.y
        return CATransform3DConcat(CATransform3DMakeScale(scaleX, scaleY, 1.0), CATransform3DMakeTranslation((1.0 - scaleX) * dx, (1.0 - scaleY) * dy, 0.0))
    }

    public static func relativePosition(of point: CGPoint, in frame: CGRect) -> CGPoint {
        guard frame.width > 0.0, frame.height > 0.0 else {
            return CGPoint(x: 0.5, y: 0.5)
        }
        return CGPoint(x: min(1.0, max(0.0, (point.x - frame.minX) / frame.width)), y: min(1.0, max(0.0, (point.y - frame.minY) / frame.height)))
    }
}

import Foundation
import UIKit

final class SupportTemplatesIconView: UIView {
    static let size = CGSize(width: 26.0, height: 26.0)

    private struct Line {
        let position: CGPoint
        let rotation: CGFloat
        let scale: CGFloat
        let opacity: Float
    }

    private static let center = CGPoint(x: 13.0, y: 13.0)
    private static let lineX: CGFloat = 14.55
    private static let lineYs: [CGFloat] = [9.9, 13.0, 16.1]
    private static let lineScale: CGFloat = 0.85
    private static let listLines: [Line] = lineYs.map { Line(position: CGPoint(x: lineX, y: $0), rotation: 0.0, scale: lineScale, opacity: 1.0) }
    private static let closeLines: [Line] = [
        Line(position: center, rotation: .pi / 4.0, scale: 1.0, opacity: 1.0),
        Line(position: center, rotation: 0.0, scale: 0.1, opacity: 0.0),
        Line(position: center, rotation: -.pi / 4.0, scale: 1.0, opacity: 1.0)
    ]
    private static let listOutline = outlinePath(CGRect(x: 4.0, y: 5.9, width: 18.0, height: 14.2), radius: 4.0)
    private static let closeOutline = outlinePath(CGRect(x: 4.0, y: 4.0, width: 18.0, height: 18.0), radius: 9.0)

    private let outline = CAShapeLayer()
    private let lines = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    private let dots = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    private var isClose = false

    private static func outlinePath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let handle = radius * 0.5522847
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control1: CGPoint(x: rect.maxX - radius + handle, y: rect.minY), control2: CGPoint(x: rect.maxX, y: rect.minY + radius - handle))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control1: CGPoint(x: rect.maxX, y: rect.maxY - radius + handle), control2: CGPoint(x: rect.maxX - radius + handle, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius), control1: CGPoint(x: rect.minX + radius - handle, y: rect.maxY), control2: CGPoint(x: rect.minX, y: rect.maxY - radius + handle))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control1: CGPoint(x: rect.minX, y: rect.minY + radius - handle), control2: CGPoint(x: rect.minX + radius - handle, y: rect.minY))
        path.closeSubpath()
        return path
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.layer.allowsGroupOpacity = true

        self.outline.lineWidth = 1.5
        self.outline.fillColor = nil
        self.layer.addSublayer(self.outline)

        let linePath = CGMutablePath()
        linePath.move(to: CGPoint(x: -4.2, y: 0.0))
        linePath.addLine(to: CGPoint(x: 4.2, y: 0.0))
        for line in self.lines {
            line.path = linePath
            line.lineWidth = 1.5
            line.lineCap = .round
            line.fillColor = nil
            self.layer.addSublayer(line)
        }

        let dotPath = CGPath(ellipseIn: CGRect(x: -0.85, y: -0.85, width: 1.7, height: 1.7), transform: nil)
        for (index, dot) in self.dots.enumerated() {
            dot.path = dotPath
            dot.position = CGPoint(x: 8.1, y: SupportTemplatesIconView.lineYs[index])
            self.layer.addSublayer(dot)
        }

        self.apply(isClose: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(color: UIColor) {
        self.outline.strokeColor = color.cgColor
        for line in self.lines {
            line.strokeColor = color.cgColor
        }
        for dot in self.dots {
            dot.fillColor = color.cgColor
        }
    }

    private func apply(isClose: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.outline.path = isClose ? SupportTemplatesIconView.closeOutline : SupportTemplatesIconView.listOutline
        let states = isClose ? SupportTemplatesIconView.closeLines : SupportTemplatesIconView.listLines
        for (line, state) in zip(self.lines, states) {
            line.position = state.position
            line.opacity = state.opacity
            line.transform = CATransform3DScale(CATransform3DMakeRotation(state.rotation, 0.0, 0.0, 1.0), state.scale, 1.0, 1.0)
        }
        for dot in self.dots {
            dot.opacity = isClose ? 0.0 : 1.0
            dot.transform = CATransform3DMakeScale(isClose ? 0.2 : 1.0, isClose ? 0.2 : 1.0, 1.0)
        }
        CATransaction.commit()
    }

    private func spring(_ layer: CALayer, keyPath: String, from: Any?, to: Any?, stiffness: CGFloat, damping: CGFloat, delay: Double = 0.0) {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.stiffness = stiffness
        animation.damping = damping
        animation.fromValue = from
        animation.toValue = to
        animation.duration = animation.settlingDuration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.fillMode = .backwards
        if delay > 0.0 {
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        }
        layer.add(animation, forKey: keyPath)
    }

    private func fade(_ layer: CALayer, from: Float, to: Float, delay: Double) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 0.14
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.fillMode = .backwards
        if delay > 0.0 {
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        }
        layer.add(animation, forKey: "opacity")
    }

    func setIsClose(_ isClose: Bool, animated: Bool) {
        guard self.isClose != isClose else {
            return
        }
        self.isClose = isClose

        guard animated else {
            for sublayer in [self.outline] + self.lines + self.dots {
                sublayer.removeAllAnimations()
            }
            self.apply(isClose: isClose)
            return
        }

        let outlineFrom = self.outline.presentation()?.path ?? self.outline.path
        let current = self.lines.map { line -> Line in
            let source = line.presentation() ?? line
            return Line(position: source.position, rotation: source.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0.0, scale: source.value(forKeyPath: "transform.scale.x") as? CGFloat ?? 1.0, opacity: source.opacity)
        }
        let dotsCurrent = self.dots.map { dot -> (opacity: Float, scale: CGFloat) in
            let source = dot.presentation() ?? dot
            return (source.opacity, source.value(forKeyPath: "transform.scale.x") as? CGFloat ?? 1.0)
        }

        self.apply(isClose: isClose)

        self.spring(self.outline, keyPath: "path", from: outlineFrom, to: self.outline.path, stiffness: 420.0, damping: 34.0)

        let targets = isClose ? SupportTemplatesIconView.closeLines : SupportTemplatesIconView.listLines
        for index in self.lines.indices {
            let line = self.lines[index]
            let from = current[index]
            let to = targets[index]
            self.spring(line, keyPath: "position", from: from.position, to: to.position, stiffness: 420.0, damping: 34.0, delay: isClose ? 0.0 : 0.05)
            self.spring(line, keyPath: "transform.rotation.z", from: from.rotation, to: to.rotation, stiffness: 420.0, damping: 24.0, delay: isClose ? 0.05 : 0.0)
            self.spring(line, keyPath: "transform.scale.x", from: from.scale, to: to.scale, stiffness: 420.0, damping: 34.0)
            if from.opacity != to.opacity {
                self.fade(line, from: from.opacity, to: to.opacity, delay: isClose ? 0.0 : 0.1)
            }
        }
        for (dot, from) in zip(self.dots, dotsCurrent) {
            self.fade(dot, from: from.opacity, to: isClose ? 0.0 : 1.0, delay: isClose ? 0.0 : 0.12)
            self.spring(dot, keyPath: "transform.scale", from: from.scale, to: isClose ? 0.2 : 1.0, stiffness: 420.0, damping: 34.0, delay: isClose ? 0.0 : 0.12)
        }
    }
}

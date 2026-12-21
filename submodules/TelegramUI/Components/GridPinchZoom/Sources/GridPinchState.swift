import Foundation
import CoreGraphics

public struct GridZoomAnchor: Equatable {
    public var key: AnyHashable
    public var pointInView: CGPoint
    public var relativePosition: CGPoint

    public init(key: AnyHashable, pointInView: CGPoint, relativePosition: CGPoint) {
        self.key = key
        self.pointInView = pointInView
        self.relativePosition = relativePosition
    }
}

public struct GridPinchState {
    static let maxOvershoot: CGFloat = 0.12
    static let velocityThreshold: CGFloat = 0.5
    private static let epsilon: CGFloat = 1e-9

    public let startColumns: Int
    public let anchor: GridZoomAnchor
    private let columns: [Int]
    private let startPosition: CGFloat
    private var scale: CGFloat = 1.0
    private var rawPosition: CGFloat
    public private(set) var current: (from: Int, to: Int, progress: CGFloat)

    public init(startColumns: Int, anchor: GridZoomAnchor, columns: [Int]) {
        self.init(startColumns: startColumns, anchor: anchor, toward: startColumns, startProgress: 0.0, columns: columns)
    }

    public init(startColumns: Int, anchor: GridZoomAnchor, toward target: Int, startProgress: CGFloat, columns: [Int]) {
        self.startColumns = startColumns
        self.anchor = anchor
        let sorted = columns.sorted()
        self.columns = sorted.isEmpty ? [startColumns] : sorted
        let from = GridPinchState.position(of: startColumns)
        let to = GridPinchState.position(of: target)
        self.startPosition = from + (to - from) * min(1.25, max(-0.25, startProgress))
        self.rawPosition = self.startPosition
        self.current = (startColumns, startColumns, 0.0)
        self.current = self.resolve(self.startPosition)
    }

    public static func position(of columns: Int) -> CGFloat {
        return log(CGFloat(columns))
    }

    private var bounds: (CGFloat, CGFloat) {
        return (GridPinchState.position(of: self.columns[0]), GridPinchState.position(of: self.columns[self.columns.count - 1]))
    }

    private func resolve(_ position: CGFloat) -> (from: Int, to: Int, progress: CGFloat) {
        let columns = self.columns
        let start = GridPinchState.position(of: self.startColumns)
        if position > start + GridPinchState.epsilon {
            for index in 1 ..< columns.count {
                let upper = GridPinchState.position(of: columns[index])
                if upper >= position - GridPinchState.epsilon && upper > start {
                    let lower = GridPinchState.position(of: columns[index - 1])
                    return (columns[index - 1], columns[index], min(1.0, max(0.0, (position - lower) / (upper - lower))))
                }
            }
        } else if position < start - GridPinchState.epsilon {
            for index in stride(from: columns.count - 2, through: 0, by: -1) {
                let lower = GridPinchState.position(of: columns[index])
                if lower <= position + GridPinchState.epsilon && lower < start {
                    let upper = GridPinchState.position(of: columns[index + 1])
                    return (columns[index + 1], columns[index], min(1.0, max(0.0, (upper - position) / (upper - lower))))
                }
            }
        }
        return (self.startColumns, self.startColumns, 0.0)
    }

    public mutating func update(scale: CGFloat) -> (from: Int, to: Int, progress: CGFloat) {
        let scale = scale.isFinite && scale > 0.0 ? scale : self.scale
        self.scale = scale
        self.rawPosition = self.startPosition - log(scale)
        let (lower, upper) = self.bounds
        self.current = self.resolve(min(upper, max(lower, self.rawPosition)))
        return self.current
    }

    public var overshoot: CGFloat {
        let (lower, upper) = self.bounds
        let excess: CGFloat
        if self.rawPosition > upper {
            excess = self.rawPosition - upper
        } else if self.rawPosition < lower {
            excess = self.rawPosition - lower
        } else {
            return 0.0
        }
        let limit = GridPinchState.maxOvershoot
        let banded = (1.0 - 1.0 / (abs(excess) * 0.55 / limit + 1.0)) * limit
        return excess > 0.0 ? banded : -banded
    }

    public func progressVelocity(scaleVelocity: CGFloat) -> CGFloat {
        let (from, to, _) = self.current
        guard from != to, scaleVelocity.isFinite else {
            return 0.0
        }
        let span = GridPinchState.position(of: to) - GridPinchState.position(of: from)
        return -scaleVelocity / self.scale / span
    }

    public func settle(velocity: CGFloat) -> Int {
        let (from, to, progress) = self.current
        guard from != to else {
            return from
        }
        if abs(velocity) > GridPinchState.velocityThreshold {
            let towardFewerColumns = velocity > 0.0
            return (to < from) == towardFewerColumns ? to : from
        }
        return progress >= 0.5 ? to : from
    }
}

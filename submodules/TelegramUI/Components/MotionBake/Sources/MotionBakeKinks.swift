import Foundation
import CoreGraphics

/// One vertex of a scroll motion: a time (seconds from its start) and the offset there.
public struct MotionBakeVertex: Equatable {
    public var t: Double
    public var offset: CGFloat

    public init(t: Double, offset: CGFloat) {
        self.t = t
        self.offset = offset
    }
}

/// `vertices` with a vertex added wherever the path, linear between consecutive vertices (as a keyframe flight plays
/// it), crosses a kink strictly between two of them, at the time it reaches the kink. A recording on these vertices is
/// exact against the content's own linear keyframes even where the recorded pose bends. Sorted by time; a kink that a
/// vertex already sits on adds nothing.
public func motionBakeInsertingKinkVertices(_ vertices: [MotionBakeVertex], kinks: [CGFloat]) -> [MotionBakeVertex] {
    guard vertices.count > 1, !kinks.isEmpty else {
        return vertices
    }
    var result: [MotionBakeVertex] = []
    result.reserveCapacity(vertices.count + 4)
    for index in 0 ..< vertices.count {
        let vertex = vertices[index]
        if index > 0 {
            let previous = vertices[index - 1]
            let low = min(previous.offset, vertex.offset)
            let high = max(previous.offset, vertex.offset)
            var crossings: [MotionBakeVertex] = []
            for kink in kinks where kink > low && kink < high {
                let fraction = Double((kink - previous.offset) / (vertex.offset - previous.offset))
                crossings.append(MotionBakeVertex(t: previous.t + (vertex.t - previous.t) * fraction, offset: kink))
            }
            crossings.sort(by: { $0.t < $1.t })
            result.append(contentsOf: crossings)
        }
        result.append(vertex)
    }
    return result
}

import CoreGraphics

/// The camera screen's easing step (the model keeps its own, internal there): 0 below `edge0`, 1 above `edge1`, the
/// cubic Hermite in between.
@inline(__always) func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
}

/// Linear interpolation from `a` (t = 0) to `b` (t = 1); the model keeps its own, internal there.
@inline(__always) func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    return a + (b - a) * t
}

import Foundation
import CoreGraphics

/// A drop's Metal surface: the radius its shader draws at and its layers' side, one size for the drop's life (the user,
/// 2026-11-18: "keep the blob surfaces always at the same size, and scale them as layers instead. Resizing metal surfaces
/// is expensive"; MetalEngine/CLAUDE.md). The drop's size on screen is its layer's scale, `radius on screen / radius`, in
/// the live layout and in a bake alike.
public struct ProfileGiftDropSurface: Equatable {
    public let radius: CGFloat
    public let side: CGFloat
}

/// The surface for a drop on ring `ringIndex`: drawn at the ring's size on the near side (perspective 1.32), the largest
/// it is shown at rest with three gifts or fewer; a held drop (up to three times) and the spring's overshoot are scaled up
/// from it. The side holds the beat's ripple inside the layer (1.14, a baked motion's), the pull's rubber band (0.55
/// radii either way) and the halo (the shader's, 22.5 pt out at most), in 16 pt steps.
public func profileGiftDropSurface(ringIndex: Int) -> ProfileGiftDropSurface {
    let radius = ProfileOrbitRing.all[ringIndex].size * 1.32
    let reach = radius * 2.0 * 1.14 + 48.0 + radius * 0.55 * 2.0
    return ProfileGiftDropSurface(radius: radius, side: (reach / 16.0).rounded(.up) * 16.0)
}

/// The liquid's pull as the shader draws it in a surface of `renderRadius` shown at `radius`: the pull held on a rubber band
/// of 0.55 shown radii (`Jelly.rubber`: nearly level at first, never past the band), in the surface's points.
public func profileGiftDropSurfacePull(_ pull: CGSize, radius: CGFloat, renderRadius: CGFloat) -> CGSize {
    let length = hypot(pull.width, pull.height)
    guard length > 0.01, radius > 0.0 else {
        return .zero
    }
    let limit = radius * 0.55
    let k = limit * tanh(length / limit) / length * (renderRadius / radius)
    return CGSize(width: pull.width * k, height: pull.height * k)
}

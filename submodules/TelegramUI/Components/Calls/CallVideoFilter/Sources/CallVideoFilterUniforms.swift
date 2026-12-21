import Foundation
import CoreGraphics

/// The adaptive filter's uniforms, laid out as `CallVideoFilterUniforms` in CallScreen's `CallVideoFilter.metal`
/// (a float2, then six floats: 32 bytes).
public struct CallVideoFilterUniforms {
    public var inputSize: SIMD2<Float>
    public var enlargement: Float
    public var strength: Float
    public var knob: Float
    public var lobeScale: Float
    public var coringLow: Float
    public var coringHigh: Float

    public init(_ parameters: CallVideoSharpening.Parameters, inputSize: CGSize) {
        self.inputSize = SIMD2<Float>(Float(max(1.0, inputSize.width)), Float(max(1.0, inputSize.height)))
        self.enlargement = parameters.enlargement
        self.strength = parameters.strength
        self.knob = parameters.knob
        self.lobeScale = parameters.lobeScale
        self.coringLow = parameters.coringLow
        self.coringHigh = parameters.coringHigh
    }
}

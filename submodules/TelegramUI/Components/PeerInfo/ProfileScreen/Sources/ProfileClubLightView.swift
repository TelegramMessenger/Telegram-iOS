import Foundation
import UIKit
import Metal
import Display
import MetalEngine

/// The night club's light (slice 8c, F §2.7, `ProfileClubLight.metal`): a screen-sized layer over the backdrop and under the
/// gifts and the photo. It draws only while the club shows; at rest it is hidden and renders nothing.
final class ProfileClubLightView: UIView {
    struct Parameters: Equatable {
        var avatarCenter: CGPoint
        var avatarRadius: CGFloat
        var club: CGFloat
        var beat: CGFloat
        var bass: CGFloat
        var fallback: UIColor
        /// Seven numbers a drop: x, y (in this view), radius, r, g, b, glow.
        var drops: [Float]
    }

    private final class ClubLayer: MetalEngineSubjectLayer, MetalEngineSubject {
        final class RenderState: RenderToLayerState {
            let pipelineState: MTLRenderPipelineState

            required init?(device: MTLDevice) {
                guard let library = profileMetalLibrary(device: device), let vertexFunction = library.makeFunction(name: "profileClubVertex"), let fragmentFunction = library.makeFunction(name: "profileClubFragment") else {
                    return nil
                }
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertexFunction
                descriptor.fragmentFunction = fragmentFunction
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                descriptor.colorAttachments[0].isBlendingEnabled = true
                descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
                descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                descriptor.colorAttachments[0].rgbBlendOperation = .add
                descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                descriptor.colorAttachments[0].alphaBlendOperation = .add
                guard let pipelineState = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: descriptor) else {
                    return nil
                }
                self.pipelineState = pipelineState
            }
        }

        struct ShaderParams: Equatable {
            var avatar: SIMD4<Float>
            var music: SIMD4<Float>
            var fallback: SIMD4<Float>
        }

        var internalData: MetalEngineSubjectInternalData?
        var params: ShaderParams? {
            didSet {
                if self.params != oldValue {
                    self.setNeedsUpdate()
                }
            }
        }
        var drops: [Float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0] {
            didSet {
                // The pools follow the drops even when the music's numbers hold still (Reduce Motion).
                if self.drops != oldValue {
                    self.setNeedsUpdate()
                }
            }
        }

        override init() {
            super.init()
            self.isOpaque = false
        }

        override init(layer: Any) {
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override var bounds: CGRect {
            didSet {
                if self.bounds.size != oldValue.size {
                    self.setNeedsUpdate()
                }
            }
        }

        func update(context: MetalEngineSubjectContext) {
            guard let params = self.params else {
                return
            }
            let scale = self.contentsScale
            let renderSize = RenderSize(width: Int(self.bounds.width * scale), height: Int(self.bounds.height * scale))
            if renderSize.width <= 0 || renderSize.height <= 0 {
                return
            }
            let drops = self.drops
            context.renderToLayer(spec: RenderLayerSpec(size: renderSize, prefersDedicatedSurface: true), state: RenderState.self, layer: self, commands: { encoder, placement in
                let effectiveRect = placement.effectiveRect
                var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
                encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
                var resolution = SIMD2<Float>(Float(renderSize.width), Float(renderSize.height))
                encoder.setVertexBytes(&resolution, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
                var params = params
                encoder.setFragmentBytes(&params, length: MemoryLayout<ShaderParams>.size, index: 0)
                drops.withUnsafeBytes { buffer in
                    if let base = buffer.baseAddress {
                        encoder.setFragmentBytes(base, length: buffer.count, index: 1)
                    }
                }
                var count = Int32(drops.count)
                encoder.setFragmentBytes(&count, length: MemoryLayout<Int32>.size, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            })
        }
    }

    private let clubLayer = ClubLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clubLayer.contentsScale = UIScreenScale
        self.clubLayer.isHidden = true
        self.layer.addSublayer(self.clubLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ parameters: Parameters) {
        if self.clubLayer.frame != self.bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.clubLayer.frame = self.bounds
            CATransaction.commit()
        }
        // No club, no layer: a full-screen pass for nothing would cost every frame (`Club.swift:20-26`).
        guard parameters.club > 0.001 else {
            self.clubLayer.isHidden = true
            return
        }
        self.clubLayer.isHidden = false
        var r: CGFloat = 1.0
        var g: CGFloat = 1.0
        var b: CGFloat = 1.0
        _ = parameters.fallback.getRed(&r, green: &g, blue: &b, alpha: nil)
        self.clubLayer.drops = parameters.drops.isEmpty ? [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0] : parameters.drops
        self.clubLayer.params = ClubLayer.ShaderParams(
            avatar: SIMD4<Float>(Float(parameters.avatarCenter.x), Float(parameters.avatarCenter.y), Float(parameters.avatarRadius), Float(parameters.club)),
            music: SIMD4<Float>(Float(parameters.beat), Float(parameters.bass), Float(UIScreenScale), 0.0),
            fallback: SIMD4<Float>(Float(r), Float(g), Float(b), 1.0)
        )
    }
}

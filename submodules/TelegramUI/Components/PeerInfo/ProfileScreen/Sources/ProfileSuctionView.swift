import Foundation
import UIKit
import Metal
import Display
import MetalEngine

/// The avatar drawn into the Dynamic Island (F §3.7): the island's capsule and the avatar's circle joined by a smooth
/// minimum, drawn in black over the live avatar (`ProfileSuction.metal`). It samples nothing: the avatar under it is
/// the live view, clipped and scaled by the header.
final class ProfileSuctionView: UIView {
    private struct Parameters: Equatable {
        var island: SIMD4<Float>
        var avatar: SIMD4<Float>
        var params: SIMD4<Float>
    }

    private final class SuctionLayer: MetalEngineSubjectLayer, MetalEngineSubject {
        final class RenderState: RenderToLayerState {
            let pipelineState: MTLRenderPipelineState

            required init?(device: MTLDevice) {
                guard let library = profileMetalLibrary(device: device) else {
                    return nil
                }
                guard let vertexFunction = library.makeFunction(name: "profileSuctionVertex"), let fragmentFunction = library.makeFunction(name: "profileSuctionFragment") else {
                    return nil
                }
                let pipelineDescriptor = MTLRenderPipelineDescriptor()
                pipelineDescriptor.vertexFunction = vertexFunction
                pipelineDescriptor.fragmentFunction = fragmentFunction
                pipelineDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                pipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
                pipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
                pipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                pipelineDescriptor.colorAttachments[0].rgbBlendOperation = .add
                pipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                pipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                pipelineDescriptor.colorAttachments[0].alphaBlendOperation = .add
                guard let pipelineState = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: pipelineDescriptor) else {
                    return nil
                }
                self.pipelineState = pipelineState
            }
        }

        var internalData: MetalEngineSubjectInternalData?

        var parameters: Parameters? {
            didSet {
                if self.parameters != oldValue {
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
            guard var parameters = self.parameters else {
                return
            }
            let scale = self.contentsScale
            let renderSize = RenderSize(width: Int(self.bounds.width * scale), height: Int(self.bounds.height * scale))
            if renderSize.width <= 0 || renderSize.height <= 0 {
                return
            }
            // Redrawn on every scroll tick while shown: a dedicated surface, so a frame does not load and store a shared one.
            context.renderToLayer(spec: RenderLayerSpec(size: renderSize, prefersDedicatedSurface: true), state: RenderState.self, layer: self, commands: { encoder, placement in
                let effectiveRect = placement.effectiveRect
                var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
                encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
                var resolution = SIMD2<Float>(Float(renderSize.width), Float(renderSize.height))
                encoder.setVertexBytes(&resolution, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
                encoder.setFragmentBytes(&parameters.island, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
                encoder.setFragmentBytes(&parameters.avatar, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
                encoder.setFragmentBytes(&parameters.params, length: MemoryLayout<SIMD4<Float>>.size, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            })
        }
    }

    private let suctionLayer = SuctionLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.suctionLayer.contentsScale = UIScreenScale
        self.layer.addSublayer(self.suctionLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Everything in this view's coordinates, in points: the island's rect, the circle, the bridge's softness `k`, the
    /// photo's darkening and the island's 36 pt shade (F §3.7).
    /// `avatarCornerRadius`: the avatar's corners (its radius for a circle, a forum's rounded square's otherwise).
    func update(island: CGRect, avatarCenter: CGPoint, avatarRadius: CGFloat, avatarCornerRadius: CGFloat, softness: CGFloat, darkening: CGFloat, islandShade: CGFloat) {
        if self.suctionLayer.frame != self.bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.suctionLayer.frame = self.bounds
            CATransaction.commit()
        }
        self.suctionLayer.parameters = Parameters(
            island: SIMD4<Float>(Float(island.minX), Float(island.minY), Float(island.width), Float(island.height)),
            avatar: SIMD4<Float>(Float(avatarCenter.x), Float(avatarCenter.y), Float(max(0.0, avatarRadius)), Float(max(0.0, avatarCornerRadius))),
            params: SIMD4<Float>(Float(softness), Float(darkening), Float(islandShade), Float(self.suctionLayer.contentsScale))
        )
    }
}

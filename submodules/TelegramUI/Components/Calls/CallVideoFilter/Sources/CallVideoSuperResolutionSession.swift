import Foundation
import Metal
import CoreVideo
import CoreMedia
import CoreGraphics
#if !targetEnvironment(simulator)
import VideoToolbox
#endif

#if !targetEnvironment(simulator)

/// One VTLowLatencySuperResolutionScaler session for one frame size and factor. Each frame is copied (as video range,
/// the only format the scaler takes) into a padded buffer from the session's pool and upscaled into another, both on
/// the frame's command buffer; a pool that is dry gives no frame, which is then drawn without the upscaler.
@available(iOS 26.0, macOS 26.0, *)
public final class CallVideoSuperResolutionSession {
    public enum SessionError: Error {
        case unsupported
        case noPool
        case noTextureCache
    }

    public static var isSupported: Bool {
        return VTLowLatencySuperResolutionScalerConfiguration.isSupported
    }

    public static func supportedFactors(width: Int, height: Int) -> [Float] {
        return VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(frameWidth: width, frameHeight: height)
    }

    public let width: Int
    public let height: Int
    public let factor: Float
    public let outputWidth: Int
    public let outputHeight: Int

    public var outputSize: CGSize {
        return CGSize(width: self.outputWidth, height: self.outputHeight)
    }

    private let processor: VTFrameProcessor
    private let sourcePool: CVPixelBufferPool
    private let destinationPool: CVPixelBufferPool
    private let textureCache: CVMetalTextureCache
    private let conversion: MTLComputePipelineState

    private let lock = NSLock()
    private var frameIndex: Int64 = 0
    private var framesInFlight: Int = 0
    private var isEnding: Bool = false
    private var isEnded: Bool = false

    /// Loads the model (tens to hundreds of milliseconds): never on the main thread.
    public init(width: Int, height: Int, factor: Float, device: MTLDevice, conversion: MTLComputePipelineState) throws {
        let configuration = VTLowLatencySuperResolutionScalerConfiguration(frameWidth: width, frameHeight: height, scaleFactor: factor)
        guard configuration.supportedPixelFormats.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) else {
            throw SessionError.unsupported
        }
        self.width = width
        self.height = height
        self.factor = factor
        self.conversion = conversion

        guard let sourcePool = makePool(attributes: configuration.sourcePixelBufferAttributes, width: width, height: height),
              let destinationPool = makePool(attributes: configuration.destinationPixelBufferAttributes, width: Int((Float(width) * factor).rounded()), height: Int((Float(height) * factor).rounded())) else {
            throw SessionError.noPool
        }
        self.sourcePool = sourcePool
        self.destinationPool = destinationPool
        let destinationAttributes = configuration.destinationPixelBufferAttributes
        self.outputWidth = (destinationAttributes[kCVPixelBufferWidthKey as String] as? Int) ?? Int((Float(width) * factor).rounded())
        self.outputHeight = (destinationAttributes[kCVPixelBufferHeightKey as String] as? Int) ?? Int((Float(height) * factor).rounded())

        var textureCache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        guard let textureCache else {
            throw SessionError.noTextureCache
        }
        self.textureCache = textureCache

        self.processor = VTFrameProcessor()
        try self.processor.startSession(configuration: configuration)
    }

    deinit {
        self.end()
    }

    /// A frame ready to encode, or nil: the frame is not this session's size or bi-planar 4:2:0, a pool is dry, or the
    /// session is ending.
    public func prepare(frame: CVPixelBuffer) -> Prepared? {
        let format = CVPixelBufferGetPixelFormatType(frame)
        let isFullRange: Bool
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            isFullRange = true
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            isFullRange = false
        default:
            return nil
        }
        if CVPixelBufferGetWidth(frame) != self.width || CVPixelBufferGetHeight(frame) != self.height {
            return nil
        }

        // A prepared frame holds the session open until its command buffer completes, or until it is dropped unencoded.
        self.lock.lock()
        if self.isEnding {
            self.lock.unlock()
            return nil
        }
        self.frameIndex += 1
        let frameIndex = self.frameIndex
        self.framesInFlight += 1
        self.lock.unlock()

        guard let prepared = self.makePrepared(frame: frame, frameIndex: frameIndex, isFullRange: isFullRange) else {
            self.frameCompleted()
            return nil
        }
        return prepared
    }

    private func makePrepared(frame: CVPixelBuffer, frameIndex: Int64, isFullRange: Bool) -> Prepared? {
        guard let source = makeBuffer(pool: self.sourcePool), let destination = makeBuffer(pool: self.destinationPool) else {
            return nil
        }
        guard let frameY = self.texture(frame, plane: 0, format: .r8Unorm),
              let frameUV = self.texture(frame, plane: 1, format: .rg8Unorm),
              let sourceY = self.texture(source, plane: 0, format: .r8Unorm),
              let sourceUV = self.texture(source, plane: 1, format: .rg8Unorm),
              let outputY = self.texture(destination, plane: 0, format: .r8Unorm),
              let outputUV = self.texture(destination, plane: 1, format: .rg8Unorm) else {
            return nil
        }
        let time = CMTime(value: CMTimeValue(frameIndex), timescale: 30)
        guard let sourceFrame = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: time),
              let destinationFrame = VTFrameProcessorFrame(buffer: destination, presentationTimeStamp: time) else {
            return nil
        }
        return Prepared(
            session: self,
            isFullRange: isFullRange,
            textures: [frameY, frameUV, sourceY, sourceUV, outputY, outputUV],
            parameters: VTLowLatencySuperResolutionScalerParameters(sourceFrame: sourceFrame, destinationFrame: destinationFrame),
            output: destination
        )
    }

    /// Ends the session once the frames already prepared have completed or been dropped. Idempotent.
    public func end() {
        self.lock.lock()
        self.isEnding = true
        let endNow = self.framesInFlight == 0 && !self.isEnded
        if endNow {
            self.isEnded = true
        }
        self.lock.unlock()
        if endNow {
            self.processor.endSession()
        }
    }

    fileprivate func encode(_ prepared: Prepared, into commandBuffer: MTLCommandBuffer) {
        if let encoder = commandBuffer.makeComputeCommandEncoder() {
            encoder.setComputePipelineState(self.conversion)
            for (index, texture) in prepared.textures.prefix(4).enumerated() {
                encoder.setTexture(CVMetalTextureGetTexture(texture), index: index)
            }
            var isFullRange: UInt32 = prepared.isFullRange ? 1 : 0
            encoder.setBytes(&isFullRange, length: 4, index: 0)
            let threadgroupSize = MTLSize(width: 16, height: 16, depth: 1)
            encoder.dispatchThreadgroups(MTLSize(width: (self.width + 15) / 16, height: (self.height + 15) / 16, depth: 1), threadsPerThreadgroup: threadgroupSize)
            encoder.endEncoding()
        }
        self.processor.process(with: commandBuffer, parameters: prepared.parameters)
    }

    fileprivate func frameCompleted() {
        self.lock.lock()
        self.framesInFlight -= 1
        let endNow = self.isEnding && self.framesInFlight == 0 && !self.isEnded
        if endNow {
            self.isEnded = true
        }
        self.lock.unlock()
        if endNow {
            self.processor.endSession()
        }
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        var texture: CVMetalTexture?
        let width = CVPixelBufferGetWidthOfPlane(buffer, plane)
        let height = CVPixelBufferGetHeightOfPlane(buffer, plane)
        CVMetalTextureCacheCreateTextureFromImage(nil, self.textureCache, buffer, nil, format, width, height, plane, &texture)
        return texture
    }

    /// One frame's work: the copy into the scaler's input and the scaling, encoded together. It keeps its buffers and
    /// its session alive until its command buffer completes.
    public final class Prepared {
        private let session: CallVideoSuperResolutionSession
        fileprivate let isFullRange: Bool
        fileprivate let textures: [CVMetalTexture]
        fileprivate let parameters: VTLowLatencySuperResolutionScalerParameters
        /// 420v at the session's output size, filled once the command buffer has run.
        public let output: CVPixelBuffer
        /// Luma and chroma of `output`.
        public var outputY: MTLTexture? {
            return CVMetalTextureGetTexture(self.textures[4])
        }
        public var outputUV: MTLTexture? {
            return CVMetalTextureGetTexture(self.textures[5])
        }
        /// Called on an arbitrary thread when the command buffer the frame was encoded into failed.
        public var onError: ((Error) -> Void)?
        private var isEncoded = false

        fileprivate init(session: CallVideoSuperResolutionSession, isFullRange: Bool, textures: [CVMetalTexture], parameters: VTLowLatencySuperResolutionScalerParameters, output: CVPixelBuffer) {
            self.session = session
            self.isFullRange = isFullRange
            self.textures = textures
            self.parameters = parameters
            self.output = output
        }

        deinit {
            if !self.isEncoded {
                self.session.frameCompleted()
            }
        }

        /// Encodes the copy and the scaling; the output is filled once the command buffer has completed. Once only.
        public func encode(into commandBuffer: MTLCommandBuffer) {
            if self.isEncoded {
                return
            }
            self.isEncoded = true
            self.session.encode(self, into: commandBuffer)
            commandBuffer.addCompletedHandler { commandBuffer in
                if let error = commandBuffer.error {
                    self.onError?(error)
                }
                self.session.frameCompleted()
            }
        }
    }
}

private func makePool(attributes: [String: Any], width: Int, height: Int) -> CVPixelBufferPool? {
    var bufferAttributes = attributes
    if bufferAttributes[kCVPixelBufferWidthKey as String] == nil {
        bufferAttributes[kCVPixelBufferWidthKey as String] = width
    }
    if bufferAttributes[kCVPixelBufferHeightKey as String] == nil {
        bufferAttributes[kCVPixelBufferHeightKey as String] = height
    }
    bufferAttributes[kCVPixelBufferPixelFormatTypeKey as String] = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    bufferAttributes[kCVPixelBufferIOSurfacePropertiesKey as String] = [:] as [String: Any]
    bufferAttributes[kCVPixelBufferMetalCompatibilityKey as String] = true
    let poolAttributes: [String: Any] = [kCVPixelBufferPoolMinimumBufferCountKey as String: 3]
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, poolAttributes as CFDictionary, bufferAttributes as CFDictionary, &pool)
    return pool
}

/// A buffer from the pool, or nil once three are in use (the GPU is behind; the frame is drawn without the upscaler).
private func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let auxiliaryAttributes: [String: Any] = [kCVPixelBufferPoolAllocationThresholdKey as String: 3]
    let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, auxiliaryAttributes as CFDictionary, &buffer)
    if status != kCVReturnSuccess {
        return nil
    }
    return buffer
}

#endif

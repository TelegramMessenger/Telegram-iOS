import Foundation
import Metal
import CoreGraphics
import CallVideoFilter

/// Runs CallScreen's call video shaders on the Mac's GPU: compiles a `.metal` file from source, uploads an 8-bit
/// RGBA image, runs a kernel and reads the result back.
final class MetalTestHarness {
    enum HarnessError: Error {
        case noDevice
        case noFunction(String)
        case noTexture
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary

    init(metalSourceURL: URL) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw HarnessError.noDevice
        }
        self.device = device
        self.queue = queue
        let source = try String(contentsOf: metalSourceURL, encoding: .utf8)
        self.library = try device.makeLibrary(source: source, options: nil)
    }

    func pipeline(_ name: String) throws -> MTLComputePipelineState {
        guard let function = self.library.makeFunction(name: name) else {
            throw HarnessError.noFunction(name)
        }
        return try self.device.makeComputePipelineState(function: function)
    }

    /// A grey image (r = g = b = value, a = 1), quantized to 8 bits.
    func makeGreyTexture(width: Int, height: Int, values: [Float]) throws -> MTLTexture {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0 ..< width * height {
            let value = UInt8(max(0.0, min(255.0, (values[i] * 255.0).rounded())))
            bytes[i * 4 + 0] = value
            bytes[i * 4 + 1] = value
            bytes[i * 4 + 2] = value
        }
        return try self.makeTexture(width: width, height: height, rgba: bytes)
    }

    func makeTexture(width: Int, height: Int, rgba: [UInt8]) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = self.device.makeTexture(descriptor: descriptor) else {
            throw HarnessError.noTexture
        }
        rgba.withUnsafeBytes { buffer in
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: buffer.baseAddress!, bytesPerRow: width * 4)
        }
        return texture
    }

    func makeOutputTexture(width: Int, height: Int) throws -> MTLTexture {
        return try self.makeTexture(width: width, height: height, rgba: [UInt8](repeating: 0, count: width * height * 4))
    }

    func readRGBA(_ texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            texture.getBytes(buffer.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return bytes
    }

    /// The red channel, 0...1.
    func readGrey(_ texture: MTLTexture) -> [Float] {
        let bytes = self.readRGBA(texture)
        return (0 ..< texture.width * texture.height).map { Float(bytes[$0 * 4]) / 255.0 }
    }

    /// `callVideoAdaptiveFilterKernel` from `input` into a new texture of the output size.
    func filter(input: MTLTexture, outputWidth: Int, outputHeight: Int, uniforms: CallVideoFilterUniforms) throws -> MTLTexture {
        let pipeline = try self.pipeline("callVideoAdaptiveFilterKernel")
        let output = try self.makeOutputTexture(width: outputWidth, height: outputHeight)
        let commandBuffer = self.queue.makeCommandBuffer()!
        let encoder = commandBuffer.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        var uniforms = uniforms
        encoder.setBytes(&uniforms, length: MemoryLayout<CallVideoFilterUniforms>.stride, index: 0)
        let threadgroupSize = MTLSize(width: 16, height: 16, depth: 1)
        encoder.dispatchThreadgroups(MTLSize(width: (outputWidth + 15) / 16, height: (outputHeight + 15) / 16, depth: 1), threadsPerThreadgroup: threadgroupSize)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return output
    }

    /// Bilinear resampling on the CPU, clamped to the edge, with pixel centres at half-integers (as Metal samples).
    static func bilinear(_ values: [Float], width: Int, height: Int, outputWidth: Int, outputHeight: Int) -> [Float] {
        var result = [Float](repeating: 0.0, count: outputWidth * outputHeight)
        for y in 0 ..< outputHeight {
            for x in 0 ..< outputWidth {
                let px = (Float(x) + 0.5) / Float(outputWidth) * Float(width) - 0.5
                let py = (Float(y) + 0.5) / Float(outputHeight) * Float(height) - 0.5
                let x0 = Int(floor(px))
                let y0 = Int(floor(py))
                let fx = px - Float(x0)
                let fy = py - Float(y0)
                func at(_ ix: Int, _ iy: Int) -> Float {
                    let cx = min(max(ix, 0), width - 1)
                    let cy = min(max(iy, 0), height - 1)
                    return values[cy * width + cx]
                }
                let top = at(x0, y0) * (1.0 - fx) + at(x0 + 1, y0) * fx
                let bottom = at(x0, y0 + 1) * (1.0 - fx) + at(x0 + 1, y0 + 1) * fx
                result[y * outputWidth + x] = top * (1.0 - fy) + bottom * fy
            }
        }
        return result
    }
}

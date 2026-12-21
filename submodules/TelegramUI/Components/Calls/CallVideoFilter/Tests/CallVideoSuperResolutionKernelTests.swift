import XCTest
import Metal
import CoreVideo
@testable import CallVideoFilter

/// Planes of 8-bit samples for the bi-planar kernels, as plain Metal textures, and 4:2:0 pixel buffers for the
/// upscaler session.
extension MetalTestHarness {
    func makePlane(width: Int, height: Int, format: MTLPixelFormat, bytes: [UInt8]) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = self.device.makeTexture(descriptor: descriptor) else {
            throw HarnessError.noTexture
        }
        let bytesPerPixel = format == .rg8Unorm ? 2 : 1
        bytes.withUnsafeBytes { buffer in
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: buffer.baseAddress!, bytesPerRow: width * bytesPerPixel)
        }
        return texture
    }

    func readPlane(_ texture: MTLTexture) -> [UInt8] {
        let bytesPerPixel = texture.pixelFormat == .rg8Unorm ? 2 : 1
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * bytesPerPixel)
        bytes.withUnsafeMutableBytes { buffer in
            texture.getBytes(buffer.baseAddress!, bytesPerRow: texture.width * bytesPerPixel, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return bytes
    }

    func run(_ pipeline: MTLComputePipelineState, textures: [MTLTexture], width: Int, height: Int, bytes: UInt32? = nil) {
        let commandBuffer = self.queue.makeCommandBuffer()!
        let encoder = commandBuffer.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(pipeline)
        for (index, texture) in textures.enumerated() {
            encoder.setTexture(texture, index: index)
        }
        if var value = bytes {
            encoder.setBytes(&value, length: 4, index: 0)
        }
        encoder.dispatchThreadgroups(MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
    }

    /// A Metal-compatible bi-planar 4:2:0 buffer; `luma(x, y)` fills the luma plane, chroma is `chroma` everywhere.
    func makeFrame(width: Int, height: Int, format: OSType, chroma: (UInt8, UInt8) = (128, 128), luma: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, attributes as CFDictionary, &buffer)
        guard let buffer else {
            throw HarnessError.noTexture
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        let lumaBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0 ..< height {
            for x in 0 ..< width {
                lumaBase[y * lumaStride + x] = luma(x, y)
            }
        }
        let chromaBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for y in 0 ..< CVPixelBufferGetHeightOfPlane(buffer, 1) {
            for x in 0 ..< CVPixelBufferGetWidthOfPlane(buffer, 1) {
                chromaBase[y * chromaStride + x * 2] = chroma.0
                chromaBase[y * chromaStride + x * 2 + 1] = chroma.1
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    static func luma(_ buffer: CVPixelBuffer, x: Int, y: Int) -> UInt8 {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        return base[y * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) + x]
    }
}

func makeSuperResolutionHarness() throws -> MetalTestHarness {
    return try MetalTestHarness(metalSourceURL: TestResources.url("submodules/TelegramUI/Components/Calls/CallScreen/Metal/CallVideoSuperResolution.metal"))
}

/// The two kernels around Apple's upscaler (420f into its 420v input, its 420v output into RGBA), and one session run
/// with the real VTFrameProcessor on the Mac.
final class CallVideoSuperResolutionKernelTests: XCTestCase {
    func testFullRangeBecomesVideoRange() throws {
        let harness = try makeSuperResolutionHarness()
        let pipeline = try harness.pipeline("callVideoNV12ToVideoRange")
        let srcY = try harness.makePlane(width: 2, height: 2, format: .r8Unorm, bytes: [0, 255, 0, 255])
        let srcUV = try harness.makePlane(width: 1, height: 1, format: .rg8Unorm, bytes: [0, 255])
        let dstY = try harness.makePlane(width: 2, height: 2, format: .r8Unorm, bytes: [0, 0, 0, 0])
        let dstUV = try harness.makePlane(width: 1, height: 1, format: .rg8Unorm, bytes: [0, 0])
        harness.run(pipeline, textures: [srcY, srcUV, dstY, dstUV], width: 2, height: 2, bytes: 1)
        let y = harness.readPlane(dstY)
        let uv = harness.readPlane(dstUV)
        XCTAssertEqual(Int(y[0]), 16, accuracy: 1)
        XCTAssertEqual(Int(y[1]), 235, accuracy: 1)
        XCTAssertEqual(Int(uv[0]), 16, accuracy: 1)
        XCTAssertEqual(Int(uv[1]), 240, accuracy: 1)

        let neutralUV = try harness.makePlane(width: 1, height: 1, format: .rg8Unorm, bytes: [128, 128])
        harness.run(pipeline, textures: [srcY, neutralUV, dstY, dstUV], width: 2, height: 2, bytes: 1)
        let neutral = harness.readPlane(dstUV)
        XCTAssertEqual(Int(neutral[0]), 128, accuracy: 1)
        XCTAssertEqual(Int(neutral[1]), 128, accuracy: 1)
    }

    func testVideoRangeIsCopied() throws {
        let harness = try makeSuperResolutionHarness()
        let pipeline = try harness.pipeline("callVideoNV12ToVideoRange")
        let luma: [UInt8] = [16, 17, 100, 200, 235, 0, 255, 128]
        let chroma: [UInt8] = [16, 240, 128, 77]
        let srcY = try harness.makePlane(width: 4, height: 2, format: .r8Unorm, bytes: luma)
        let srcUV = try harness.makePlane(width: 2, height: 1, format: .rg8Unorm, bytes: chroma)
        let dstY = try harness.makePlane(width: 4, height: 2, format: .r8Unorm, bytes: [UInt8](repeating: 0, count: 8))
        let dstUV = try harness.makePlane(width: 2, height: 1, format: .rg8Unorm, bytes: [UInt8](repeating: 0, count: 4))
        harness.run(pipeline, textures: [srcY, srcUV, dstY, dstUV], width: 4, height: 2, bytes: 0)
        XCTAssertEqual(harness.readPlane(dstY), luma)
        XCTAssertEqual(harness.readPlane(dstUV), chroma)
    }

    func testVideoRangeToRGBA() throws {
        let harness = try makeSuperResolutionHarness()
        let pipeline = try harness.pipeline("callVideoBiPlanarVideoRangeToRGBA")
        let y = try harness.makePlane(width: 4, height: 2, format: .r8Unorm, bytes: [16, 16, 235, 235, 16, 16, 235, 235])
        let uv = try harness.makePlane(width: 2, height: 1, format: .rg8Unorm, bytes: [128, 128, 128, 128])
        let output = try harness.makeOutputTexture(width: 4, height: 2)
        harness.run(pipeline, textures: [y, uv, output], width: 4, height: 2)
        let rgba = harness.readRGBA(output)
        for channel in 0 ..< 3 {
            XCTAssertEqual(Int(rgba[channel]), 0, accuracy: 2, "black, channel \(channel)")
            XCTAssertEqual(Int(rgba[2 * 4 + channel]), 255, accuracy: 2, "white, channel \(channel)")
        }
        XCTAssertEqual(rgba[3], 255)

        let grey = try harness.makePlane(width: 4, height: 2, format: .r8Unorm, bytes: [UInt8](repeating: 126, count: 8))
        harness.run(pipeline, textures: [grey, uv, output], width: 4, height: 2)
        let greyRGBA = harness.readRGBA(output)
        let expected = Int(((126.0 - 16.0) * 255.0 / 219.0).rounded())
        for channel in 0 ..< 3 {
            XCTAssertEqual(Int(greyRGBA[channel]), expected, accuracy: 2, "grey, channel \(channel)")
        }
    }

    func testSessionUpscales320x180By2() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("VTLowLatencySuperResolutionScaler needs macOS 26")
        }
        guard CallVideoSuperResolutionSession.isSupported else {
            throw XCTSkip("VTLowLatencySuperResolutionScaler is not supported on this Mac")
        }
        let harness = try makeSuperResolutionHarness()
        let conversion = try harness.pipeline("callVideoNV12ToVideoRange")
        let frame = try harness.makeFrame(width: 320, height: 180, format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) { x, y in
            return UInt8(40 + (x + y) / 3)
        }
        let session = try CallVideoSuperResolutionSession(width: 320, height: 180, factor: 2.0, device: harness.device, conversion: conversion)
        defer {
            session.end()
        }
        XCTAssertEqual(session.outputSize, CGSize(width: 640, height: 360))
        let prepared = try XCTUnwrap(session.prepare(frame: frame))
        let commandBuffer = try XCTUnwrap(harness.queue.makeCommandBuffer())
        prepared.encode(into: commandBuffer)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        XCTAssertNil(commandBuffer.error)

        XCTAssertEqual(CVPixelBufferGetWidth(prepared.output), 640)
        XCTAssertEqual(CVPixelBufferGetHeight(prepared.output), 360)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(prepared.output), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let sourceLuma = Double(MetalTestHarness.luma(frame, x: 160, y: 90))
        let expected = 16.0 + sourceLuma * 219.0 / 255.0
        let actual = Double(MetalTestHarness.luma(prepared.output, x: 320, y: 180))
        XCTAssertEqual(actual, expected, accuracy: 8.0)
    }
}

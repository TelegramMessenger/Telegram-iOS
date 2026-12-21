import XCTest
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CallVideoFilter

/// CallScreen's `CallVideoFilter.metal` on the Mac's GPU (the same source the app compiles), through its kernel.
final class CallVideoFilterShaderTests: XCTestCase {
    private var harness: MetalTestHarness!

    override func setUpWithError() throws {
        self.harness = try MetalTestHarness(metalSourceURL: TestResources.url("submodules/TelegramUI/Components/Calls/CallScreen/Metal/CallVideoFilter.metal"))
    }

    private func uniforms(transmitted: CGSize, input: CGSize, output: CGSize, multiplier: Float = 1.0) -> CallVideoFilterUniforms {
        let parameters = CallVideoSharpening.parameters(transmittedSize: transmitted, inputSize: input, renderSize: output, isScreenShare: false, strengthMultiplier: multiplier, sharpens: true)
        return CallVideoFilterUniforms(parameters, inputSize: input)
    }

    /// The filter's output and, as the reference, the same pass with sharpening off (bilinear interpolation).
    private func filteredAndPlain(values: [Float], width: Int, height: Int, outputWidth: Int, outputHeight: Int, uniforms: CallVideoFilterUniforms) throws -> ([Float], [Float]) {
        let input = try self.harness.makeGreyTexture(width: width, height: height, values: values)
        var plain = uniforms
        plain.strength = 0.0
        let filtered = self.harness.readGrey(try self.harness.filter(input: input, outputWidth: outputWidth, outputHeight: outputHeight, uniforms: uniforms))
        let reference = self.harness.readGrey(try self.harness.filter(input: input, outputWidth: outputWidth, outputHeight: outputHeight, uniforms: plain))
        return (filtered, reference)
    }

    private func steepestStep(_ values: [Float], width: Int, row: Int) -> Float {
        var result: Float = 0.0
        for x in 1 ..< width {
            result = max(result, abs(values[row * width + x] - values[row * width + x - 1]))
        }
        return result
    }

    private func standardDeviation(_ values: [Float]) -> Float {
        let mean = values.reduce(0.0, +) / Float(values.count)
        return sqrt(values.map { ($0 - mean) * ($0 - mean) }.reduce(0.0, +) / Float(values.count))
    }

    /// A step from 0.2 to 0.8 ramped over three pixels at x = 30...32: a soft edge, as an upscaled stream has.
    private func softStep(width: Int, height: Int) -> [Float] {
        let ramp: [Int: Float] = [30: 0.35, 31: 0.5, 32: 0.65]
        return (0 ..< width * height).map { i in
            let x = i % width
            if let value = ramp[x] {
                return value
            }
            return x < 30 ? 0.2 : 0.8
        }
    }

    /// ±amplitude around 0.5 from a fixed pseudo-random sequence.
    private func noise(width: Int, height: Int, amplitude: Float) -> [Float] {
        var state: UInt32 = 12345
        return (0 ..< width * height).map { _ in
            state = state &* 1664525 &+ 1013904223
            let unit = Float(state >> 8) / Float(1 << 24)
            return 0.5 + (unit * 2.0 - 1.0) * amplitude
        }
    }

    func testUniformsMatchTheShaderLayout() {
        XCTAssertEqual(MemoryLayout<CallVideoFilterUniforms>.stride, 32)
        XCTAssertEqual(MemoryLayout<CallVideoFilterUniforms>.offset(of: \CallVideoFilterUniforms.enlargement), 8)
        XCTAssertEqual(MemoryLayout<CallVideoFilterUniforms>.offset(of: \CallVideoFilterUniforms.coringHigh), 28)
    }

    func testFlatImageStaysFlat() throws {
        let width = 64, height = 36
        let uniforms = self.uniforms(transmitted: CGSize(width: width, height: height), input: CGSize(width: width, height: height), output: CGSize(width: width * 3, height: height * 3), multiplier: 2.0)
        let (filtered, _) = try self.filteredAndPlain(values: [Float](repeating: 0.5, count: width * height), width: width, height: height, outputWidth: width * 3, outputHeight: height * 3, uniforms: uniforms)
        for value in filtered {
            XCTAssertEqual(value, 128.0 / 255.0, accuracy: 1.0 / 255.0)
        }
    }

    func testZeroStrengthEqualsBilinear() throws {
        let width = 32, height = 18
        var values = [Float](repeating: 0.0, count: width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                values[y * width + x] = (Float(x) / Float(width - 1) * 0.6 + Float(y) / Float(height - 1) * 0.3)
            }
        }
        let quantized = values.map { ($0 * 255.0).rounded() / 255.0 }
        var uniforms = self.uniforms(transmitted: CGSize(width: width, height: height), input: CGSize(width: width, height: height), output: CGSize(width: 80, height: 45))
        uniforms.strength = 0.0
        let input = try self.harness.makeGreyTexture(width: width, height: height, values: values)
        let filtered = self.harness.readGrey(try self.harness.filter(input: input, outputWidth: 80, outputHeight: 45, uniforms: uniforms))
        let reference = MetalTestHarness.bilinear(quantized, width: width, height: height, outputWidth: 80, outputHeight: 45)
        for (value, expected) in zip(filtered, reference) {
            XCTAssertEqual(value, expected, accuracy: 2.0 / 255.0)
        }
    }

    func testDownscaleAddsNoSharpening() throws {
        let width = 64, height = 8
        let values = (0 ..< width * height).map { i -> Float in (i % width) < 32 ? 0.2 : 0.8 }
        let uniforms = self.uniforms(transmitted: CGSize(width: 1280, height: 720), input: CGSize(width: width, height: height), output: CGSize(width: 32, height: 4))
        XCTAssertEqual(uniforms.enlargement, 0.5, accuracy: 0.001)
        let (filtered, _) = try self.filteredAndPlain(values: values, width: width, height: height, outputWidth: 32, outputHeight: 4, uniforms: uniforms)
        for value in filtered {
            XCTAssertGreaterThanOrEqual(value, 0.2 - 1.0 / 255.0)
            XCTAssertLessThanOrEqual(value, 0.8 + 1.0 / 255.0)
        }
        // Away from the edge the halves stay flat.
        for x in 0 ..< 14 {
            XCTAssertEqual(filtered[32 + x], 51.0 / 255.0, accuracy: 2.0 / 255.0)
            XCTAssertEqual(filtered[32 + 31 - x], 204.0 / 255.0, accuracy: 2.0 / 255.0)
        }
    }

    func testEnlargedSoftStepIsSteeperThanBilinear() throws {
        let width = 64, height = 8
        let uniforms = self.uniforms(transmitted: CGSize(width: 1280, height: 720), input: CGSize(width: width, height: height), output: CGSize(width: width * 3, height: height * 3))
        let (filtered, plain) = try self.filteredAndPlain(values: self.softStep(width: width, height: height), width: width, height: height, outputWidth: width * 3, outputHeight: height * 3, uniforms: uniforms)
        XCTAssertGreaterThanOrEqual(self.steepestStep(filtered, width: width * 3, row: 12), 1.2 * self.steepestStep(plain, width: width * 3, row: 12))
        XCTAssertGreaterThanOrEqual(filtered.min()!, 0.2 - 0.08)
        XCTAssertLessThanOrEqual(filtered.max()!, 0.8 + 0.08)
    }

    func testLargerMultiplierSharpensMore() throws {
        let width = 64, height = 8
        let values = self.softStep(width: width, height: height)
        let one = self.uniforms(transmitted: CGSize(width: 1280, height: 720), input: CGSize(width: width, height: height), output: CGSize(width: width * 3, height: height * 3), multiplier: 1.0)
        let two = self.uniforms(transmitted: CGSize(width: 1280, height: 720), input: CGSize(width: width, height: height), output: CGSize(width: width * 3, height: height * 3), multiplier: 2.0)
        let (filteredOne, _) = try self.filteredAndPlain(values: values, width: width, height: height, outputWidth: width * 3, outputHeight: height * 3, uniforms: one)
        let (filteredTwo, _) = try self.filteredAndPlain(values: values, width: width, height: height, outputWidth: width * 3, outputHeight: height * 3, uniforms: two)
        XCTAssertGreaterThan(self.steepestStep(filteredTwo, width: width * 3, row: 12), self.steepestStep(filteredOne, width: width * 3, row: 12))
    }

    func testCoringLeavesSmallNoiseAlone() throws {
        let width = 64, height = 36
        for (amplitude, transmitted) in [(2.0, CGSize(width: 320, height: 180)), (2.0, CGSize(width: 1280, height: 720))] as [(Float, CGSize)] {
            let uniforms = self.uniforms(transmitted: transmitted, input: CGSize(width: width, height: height), output: CGSize(width: width * 2, height: height * 2))
            let (filtered, plain) = try self.filteredAndPlain(values: self.noise(width: width, height: height, amplitude: amplitude / 255.0), width: width, height: height, outputWidth: width * 2, outputHeight: height * 2, uniforms: uniforms)
            XCTAssertLessThanOrEqual(self.standardDeviation(filtered), 1.1 * self.standardDeviation(plain), "±\(amplitude)/255 at \(Int(transmitted.height))p")
        }
    }

    func testCoringLeavesBlockEdgesAlone() throws {
        let width = 64, height = 8
        let values = (0 ..< width * height).map { i -> Float in (i % width) < 32 ? 0.5 : 0.5 + 4.0 / 255.0 }
        let uniforms = self.uniforms(transmitted: CGSize(width: 320, height: 180), input: CGSize(width: width, height: height), output: CGSize(width: width * 2, height: height * 2))
        let (filtered, plain) = try self.filteredAndPlain(values: values, width: width, height: height, outputWidth: width * 2, outputHeight: height * 2, uniforms: uniforms)
        XCTAssertLessThanOrEqual(self.steepestStep(filtered, width: width * 2, row: 8), 1.2 * self.steepestStep(plain, width: width * 2, row: 8))
        XCTAssertGreaterThanOrEqual(filtered.min()!, 0.5 - 1.0 / 255.0)
        XCTAssertLessThanOrEqual(filtered.max()!, 0.5 + 5.0 / 255.0)
    }

    /// Not a check: before/after images for a person to look at, in the test's outputs (`outputs.zip` beside its log).
    /// A frame of a 1080p clip (`Tests/CallUITest/Resources/test20.mp4` at 2 s, kept at 640×360 in `Tests/Resources`),
    /// reduced to a stream's size and compressed hard (blocky like a low-bitrate call), drawn
    /// enlarged 1-4× without sharpening (left) and with the rule's (right).
    func testWritesComparisonSheet() throws {
        guard let outputDirectory = ProcessInfo.processInfo.environment["TEST_UNDECLARED_OUTPUTS_DIR"] else {
            throw XCTSkip("no TEST_UNDECLARED_OUTPUTS_DIR")
        }
        let frameURL = TestResources.url("submodules/TelegramUI/Components/Calls/CallVideoFilter/Tests/Resources/call-frame.jpg")
        guard let frameSource = CGImageSourceCreateWithURL(frameURL as CFURL, nil), let frame = CGImageSourceCreateImageAtIndex(frameSource, 0, nil) else {
            throw MetalTestHarness.HarnessError.noTexture
        }

        for source in [CGSize(width: 320, height: 180), CGSize(width: 640, height: 360)] {
            let compressed = try compressedFrame(frame, size: source, quality: 0.25)
            let input = try self.harness.makeTexture(width: Int(source.width), height: Int(source.height), rgba: compressed)
            for enlargement in [1, 2, 3, 4] {
                let output = CGSize(width: source.width * CGFloat(enlargement), height: source.height * CGFloat(enlargement))
                let sharpened = self.uniforms(transmitted: source, input: source, output: output)
                var plain = sharpened
                plain.strength = 0.0
                let left = self.harness.readRGBA(try self.harness.filter(input: input, outputWidth: Int(output.width), outputHeight: Int(output.height), uniforms: plain))
                let right = self.harness.readRGBA(try self.harness.filter(input: input, outputWidth: Int(output.width), outputHeight: Int(output.height), uniforms: sharpened))
                let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent("sheet-\(Int(source.height))p-e\(enlargement).png")
                try writeSideBySide(left: left, right: right, width: Int(output.width), height: Int(output.height), to: url)
            }
        }
    }
}

private func compressedFrame(_ image: CGImage, size: CGSize, quality: CGFloat) throws -> [UInt8] {
    let width = Int(size.width), height = Int(size.height)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw MetalTestHarness.HarnessError.noTexture
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(origin: .zero, size: size))
    guard let scaled = context.makeImage() else {
        throw MetalTestHarness.HarnessError.noTexture
    }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw MetalTestHarness.HarnessError.noTexture
    }
    CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    CGImageDestinationFinalize(destination)
    guard let imageSource = CGImageSourceCreateWithData(data, nil), let decoded = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
        throw MetalTestHarness.HarnessError.noTexture
    }
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        if let target = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            target.draw(decoded, in: CGRect(origin: .zero, size: size))
        }
    }
    for i in 0 ..< width * height {
        bytes[i * 4 + 3] = 255
    }
    return bytes
}

private func writeSideBySide(left: [UInt8], right: [UInt8], width: Int, height: Int, to url: URL) throws {
    let gap = 8
    let sheetWidth = width * 2 + gap
    var bytes = [UInt8](repeating: 255, count: sheetWidth * height * 4)
    for y in 0 ..< height {
        for x in 0 ..< width {
            for c in 0 ..< 4 {
                bytes[(y * sheetWidth + x) * 4 + c] = left[(y * width + x) * 4 + c]
                bytes[(y * sheetWidth + width + gap + x) * 4 + c] = right[(y * width + x) * 4 + c]
            }
        }
    }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let image: CGImage? = bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: sheetWidth, height: height, bitsPerComponent: 8, bytesPerRow: sheetWidth * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return context?.makeImage()
    }
    guard let image, let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw MetalTestHarness.HarnessError.noTexture
    }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

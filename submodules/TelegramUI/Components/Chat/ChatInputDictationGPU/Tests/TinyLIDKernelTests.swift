import Foundation
import Metal
import XCTest
import ChatInputDictationGPU

/// The kernels tinylid's classifier adds to the shader library (`tinylid.metal`, and GELU in the GEMMs' epilogue), each
/// against a scalar reference on this Mac's GPU.
final class TinyLIDKernelTests: XCTestCase {
    private struct LayerNormArguments {
        var rows: UInt32
        var d: UInt32
        var eps: Float
    }

    private struct SoftmaxArguments {
        var rows: UInt32
        var cols: UInt32
    }

    private struct Im2colArguments {
        var frames: UInt32
        var ch: UInt32
        var outFrames: UInt32
        var stride: UInt32
    }

    /// `Gemm64Args` (`encoder_mpp.metal`): GemmArgs, then `vec`.
    private struct GemmArguments {
        var M: UInt32, N: UInt32, K: UInt32
        var lda: UInt32, ldb: UInt32, ldc: UInt32, ldd: UInt32
        var sa: UInt32 = 0, sb: UInt32 = 0, sc: UInt32 = 0
        var act: UInt32, hasBias: UInt32, accumulate: UInt32 = 0, hasMul: UInt32 = 0
        var vec: UInt32 = 0
    }

    /// splitmix64: the same data every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            self.state &+= 0x9E3779B97F4A7C15
            var z = self.state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private var device: MTLDevice!
    private var library: MTLLibrary!
    private var queue: MTLCommandQueue!

    override func setUpWithError() throws {
        self.device = try GPUTestSupport.device()
        self.library = try self.device.makeLibrary(URL: GPUTestSupport.libraryURL)
        self.queue = try XCTUnwrap(self.device.makeCommandQueue())
    }

    private func pipeline(_ name: String) throws -> MTLComputePipelineState {
        return try self.device.makeComputePipelineState(function: try XCTUnwrap(self.library.makeFunction(name: name), name))
    }

    private func buffer<T>(_ values: [T]) throws -> MTLBuffer {
        return try XCTUnwrap(values.withUnsafeBytes { self.device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 4), options: .storageModeShared) })
    }

    private func read<T>(_ buffer: MTLBuffer, _ count: Int, as type: T.Type) -> [T] {
        return Array(UnsafeBufferPointer(start: buffer.contents().bindMemory(to: T.self, capacity: count), count: count))
    }

    private func run(_ encode: (MTLComputeCommandEncoder) -> Void) throws {
        let commands = try XCTUnwrap(self.queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(commands.makeComputeCommandEncoder())
        encode(encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
    }

    private func randomHalves(_ count: Int, in range: ClosedRange<Float>, seed: UInt64) -> [Float16] {
        var generator = Seeded(state: seed)
        return (0 ..< count).map { _ in Float16(Float.random(in: range, using: &generator)) }
    }

    func testLayerNormMatchesTheReference() throws {
        let rows = 37
        let d = 384
        let x = self.randomHalves(rows * d, in: -4.0 ... 6.0, seed: 1)
        var generator = Seeded(state: 2)
        let w = (0 ..< d).map { _ in Float.random(in: 0.5 ... 1.5, using: &generator) }
        let b = (0 ..< d).map { _ in Float.random(in: -0.5 ... 0.5, using: &generator) }
        let input = try self.buffer(x)
        let output = try self.buffer([Float16](repeating: 0, count: rows * d))
        let weight = try self.buffer(w)
        let bias = try self.buffer(b)
        var arguments = LayerNormArguments(rows: UInt32(rows), d: UInt32(d), eps: 1e-5)
        let pipeline = try self.pipeline("layer_norm")
        try self.run { encoder in
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(input, offset: 0, index: 0)
            encoder.setBuffer(output, offset: 0, index: 1)
            encoder.setBuffer(weight, offset: 0, index: 2)
            encoder.setBuffer(bias, offset: 0, index: 3)
            encoder.setBytes(&arguments, length: MemoryLayout<LayerNormArguments>.size, index: 4)
            encoder.dispatchThreadgroups(MTLSize(width: rows, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
        }
        let result = self.read(output, rows * d, as: Float16.self)
        var largest: Float = 0.0
        for r in 0 ..< rows {
            let row = (0 ..< d).map { Float(x[r * d + $0]) }
            let mean = row.reduce(0, +) / Float(d)
            let variance = row.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(d)
            let inverse = 1.0 / (variance + 1e-5).squareRoot()
            for c in 0 ..< d {
                let expected = (row[c] - mean) * inverse * w[c] + b[c]
                largest = max(largest, abs(Float(result[r * d + c]) - expected))
            }
        }
        XCTAssertLessThanOrEqual(largest, 2e-3)
    }

    func testRowSoftmaxMatchesTheReference() throws {
        let rows = 5
        let cols = 1500
        let x = self.randomHalves(rows * cols, in: -20.0 ... 20.0, seed: 3)
        let data = try self.buffer(x)
        var arguments = SoftmaxArguments(rows: UInt32(rows), cols: UInt32(cols))
        let pipeline = try self.pipeline("row_softmax")
        try self.run { encoder in
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(data, offset: 0, index: 0)
            encoder.setBytes(&arguments, length: MemoryLayout<SoftmaxArguments>.size, index: 1)
            encoder.dispatchThreadgroups(MTLSize(width: rows, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
        }
        let result = self.read(data, rows * cols, as: Float16.self)
        for r in 0 ..< rows {
            let row = (0 ..< cols).map { Float(x[r * cols + $0]) }
            let top = row.max()!
            let exps = row.map { exp($0 - top) }
            let sum = exps.reduce(0, +)
            var largest: Float = 0.0
            var total: Float = 0.0
            for c in 0 ..< cols {
                let value = Float(result[r * cols + c])
                largest = max(largest, abs(value - exps[c] / sum))
                total += value
            }
            XCTAssertLessThanOrEqual(largest, 1e-3, "row \(r)")
            XCTAssertEqual(total, 1.0, accuracy: 2e-3, "row \(r)")
        }
    }

    func testIm2col1dMatchesTinylidsLayout() throws {
        let frames = 101
        let ch = 80
        let x = self.randomHalves(frames * ch, in: -3.0 ... 3.0, seed: 4)
        let input = try self.buffer(x)
        let pipeline = try self.pipeline("im2col1d")
        for stride in [1, 2] {
            let outFrames = (frames + stride - 1) / stride
            let output = try self.buffer([Float16](repeating: 1, count: outFrames * ch * 3))
            var arguments = Im2colArguments(frames: UInt32(frames), ch: UInt32(ch), outFrames: UInt32(outFrames), stride: UInt32(stride))
            try self.run { encoder in
                encoder.setComputePipelineState(pipeline)
                encoder.setBuffer(input, offset: 0, index: 0)
                encoder.setBuffer(output, offset: 0, index: 1)
                encoder.setBytes(&arguments, length: MemoryLayout<Im2colArguments>.size, index: 2)
                encoder.dispatchThreads(MTLSize(width: ch * 3, height: outFrames, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 4, depth: 1))
            }
            let result = self.read(output, outFrames * ch * 3, as: Float16.self)
            var mismatches = 0
            for t in 0 ..< outFrames {
                for c in 0 ..< ch {
                    for j in 0 ..< 3 {
                        let source = t * stride + j - 1
                        let expected: Float16 = source >= 0 && source < frames ? x[source * ch + c] : 0
                        if result[(t * ch + c) * 3 + j] != expected {
                            mismatches += 1
                        }
                    }
                }
            }
            XCTAssertEqual(mismatches, 0, "stride \(stride)")
        }
    }

    func testGeluEpilogueMatchesTheReference() throws {
        let m = 64
        let n = 384
        let k = 240
        let a = self.randomHalves(m * k, in: -0.35 ... 0.35, seed: 5)
        let b = self.randomHalves(n * k, in: -0.35 ... 0.35, seed: 6)
        let bias = self.randomHalves(n, in: -1.0 ... 1.0, seed: 7)
        let bufferA = try self.buffer(a)
        let bufferB = try self.buffer(b)
        let bufferC = try self.buffer([Float16](repeating: 0, count: m * n))
        let bufferBias = try self.buffer(bias)
        let bufferD = try self.buffer([Float16](repeating: 1, count: 4))
        var arguments = GemmArguments(M: UInt32(m), N: UInt32(n), K: UInt32(k), lda: UInt32(k), ldb: UInt32(k), ldc: UInt32(n), ldd: 0, act: 3, hasBias: 1)
        let pipeline = try self.pipeline("gemmx32_nt")
        try self.run { encoder in
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(bufferA, offset: 0, index: 0)
            encoder.setBuffer(bufferB, offset: 0, index: 1)
            encoder.setBuffer(bufferC, offset: 0, index: 2)
            encoder.setBuffer(bufferBias, offset: 0, index: 3)
            encoder.setBuffer(bufferD, offset: 0, index: 4)
            encoder.setBytes(&arguments, length: MemoryLayout<GemmArguments>.size, index: 5)
            encoder.dispatchThreadgroups(MTLSize(width: (n + 31) / 32, height: (m + 31) / 32, depth: 1), threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
        }
        let result = self.read(bufferC, m * n, as: Float16.self)
        var largest: Float = 0.0
        var checked = 0
        for r in 0 ..< m {
            for c in 0 ..< n {
                var sum: Float = Float(bias[c])
                for p in 0 ..< k {
                    sum += Float(a[r * k + p]) * Float(b[c * k + p])
                }
                let expected = 0.5 * sum * (1.0 + erf(sum / Float(2.0).squareRoot()))
                guard abs(expected) <= 8.0 else {
                    continue
                }
                checked += 1
                largest = max(largest, abs(Float(result[r * n + c]) - expected))
            }
        }
        XCTAssertGreaterThan(checked, m * n / 2)
        XCTAssertLessThanOrEqual(largest, 2e-2)
    }
}

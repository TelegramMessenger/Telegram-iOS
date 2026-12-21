import Foundation
import Metal
import XCTest
import ChatInputDictationGPU

/// tinylid's model file (`TLID` v1, `third-party/tinylid/tinylid/src/lib.rs`'s `from_bytes`) read in place for the GPU.
final class TinyLIDTensorsTests: XCTestCase {
    private func shipped() throws -> Data {
        return try Data(contentsOf: TestResources.tinylidModelURL, options: .alwaysMapped)
    }

    func testTheShippedFileParses() throws {
        let data = try self.shipped()
        XCTAssertEqual(data.count, 4_438_743)
        let tensors = try XCTUnwrap(TinyLIDTensors(data: data))
        XCTAssertEqual(tensors.parsedBytes, data.count, "the parse ends exactly at the file's end")
        XCTAssertEqual(tensors.melBins, 80)
        XCTAssertEqual(tensors.width, 384)
        XCTAssertEqual(tensors.heads, 6)
        XCTAssertEqual(tensors.layers, 4)
        XCTAssertEqual(tensors.classes, 60)
        XCTAssertEqual(tensors.feedForward, [1536, 1536, 1536, 1536])
        let conv1 = try XCTUnwrap(tensors.matrices["conv1"])
        XCTAssertEqual(conv1.rows, 384)
        XCTAssertEqual(conv1.cols, 240)
        XCTAssertEqual(conv1.kind, 1)
        XCTAssertEqual(conv1.group, 240)
        let fc1 = try XCTUnwrap(tensors.matrices["l0.fc1"])
        XCTAssertEqual(fc1.rows, 1536)
        XCTAssertEqual(fc1.cols, 384)
        XCTAssertEqual(fc1.kind, 1)
        XCTAssertEqual(fc1.group, 32)
        XCTAssertEqual(tensors.vectors["head_b"]?.count, 60)
        XCTAssertEqual(tensors.vectors["pool_b"]?.count, 1)
        XCTAssertEqual(tensors.vectors["l3.fc1_b"]?.count, 1536)
        XCTAssertNil(tensors.vectors["l0.k_b"], "k has no bias")
        for name in ["conv2", "l3.q", "l3.k", "l3.v", "l3.o", "l3.fc2", "pool", "head"] {
            XCTAssertNotNil(tensors.matrices[name], name)
        }
    }

    /// `dequant_w`'s arguments, as the shader declares them.
    private struct DequantArguments {
        var n: UInt32, k: UInt32, row: UInt32, group: UInt32, bits: UInt32, f16s: UInt32, codes: UInt32, scales: UInt32
    }

    /// Every 4-bit matrix expanded on the GPU straight from the file's codes and scales (the encoder's `dequant_w`,
    /// with tinylid's offsets) is tinylid's own `(nibble - 8) * scale[i / group]`, low nibble first, as fp16, bit for bit.
    func testDequantWMatchesTheFilesValues() throws {
        let data = try self.shipped()
        let tensors = try XCTUnwrap(TinyLIDTensors(data: data))
        let device = try GPUTestSupport.device()
        let library = try device.makeLibrary(URL: GPUTestSupport.libraryURL)
        let pipeline = try device.makeComputePipelineState(function: try XCTUnwrap(library.makeFunction(name: "dequant_w")))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let source = try XCTUnwrap(data.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        let bytes = [UInt8](data)
        var checked = 0
        for (name, matrix) in tensors.matrices.sorted(by: { $0.key < $1.key }) where matrix.kind == 1 {
            let n = matrix.rows, k = matrix.cols
            let output = try XCTUnwrap(device.makeBuffer(length: n * k * 2, options: .storageModeShared))
            var arguments = DequantArguments(n: UInt32(n), k: UInt32(k), row: UInt32(k), group: UInt32(matrix.group), bits: 4, f16s: 1, codes: UInt32(matrix.codesOffset), scales: UInt32(matrix.scalesOffset))
            let commands = try XCTUnwrap(queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(commands.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(source, offset: 0, index: 0)
            encoder.setBuffer(output, offset: 0, index: 1)
            encoder.setBytes(&arguments, length: MemoryLayout<DequantArguments>.size, index: 2)
            encoder.dispatchThreads(MTLSize(width: (k + 3) / 4, height: n, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 4, depth: 1))
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            XCTAssertNil(commands.error, name)
            let gpu = output.contents().bindMemory(to: UInt16.self, capacity: n * k)
            for i in 0 ..< n * k {
                let packed = bytes[matrix.codesOffset + i / 2]
                let nibble = Int((packed >> (4 * UInt8(i % 2))) & 15) - 8
                let scaleAt = matrix.scalesOffset + (i / matrix.group) * 2
                let scale = Float16(bitPattern: UInt16(bytes[scaleAt]) | (UInt16(bytes[scaleAt + 1]) << 8))
                let expected = Float16(Float(nibble) * Float(scale))
                if gpu[i] != expected.bitPattern {
                    XCTFail("\(name): value \(i) is \(Float16(bitPattern: gpu[i])) on the GPU, \(expected) in the file")
                    break
                }
            }
            checked += 1
        }
        XCTAssertEqual(checked, 2 + 4 * 6 + 2, "conv1, conv2, six matrices a layer, pool, head")
    }

    /// `dequant_w` finds a value's scale by its row (`r * (row / group) + c / group`), which is tinylid's flat
    /// `i / group` only when a group never straddles two rows. A model with any other group (tinylid takes any that
    /// divides the matrix) would get wrong weights on the GPU, silently: its build must refuse it, so every call goes to
    /// the CPU (the final review, Important 1).
    func testOnlyGroupsThatDivideTheirRowsExpandOnTheGPU() {
        XCTAssertTrue(TinyLIDGPUGraph.expandsOnTheGPU(kind: 1, group: 32, cols: 384))
        XCTAssertTrue(TinyLIDGPUGraph.expandsOnTheGPU(kind: 1, group: 240, cols: 240))
        XCTAssertFalse(TinyLIDGPUGraph.expandsOnTheGPU(kind: 1, group: 64, cols: 240), "conv1 in groups of 64: 240 isn't a multiple")
        XCTAssertFalse(TinyLIDGPUGraph.expandsOnTheGPU(kind: 1, group: 256, cols: 1152), "conv2 in groups of 256")
        XCTAssertFalse(TinyLIDGPUGraph.expandsOnTheGPU(kind: 1, group: 768, cols: 384), "a group spanning two rows")
        XCTAssertFalse(TinyLIDGPUGraph.expandsOnTheGPU(kind: 0, group: 0, cols: 384), "f32 matrices aren't read on the GPU")
    }

    func testATruncatedFileIsRefused() throws {
        XCTAssertNil(TinyLIDTensors(data: try self.shipped().prefix(10_000)))
    }
}

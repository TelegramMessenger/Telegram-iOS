import Foundation
import Metal
import XCTest
import ChatInputDictationGPU

/// The encoder's shader library (`TinyASRGPU.metallib`, built for this Mac) on this Mac's GPU.
final class GPUShaderTests: XCTestCase {
    /// The kernels the encoder dispatches: its GEMMs on Metal 4's matrix multiply, the weights' dequantization and the
    /// layers' own steps.
    static let kernels = [
        "gemmx_nt", "gemmx_nn", "gemmx32_nt", "gemmx32_nn", "dequant_w", "im2col3", "conv3_f32", "convnext_dw",
        "bias_norm", "pos_softmax", "tanh_mul", "conv_module", "bypass", "copy_cols", "downsample", "upsample_combine",
        "out_down",
        // tinylid's classifier (tinylid.metal)
        "layer_norm", "row_softmax", "im2col1d"
    ]

    func testTheShaderLibraryHasEveryKernel() throws {
        let device = try GPUTestSupport.device()
        let library = try device.makeLibrary(URL: GPUTestSupport.libraryURL)
        for name in GPUShaderTests.kernels {
            let function = try XCTUnwrap(library.makeFunction(name: name), name)
            XCTAssertNoThrow(try device.makeComputePipelineState(function: function), name)
        }
    }

    func testAnEmptyBundleHasNoLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gpu-bundles-\(UUID().uuidString)")
        let empty = root.appendingPathComponent("Empty.bundle")
        let full = root.appendingPathComponent("Full.bundle")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: full, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.copyItem(at: GPUTestSupport.libraryURL, to: full.appendingPathComponent("TinyASRGPU.metallib"))
        XCTAssertNil(TinyASRGPUSupport.libraryURL(in: try XCTUnwrap(Bundle(url: empty))))
        XCTAssertEqual(TinyASRGPUSupport.libraryURL(in: try XCTUnwrap(Bundle(url: full)))?.lastPathComponent, "TinyASRGPU.metallib")
    }

    /// `dequant_w`'s arguments, as the shader declares them.
    private struct DequantArguments {
        var n: UInt32, k: UInt32, row: UInt32, group: UInt32, bits: UInt32, f16s: UInt32, codes: UInt32, scales: UInt32
    }

    /// Every integer tensor of every pack whose groups `dequant_w` takes (a multiple of 4 values: it reads 4 values of
    /// one group at a time; the encoder dequantizes any other on the CPU), dequantized to fp16 on the GPU straight
    /// from the file's codes, is what the reader's CPU path writes, bit for bit.
    func testCodesDequantizeAsTheCPUDoes() throws {
        let device = try GPUTestSupport.device()
        let library = try device.makeLibrary(URL: GPUTestSupport.libraryURL)
        let pipeline = try device.makeComputePipelineState(function: try XCTUnwrap(library.makeFunction(name: "dequant_w")))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        var checked = 0
        var others: [String] = []
        for pack in GPUTestSupport.packs {
            let file = try TZFTensors(url: TestResources.modelURL("\(pack).tzf"))
            let source = try XCTUnwrap(file.data.withUnsafeBytes { bytes in
                device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            })
            for (name, tensor) in file.tensors.sorted(by: { $0.key < $1.key }) where tensor.integer {
                let n = tensor.dims[0], k = tensor.count / tensor.dims[0]
                if tensor.group % 4 != 0 {
                    others.append("\(pack) \(name) \(tensor.dims) group \(tensor.group)")
                    continue
                }
                var cpu = [Float16](repeating: 0, count: n * k)
                try cpu.withUnsafeMutableBufferPointer { try file.dequantF16(name, into: $0.baseAddress!) }
                let output = try XCTUnwrap(device.makeBuffer(length: n * k * 2, options: .storageModeShared))
                var arguments = DequantArguments(n: UInt32(n), k: UInt32(k), row: UInt32(tensor.row), group: UInt32(tensor.group), bits: UInt32(tensor.bits), f16s: tensor.f16Scale ? 1 : 0, codes: UInt32(tensor.dataAt), scales: UInt32(tensor.scaleAt))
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
                XCTAssertNil(commands.error, "\(pack) \(name)")
                let gpu = output.contents().bindMemory(to: UInt16.self, capacity: n * k)
                if let i = (0 ..< n * k).first(where: { gpu[$0] != cpu[$0].bitPattern }) {
                    XCTFail("\(pack) \(name): value \(i) is \(Float16(bitPattern: gpu[i])) on the GPU, \(cpu[i]) on the CPU")
                }
                checked += 1
            }
        }
        print("dequant_w: \(checked) tensors checked; on the CPU (groups not a multiple of 4): \(others.count)\n" + others.joined(separator: "\n"))
        XCTAssertGreaterThan(checked, 8 * 50)
    }
}

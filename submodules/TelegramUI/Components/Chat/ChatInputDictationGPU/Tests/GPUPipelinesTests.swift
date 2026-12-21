import Foundation
import Metal
import XCTest
import ChatInputDictationGPU

/// The pipelines tinylid's classifier and tinyasr's encoder share (`GPUPipelines`): each kernel compiled once a process,
/// so the two builds a message's tap starts side by side don't both compile the GEMMs when the shaders aren't cached.
final class GPUPipelinesTests: XCTestCase {
    func testTwoBuildsAtOnceCompileASharedKernelOnce() throws {
        let device = try GPUTestSupport.device()
        let pipelines = GPUPipelines(device: device, library: try device.makeLibrary(URL: GPUTestSupport.libraryURL))
        let encoder = ["gemmx_nt", "gemmx_nn", "gemmx32_nt", "gemmx32_nn", "dequant_w", "bias_norm", "conv_module"]
        let classifier = ["gemmx_nt", "gemmx_nn", "gemmx32_nt", "gemmx32_nn", "dequant_w", "layer_norm", "row_softmax", "im2col1d"]
        var made: [[String: MTLComputePipelineState]] = [[:], [:]]
        var errors: [Error?] = [nil, nil]
        DispatchQueue.concurrentPerform(iterations: 2) { i in
            do {
                made[i] = try pipelines.pipelines(i == 0 ? encoder : classifier)
            } catch {
                errors[i] = error
            }
        }
        XCTAssertNil(errors[0])
        XCTAssertNil(errors[1])
        XCTAssertEqual(Set(made[0].keys), Set(encoder))
        XCTAssertEqual(Set(made[1].keys), Set(classifier))
        XCTAssertEqual(pipelines.compiles, Set(encoder + classifier).count, "each kernel compiled once")
        for name in Set(encoder).intersection(classifier) {
            XCTAssertTrue(made[0][name] === made[1][name], name)
        }
        // asked again: nothing compiles
        _ = try pipelines.pipelines(encoder)
        XCTAssertEqual(pipelines.compiles, Set(encoder + classifier).count)
    }

    func testAKernelTheLibraryLacksFailsTheAsk() throws {
        let device = try GPUTestSupport.device()
        let pipelines = GPUPipelines(device: device, library: try device.makeLibrary(URL: GPUTestSupport.libraryURL))
        XCTAssertThrowsError(try pipelines.pipelines(["layer_norm", "no_such_kernel"]))
        // the good one is kept
        _ = try pipelines.pipelines(["layer_norm"])
        XCTAssertEqual(pipelines.compiles, 1)
    }

    /// The app's: one per device and library file, made once.
    func testTheSharedOneIsMadeOnce() throws {
        let device = try GPUTestSupport.device()
        let a = try GPUPipelines.shared(device: device, libraryURL: GPUTestSupport.libraryURL)
        let b = try GPUPipelines.shared(device: device, libraryURL: GPUTestSupport.libraryURL)
        XCTAssertTrue(a === b)
    }
}

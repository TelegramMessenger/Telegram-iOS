import Foundation
import XCTest
import ChatInputDictationGPU

/// The `.tzf` reader on every pack in tinyasr's `models`, and on files it must refuse.
final class TZFTensorsTests: XCTestCase {
    func testEveryPackReads() throws {
        for pack in GPUTestSupport.packs {
            let file = try TZFTensors(url: TestResources.modelURL("\(pack).tzf"))
            XCTAssertFalse(file.cfg.isEmpty, pack)
            XCTAssertGreaterThan(file.tensors.count, 100, pack)
            XCTAssertTrue(file.tensors.values.contains(where: { $0.integer }), pack)
            for (name, tensor) in file.tensors where !tensor.integer {
                XCTAssertEqual(try file.dims(name), tensor.dims, "\(pack) \(name)")
                let values = try file.floats(name)
                XCTAssertEqual(values.count, tensor.count, "\(pack) \(name)")
                XCTAssertTrue(values.allSatisfy { $0.isFinite }, "\(pack) \(name)")
            }
        }
    }

    /// tinyasr 9's Zapformer packs (TZF7, `arch` 1) read too, and say what they are: the GPU's encoder is refused
    /// for them (`GPUEncoderGraph`); the Zipformer ones (TZF7's `ar` among them) say they aren't.
    func testAZapformerPackSaysSo() throws {
        for pack in GPUTestSupport.zapformerPacks {
            let file = try TZFTensors(url: TestResources.modelURL("\(pack).tzf"))
            XCTAssertTrue(file.isZapformer, pack)
            XCTAssertGreaterThan(file.tensors.count, 10, pack)
        }
        for pack in GPUTestSupport.packs {
            XCTAssertFalse(try TZFTensors(url: TestResources.modelURL("\(pack).tzf")).isZapformer, pack)
        }
        // TZF7's text settings: Arabic's own VAD thresholds
        let ar = try TZFTensors(url: TestResources.modelURL("ar.tzf"))
        XCTAssertEqual(ar.text["vad_on"], "0.10")
        XCTAssertEqual(ar.text["vad_off"], "0.06")
    }

    /// An integer tensor's floats are its fp16 values widened: the two paths read the same codes and scales.
    func testAnIntegerTensorsFloatsAreItsHalvesWidened() throws {
        let file = try TZFTensors(url: TestResources.modelURL("en-ru-uk.tzf"))
        let (name, tensor) = try XCTUnwrap(file.tensors.first(where: { $0.value.integer }))
        var halves = [Float16](repeating: 0, count: tensor.count)
        try halves.withUnsafeMutableBufferPointer { try file.dequantF16(name, into: $0.baseAddress!) }
        let floats = try file.floats(name)
        XCTAssertEqual(floats.count, halves.count)
        XCTAssertTrue(zip(floats, halves).allSatisfy { Float16($0) == $1 }, name)
    }

    func testAMissingTensorIsAnError() throws {
        let file = try TZFTensors(url: TestResources.modelURL("en-ru-uk.tzf"))
        XCTAssertThrowsError(try file.floats("no.such.tensor"))
        XCTAssertThrowsError(try file.dims("no.such.tensor"))
        var one: Float16 = 0
        XCTAssertThrowsError(try file.dequantF16("no.such.tensor", into: &one))
    }

    /// A file cut short anywhere in its tensors, or that isn't a `.tzf`, is refused, never read past its end.
    func testATruncatedFileIsRefused() throws {
        let data = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        for fraction in [0.001, 0.25, 0.5, 0.9] {
            XCTAssertThrowsError(try TZFTensors(data: data.prefix(Int(Double(data.count) * fraction))), "\(fraction)")
        }
        XCTAssertThrowsError(try TZFTensors(data: Data("not a model file".utf8)))
        XCTAssertThrowsError(try TZFTensors(data: Data()))
    }
}

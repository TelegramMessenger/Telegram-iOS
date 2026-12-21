import Foundation
import XCTest
import OpusBinding
@testable import ChatInputDictation

/// A voice message's Ogg Opus decoded by libopus straight at the models' 16 kHz (`VoiceMessageAudio.decode`), encoded
/// here as the app encodes voice notes (`TGOggOpusWriter`: 48 kHz mono 16-bit in, 20 ms frames).
final class VoiceMessageAudioTests: XCTestCase {
    /// `seconds` of a 440 Hz sine at amplitude 0.5, at 48 kHz, as an Ogg Opus voice note.
    private func voiceNote(seconds: Double) throws -> Data {
        let rate = 48000
        let count = Int(seconds * Double(rate))
        var pcm = [Int16](repeating: 0, count: count)
        for i in 0 ..< count {
            pcm[i] = Int16((0.5 * sin(2.0 * Double.pi * 440.0 * Double(i) / Double(rate)) * 32767.0).rounded())
        }
        let item = try XCTUnwrap(TGDataItem(data: Data()))
        let writer = TGOggOpusWriter()
        XCTAssertTrue(writer.begin(with: item))
        var position = 0
        while position < count {
            let frame = min(960, count - position)
            let written = pcm[position ..< position + frame].withUnsafeBytes { bytes in
                writer.writeFrame(UnsafeMutablePointer(mutating: bytes.bindMemory(to: UInt8.self).baseAddress!), frameByteCount: UInt(bytes.count))
            }
            XCTAssertTrue(written)
            position += frame
        }
        XCTAssertTrue(writer.writeFrame(nil, frameByteCount: 0))
        return item.data()
    }

    private func decibels(_ samples: ArraySlice<Float>) -> Double {
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(samples.count, 1))
        return 10.0 * log10(max(power, 1e-20))
    }

    func testAVoiceNoteComesBackAtSixteenKilohertz() throws {
        let samples = try XCTUnwrap(VoiceMessageAudio.decode(oggOpus: try self.voiceNote(seconds: 2.0)))
        XCTAssertEqual(Double(samples.count), 32000.0, accuracy: 320.0, "2 s at 16 kHz, pre-skip and end trim applied")
        // past the codec's start-up, the tone's level and pitch survive
        let steady = samples[1600 ..< samples.count - 1600]
        XCTAssertEqual(self.decibels(steady), -9.03, accuracy: 1.0)
        var crossings = 0
        for i in steady.indices.dropFirst() where (steady[i - 1] < 0) != (steady[i] < 0) {
            crossings += 1
        }
        let hertz = Double(crossings) / 2.0 / (Double(steady.count) / 16000.0)
        XCTAssertEqual(hertz, 440.0, accuracy: 22.0)
    }

    func testDataThatIsNotOggOpusIsRefused() {
        XCTAssertNil(VoiceMessageAudio.decode(oggOpus: Data("not a voice note".utf8)))
        XCTAssertNil(VoiceMessageAudio.decode(oggOpus: Data()))
    }
}

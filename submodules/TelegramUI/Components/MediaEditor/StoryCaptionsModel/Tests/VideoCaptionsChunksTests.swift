import XCTest
import StoryCaptionsModel

final class VideoCaptionsChunksTests: XCTestCase {
    func testCount() {
        XCTAssertEqual(VideoCaptionsChunks(duration: 0.0).count, 1)
        XCTAssertEqual(VideoCaptionsChunks(duration: 12.0).count, 1)
        XCTAssertEqual(VideoCaptionsChunks(duration: 34.0).count, 1)
        XCTAssertEqual(VideoCaptionsChunks(duration: 36.0).count, 2)
        XCTAssertEqual(VideoCaptionsChunks(duration: 872.0).count, 29)
    }

    func testIndexAndRanges() {
        let chunks = VideoCaptionsChunks(duration: 100.0)
        XCTAssertEqual(chunks.count, 4)
        XCTAssertEqual(chunks.index(at: -1.0), 0)
        XCTAssertEqual(chunks.index(at: 29.9), 0)
        XCTAssertEqual(chunks.index(at: 30.0), 1)
        XCTAssertEqual(chunks.index(at: 1000.0), 3)
        XCTAssertEqual(chunks.index(at: .nan), 0)
        XCTAssertEqual(chunks.audioRange(0), 0.0 ..< 33.5)
        XCTAssertEqual(chunks.audioRange(1), 26.5 ..< 63.5)
        XCTAssertEqual(chunks.audioRange(3), 86.5 ..< 100.0)
    }

    func testTheCutIsTheQuietestPlace() {
        var samples = [Float](repeating: 0.5, count: 16000 * 10)
        // Quiet from 5.5 to 5.65 s of samples that start at 24.5 s: 30.0 to 30.15.
        for index in Int(5.5 * 16000.0) ..< Int(5.65 * 16000.0) {
            samples[index] = 0.01
        }
        let cut = VideoCaptionsChunks.cut(boundary: 30.0, samples: samples, start: 24.5)
        XCTAssertGreaterThanOrEqual(cut, 30.04)
        XCTAssertLessThanOrEqual(cut, 30.11)
        // Digital silence: the boundary itself.
        XCTAssertEqual(VideoCaptionsChunks.cut(boundary: 30.0, samples: [Float](repeating: 0.0, count: 16000 * 10), start: 24.5), 30.0, accuracy: 0.01)
        // No audio there.
        XCTAssertEqual(VideoCaptionsChunks.cut(boundary: 30.0, samples: [], start: 24.5), 30.0)
    }

    func testTheRecognizedPartHasTheOverlap() {
        let samples = [Float](repeating: 0.0, count: 16000 * 37)
        let part = VideoCaptionsChunks.recognized(samples: samples, start: 26.5, lowerCut: 30.5, upperCut: 59.0)
        XCTAssertEqual(part.start, 29.0, accuracy: 1e-6)
        XCTAssertEqual(Double(part.samples.count) / 16000.0, 31.5, accuracy: 1e-3)
        let first = VideoCaptionsChunks.recognized(samples: samples, start: 0.0, lowerCut: nil, upperCut: 30.0)
        XCTAssertEqual(first.start, 0.0)
        XCTAssertEqual(Double(first.samples.count) / 16000.0, 31.5, accuracy: 1e-3)
    }

    func testAWordAtACutIsKeptOnce() {
        let word = CaptionWord(text: "word", start: 29.8, end: 30.3)
        let cut = 30.0
        let before = VideoCaptionsChunks.kept([word], lowerCut: nil, upperCut: cut)
        let after = VideoCaptionsChunks.kept([word], lowerCut: cut, upperCut: nil)
        XCTAssertEqual(before.count + after.count, 1)
        XCTAssertEqual(after.count, 1)
    }
}

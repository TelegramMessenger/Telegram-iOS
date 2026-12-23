import Foundation
import XCTest
import zlib
@testable import ChatInputDictationEngine

/// Gzip data made with zlib itself, so no fixture is committed (also the model library's tests).
enum GzipTestHelper {
    static func gzip(_ data: Data) -> Data {
        var stream = z_stream()
        // windowBits 31: a gzip header and trailer around the deflate stream.
        let initResult = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        precondition(initResult == Z_OK)
        defer {
            deflateEnd(&stream)
        }
        var output = Data()
        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        var input = [UInt8](data)
        input.withUnsafeMutableBufferPointer { inputBuffer in
            stream.next_in = inputBuffer.baseAddress
            stream.avail_in = uInt(inputBuffer.count)
            var result: Int32 = Z_OK
            repeat {
                buffer.withUnsafeMutableBufferPointer { outputBuffer in
                    stream.next_out = outputBuffer.baseAddress
                    stream.avail_out = uInt(chunk)
                    result = deflate(&stream, Z_FINISH)
                    output.append(outputBuffer.baseAddress!, count: chunk - Int(stream.avail_out))
                }
            } while result == Z_OK
            precondition(result == Z_STREAM_END)
        }
        return output
    }

    /// `count` bytes that don't compress much.
    static func noiseBytes(count: Int) -> Data {
        let floats = TestResources.whiteNoise(count: (count + 3) / 4)
        var data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        data.count = count
        return data
    }

    static func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gunzip-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

final class GunzipTests: XCTestCase {
    func testIsGzip() throws {
        let folder = GzipTestHelper.temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gzipped = folder.appendingPathComponent("a.gz")
        try GzipTestHelper.gzip(Data("abc".utf8)).write(to: gzipped)
        let raw = folder.appendingPathComponent("b.bin")
        try Data("abc".utf8).write(to: raw)
        let empty = folder.appendingPathComponent("c.bin")
        try Data().write(to: empty)
        XCTAssertTrue(Gunzip.isGzip(gzipped))
        XCTAssertFalse(Gunzip.isGzip(raw))
        XCTAssertFalse(Gunzip.isGzip(empty))
        XCTAssertFalse(Gunzip.isGzip(folder.appendingPathComponent("missing")))
    }

    func testRoundTrip() throws {
        let input = GzipTestHelper.noiseBytes(count: 3 * 1024 * 1024)
        XCTAssertEqual(try Gunzip.decompress(GzipTestHelper.gzip(input)), input)
    }

    func testFileRoundTripLeavesOnlyTheResult() throws {
        let folder = GzipTestHelper.temporaryFolder()
        let input = GzipTestHelper.noiseBytes(count: 2 * 1024 * 1024 + 17)
        let source = folder.appendingPathComponent("model.bin.gz")
        try GzipTestHelper.gzip(input).write(to: source)
        let destination = folder.appendingPathComponent("model.bin")
        try Gunzip.decompress(source, to: destination)
        XCTAssertEqual(try Data(contentsOf: destination), input)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["model.bin", "model.bin.gz"])
    }

    func testTruncatedIsRejected() throws {
        let folder = GzipTestHelper.temporaryFolder()
        var gzipped = GzipTestHelper.gzip(GzipTestHelper.noiseBytes(count: 200_000))
        gzipped.removeLast(100)
        let source = folder.appendingPathComponent("model.bin.gz")
        try gzipped.write(to: source)
        let destination = folder.appendingPathComponent("model.bin")
        XCTAssertThrowsError(try Gunzip.decompress(source, to: destination)) { error in
            XCTAssertEqual(error as? GunzipError, .truncated)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["model.bin.gz"])
    }

    func testCorruptChecksumIsRejected() throws {
        let folder = GzipTestHelper.temporaryFolder()
        var gzipped = GzipTestHelper.gzip(GzipTestHelper.noiseBytes(count: 200_000))
        // The trailer: CRC-32, then the length, both little-endian.
        gzipped[gzipped.count - 8] ^= 0xff
        let source = folder.appendingPathComponent("model.bin.gz")
        try gzipped.write(to: source)
        let destination = folder.appendingPathComponent("model.bin")
        XCTAssertThrowsError(try Gunzip.decompress(source, to: destination)) { error in
            XCTAssertEqual(error as? GunzipError, .checksumMismatch)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["model.bin.gz"])
    }

    func testNotGzipIsRejected() {
        XCTAssertThrowsError(try Gunzip.decompress(Data("hello".utf8))) { error in
            XCTAssertEqual(error as? GunzipError, .notGzip)
        }
    }
}

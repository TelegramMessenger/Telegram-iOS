import XCTest
import SwiftSignalKit
@testable import ChatMessageInteractiveInstantVideoNode

// A received dual message's timescale from the start of its file while the file downloads: read in ranges that are
// given only once all of their bytes are here, as the media box gives them.
final class DualRoundVideoHeadTimescaleTests: XCTestCase {
    /// A file as the server keeps ours: `ftyp`, the index (`moov`, with a video track of `timescale`) padded to about
    /// `indexLength` bytes, then the media up to `length` bytes.
    private static func file(timescale: UInt32, indexLength: Int = 0, length: Int) -> Data {
        let track = Self.box("trak", Self.box("mdia", Self.handler("vide") + Self.mediaHeader(timescale: timescale)))
        let padding = max(0, indexLength - track.count - 16)
        let index = Self.box("moov", track + Self.box("free", Data(count: padding)))
        let head = Self.box("ftyp", Data("isom".utf8) + Data(count: 4)) + index
        return head + Self.box("mdat", Data(count: max(0, length - head.count - 8)))
    }

    private static func box(_ type: String, _ payload: Data) -> Data {
        let size = UInt32(8 + payload.count)
        return Data([UInt8(size >> 24), UInt8(size >> 16 & 0xff), UInt8(size >> 8 & 0xff), UInt8(size & 0xff)]) + Data(type.utf8) + payload
    }

    private static func mediaHeader(timescale: UInt32) -> Data {
        let scale = Data([UInt8(timescale >> 24), UInt8(timescale >> 16 & 0xff), UInt8(timescale >> 8 & 0xff), UInt8(timescale & 0xff)])
        return Self.box("mdhd", Data(count: 4) + Data(count: 8) + scale + Data(count: 8))
    }

    private static func handler(_ type: String) -> Data {
        return Self.box("hdlr", Data(count: 8) + Data(type.utf8) + Data(count: 13))
    }

    /// The timescale read from `file` of which the first `downloaded` bytes are here, and the ranges asked for.
    private func timescale(of file: Data, downloaded: Int) -> (timescale: Int32??, reads: [Range<Int64>]) {
        var reads: [Range<Int64>] = []
        var result: Int32??
        let _ = dualRoundVideoHeadTimescale(size: Int64(file.count), read: { range in
            reads.append(range)
            guard range.upperBound <= Int64(downloaded) else {
                return .never()
            }
            return .single(file.subdata(in: Int(range.lowerBound) ..< Int(range.upperBound)))
        }).start(next: { timescale in
            result = .some(timescale)
        })
        return (result, reads)
    }

    /// The player fetches the file in parts of 128 KB on a slow link and plays the first as soon as it is here: the
    /// index, at its front, is read from that part, not from a head that the next part completes.
    func testTheIndexIsReadFromTheFirstPartAlone() {
        let file = Self.file(timescale: 600, indexLength: 20 * 1024, length: 2 * 1024 * 1024)
        let read = self.timescale(of: file, downloaded: 128 * 1024)
        XCTAssertEqual(read.timescale, .some(600))
    }

    /// A longer take's index: the ranges grow, 32 KB doubled, until one holds all of it.
    func testTheReadsGrowUntilTheIndexIsWhole() {
        let file = Self.file(timescale: 90000, indexLength: 40 * 1024, length: 2 * 1024 * 1024)
        let read = self.timescale(of: file, downloaded: 2 * 1024 * 1024)
        XCTAssertEqual(read.timescale, .some(90000))
        XCTAssertEqual(read.reads, [0 ..< 32 * 1024, 0 ..< 64 * 1024])
    }

    /// An index past 256 KB (or after the media) is not read from the head: nil, and the complete file is read instead.
    func testAnIndexPastTheHeadIsLeftToTheFile() {
        let file = Self.file(timescale: 600, indexLength: 300 * 1024, length: 2 * 1024 * 1024)
        let read = self.timescale(of: file, downloaded: 2 * 1024 * 1024)
        XCTAssertEqual(read.timescale, .some(nil))
        XCTAssertEqual(read.reads.last, 0 ..< 256 * 1024)
    }

    /// A file shorter than the first range is read whole, once.
    func testASmallFileIsReadWhole() {
        let file = Self.file(timescale: 600, length: 10 * 1024)
        let read = self.timescale(of: file, downloaded: file.count)
        XCTAssertEqual(read.timescale, .some(600))
        XCTAssertEqual(read.reads, [0 ..< Int64(file.count)])
    }
}

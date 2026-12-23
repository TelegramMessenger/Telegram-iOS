import Foundation
import XCTest
@testable import FlatBuffers

final class ByteBufferDataTests: XCTestCase {
    func testDataConstructorCopiesImmutableInput() {
        var data = Data((0..<128).map(UInt8.init))
        let original = data
        let buffer = ByteBuffer(data: data)
        data[0] = 255
        XCTAssertEqual(buffer.readSlice(index: 0, count: 128) as [UInt8], Array(original))
        XCTAssertEqual(Int(bitPattern: buffer.memory) % MemoryLayout<UInt64>.alignment, 0)
    }

    func testDataConstructorAcceptsEmptyInput() {
        let buffer = ByteBuffer(data: Data())
        XCTAssertEqual(buffer.size, 0)
    }

    func testDataConstructorReadsMisalignedSlice() {
        let data = Data([255] + Array(repeating: UInt8(0), count: 64))
        let buffer = ByteBuffer(data: data.dropFirst())
        XCTAssertEqual(buffer.read(def: UInt64.self, position: 0), 0)
    }

    func testOwnedDataViewSharesAlignedStorage() {
        let buffer = ByteBuffer(data: Data(repeating: 42, count: 64))
        let view = buffer.ownedDataView()!
        view.withUnsafeBytes { XCTAssertEqual($0.baseAddress, UnsafeRawPointer(buffer.memory)) }
        XCTAssertEqual(Int(bitPattern: buffer.memory) % MemoryLayout<UInt64>.alignment, 0)
    }

    func testOwnedDataViewOutlivesBufferWithoutCycle() {
        var view: Data?
        weak var owner: AnyObject?
        autoreleasepool {
            let buffer = ByteBuffer(data: Data(repeating: 42, count: 64))
            view = buffer.ownedDataView()
            owner = buffer._storage.dataOwner
        }
        XCTAssertNotNil(owner)
        XCTAssertEqual(view, Data(repeating: 42, count: 64))
        view = nil
        XCTAssertNil(owner)
    }

    func testOwnedDataViewSurvivesBufferMutationAndGrowth() {
        var buffer = ByteBuffer(data: Data(repeating: 42, count: 64))
        let original = buffer.ownedDataView()!
        buffer.write(value: UInt8(17), index: 0, direct: true)
        XCTAssertEqual(original[0], 42)
        XCTAssertEqual(buffer.read(def: UInt8.self, position: 0), 17)
        let beforeGrowth = buffer.ownedDataView()!
        buffer.push(elements: Array(repeating: UInt8(7), count: 128))
        XCTAssertEqual(beforeGrowth, Data([17] + Array(repeating: 42, count: 63)))
        XCTAssertEqual(original, Data(repeating: 42, count: 64))
        buffer.clear()
        XCTAssertEqual(beforeGrowth[0], 17)
        XCTAssertEqual(buffer.read(def: UInt8.self, position: 0), 0)
    }

    func testOwnedDataViewPreservesReaderRange() {
        var buffer = ByteBuffer(initialSize: 128)
        buffer.push(elements: [UInt64(42), UInt64(84)])
        let expected = Data(bytes: buffer.memory.advanced(by: buffer.reader), count: Int(buffer.size))
        let view = buffer.ownedDataView()!
        XCTAssertEqual(view, expected)
        view.withUnsafeBytes { XCTAssertEqual($0.baseAddress, UnsafeRawPointer(buffer.memory.advanced(by: buffer.reader))) }
    }

    func testDataViewMutationDoesNotChangeBuffer() {
        let buffer = ByteBuffer(data: Data(repeating: 42, count: 64))
        var view = buffer.ownedDataView()!
        view[0] = 17
        XCTAssertEqual(buffer.read(def: UInt8.self, position: 0), 42)
        XCTAssertEqual(buffer.ownedDataView()![0], 42)
    }

    func testUnownedBufferDoesNotExposeOwningDataView() {
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
        defer { pointer.deallocate() }
        let buffer = ByteBuffer(assumingMemoryBound: pointer, capacity: 64)
        XCTAssertNil(buffer.ownedDataView())
    }

    func testSmallOwnedDataViewDoesNotFreeBuffer() {
        var buffer = ByteBuffer(data: Data(repeating: 42, count: 8))
        let view = buffer.ownedDataView()!
        XCTAssertEqual(view, Data(repeating: 42, count: 8))
        XCTAssertEqual(buffer.read(def: UInt64.self, position: 0), 0x2a2a2a2a2a2a2a2a)
        buffer.clear()
        XCTAssertEqual(view, Data(repeating: 42, count: 8))
    }

    func testReferencingConstructorPreservesInputAcrossMutationClearAndGrowth() {
        let source = NSMutableData(data: Data(repeating: 42, count: 64))
        var input = Data(referencing: source)
        var buffer = ByteBuffer(referencing: input)
        let view = buffer.ownedDataView()!
        source.mutableBytes.storeBytes(of: UInt8(99), as: UInt8.self)
        XCTAssertEqual(input[0], 42)
        input.withUnsafeBytes { XCTAssertEqual($0.baseAddress, UnsafeRawPointer(buffer.memory)) }
        input[0] = 29
        XCTAssertEqual(buffer.read(def: UInt8.self, position: 0), 42)
        XCTAssertEqual(view[0], 42)
        buffer.write(value: UInt8(17), index: 0, direct: true)
        XCTAssertEqual(input[0], 29)
        XCTAssertEqual(view[0], 42)
        let changed = buffer.ownedDataView()!
        buffer.push(elements: Array(repeating: UInt8(7), count: 128))
        XCTAssertEqual(changed[0], 17)
        XCTAssertEqual(view, Data(repeating: 42, count: 64))
        var cleared = ByteBuffer(referencing: input)
        cleared.clear()
        XCTAssertEqual(cleared.read(def: UInt64.self, position: 0), 0)
        XCTAssertEqual(input[0], 29)
    }

    func testReferencingConstructorAlignsMisalignedData() {
        let input = Data(repeating: 42, count: 65).dropFirst()
        input.withUnsafeBytes { XCTAssertEqual(Int(bitPattern: $0.baseAddress!) % MemoryLayout<UInt64>.alignment, 1) }
        let buffer = ByteBuffer(referencing: input)
        XCTAssertEqual(Int(bitPattern: buffer.memory) % MemoryLayout<UInt64>.alignment, 0)
        XCTAssertEqual(buffer.ownedDataView(), input)
    }

    func testReferencingConstructorPreservesAlignedSliceRanges() {
        let input = Data((0..<128).map(UInt8.init)).dropFirst(8)
        XCTAssertEqual(input.startIndex, 8)
        let buffer = ByteBuffer(referencing: input)
        XCTAssertEqual(buffer.ownedDataView(), input)
        XCTAssertEqual(buffer.ownedDataView(count: 4), Data([124, 125, 126, 127]))
        XCTAssertEqual(buffer.ownedDataView(count: 64), Data((64..<128).map(UInt8.init)))
    }
}

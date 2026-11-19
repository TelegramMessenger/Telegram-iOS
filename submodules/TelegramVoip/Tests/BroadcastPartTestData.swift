import Foundation
import XCTest

// Parts as the server sends them (the spec's "Wire formats"): a video or unified part is a header, then the media
// slice. The header: int32 0xa12e810d, the container as a TL string, int32 active mask, int32 event count, then the
// first event: int32 offset (from the end of the header), the endpoint as a TL string, int32 rotation, int32 extra.
enum BroadcastPartTestData {
    static func header(container: String = "mp4", endpointId: String, rotation: Int32 = 0) -> Data {
        var data = Data()
        self.appendInt32(&data, Int32(bitPattern: 0xa12e810d))
        self.appendString(&data, container)
        self.appendInt32(&data, 1)
        self.appendInt32(&data, 1)
        self.appendInt32(&data, 0)
        self.appendString(&data, endpointId)
        self.appendInt32(&data, rotation)
        self.appendInt32(&data, 0)
        return data
    }

    static func fixture(_ name: String, _ type: String, in bundleClass: AnyClass) throws -> Data {
        let path = try XCTUnwrap(Bundle(for: bundleClass).path(forResource: name, ofType: type), "\(name).\(type)")
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    private static func appendInt32(_ data: inout Data, _ value: Int32) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    // A TL string shorter than 254 bytes: its length byte, the bytes, padded to a multiple of 4.
    private static func appendString(_ data: inout Data, _ value: String) {
        let bytes = Array(value.utf8)
        precondition(bytes.count < 254)
        data.append(UInt8(bytes.count))
        data.append(contentsOf: bytes)
        let padding = (4 - (bytes.count + 1) % 4) % 4
        data.append(contentsOf: [UInt8](repeating: 0, count: padding))
    }
}

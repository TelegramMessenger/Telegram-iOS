import Foundation
import XCTest
@testable import TelegramCore

final class StickersTests: XCTestCase {
    func testStickerPackThumbnailRepresentations() throws {
        try replay("stickers", evaluate: observeStickerThumbnails)
    }
}

private func observeStickerThumbnails(_ input: [String: Any]) -> Any {
    let sizes = input["sizes"] as! [[String: Any]]
    let result = telegramStickerPackThumbnailRepresentationFromApiSizes(
        datacenterId: Int32(input["datacenterId"] as! Int),
        thumbVersion: (input["thumbVersion"] as? Int).map { Int32($0) },
        sizes: sizes.map { size in
            let type = size["type"] as! String
            let bytes: Data? = (size["bytes"] as? [Int]).flatMap { values in
                values.isEmpty ? nil : Data(values.map { UInt8($0) })
            }
            let width = (size["width"] as? Int).map { Int32($0) } ?? 0
            let height = (size["height"] as? Int).map { Int32($0) } ?? 0
            switch size["kind"] as! String {
            case "regular":
                return .photoSize(.init(type: type, w: width, h: height, size: Int32(size["size"] as! Int)))
            case "cached":
                return .photoCachedSize(.init(type: type, w: width, h: height, bytes: .init(data: bytes)))
            case "progressive":
                return .photoSizeProgressive(.init(type: type, w: width, h: height, sizes: (size["sizes"] as! [Int]).map { Int32($0) }))
            case "path":
                return .photoPathSize(.init(type: type, bytes: .init(data: bytes)))
            case "stripped":
                return .photoStrippedSize(.init(type: type, bytes: .init(data: bytes)))
            case "empty":
                return .photoSizeEmpty(.init(type: type))
            default:
                fatalError("Unknown sticker thumbnail fixture kind")
            }
        }
    )
    let representations = result.representations.map { representation -> [String: Any] in
        let resource = representation.resource as! CloudStickerPackThumbnailMediaResource
        return [
            "dimensions": [representation.dimensions.width, representation.dimensions.height],
            "hint": representation.typeHint.rawValue,
            "progressiveSizes": representation.progressiveSizes,
            "immediate": representation.immediateThumbnailData.map { $0.map { Int($0) } as Any } ?? NSNull(),
            "datacenterId": resource.datacenterId,
            "thumbVersion": resource.thumbVersion.map { $0 as Any } ?? NSNull(),
            "volumeId": resource.volumeId.map { String($0) as Any } ?? NSNull(),
            "localId": resource.localId.map { $0 as Any } ?? NSNull()
        ]
    }
    return [
        "immediate": result.immediateThumbnail.map { $0.map { Int($0) } as Any } ?? NSNull(),
        "representations": representations
    ] as [String: Any]
}

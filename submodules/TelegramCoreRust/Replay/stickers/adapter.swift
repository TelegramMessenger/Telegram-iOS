struct FixtureBuffer {
    let data: Data?

    func makeData() -> Data { data ?? Data() }
}

enum Api {
    struct PhotoSizeFields {
        let type: String
        let w: Int32
        let h: Int32
        let size: Int32
    }

    struct CachedFields {
        let type: String
        let w: Int32
        let h: Int32
        let bytes: FixtureBuffer
    }

    struct ProgressiveFields {
        let type: String
        let w: Int32
        let h: Int32
        let sizes: [Int32]
    }

    struct BytesFields {
        let type: String
        let bytes: FixtureBuffer
    }

    struct EmptyFields {
        let type: String
    }

    enum PhotoSize {
        case photoSize(PhotoSizeFields)
        case photoCachedSize(CachedFields)
        case photoSizeProgressive(ProgressiveFields)
        case photoPathSize(BytesFields)
        case photoStrippedSize(BytesFields)
        case photoSizeEmpty(EmptyFields)
    }
}

struct PixelDimensions {
    let width: Int32
    let height: Int32
}

protocol TelegramMediaResource {}

struct CloudStickerPackThumbnailMediaResource: TelegramMediaResource {
    let datacenterId: Int32
    let thumbVersion: Int32?
    let volumeId: Int64?
    let localId: Int32?
}

struct TelegramMediaImageRepresentation {
    enum TypeHint: Int32 {
        case generic
        case animated
        case video
    }

    let dimensions: PixelDimensions
    let resource: TelegramMediaResource
    let progressiveSizes: [Int32]
    let immediateThumbnailData: Data?
    let typeHint: TypeHint
}

func run(_ input: [String: Any]) -> Any {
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

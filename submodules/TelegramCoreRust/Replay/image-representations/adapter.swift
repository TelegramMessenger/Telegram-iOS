public struct TelegramMediaImageRepresentation {
    let id: String
    let dimensions: PixelDimensions
    let progressiveSizes: [Int32]
}

public enum TelegramMediaImage {
    public struct VideoRepresentation {
        let id: String
        let dimensions: PixelDimensions
    }
}

func decodeRepresentationDimensions(_ pair: [Int]) -> PixelDimensions {
    PixelDimensions(width: Int32(pair[0]), height: Int32(pair[1]))
}

func run(_ x: [String: Any]) -> Any {
    let images = (x["representations"] as! [[String: Any]]).map { item in
        TelegramMediaImageRepresentation(
            id: item["id"] as! String,
            dimensions: decodeRepresentationDimensions(item["dimensions"] as! [Int]),
            progressiveSizes: (item["progressiveSizes"] as? [Int] ?? []).map { Int32($0) }
        )
    }
    let videos = images.map { TelegramMediaImage.VideoRepresentation(id: $0.id, dimensions: $0.dimensions) }
    let target = decodeRepresentationDimensions(x["target"] as! [Int])
    let selections: [String: String?] = [
        "smallestImage": smallestImageRepresentation(images)?.id,
        "largestImage": largestImageRepresentation(images)?.id,
        "largerThan": imageRepresentationLargerThan(images, size: target)?.id,
        "progressive": progressiveImageRepresentation(images)?.id,
        "smallestVideo": smallestVideoRepresentation(videos)?.id
    ]
    return selections.mapValues { selection in
        selection.map { $0 as Any } ?? NSNull()
    }
}

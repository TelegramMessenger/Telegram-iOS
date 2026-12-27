import XCTest
@testable import TelegramCore

final class RepresentationTests: XCTestCase {
    func testImageAndVideoRepresentationSelection() throws {
        try replay("image-representations", evaluate: observeImageAndVideoRepresentationSelection)
    }

    func observeImageAndVideoRepresentationSelection(_ input: [String: Any]) throws -> Any {
        func dimensions(_ pair: [Int]) -> PixelDimensions {
            PixelDimensions(width: Int32(pair[0]), height: Int32(pair[1]))
        }

        let rows = input["representations"] as! [[String: Any]]
        let ids = rows.map { $0["id"] as! String }
        let images = rows.enumerated().map { index, row in
            TelegramMediaImageRepresentation(
                dimensions: dimensions(row["dimensions"] as! [Int]),
                resource: LocalFileMediaResource(fileId: Int64(index)),
                progressiveSizes: (row["progressiveSizes"] as? [Int] ?? []).map { Int32($0) },
                immediateThumbnailData: nil
            )
        }
        let videos = images.map {
            TelegramMediaImage.VideoRepresentation(dimensions: $0.dimensions, resource: $0.resource, startTimestamp: nil)
        }
        let target = dimensions(input["target"] as! [Int])

        func fixtureId(_ resource: (any TelegramMediaResource)?) -> Any {
            guard let resource else { return NSNull() }
            return ids[Int((resource as! LocalFileMediaResource).fileId)]
        }

        return [
            "smallestImage": fixtureId(smallestImageRepresentation(images)?.resource),
            "largestImage": fixtureId(largestImageRepresentation(images)?.resource),
            "largerThan": fixtureId(imageRepresentationLargerThan(images, size: target)?.resource),
            "progressive": fixtureId(progressiveImageRepresentation(images)?.resource),
            "smallestVideo": fixtureId(smallestVideoRepresentation(videos)?.resource)
        ]
    }
}

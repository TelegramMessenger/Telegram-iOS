import XCTest
@testable import TelegramCore

final class FetchTests: XCTestCase {
    func testFetchV2PrioritySelection() throws {
        try replay("fetch") { input in
            func decodeRange(_ bounds: [String]) -> Range<Int64> {
                Int64(bounds[0])! ..< Int64(bounds[1])!
            }

            func encodeRange(_ range: Range<Int64>) -> [String] {
                [String(range.lowerBound), String(range.upperBound)]
            }

            let required = (input["required"] as! [[String: Any]]).map { item in
                (range: decodeRange(item["range"] as! [String]), priority: item["priority"] as! Int)
            }
            let knownSize = (input["knownSize"] as? String).map { Int64($0)! }
            let excluded = (input["excluded"] as! [[String]]).map(decodeRange)
            var ranges = fetchV2PriorityRanges(required: required, knownSize: knownSize, excluded: .init(excluded))

            func encodePriorities() -> [[[String]]] {
                ranges.map { $0.ranges.map(encodeRange) }
            }

            let initial = encodePriorities()
            var steps: [[String: Any]] = []
            if let selection = input["selection"] as? [String: Any] {
                func size(_ key: String) -> Int64 { Int64(selection[key] as! String)! }
                for _ in 0 ..< (selection["count"] as! Int) {
                    let next = fetchV2TakeNextPart(
                        ranges: &ranges,
                        partSize: size("partSize"),
                        minPartSize: size("minPartSize"),
                        maxPartSize: size("maxPartSize"),
                        alignment: size("alignment"),
                        boundaryLimit: size("boundaryLimit")
                    )
                    let part = next.map { ["requested": encodeRange($0.partRange), "fetch": encodeRange($0.fetchRange)] as Any }
                    steps.append(["part": part ?? NSNull(), "remaining": encodePriorities()])
                }
            }
            return ["initial": initial, "steps": steps] as [String: Any]
        }
    }
}

func decodeFetchRange(_ bounds: [String]) -> Range<Int64> {
    Int64(bounds[0])! ..< Int64(bounds[1])!
}

func encodeFetchRange(_ range: Range<Int64>) -> [String] {
    [String(range.lowerBound), String(range.upperBound)]
}

func encodeFetchPriorities(_ ranges: [RangeSet<Int64>]) -> [[[String]]] {
    ranges.map { $0.ranges.map(encodeFetchRange) }
}

func run(_ x: [String: Any]) -> Any {
    let required = (x["required"] as! [[String: Any]]).map { item in
        (range: decodeFetchRange(item["range"] as! [String]), priority: item["priority"] as! Int)
    }
    let knownSize = (x["knownSize"] as? String).map { Int64($0)! }
    var excluded = RangeSet<Int64>()
    for bounds in x["excluded"] as! [[String]] {
        excluded.insert(contentsOf: decodeFetchRange(bounds))
    }
    var ranges = fetchV2PriorityRanges(required: required, knownSize: knownSize, excluded: excluded)
    let initial = encodeFetchPriorities(ranges)
    var steps: [[String: Any]] = []
    if let selection = x["selection"] as? [String: Any] {
        let partSize = Int64(selection["partSize"] as! String)!
        let minPartSize = Int64(selection["minPartSize"] as! String)!
        let maxPartSize = Int64(selection["maxPartSize"] as! String)!
        let alignment = Int64(selection["alignment"] as! String)!
        let boundaryLimit = Int64(selection["boundaryLimit"] as! String)!
        for _ in 0 ..< (selection["count"] as! Int) {
            let next = fetchV2TakeNextPart(
                ranges: &ranges,
                partSize: partSize,
                minPartSize: minPartSize,
                maxPartSize: maxPartSize,
                alignment: alignment,
                boundaryLimit: boundaryLimit
            )
            let part: Any
            if let next {
                part = ["requested": encodeFetchRange(next.partRange), "fetch": encodeFetchRange(next.fetchRange)]
            } else {
                part = NSNull()
            }
            steps.append(["part": part, "remaining": encodeFetchPriorities(ranges)])
        }
    }
    return ["initial": initial, "steps": steps] as [String: Any]
}

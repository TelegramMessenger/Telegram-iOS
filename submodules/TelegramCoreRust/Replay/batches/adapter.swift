func run(_ x: [String: Any]) -> Any {
    let keys: [Int64?] = (x["groupingKeys"] as! [Any]).map { value in
        if value is NSNull {
            return nil
        }
        return Int64(value as! String)!
    }
    return standaloneSendBatches(groupingKeys: keys).map { range in
        [range.lowerBound, range.upperBound]
    }
}

func run(_ x: [String: Any]) -> Any {
    let span: SequenceSpan
    if let start = x["seqStart"] as? Int32 {
        span = SequenceSpan(seqStart: start, seq: x["seq"] as! Int32)
    } else {
        span = SequenceSpan(end: x["end"] as! Int32, count: x["count"] as! Int32)
    }
    let result = span.classify(local: x["local"] as! Int32, afterHole: x["afterHole"] as! Bool)
    return ["end": span.end, "count": span.count, "classification": String(describing: result)] as [String: Any]
}

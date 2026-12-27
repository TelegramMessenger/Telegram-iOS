func run(_ input: [String: Any]) -> Any {
    return (input["parts"] as! [[String: String]]).map { part in
        cdnPartLengthIsAcceptable(
            offset: Int64(part["offset"]!)!,
            requestedLength: Int64(part["requestedLength"]!)!,
            receivedLength: Int64(part["receivedLength"]!)!,
            knownSize: part["knownSize"].map { Int64($0)! }
        )
    }
}

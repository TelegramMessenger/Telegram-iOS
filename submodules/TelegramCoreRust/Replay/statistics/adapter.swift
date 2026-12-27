func run(_ input: [String: Any]) -> Any {
    do {
        let data = try JSONSerialization.data(withJSONObject: input)
        let graph = try JSONDecoder().decode(StatsGraph.self, from: data)
        let encoded = try JSONEncoder().encode(graph)
        let restored = try JSONDecoder().decode(StatsGraph.self, from: encoded)
        return [
            "empty": graph.isEmpty,
            "token": graph.token as Any? ?? NSNull(),
            "encoded": try JSONSerialization.jsonObject(with: encoded),
            "preserved": graph == restored
        ] as [String: Any]
    } catch DecodingError.keyNotFound(let key, _) {
        return ["missing": key.stringValue]
    } catch DecodingError.typeMismatch(_, let context) {
        return ["typeMismatch": context.codingPath.last!.stringValue]
    } catch DecodingError.valueNotFound(_, let context) {
        return ["null": context.codingPath.last!.stringValue]
    } catch {
        preconditionFailure(String(describing: error))
    }
}

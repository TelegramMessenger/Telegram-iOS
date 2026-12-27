func run(_ input: [String: Any]) -> Any {
    transcriptionMatchesSearchQuery(input["text"] as! String, query: input["query"] as! String)
}

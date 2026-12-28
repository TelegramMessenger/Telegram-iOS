#if RUST_REFERENCE
func observeLinkedMsgService(_ input: [String: Any]) throws -> Any {
    try observeLinkedMsgStore(input)
}
#endif

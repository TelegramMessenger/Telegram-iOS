#if RUST_REFERENCE
func observeLinkedSendmoreReply(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSendmoreEnqueue(input, host: host)
}
#endif

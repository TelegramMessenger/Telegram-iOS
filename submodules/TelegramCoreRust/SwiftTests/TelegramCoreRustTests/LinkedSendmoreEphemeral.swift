#if RUST_REFERENCE
func observeLinkedSendmoreEphemeral(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSendmoreEnqueue(input, host: host)
}
#endif

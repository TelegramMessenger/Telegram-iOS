#if RUST_REFERENCE
func observeLinkedSendmoreResend(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSendmoreEnqueue(input, host: host)
}
#endif

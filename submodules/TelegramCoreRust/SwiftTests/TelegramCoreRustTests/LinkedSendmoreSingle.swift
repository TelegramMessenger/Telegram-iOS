#if RUST_REFERENCE
func observeLinkedSendmoreSingle(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSendmoreStandalone(input, host: host)
}
#endif

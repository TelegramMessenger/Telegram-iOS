#if RUST_REFERENCE
func observeLinkedSendmoreSecret(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSendmoreStandalone(input, host: host)
}
#endif

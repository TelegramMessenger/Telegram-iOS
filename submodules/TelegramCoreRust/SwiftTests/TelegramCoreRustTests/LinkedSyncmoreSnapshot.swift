#if RUST_REFERENCE
func observeLinkedSyncmoreSnapshot(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try syncmoreRun(input, host: host)
}
#endif

#if RUST_REFERENCE
func observeLinkedAcctLoginKeys(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedAcctManager(input, host: host)
}
#endif

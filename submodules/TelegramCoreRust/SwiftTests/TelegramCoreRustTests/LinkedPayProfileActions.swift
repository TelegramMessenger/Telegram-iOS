#if RUST_REFERENCE
func observeLinkedPayProfileActions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedPayProfile(input, host: host)
}
#endif

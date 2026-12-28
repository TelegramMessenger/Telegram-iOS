#if RUST_REFERENCE
func observeLinkedPayProfileFiltered(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedPayProfile(input, host: host)
}
#endif

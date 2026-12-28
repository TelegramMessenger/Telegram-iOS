#if RUST_REFERENCE
func observeLinkedPayProfilePins(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedPayProfile(input, host: host)
}
#endif

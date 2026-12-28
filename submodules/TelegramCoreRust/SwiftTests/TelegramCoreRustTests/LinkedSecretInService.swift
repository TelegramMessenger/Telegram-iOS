#if RUST_REFERENCE
func observeLinkedSecretInService(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSecretInLayers(input, host: host)
}
#endif

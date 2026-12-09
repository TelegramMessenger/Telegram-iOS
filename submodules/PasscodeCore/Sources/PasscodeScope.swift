// Keep shared App Groups independent from the app's private biometric access
// group. Re-signing may grant a shared group whose name is unrelated to Bundle ID.
func passcodePrivateAccessGroupMatches(_ group: String, appGroupIdentifier: String, privateAppBundleId: String?) -> Bool {
    let suffix = privateAppBundleId ?? String(appGroupIdentifier.dropFirst("group.".count))
    return !suffix.isEmpty && !group.hasPrefix("group.") && group.hasSuffix("." + suffix)
}

func passcodeScopedService(_ service: String, scope: String?) -> String {
    guard let scope, !scope.isEmpty else { return service }
    return "org.telegram.scoped." + scope + "/" + service
}

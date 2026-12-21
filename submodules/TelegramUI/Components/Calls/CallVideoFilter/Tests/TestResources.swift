import Foundation

/// The test's data files, from its runfiles.
enum TestResources {
    /// A workspace-relative path, in the runfiles: Bazel starts a test in `$TEST_SRCDIR/$TEST_WORKSPACE`.
    static func url(_ path: String) -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let root = environment["TEST_SRCDIR"], let workspace = environment["TEST_WORKSPACE"] {
            return URL(fileURLWithPath: root).appendingPathComponent(workspace).appendingPathComponent(path)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(path)
    }
}

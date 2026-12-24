import Foundation

/// The name of a cached representation is `<resource>:<representation>`. Windows reads `<file>:<name>` as a stream of
/// `<file>` and refuses to rename or link a file to it, so there the colon is stored as U+F03A, as Cygwin and WSL do.
enum MediaBoxCacheFileName {
    static func encoded(_ name: String) -> String {
        #if os(Windows)
        return name.replacingOccurrences(of: ":", with: "\u{F03A}")
        #else
        return name
        #endif
    }

    static func decoded(_ name: String) -> String {
        #if os(Windows)
        return name.replacingOccurrences(of: "\u{F03A}", with: ":")
        #else
        return name
        #endif
    }
}

import Foundation

/// Whether a peer's title draws nothing: only whitespace and default-ignorable code points (zero-width spaces and
/// joiners, direction marks and isolates, invisible operators, Hangul fillers, variation selectors, tags). Such a title
/// lays out to an empty line, so a header shows its fallback in its place: opening the profile of a user named
/// U+2064 INVISIBLE PLUS trapped, its header lending no title to the chat's expansion (issue #25).
public func peerTitleDrawsNothing(_ title: String) -> Bool {
    return title.unicodeScalars.allSatisfy { scalar in
        return scalar.properties.isWhitespace || scalar.properties.isDefaultIgnorableCodePoint
    }
}

import Foundation

/// The inputs of the header's pass as of the last screen update, and whether an update changed them. The header's
/// recording on a flight is made again only then (the cost of a fling's header, 2026-11-21): the chat list's data
/// (folder counts, the chat-list state, stories) re-renders the screen several times a second on a busy account, and a
/// flight toward the top re-recorded the whole header at each update, 9-14 times, though most changed nothing it draws.
public struct ChatListV2PassInputs<Value: Equatable> {
    private var value: Value?

    public init() {
    }

    /// Takes the inputs of an update; true when they differ from the last ones (or are the first).
    public mutating func update(_ value: Value) -> Bool {
        if let current = self.value, current == value {
            return false
        }
        self.value = value
        return true
    }
}

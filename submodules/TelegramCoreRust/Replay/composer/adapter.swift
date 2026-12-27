public enum EnginePeer {
    public struct Id: Equatable {
        let raw: Int64
        init(_ raw: Int64) { self.raw = raw }
        func toInt64() -> Int64 { raw }
    }
}
public struct TelegramMediaFile {}
public struct ChatInputButton: Codable, Equatable {}
public struct ChatInputButtonRow: Codable, Equatable {}
public struct ChatInputMedia: Codable, Equatable {}
func run(_ input: [String: Any]) -> Any { observeComposer(input) }

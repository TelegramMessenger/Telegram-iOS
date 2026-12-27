public protocol PostboxCoding {}
public struct MemoryBuffer: Equatable {
    let data: Data
    public init(data: Data) { self.data = data }
}

func run(_ input: [String: Any]) -> Any {
    observeSecretState(input)
}

/// A message, as the pure model names it: `EngineMessage.Id`'s parts (the peer's raw id, the namespace, the id). The
/// screen converts at its edge; the model stays free of TelegramCore.
public struct ProfileMessageRef: Hashable {
    public let peerId: Int64
    public let namespace: Int32
    public let id: Int32

    public init(peerId: Int64, namespace: Int32, id: Int32) {
        self.peerId = peerId
        self.namespace = namespace
        self.id = id
    }
}

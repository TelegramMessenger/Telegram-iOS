public struct PeerId {
    let raw: Int64
    init(_ raw: Int64) { self.raw = raw }
    func toInt64() -> Int64 { raw }
}

public final class ValueBoxKey {
    let length: Int
    var prefix: Int32?
    var id: Int64?
    init(length: Int) { self.length = length }
    func setInt32(_ offset: Int, value: Int32) {
        precondition(offset == 0 && length >= 4)
        prefix = value
    }
    func setInt64(_ offset: Int, value: Int64) {
        precondition(offset == 4 && length == 12)
        id = value
    }
    func getInt32(_ offset: Int) -> Int32 {
        precondition(offset == 0)
        return prefix!
    }
    func getInt64(_ offset: Int) -> Int64 {
        precondition(offset == 4)
        return id!
    }
}

func run(_ input: [String: Any]) -> Any {
    typealias M = Namespaces.Message
    typealias P = PreferencesKeys
    switch input["op"] as! String {
    case "messages":
        return [M.allScheduled.sorted(), M.allQuickReply.sorted(), M.allEphemeral.sorted(), M.allWelcomeMessages.sorted(), M.allNonRegular.sorted(), M.allLocal]
    case "offsets":
        let raw = input["raw"] as! Int32
        return [Int32(applicationSpecificItemCacheCollectionId(Int8(raw))), applicationSpecificOrderedItemListCollectionId(raw), applicationSpecificPreferencesKey(raw).getInt32(0), applicationSpecificSharedDataKey(raw).getInt32(0)]
    case "peer":
        let id = PeerId(Int64(input["id"] as! String)!)
        let keys = [P.botBiometricsState(peerId: id), P.botStorageState(peerId: id), P.persistentChatInterfaceData(peerId: id), P.aiComposeChatStyle(peerId: id)]
        return keys.map { key -> [Any] in
            [key.length, key.getInt32(0), String(key.getInt64(4)), P.extractBotBiometricsStatePeerId(key: key).map { String($0.toInt64()) as Any } ?? NSNull()]
        }
    case "thread":
        let key = P.didCacheSavedMessageTags(threadId: (input["id"] as? String).map { Int64($0)! })
        return [key.length, key.getInt32(0), String(key.getInt64(4))] as [Any]
    case "prefix":
        let key = P.botBiometricsStatePrefix()
        return [key.length, key.getInt32(0), P.extractBotBiometricsStatePeerId(key: key) == nil] as [Any]
    case "cache":
        return [Namespaces.CachedItemCollection.cachedAgent, Namespaces.CachedItemCollection.transcriptionModels, applicationSpecificItemCacheCollectionId(0)]
    default: preconditionFailure()
    }
}

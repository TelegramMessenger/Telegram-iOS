import Foundation
@testable import Postbox
import SwiftSignalKit

func miscProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "rawCodable":
        let data = bytes(op[3] as! String)
        if op[2] as! Bool {
            let value = AdaptedPostboxEncoder.RawObjectData(typeHash: op[4] as! Int32, data: data)
            return [hex(try! JSONEncoder().encode(value))]
        }
        return [hex(try! JSONDecoder().decode(AdaptedPostboxDecoder.RawObjectData.self, from: data).data)]
    case "tagDefaults":
        let spaces: [MessageHistoryHoleSpace] = [.everywhere, .tag(MessageTags(rawValue: op[2] as! UInt32))]
        return [GlobalMessageTags().rawValue, LocalMessageTags().rawValue, MessageFlags().rawValue, StoreMessageFlags().rawValue, spaces.map(\.description), spaces.map { MessageHistoryHoleOperationSpace($0).description }]
    case "holesOrder":
        let peer = FixturePeer(id: PeerId(op[2] as! Int64), title: op[3] as! String)
        let id = MessageId(peerId: peer.id, namespace: 4, id: op[4] as! Int32)
        let a = MessageIndex(id: id, timestamp: op[5] as! Int32), b = MessageIndex(id: id, timestamp: op[6] as! Int32)
        let hole = ChatListEntry.HoleEntry(ChatListHole(index: a)), other = ChatListEntry.HoleEntry(ChatListHole(index: b))
        let chat = ChatListIndex(pinningIndex: op[7] as? UInt16, messageIndex: a)
        func item(_ index: MessageIndex, _ contact: Bool) -> HolesViewMedia {
            HolesViewMedia(media: ProbeReferenceMedia(peer.id.toInt64(), peer.title), peer: peer, authorIsContact: contact, index: index)
        }
        let x = item(a, false), y = item(b, false)
        let location = MediaResourceStorageLocation(peerId: peer.id, messageId: id)
        let indexes: [[Any]] = [chat.predecessor, ChatListNamespaceEntry.hole(a).index, chat.successor].map { [$0.pinningIndex as Any, $0.messageIndex.id.peerId.toInt64(), $0.messageIndex.id.namespace, $0.messageIndex.id.id, $0.messageIndex.timestamp] }
        return [indexes, hole < other, other < hole, hole < hole, x == item(a, false), x == item(a, true), x == y, x < y, y < x, location.peerId.toInt64(), location.messageId?.id as Any]
    case "entryEquality":
        let data = (op[2] as! [String]).map(bytes)
        let buffers = data.map { MemoryBuffer(data: $0) }
        let histories = (op[3] as! [Int64]).map { MessageHistoryInput.automatic(threadId: $0, tagInfo: nil) }
        return [data.map { a in data.map { [CodableEntry(data: a) == CodableEntry(data: $0), PreferencesEntry(data: a) == PreferencesEntry(data: $0)] } },
                buffers.map { a in buffers.map { [a.hashValue, $0.hashValue] } },
                histories.map { a in histories.map { [a == $0, [a.hashValue, $0.hashValue]] as [Any] } }]
    case "noticeCache":
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!.valueBox, spec = NoticeTable.tableSpec(op[2] as! Int32)
            let base = Table(valueBox: db, table: spec, useCaches: false)
            let notices = NoticeTable(valueBox: db, table: spec, useCaches: true)
            let k = NoticeEntryKey(namespace: key(op[3] as! String), key: key(op[4] as! String))
            notices.set(key: k, value: CodableEntry(data: bytes(op[5] as! String)))
            if op.count == 7 || (op[7] as! Bool) { notices.beforeCommit() }
            base.valueBox.set(base.table, key: key((op[3] as! String) + (op[4] as! String)), value: ReadBuffer(data: bytes(op[6] as! String)))
            notices.clearMemoryCache()
            let fresh = NoticeTable(valueBox: db, table: spec, useCaches: true)
            return [base.table.id, base.useCaches, base.memoryCacheEntryCount, base.memoryCacheEntryLimit, notices.useCaches, notices.table.id, notices.table.keyType.rawValue, notices.table.compactValuesOnCreation, hex(notices.get(key: k)!.data), hex(fresh.get(key: k)!.data)]
        })
    case "keyProbe":
        let probe = ValueBoxDatabaseKeyProbe(state: .unavailable(op[2] as! Int32), plaintextCode: op[3] as? Int32, currentKeyCode: op[4] as? Int32, previousKeyCode: op[5] as? Int32)
        guard case let .unavailable(code) = probe.state else { return [] }
        return [code, probe.plaintextCode as Any, probe.currentKeyCode as Any, probe.previousKeyCode as Any]
    case "credential":
        let key = ValueBoxEncryptionParameters.Key(data: bytes(op[2] as! String))
        let salt = ValueBoxEncryptionParameters.Salt(data: bytes(op[3] as! String))
        guard let key, let salt else { return [key != nil, salt != nil] }
        let previous = ValueBoxEncryptionParameters.Previous(key: key, salt: salt)
        let p = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: op[4] as! Bool, key: key, salt: salt, previous: previous)
        let updated = p.withForceEncryptionIfNoSet(op[5] as! Bool)
        return [p.forceEncryptionIfNoSet, updated.forceEncryptionIfNoSet, hex(updated.key.data), hex(updated.salt.data), hex(updated.previous!.key.data), hex(updated.previous!.salt.data)]
    case "peerWire":
        let peers = (op[2] as! [[Int64]]).map { PeerId(namespace: ._internalFromInt32Value(Int32($0[0])), id: ._internalFromInt64Value($0[1])) }
        let array = WriteBuffer(), singles = WriteBuffer()
        PeerId.encodeArrayToBuffer(peers, buffer: array)
        peers.forEach { $0.encodeToBuffer(singles) }
        let decoded = PeerId.decodeArrayFromBuffer(ReadBuffer(data: bytes(op[3] as! String)))
        return [hex(array.makeData()), hex(singles.makeData()), decoded.map(\.description), peers.sorted().map(\.description),
                PeerId.max.description, PeerId.Id.min.description, peers.map { [Int64($0.namespace._internalGetInt32Value()), $0.id._internalGetInt64Value()] }]
    case "peerSets":
        func peers(_ arg: Any) -> [Peer] { (arg as! [[Any]]).map { FixturePeer(id: PeerId($0[0] as! Int64), title: $0[1] as! String) } }
        let a = peers(op[2]), b = peers(op[3])
        func byId(_ list: [Peer]) -> [PeerId: Peer] { Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }) }
        return [arePeersEqual(a.first, b.first), arePeerArraysEqual(a, b), arePeerDictionariesEqual(byId(a), byId(b)), arePeerDictionariesEqual(SimpleDictionary(byId(a)), SimpleDictionary(byId(b)))]
    case "cacheKeys":
        let keys = (op[2] as! [[Any]]).map { ItemCacheEntryId(collectionId: $0[0] as! Int8, key: key($0[1] as! String)) }
        return [Set(keys).count, Set(keys.map(\.key)).count, keys.map { lhs in keys.map { lhs == $0 } }]
    case "collectionOrder":
        let values = (op[2] as! [[Int64]]).map { ItemCollectionViewEntryIndex(collectionIndex: Int32($0[0]), collectionId: ItemCollectionId(namespace: Int32($0[1]), id: $0[2]), itemIndex: ItemCollectionItemIndex(index: Int32($0[3]), id: $0[4])) }
        return values.map { lhs in values.map { [lhs == $0, lhs < $0, lhs.itemIndex == $0.itemIndex, lhs.itemIndex < $0.itemIndex, lhs.collectionId == $0.collectionId, lhs.collectionId < $0.collectionId] } }
    case "operationTags":
        let tags = (op[2] as! [Int]).map { PeerOperationLogTag(value: $0) }
        return [tags.map { lhs in tags.map { lhs == $0 } }, (op[3] as! [UInt32]).map { PendingMessageActionType(rawValue: $0).rawValue }]
    case "chatState":
        let peer = PeerId(op[2] as! Int64)
        let original = StoredPeerChatInterfaceState(overrideChatTimestamp: op[3] as? Int32, historyScrollMessageIndex: nil, associatedMessageIds: (op[4] as! [Int32]).map { MessageId(peerId: peer, namespace: 0, id: $0) }, data: (op[5] as? String).map(bytes))
        let encoded = try! JSONEncoder().encode(original)
        func fields(_ id: MessageId) -> [Int64] { [id.peerId.toInt64(), Int64(id.namespace), Int64(id.id)] }
        let decoded = try! JSONDecoder().decode(StoredPeerChatInterfaceState.self, from: encoded)
        let shapes: [[Any]] = [original, decoded].map { state in
            [state.overrideChatTimestamp as Any, state.historyScrollMessageIndex.map { [$0.timestamp, fields($0.id)] as [Any] } as Any,
             state.associatedMessageIds.map(fields), state.data.map(hex) as Any]
        }
        return shapes as [Any] + [try! JSONSerialization.jsonObject(with: encoded), decoded == original]
    case "entry":
        let id = MessageId(peerId: PeerId(op[2] as! Int64), namespace: op[3] as! Int32, id: op[4] as! Int32)
        let entry = TimestampBasedMessageAttributesEntry(tag: op[5] as! UInt16, timestamp: op[6] as! Int32, messageId: id)
        let pending = PendingMessageActionsEntry(id: id, action: FixturePendingRead())
        let group = PeerGroupAndNamespace(groupId: PeerGroupId(rawValue: op[7] as! Int32), namespace: id.namespace)
        let hole = ChatListHolesEntry(groupId: group.groupId, hole: ChatListHole(index: entry.index))
        let topic = ForumTopicListHolesEntry(peerId: id.peerId, index: nil)
        let thread = PeerChatThreadId(peerId: id.peerId, threadId: op[8] as! Int64)
        return [entry.description, pending.id.description, group.namespace, hole.groupId.rawValue, hole.hole.description, topic.peerId.description, topic.index == nil, thread.peerId.description, thread.threadId]
    case "rangeAndCount":
        let range = MessageHistoryTagNamespaceCountValidityRange(maxId: op[2] as! Int32)
        let kind = MessageCounterKind(rawValue: op[3] as! Int32)
        let counter = MessageCounterKey(peerId: PeerId(op[4] as! Int64), threadId: op[5] as? Int64, kind: kind)
        let stats = MessageCounterStats(count: op[6] as! Int32, knownMembers: op[7] as! Int32, lowest: op[8] as? Int32, confirmed: op[9] as! Bool)
        let components = ChatListEntrySummaryComponents(counterKinds: kind)
        let read = PeerReadState.idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: range.maxId, count: stats.count, markedUnread: op[10] as! Bool)
        let combined = CombinedPeerReadState(states: [(0, read)])
        return [(op[11] as! [Int32]).map(range.contains), components.counterKinds.rawValue, counter.peerId.toInt64(), counter.threadId as Any, counter.kind.rawValue, stats.count, stats.knownMembers, stats.lowest as Any, stats.confirmed, read.markedUnread, combined.isUnread]
    case "missingIpcParent":
        let signal = DispatchSemaphore(value: 0)
        let events = Atomic<[String]>(value: [])
        let path = directory + "/absent/notifications"
        let subscription = ipcNotifications(basePath: path).start(next: { _ in
            _ = events.modify { $0 + ["next"] }
        }, error: { _ in
            _ = events.modify { $0 + ["error"] }
            signal.signal()
        }, completed: {
            _ = events.modify { $0 + ["complete"] }
            signal.signal()
        })
        let finished = signal.wait(timeout: .now() + 3) == .success
        subscription.dispose()
        return [finished, events.swap([]), FileManager.default.fileExists(atPath: path + ".ipc")]
    case "deleted":
        let peer = PeerId(733)
        let viewKey = PostboxViewKey.deletedMessages(peerId: peer)
        let events = Atomic<[[Int32]]>(value: [])
        let sub = box.combinedView(keys: [viewKey]).start(next: { combined in
            let view = combined.views[viewKey] as! DeletedMessagesView
            _ = events.modify { $0 + [view.currentDeletedMessages.map { $0.id }] }
        })
        barrier()
        for batch in op.dropFirst(2) {
            _ = messagesProbe(["messages",733,0] + (batch as! [Any]))
        }
        sub.dispose()
        barrier()
        return events.swap([])
    case "presence":
        func value(_ raw: Any) -> PeerPresence? { (raw as? Int32).map(ProbePresence.init) }
        return op.dropFirst(2).map { pair in
            let args = pair as! [Any]
            return arePeerPresencesEqual(value(args[0]),value(args[1]))
        }
    case "shared":
        let shared = SharedAccountMediaManager(basePath: directory)
        let resource = MediaResourceId("test-resource")
        var reads: [Any] = []
        for action in op.dropFirst(2) {
            if let data = action as? String { shared.storeResourceData(resourceId: resource, data: bytes(data)) }
            reads.append(shared.resourceData(resourceId: resource).map(hex) as Any)
        }
        return reads
    case "hash":
        return (op.dropFirst(2) as ArraySlice<Any>).map { value in
            let s = value as! String
            return [HashFunctions.murMurHash32(s), HashFunctions.murMurHash32(Data(s.utf8))]
        }
    case "state":
        let snapshots = Atomic<[Any]>(value: [])
        let sub = box.stateView().start(next: { view in
            let title: Any = (view.state as? FixturePeer)?.title as Any
            _ = snapshots.modify { $0 + [title] }
        })
        barrier()
        for batch in op.dropFirst(2) {
            first(box.transaction { tx in
                for name in batch as! [String] {
                    tx.setState(FixturePeer(id: PeerId(91), title: name))
                }
            })
        }
        sub.dispose()
        barrier()
        return snapshots.swap([])
    case "mapped":
        let path = directory + "/scratch.bin"
        let data = bytes(op[2] as! String)
        try! data.write(to: URL(fileURLWithPath: path))
        let file = MappedFile(path: path)
        let size = file.size
        file.size = op[3] as! Int
        file.synchronize()
        let resized = try! Data(contentsOf: URL(fileURLWithPath: path))
        file.clear()
        file.synchronize()
        return [size, file.size, hex(resized), hex(try! Data(contentsOf: URL(fileURLWithPath: path)))]
    case "set":
        var values = SimpleSet<Int32>()
        for v in op[2] as! [Int32] { values.insert(v) }
        return (op[3] as! [Int32]).map { values.contains($0) }
    case "location":
        let peer = PeerId(op[2] as! Int64)
        let thread = op[3] as! Int64
        let locations: [ChatLocationInput] = [.peer(peerId: peer, threadId: nil), .peer(peerId: peer, threadId: thread), .thread(peerId: peer, threadId: thread, data: .never()), .customChatContents]
        return locations.map { [$0.peerId?.toInt64() as Any, $0.threadId as Any] }
    default: fatalError("unknown helper")
    }
}

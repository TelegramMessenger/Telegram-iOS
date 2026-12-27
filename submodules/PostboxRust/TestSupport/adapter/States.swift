import Foundation
import Postbox
import SwiftSignalKit

private final class ProbeChatState: PeerChatState {
    let label: String
    let cursor: Int32

    init(label: String, cursor: Int32) {
        self.label = label
        self.cursor = cursor
    }

    init(decoder: PostboxDecoder) {
        self.label = decoder.decodeStringForKey("l", orElse: "")
        self.cursor = decoder.decodeInt32ForKey("c", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.label, forKey: "l")
        encoder.encodeInt32(self.cursor, forKey: "c")
    }

    func equals(_ other: PeerChatState) -> Bool {
        guard let other = other as? ProbeChatState else {
            return false
        }
        return self.label == other.label && self.cursor == other.cursor
    }
}

private let registerProbeChatState: Void = {
    declareEncodable(ProbeChatState.self, f: { ProbeChatState(decoder: $0) })
}()

private func stateOptional<T>(_ value: T?) -> Any {
    return value.map { $0 as Any } ?? NSNull()
}

private func statePeer(_ argument: Any) -> PeerId {
    return PeerId(argument as! Int64)
}

private func stateLocation(_ arguments: [Any]) -> PeerAndThreadId {
    return PeerAndThreadId(peerId: statePeer(arguments[0]), threadId: arguments[1] as? Int64)
}

private func stateMessageId(_ components: [Any]) -> MessageId {
    return MessageId(peerId: statePeer(components[0]), namespace: components[1] as! Int32, id: components[2] as! Int32)
}

private func stateMessageComponents(_ id: MessageId) -> [Any] {
    return [id.peerId.toInt64(), id.namespace, id.id]
}

private func makeInterfaceState(_ values: [Any]) -> StoredPeerChatInterfaceState {
    let index = (values[1] as? [Any]).map { MessageIndex(id: stateMessageId($0), timestamp: $0[3] as! Int32) }
    return StoredPeerChatInterfaceState(
        overrideChatTimestamp: values[0] as? Int32,
        historyScrollMessageIndex: index,
        associatedMessageIds: (values[2] as! [[Any]]).map(stateMessageId),
        data: (values[3] as? String).map(bytes)
    )
}

private func observeInterfaceState(_ state: StoredPeerChatInterfaceState?) -> Any {
    guard let state else {
        return NSNull()
    }
    let scroll = state.historyScrollMessageIndex.map { stateMessageComponents($0.id) + [$0.timestamp] }
    return [
        stateOptional(state.overrideChatTimestamp), stateOptional(scroll),
        state.associatedMessageIds.map(stateMessageComponents), stateOptional(state.data.map(hex))
    ] as [Any]
}

private func observeChatState(_ state: ProbeChatState?) -> Any {
    guard let state else {
        return NSNull()
    }
    return [state.label, state.cursor] as [Any]
}

private func stateNoticeKey(_ arguments: [Any]) -> NoticeEntryKey {
    return NoticeEntryKey(namespace: key(arguments[0] as! String), key: key(arguments[1] as! String))
}

private func observeStateView(_ view: PostboxView) -> Any {
    switch view {
    case let view as ChatInterfaceStateView:
        return observeInterfaceState(view.value)
    case let view as PeerChatStateView:
        return observeChatState(view.chatState?.getLegacy(ProbeChatState.self))
    case let view as LocalNoticeEntryView:
        return stateOptional(view.value.map { hex($0.data) })
    case let view as AllTypingDraftsView:
        return view.keys.sorted {
            if $0.peerId != $1.peerId {
                return $0.peerId < $1.peerId
            }
            return ($0.threadId ?? Int64.min) < ($1.threadId ?? Int64.min)
        }.map { [$0.peerId.toInt64(), stateOptional($0.threadId)] as [Any] }
    case let view as TypingDraftsView:
        guard let message = view.typingDraft else {
            return NSNull()
        }
        return [
            stateMessageComponents(message.id), message.stableId, message.stableVersion,
            stateOptional(message.threadId), stateOptional(message.author?.id.toInt64()),
            message.timestamp, message.text, message.flags.contains(.Incoming)
        ] as [Any]
    default:
        fatalError("unknown state view")
    }
}

private func stateTransact(_ actions: [[Any]]) -> [Any] {
    return first(box.transaction { tx -> [Any] in
        var output: [Any] = []
        for action in actions {
            switch action[0] as! String {
            case "setInterface":
                let peer = statePeer(action[1])
                let state = (action[3] as? [Any]).map(makeInterfaceState)
                if let thread = action[2] as? Int64 {
                    tx.setPeerChatThreadInterfaceState(peer, threadId: thread, state: state)
                } else {
                    tx.setPeerChatInterfaceState(peer, state: state)
                }
            case "interface":
                let peer = statePeer(action[1])
                if let thread = action[2] as? Int64 {
                    output.append(observeInterfaceState(tx.getPeerChatThreadInterfaceState(peer, threadId: thread)))
                } else {
                    output.append(observeInterfaceState(tx.getPeerChatInterfaceState(peer)))
                }
            case "setChat":
                tx.setPeerChatState(statePeer(action[1]), state: ProbeChatState(label: action[2] as! String, cursor: action[3] as! Int32))
            case "chat":
                output.append(observeChatState(tx.getPeerChatState(statePeer(action[1])) as? ProbeChatState))
            case "setNotice":
                let entry = (action[3] as? String).map { CodableEntry(data: bytes($0)) }
                tx.setNoticeEntry(key: stateNoticeKey(Array(action[1...2])), value: entry)
            case "notice":
                let entry = tx.getNoticeEntry(key: stateNoticeKey(Array(action[1...2])))
                output.append(stateOptional(entry.map { hex($0.data) }))
            case "allNotices":
                output.append(Dictionary(uniqueKeysWithValues: tx.getAllNoticeEntries().map {
                    (hex($0.key.getData(0, length: $0.key.length)), hex($0.value.data))
                }))
            case "clearNotices":
                tx.clearNoticeEntries()
            case "setKeychain":
                tx.setKeychainEntry(bytes(action[2] as! String), forKey: action[1] as! String)
            case "keychain":
                output.append(stateOptional(tx.keychainEntryForKey(action[1] as! String).map(hex)))
            case "peer":
                let peer = FixturePeer(id: statePeer(action[1]), title: action[2] as! String)
                tx.updatePeersInternal([peer]) { _, updated in updated }
            case "setDraft":
                let location = stateLocation(Array(action[1...2]))
                tx.combineTypingDrafts(locations: [location]) { _, _ in
                    guard let id = action[3] as? Int64 else {
                        return nil
                    }
                    return (id, 0, location.threadId, statePeer(action[4]), action[5] as! Int32, action[6] as! String, [], action[7] as! Bool)
                }
            case "draft":
                let draft = tx.getCurrentTypingDraft(location: stateLocation(Array(action[1...2])))
                output.append(stateOptional(draft.map {
                    [$0.id, $0.stableId, $0.authorId.toInt64(), $0.timestamp, $0.text, $0.isStopped] as [Any]
                }))
            case "finishDraft":
                tx.markTypingDraftFinished(location: stateLocation(Array(action[1...2])), id: action[3] as! Int64, timestamp: action[4] as! Int32)
            case "draftFinished":
                output.append(tx.isTypingDraftFinished(location: stateLocation(Array(action[1...2])), id: action[3] as! Int64, timestamp: action[4] as! Int32))
            case "setThreadPins":
                tx.setPeerPinnedThreads(peerId: statePeer(action[1]), threadIds: action[2] as! [Int64])
            case "threadPins":
                output.append(tx.getPeerPinnedThreads(peerId: statePeer(action[1])))
            case "setThreadState":
                let peer = statePeer(action[1])
                let state = (action[2] as? String).map { data in
                    let boundary = (action[3] as? [Any]).map { value in
                        StoredPeerThreadCombinedState.Index(timestamp: value[0] as! Int32, threadId: value[1] as! Int64, messageId: value[2] as! Int32)
                    }
                    return StoredPeerThreadCombinedState(data: CodableEntry(data: bytes(data)), validIndexBoundary: boundary)
                }
                tx.setPeerThreadCombinedState(peerId: peer, state: state)
            case "threadState":
                let state = tx.getPeerThreadCombinedState(peerId: statePeer(action[1]))
                output.append(stateOptional(state.map { state in
                    let boundary = state.validIndexBoundary.map { [$0.timestamp, $0.threadId, $0.messageId] as [Any] }
                    return [hex(state.data.data), stateOptional(boundary)] as [Any]
                }))
            default:
                fatalError("unknown transaction state action")
            }
        }
        return output
    })
}

func statesProbe(_ op: [Any]) -> [Any] {
    _ = registerProbeChatState
    switch op[1] as! String {
    case "tx":
        return stateTransact(op.dropFirst(2).map { $0 as! [Any] })
    case "getKeychain":
        return [stateOptional(box.keychainEntryForKey(op[2] as! String).map(hex))]
    case "setKeychain":
        box.setKeychainEntryForKey(op[2] as! String, value: bytes(op[3] as! String))
        barrier()
        return []
    case "removeKeychain":
        box.removeKeychainEntryForKey(op[2] as! String)
        barrier()
        return []
    case "watch":
        let selector = op[2] as! [Any]
        let viewKey: PostboxViewKey
        switch selector[0] as! String {
        case "interface": viewKey = .chatInterfaceState(peerId: statePeer(selector[1]))
        case "chat": viewKey = .peerChatState(peerId: statePeer(selector[1]))
        case "notice": viewKey = .notice(key: stateNoticeKey(Array(selector.dropFirst())))
        case "draft": viewKey = .typingDrafts(stateLocation(Array(selector.dropFirst())))
        case "allDrafts": viewKey = .allTypingDrafts
        default: fatalError("unknown watched state")
        }
        let snapshots = Atomic<[Any]>(value: [])
        let watch = box.combinedView(keys: [viewKey]).start(next: { combined in
            let projected = observeStateView(combined.views[viewKey]!)
            _ = snapshots.modify { $0 + [projected] }
        })
        defer { watch.dispose() }
        barrier()
        var output: [Any] = [snapshots.swap([])]
        for actions in op.dropFirst(3) {
            let reads = stateTransact(actions as! [[Any]])
            barrier()
            output.append([reads, snapshots.swap([])])
        }
        return output
    default:
        fatalError("unknown state operation")
    }
}

#if RUST_REFERENCE
import Foundation
import MediaPreuploadRegistry
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3bMgrWait(_ condition: () throws -> Bool, timeout: TimeInterval = 20.0) throws -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try condition() {
            return true
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return try condition()
}

private func z3bMgrWidgetPayload(hash: Int64, text: String, period: Int32) -> Data {
    var data = wireWords(0x04493bff)
    data.append(wireLong(hash))
    let bytes = Array(text.utf8)
    data.append(UInt8(bytes.count))
    data.append(contentsOf: bytes)
    while data.count % 4 != 0 {
        data.append(0)
    }
    data.append(wireWords(UInt32(bitPattern: period)))
    return data
}

func observeLinkedZ3bManagers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let op = input["op"] as! String
    switch op {
    case "preupload_media_edges":
        var failedAfterRelease = false
        var evicted = false
        try host.withAccount { account, _ in
            let localFile = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 77),
                partialReference: nil,
                resource: LocalFileMediaResource(fileId: 77),
                previewRepresentations: [],
                videoThumbnails: [],
                immediateThumbnailData: nil,
                mimeType: "application/octet-stream",
                size: 10,
                attributes: [],
                alternativeRepresentations: []
            )
            var mgr: MessageMediaPreuploadManager? = MessageMediaPreuploadManager()
            let secretPeer = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(1))
            let secretHold = mgr!.addMedia(network: account.network, postbox: account.postbox, peerId: secretPeer, media: localFile)
            secretHold.dispose()
            mgr!.evictMedia(id: localFile.fileId)
            evicted = true

            let userPeer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
            let joinSignal = mgr!.mediaSignal(network: account.network, postbox: account.postbox, peerId: userPeer, media: localFile)
            mgr = nil
            let state = try host.first(joinSignal)
            if case .failed = state {
                failedAfterRelease = true
            }
        }
        return ["evicted": evicted, "failedAfterRelease": failedAfterRelease]

    case "deletion_reporters_released_self":
        var disposed = false
        try host.withAccount { account, _ in
            var reporters: StoredMessageConfirmationDeletionReporters? = StoredMessageConfirmationDeletionReporters()
            let handle = reporters!.register(mediaBox: account.postbox.mediaBox, report: { _, _ in })
            reporters = nil
            handle.dispose()
            disposed = true
        }
        return ["disposed": disposed]

    case "widget_polling_edges":
        var emptyAfterRelease = false
        var readDroppedOnRelease = false
        var emptyWriteCalls = 0
        var equalSkipCalls = 0
        try host.withAccount { account, engine in
            try host.seedUsers([80], in: account)
            let peerId = PeerId(80)
            let msgId1 = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10)
            let msgId2 = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 11)
            let w1 = TelegramMediaWidget(width: 100, height: 100, payload: Data([1]), publicData: nil, publicDataHash: nil, widgetId: 901)
            let w2 = TelegramMediaWidget(width: 100, height: 100, payload: Data([1]), publicData: nil, publicDataHash: nil, widgetId: 902)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                _ = tx.addMessages([
                    StoreMessage(id: msgId1, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "", attributes: [], media: [w1]),
                    StoreMessage(id: msgId2, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 101, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "", attributes: [], media: [w2])
                ], location: .Random)
            })

            let q1 = Queue()
            var p1: WidgetPublicDataPolling? = WidgetPublicDataPolling(queue: q1, postbox: account.postbox, network: account.network)
            let coldSig = p1!.poll(messageId: msgId1, widgetId: 901)
            p1 = nil
            let d1 = coldSig.start()
            d1.dispose()
            emptyAfterRelease = true

            let q2 = Queue()
            var p2: WidgetPublicDataPolling? = WidgetPublicDataPolling(queue: q2, postbox: account.postbox, network: account.network)
            let holdTx = DispatchSemaphore(value: 0)
            let txStarted = DispatchSemaphore(value: 0)
            let txSub = account.postbox.transaction { _ -> Void in
                txStarted.signal()
                holdTx.wait()
            }.start()
            txStarted.wait()
            let d2 = p2!.poll(messageId: msgId1, widgetId: 901).start()
            p2 = nil
            holdTx.signal()
            _ = try host.first(account.postbox.transaction { _ in true })
            q2.sync {}
            d2.dispose()
            txSub.dispose()
            readDroppedOnRelease = true

            let q3 = Queue()
            let p3 = WidgetPublicDataPolling(queue: q3, postbox: account.postbox, network: account.network)
            let gate1 = DispatchGroup()
            gate1.enter()
            engine.enqueue("messages.getWidgetPublicData", [
                .after(gate1, delay: .milliseconds(0), z3bMgrWidgetPayload(hash: 55, text: "abc", period: 60))
            ])
            let sub3 = p3.poll(messageId: msgId1, widgetId: 901).start()
            _ = try z3bMgrWait { engine.payloads("messages.getWidgetPublicData").count >= 1 }
            sub3.dispose()
            q3.sync {}
            gate1.leave()
            Thread.sleep(forTimeInterval: 0.1)
            q3.sync {}
            emptyWriteCalls = engine.payloads("messages.getWidgetPublicData").count

            let gate2 = DispatchGroup()
            gate2.enter()
            engine.enqueue("messages.getWidgetPublicData", [
                .after(gate2, delay: .milliseconds(0), z3bMgrWidgetPayload(hash: 77, text: "same", period: 60))
            ])
            let sub4 = p3.poll(messageId: msgId2, widgetId: 902).start()
            defer { sub4.dispose() }
            _ = try z3bMgrWait { engine.payloads("messages.getWidgetPublicData").count >= 2 }
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.updateMessage(msgId2, update: { msg in
                    let sameWidget = w2.withUpdatedState(chatData: .unchanged, publicData: .set(Data("same".utf8)), publicDataHash: 77)
                    return .update(storeMessageReplacingWidget(msg, widget: sameWidget))
                })
            })
            gate2.leave()
            Thread.sleep(forTimeInterval: 0.1)
            q3.sync {}
            _ = try host.first(account.postbox.transaction { _ in true })
            equalSkipCalls = engine.payloads("messages.getWidgetPublicData").count

            for isError in [false, true] {
                let q = Queue()
                var p: WidgetPublicDataPolling? = WidgetPublicDataPolling(queue: q, postbox: account.postbox, network: account.network)
                let g = DispatchGroup()
                g.enter()
                let beforeCount = engine.payloads("messages.getWidgetPublicData").count
                if isError {
                    engine.enqueue("messages.getWidgetPublicData", [.rpcError(400, "ERR")])
                } else {
                    engine.enqueue("messages.getWidgetPublicData", [.after(g, delay: .milliseconds(0), z3bMgrWidgetPayload(hash: 88, text: "x", period: 60))])
                }
                let s = p!.poll(messageId: msgId1, widgetId: 901).start()
                if isError {
                    g.leave()
                }
                _ = try z3bMgrWait { engine.payloads("messages.getWidgetPublicData").count > beforeCount }
                if !isError {
                    let qStarted = DispatchSemaphore(value: 0)
                    let holdQ = DispatchSemaphore(value: 0)
                    q.async {
                        qStarted.signal()
                        holdQ.wait()
                    }
                    qStarted.wait()
                    g.leave()
                    Thread.sleep(forTimeInterval: 0.05)
                    p = nil
                    holdQ.signal()
                    q.sync {}
                } else {
                    p = nil
                    q.sync {}
                }
                s.dispose()
            }
        }
        return [
            "emptyAfterRelease": emptyAfterRelease,
            "readDroppedOnRelease": readDroppedOnRelease,
            "emptyWriteCalls": emptyWriteCalls,
            "equalSkipCalls": equalSkipCalls
        ]

    case "message_counter_executors_edges":
        var readAllNil = false
        var missingVersionCount = -1
        try host.withAccount { account, _ in
            let peerId = PeerId(81)
            let wrongOp = SynchronizeLocalizationUpdatesOperation()
            readAllNil = messageCounterStoredReadAll(peerId: peerId, tagLocalIndex: 0, contents: wrongOp, kind: .reaction) == nil

            let key = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
            let answer = MessageCounterConfirmationAnswer(
                keys: [key],
                versions: [:],
                sentAt: 0,
                result: .chats(.peerDialogs(.init(
                    flags: 0,
                    topics: nil,
                    dialogs: [],
                    messages: [],
                    chats: [],
                    users: [],
                    state: .state(.init(pts: 1, qts: 0, date: 1, seq: 0, unreadCount: 0))
                )))
            )
            let retryKeys = try host.first(writeMessageCounterConfirmation(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, answer: answer))
            missingVersionCount = retryKeys.count
        }
        return ["readAllNil": readAllNil, "missingVersionCount": missingVersionCount]

    case "released_self_disposables":
        var inputDone = false
        var preloadDone = false
        try host.withAccount { account, _ in
            var inputMgr: PeerInputActivityManager? = PeerInputActivityManager()
            let inputSub = inputMgr!.activities(peerId: PeerActivitySpace(peerId: PeerId(82), category: .global)).start()
            Thread.sleep(forTimeInterval: 0.05)
            inputMgr = nil
            Thread.sleep(forTimeInterval: 0.05)
            inputSub.dispose()
            Thread.sleep(forTimeInterval: 0.05)
            inputDone = true

            var preloadMgr: ChatHistoryPreloadManager? = ChatHistoryPreloadManager(
                postbox: account.postbox,
                network: account.network,
                accountPeerId: account.peerId,
                networkState: .single(.waitingForNetwork),
                preloadItemsSignal: .single([]),
                stateManager: nil
            )
            let preloadSub = preloadMgr!.addAdditionalPeerId(peerId: PeerId(82))
            Thread.sleep(forTimeInterval: 0.05)
            preloadMgr = nil
            Thread.sleep(forTimeInterval: 0.05)
            preloadSub.dispose()
            Thread.sleep(forTimeInterval: 0.05)
            preloadDone = true
        }
        return ["inputDone": inputDone, "preloadDone": preloadDone]

    case "retrying_on_error_disposed":
        let retryQueue = Queue()
        let attempts = Atomic<Int>(value: 0)
        let sub = MetaDisposable()
        let startGate = DispatchSemaphore(value: 0)
        let failSignal = Signal<Int, Int> { subscriber in
            let _ = attempts.modify { $0 + 1 }
            Queue.concurrentDefaultQueue().async {
                startGate.wait()
                subscriber.putError(1)
            }
            return EmptyDisposable
        }
        let disposedDuringDelay = DispatchSemaphore(value: 0)
        let retry = retryingOnError(failSignal, queue: retryQueue, retryDelay: { _, _ in
            sub.dispose()
            disposedDuringDelay.signal()
            return 0.0
        })
        sub.set(retry.start())
        startGate.signal()
        disposedDuringDelay.wait()
        Thread.sleep(forTimeInterval: 0.05)
        retryQueue.sync {}
        return ["attempts": attempts.with { $0 }]

    case "wallet_transfer_wrong_action":
        var ran = false
        try host.withAccount { account, _ in
            let msgId = MessageId(peerId: PeerId(83), namespace: Namespaces.Message.Cloud, id: 1)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                _ = tx.addMessages([StoreMessage(id: msgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(83), text: "w", attributes: [], media: [])], location: .Random)
                tx.setPendingMessageAction(type: .walletTransfer, id: msgId, action: ReadReactionAction())
            })
            let sub = managedPendingWalletTransferMessages(postbox: account.postbox).start()
            _ = try host.first(account.postbox.transaction { _ in true })
            Thread.sleep(forTimeInterval: 0.05)
            sub.dispose()
            ran = true
        }
        return ["ran": ran]

    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

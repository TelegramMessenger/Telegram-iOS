    case "detail":
        return (move[1] as! [NSNumber]).compactMap { value -> [Any]? in
            guard let row = tx.getMessage(id(value.int32Value)) else { return nil }
            return [row.id.id, row.threadId as Any, row.tags.rawValue, row.text]
        }
    case "getmark":
        return [tx.getMessageHistoryThreadFillMark(peerId: peer, threadId: thread(1)!, namespace: 0) as Any]
    case "dialog":
        let views = provedDialogTopsRead(transaction: tx, tops: [peer: n(1)], newStates: move[2] as! Bool ? [peer] : [])
        if n(1) > 0 { _ = tx.addMessages([message(n(1))], location: .UpperHistoryBlock) }
        provedDialogTopsApply(transaction: tx, tops: views)
    case "resetRead":
        let view = provedResetView(transaction: tx, peerId: peer, above: (move[4] as! [NSNumber]).map(\.int32Value))
        let top = UInt64(n(2))
        let tops = (move[3] as! [NSNumber]).map(\.uint64Value)
        let args: SyncCoreWritesResetArgs
        switch move[1] as! String {
        case "chat": args = .chat(top: top, tops: tops, past: move[5] as! Bool)
        case "unlisted": args = .unlisted(confirms: peer.namespace == Namespaces.Peer.CloudUser)
        case "channelAt": args = .channelAt(top: top, tops: tops)
        case "channelPast": args = .channelPast(top: top, tops: tops)
        case "channelMoved": args = .channelMoved(top: top, tops: tops, fresh: move[5] as! Bool, storedAny: move[6] as! Bool)
        case "channelNoTop": args = .channelNoTop
        default: fatalError()
        }
        reset = ProvedResetChats(views: [peer: view], args: [peer: args])
    case "pass":
        let passes: [String: KeyPath<SyncCoreWritesResetCalls, [SyncCoreWritesCall]>] = [
            "holes": \.holes, "tops": \.tops, "tail": \.tail, "anchor": \.anchor, "close": \.close]
        reset!.apply(transaction: tx, pass: passes[move[1] as! String]!)
    case "prev":
        provedPreviousStateApply(transaction: tx, peerId: peer, start: n(1), top: (move[2] as? NSNumber)?.int32Value)
    case "topic":
        provedTopicResetApply(transaction: tx, peerId: peer, threadId: thread(1)!, lower: n(2))
    case "threadClose":
        var closed = IndexSet()
        for pair in move[2] as! [[Int]] { closed.insert(integersIn: pair[0]...pair[1]) }
        provedThreadCloseApply(transaction: tx, peerId: peer, threadId: thread(1)!, closed: closed, answerIds: (move[3] as! [NSNumber]).map(\.int32Value))
    case "batch":
        let copies = (move[1] as! [[Any]]).map { row in
            message((row[0] as! NSNumber).int32Value, 0, (row[1] as? NSNumber)?.int64Value, (row[2] as! NSNumber).uint32Value)
        }
        _ = tx.addMessages(copies, location: .Random)
    case "received":
        let ids = (move[1] as! [NSNumber]).map { id($0.int32Value) }
        return [deleteStoredMessagesAsReceivedDeletion(transaction: tx, mediaBox: db.mediaBox, ids: ids).map(\.id)]
    case "snapshot":
        versions = [:]
        for value in move[1] as! [NSNumber] {
            let key = id(value.int32Value)
            versions[key] = tx.getMessage(key)?.stableVersion
        }
    case "page", "confirm":
        let reconciles = name == "confirm"
        let candidates = reconciles ? (move[12] as? [NSNumber])?.map { id($0.int32Value) } : nil
        let batch = reconciles ? (move[13] as! [NSNumber]).map { id($0.int32Value) } : []
        let confirmed = reconciles && move[14] as! Bool
        let ids = (move[1] as! [NSNumber]).map(\.int32Value)
        let range = n(2)...n(3)
        let newest = (move[4] as? NSNumber)?.int32Value
        let tid = thread(5)
        let space: MessageHistoryHoleOperationSpace = n(6) == 0 ? .everywhere : .tag(MessageTags(rawValue: UInt32(n(6))))
        var result: ProvedFillDecision?
        let guardRead = ProvedFillGuard(gapMoved: { _ in move[7] as! Bool }, invalidated: { _ in move[8] as! Bool }, knownTopId: n(9), reconciles: reconciles, candidates: candidates, batch: batch, decided: { result = $0 })
        guard let decision = provedFillDecide(transaction: tx, guard: guardRead, threadId: tid, space: space, answerIds: ids, filledRange: range, closedRange: n(10)...n(11), confirmed: confirmed, newestAtSend: newest) else {
            return [String(describing: result!)]
        }
        let answer = confirmed ? StoredMessageConfirmation(existing: [], peers: AccumulatedPeers(), missing: Set(batch)) : nil
        let plan = HistoryFillConfirmationPlan(batch: batch, closedRange: n(10)...n(11))
        let reconciliation = confirmed ? HistoryFillReconciliation(plan: plan, versions: versions, answerVersions: versions) : nil
        let page = ids.map { message($0, 0, tid, UInt32(n(6))) }
        let filtered = historyFillAnswerToStore(transaction: tx, storeMessages: page, answerVersions: reconciliation?.answerVersions ?? [:])
        let written = provedFillApply(transaction: tx, postbox: db, accountPeerId: peer, peerId: peer, threadId: tid, space: space, decided: decision, answerIds: ids, answerToStore: filtered, confirmation: answer, reconciliation: reconciliation, newestAtSend: newest)
        return [String(describing: result!), written.keptBelowNewer.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }, written.reopenedIds.map(\.id)]

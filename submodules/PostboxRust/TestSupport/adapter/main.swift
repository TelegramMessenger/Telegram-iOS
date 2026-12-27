import Foundation
import Postbox
import SwiftSignalKit

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "coding-guard" {
    try checkCodingGuard(CommandLine.arguments[2])
    exit(0)
}

let responseStream = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
precondition(dup2(STDERR_FILENO, STDOUT_FILENO) >= 0)
precondition(CommandLine.arguments.count == 3)
let directory = CommandLine.arguments[1]
let contents = try FileManager.default.contentsOfDirectory(atPath: directory)
precondition(CommandLine.arguments[2] == "create" ? contents.isEmpty : CommandLine.arguments[2] == "reopen" && contents.contains("db"))
_ = FixturePeer.register
_ = ProbeFolderItem.register
_ = FixtureTag.register
let seed = SeedConfiguration(
    globalMessageIdsPeerIdNamespaces: [GlobalMessageIdsNamespace(peerIdNamespace: ._internalFromInt32Value(1), messageIdNamespace: 0)], initializeChatListWithHole: (nil, nil),
    messageHoles: [._internalFromInt32Value(3): [0: []]], upgradedMessageHoles: [:], messageThreadHoles: { ns, thread in ns == ._internalFromInt32Value(3) && thread != nil ? [0] : nil },
    existingMessageTags: [], messageTagsWithSummary: MessageTags(rawValue: 8), existingGlobalMessageTags: [],
    peerNamespacesRequiringMessageTextIndex: [._internalFromInt32Value(0)], peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags() },
    peerSummaryIsThreadBased: { peer, _ in ((peer as? FixturePeer)?.isForum ?? false, peer.id == PeerId(9930)) }, additionalChatListIndexNamespace: nil,
    messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
    chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
    defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
    mergeMessageAttributes: { _, _, _, _ in }, decodeMessageThreadInfo: { _ in nil },
    decodeAutoremoveTimeout: { _ in nil }, decodeDisplayPeerAsRegularChat: { _ in false },
    isPeerUpgradeMessage: { _ in false }, automaticThreadIndexInfo: { _, _ in nil },
    customTagsFromAttributes: { $0.compactMap { ($0 as? FixtureTag)?.tag } }, displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics")
)

func first<T>(_ signal: Signal<T, NoError>) -> T {
    let done = DispatchSemaphore(value: 0)
    var result: T?
    let disposable = (signal |> take(1)).start(next: { value in result = value; done.signal() })
    defer { disposable.dispose() }
    guard done.wait(timeout: .now() + 15) == .success, let value = result else { fatalError("signal timeout") }
    return value
}

let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true,
    key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)
if ProcessInfo.processInfo.environment["POSTBOX_PROBE_STRICT_TRANSACTIONS"] == "1" {
    setValueBoxStrictErrorHandling(true)
}
let box = first(openPostbox(basePath: CommandLine.arguments[1], seedConfiguration: seed,
    encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true,
    isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: CommandLine.arguments[2] == "create")
    |> mapToSignal { state -> Signal<Postbox, NoError> in
        switch state {
        case .error: fatalError("open failed")
        case .upgrading: return .complete()
        case let .postbox(db): return combineLatest(db.mediaBox.storageBox.totalSize(), db.mediaBox.cacheStorageBox.totalSize()) |> map { _ in db }
        }
    })

func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
func bytes(_ s: String) -> Data {
    let b = Array(s.utf8)
    precondition(b.count % 2 == 0)
    return Data(stride(from: 0, to: b.count, by: 2).map { UInt8(String(decoding: b[$0..<$0+2], as: UTF8.self), radix: 16)! })
}
func key(_ s: String) -> ValueBoxKey { ValueBoxKey(MemoryBuffer(data: bytes(s))) }
func observed(_ value: PreferencesEntry?) -> Any { value.map { hex($0.data) as Any } ?? NSNull() }

var watch: Disposable?
let events = Atomic<[[String:String]]>(value: [])
func barrier() { first(box.transaction { _ in () }) }

if let name = ProcessInfo.processInfo.environment["POSTBOX_STORE_GUARD"] {
    switch name.split(separator: "_").first {
    case "collection": collectionGuard(name, box, directory)
    case "peer": peerGuard(name, box)
    case "readstate": readGuard(name, box)
    case "story": storyGuard(name, box)
    case "chat": chatGuard(name, box)
    case "media": mediaGuard(name, box, directory)
    case "window": windowGuard(name, box)
    case "indexguard": indexGuard(name, box)
    case "history": historyGuard(name, box)
    case "database": databaseGuard(name, box, directory)
    case "migration": migrationGuard(name, box, directory)
    case "p1media": phase1MediaGuard(name, box, directory)
    case "p1storage": phase1StorageGuard(name, box, directory)
    case "p1chattx": phase1ChatTxGuard(name, box, directory)
    case "p1histmig": phase1HistMigGuard(name, box, directory)
    default: exit(2)
    }
    exit(0)
}

while let line = readLine() {
    let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String:Any]
    let op = request["op"] as! [Any]
    var reads: [Any] = []
    switch op[0] as! String {
    case "singlechecks": reads = singleChecks(op)
    case "historychecks": reads = historyChecks(op, box)
    case "databasechecks": reads = databaseChecks(op, directory)
    case "viewchecks": reads = viewChecks(op, box, directory)
    case "mediachecks": reads = mediaChecks(op, directory)
    case "indexchecks": reads = indexChecks(op, box)
    case "watch":
        watch?.dispose()
        let keys = op.dropFirst().map { key($0 as! String) }
        watch = box.preferencesView(keys: keys).start(next: { view in
            var snapshot: [String:String] = [:]
            for (k,v) in view.values { snapshot[hex(k.getData(0, length: k.length))] = hex(v.data) }
            _ = events.modify { $0 + [snapshot] }
        })
        barrier()
    case "unwatch", "restart":
        watch?.dispose()
        watch = nil
        barrier()
    case "tx":
        reads = first(box.transaction { tx -> [Any] in
            var output: [Any] = []
            for item in op.dropFirst() {
                let a = item as! [String]
                switch a[0] {
                case "scan":
                    var values: [String] = []
                    tx.enumeratePreferencesEntries { values.append(hex($0.data)); return true }
                    output.append(values)
                case "get": output.append(observed(tx.getPreferencesEntry(key: key(a[1]))))
                case "replace":
                    tx.updatePreferencesEntry(key: key(a[1])) { old in
                        output.append(observed(old))
                        return PreferencesEntry(data: bytes(a[2]))
                    }
                case "put": tx.setPreferencesEntry(key: key(a[1]), value: PreferencesEntry(data: bytes(a[2])))
                case "delete": tx.setPreferencesEntry(key: key(a[1]), value: nil)
                default: fatalError("unknown action")
                }
            }
            return output
        })
    case "interrupt":
        first(box.transaction { tx -> Void in
            tx.setPreferencesEntry(key: key(op[1] as! String), value: PreferencesEntry(data: bytes(op[2] as! String)))
            _exit(77)
        })
    case "callbacks":
        let log = Atomic<[String]>(value: [])
        func record(_ text: String) { _ = log.modify { $0 + [text] } }
        first(box.transaction { tx in
            tx.afterCommit { record("first") }
            tx.afterCommit { record("second") }
            record("body")
        } |> map { _ in record("result") })
        first(box.transaction { _ in record("next") })
        reads = log.swap([])
    case "encode":
        let encoder = PostboxEncoder()
        encoder.encodeInt32((op[1] as! NSNumber).int32Value, forKey: "n")
        encoder.encodeString(String(decoding: bytes(op[2] as! String), as: UTF8.self), forKey: "s")
        encoder.encodeNil(forKey: "z")
        reads = [hex(encoder.makeData())]
    case "decode":
        let decoder = PostboxDecoder(buffer: ReadBuffer(data: bytes(op[1] as! String)))
        reads = [decoder.decodeOptionalInt32ForKey("n") as Any, decoder.decodeOptionalStringForKey("s") as Any, decoder.decodeNilForKey("z")]
    case "chats": reads = chatsProbe(op)
    case "history": reads = historyProbe(op)
    case "media": reads = mediaProbe(op)
    case "messages": reads = messagesProbe(op)
    case "coding": reads = codingProbe(op)
    case "storage": reads = storageProbe(op)
    case "counters": reads = countersProbe(op)
    case "lists": reads = listsProbe(op)
    case "ops": reads = opsProbe(op)
    case "peers": reads = peersProbe(op)
    case "stories": reads = storiesProbe(op)
    case "upgrades": reads = upgradesProbe(op)
    case "files": reads = filesProbe(op)
    case "references": reads = referencesProbe(op)
    case "tags": reads = tagsProbe(op)
    case "adapted": reads = adaptedProbe(op)
    case "array-record": reads = arrayRecordProbe(op)
    case "threads": reads = threadsProbe(op)
    case "durability": reads = durabilityProbe(op)
    case "anchor-seed": reads = anchorSeedProbe(op)
    case "index": reads = indexProbe(op)
    case "content": reads = contentProbe(op)
    case "states": reads = statesProbe(op)
    case "encryption": reads = encryptionProbe(op)
    case "folders": reads = foldersProbe(op)
    case "global": reads = globalProbe(op)
    case "windows": reads = windowsProbe(op)
    case "holes": reads = holesProbe(op)
    case "misc": reads = miscProbe(op)
    case "timing": reads = timingProbe(op)
    case "external": reads = externalProbe(op)
    case "groups": reads = groupsProbe(op)
    case "legacy": reads = legacyProbe(op)
    case "anchor": reads = anchorProbe(op)
    case "fetch": reads = fetchProbe(op)
    case "pages": reads = pagesProbe(op)
    case "codec": reads = codecProbe(op)
    case "ranges": reads = rangesProbe(op)
    case "cache": reads = cacheProbe(op)
    case "maintenance": reads = maintenanceProbe(op)
    case "queries": reads = queriesProbe(op)
    case "convert": reads = convertProbe(op)
    case "drafts": reads = draftsProbe(op)
    case "holdback": reads = holdbackProbe(op)
    case "purge": reads = purgeProbe(op)
    case "reindex": reads = reindexProbe(op)
    case "identity": reads = identityProbe(op)
    case "partial": reads = partialProbe(op)
    case "protected": reads = protectedProbe(op)
    case "recovery": reads = recoveryProbe(op)
    case "replay": reads = replayProbe(op)
    case "replaychats": reads = replaychatsProbe(op)
    case "retention": reads = retentionProbe(op)
    case "unread": reads = unreadProbe(op)
    case "values": reads = valuesProbe(op)
    case "open": reads = openProbe(op)
    case "spaces": reads = spacesProbe(op)
    case "watchers": reads = watchersProbe(op)
    case "collections": reads = collectionsProbe(op)
    case "mediaextra": reads = mediaextraProbe(op)
    case "tableextra": reads = tableextraProbe(op)
    case "tagextra": reads = tagextraProbe(op)
    case "txextra": reads = txextraProbe(op)
    case "codegaps": reads = codegapsProbe(op)
    case "historygaps": reads = historygapsProbe(op)
    case "listgaps": reads = listgapsProbe(op)
    case "mediagaps": reads = mediagapsProbe(op)
    case "messagegaps": reads = messagegapsProbe(op)
    case "postgaps": reads = postgapsProbe(op)
    case "threadgaps": reads = threadgapsProbe(op)
    case "badgegaps": reads = badgegapsProbe(op)
    case "peergaps": reads = peergapsProbe(op)
    case "storegaps": reads = storegapsProbe(op)
    case "viewgaps": reads = viewgapsProbe(op)
    case "chatgaps": reads = chatgapsProbe(op)
    case "filegaps": reads = filegapsProbe(op)
    case "queuegaps": reads = queuegapsProbe(op)
    case "storygaps": reads = storygapsProbe(op)
    case "taggaps": reads = taggapsProbe(op)
    case "holegaps": reads = holegapsProbe(op)
    case "rulegaps": reads = rulegapsProbe(op)
    case "refreshgaps": reads = refreshgapsProbe(op)
    case "corelast": reads = corelastProbe(op)
    case "countlast": reads = countlastProbe(op)
    case "chatlast": reads = chatlastProbe(op)
    case "peerlast": reads = peerlastProbe(op)
    case "taglast": reads = taglastProbe(op)
    case "viewlast": reads = viewlastProbe(op)
    case "messagelast": reads = messagelastProbe(op)
    case "historylast": reads = historylastProbe(op)
    case "medialast": reads = medialastProbe(op)
    case "storeedge": reads = storeedgeProbe(op)
    case "valueedge": reads = valueedgeProbe(op)
    case "interestedge": reads = interestedgeProbe(op)
    case "mediaedge": reads = mediaedgeProbe(op)
    case "openedge": reads = openedgeProbe(op)
    case "chataudit": reads = chatauditProbe(op)
    case "codeaudit": reads = codeauditProbe(op)
    case "countaudit": reads = countauditProbe(op)
    case "historyaudit": reads = historyauditProbe(op)
    case "storeaudit": reads = storeauditProbe(op)
    case "fileaudit": reads = fileauditProbe(op)
    case "mediaaudit": reads = mediaauditProbe(op)
    case "messageaudit": reads = messageauditProbe(op)
    case "opaudit": reads = opauditProbe(op)
    case "peeraudit": reads = peerauditProbe(op)
    case "tagaudit": reads = tagauditProbe(op)
    case "leasenext": reads = leasenextProbe(op)
    case "sqlnext": reads = sqlnextProbe(op)
    case "walnext": reads = walnextProbe(op)
    case "partialnext": reads = partialnextProbe(op)
    case "snapshotnext": reads = snapshotnextProbe(op)
    case "p1media": reads = phase1MediaProbe(op)
    case "p1storage": reads = phase1StorageProbe(op)
    case "p1chattx": reads = phase1ChatTxProbe(op)
    case "p1histmig": reads = phase1HistMigProbe(op)
    case "p2mediaa": reads = phase2MediaAProbe(op)
    case "p2mediab": reads = phase2MediaStorageBProbe(op)
    case "p2indexc": reads = phase2IndexCountersCProbe(op)
    case "p2histd": reads = phase2HistoryMiscDProbe(op)
    case "p3api": reads = phase3PublicApiProbe(op)
    case "p3mig": reads = phase3MigrationsProbe(op)
    case "p3fmt": reads = phase3StorageFormatProbe(op)
    default: fatalError("unknown operation")
    }
    var reply = request
    reply.removeValue(forKey: "op")
    reply["status"] = "ok"
    reply["reads"] = reads
    reply["events"] = events.swap([])
    responseStream.write(try JSONSerialization.data(withJSONObject: reply) + Data([10]))
}
watch?.dispose()
barrier()

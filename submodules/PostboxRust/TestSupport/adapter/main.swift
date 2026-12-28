import Foundation
import Postbox
import SwiftSignalKit

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "coding-guard" {
    try checkCodingGuard(CommandLine.arguments[2])
    exit(0)
}

let tracingPhases = ProcessInfo.processInfo.environment["POSTBOX_PHASE_TRACE"] == "1"
func phaseTrace(_ event: String) {
    guard tracingPhases else { return }
    FileHandle.standardError.write(Data("PBPHASE \(ProcessInfo.processInfo.processIdentifier) \(DispatchTime.now().uptimeNanoseconds) \(event)\n".utf8))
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

let probes: [String: ([Any]) -> [Any]] = [
    "chats": chatsProbe, "history": historyProbe, "media": mediaProbe, "messages": messagesProbe,
    "coding": codingProbe, "storage": storageProbe, "counters": countersProbe, "lists": listsProbe, "ops": opsProbe,
    "peers": peersProbe, "stories": storiesProbe, "upgrades": upgradesProbe, "files": filesProbe,
    "references": referencesProbe, "tags": tagsProbe, "adapted": adaptedProbe, "array-record": arrayRecordProbe,
    "threads": threadsProbe, "durability": durabilityProbe, "anchor-seed": anchorSeedProbe, "index": indexProbe,
    "content": contentProbe, "states": statesProbe, "encryption": encryptionProbe, "folders": foldersProbe,
    "global": globalProbe, "windows": windowsProbe, "holes": holesProbe, "timing": timingProbe,
    "external": externalProbe, "groups": groupsProbe, "legacy": legacyProbe, "anchor": anchorProbe,
    "fetch": fetchProbe, "pages": pagesProbe, "codec": codecProbe, "ranges": rangesProbe, "cache": cacheProbe,
    "maintenance": maintenanceProbe, "queries": queriesProbe, "convert": convertProbe, "drafts": draftsProbe,
    "holdback": holdbackProbe, "purge": purgeProbe, "reindex": reindexProbe, "identity": identityProbe,
    "partial": partialProbe, "protected": protectedProbe, "recovery": recoveryProbe, "replay": replayProbe,
    "replaychats": replaychatsProbe, "retention": retentionProbe, "unread": unreadProbe, "values": valuesProbe,
    "open": openProbe, "spaces": spacesProbe, "watchers": watchersProbe, "collections": collectionsProbe,
    "mediaextra": mediaextraProbe, "tableextra": tableextraProbe, "tagextra": tagextraProbe, "txextra": txextraProbe,
    "codegaps": codegapsProbe, "historygaps": historygapsProbe, "listgaps": listgapsProbe, "mediagaps": mediagapsProbe,
    "messagegaps": messagegapsProbe, "postgaps": postgapsProbe, "threadgaps": threadgapsProbe,
    "badgegaps": badgegapsProbe, "peergaps": peergapsProbe, "storegaps": storegapsProbe, "viewgaps": viewgapsProbe,
    "chatgaps": chatgapsProbe, "filegaps": filegapsProbe, "queuegaps": queuegapsProbe, "storygaps": storygapsProbe,
    "taggaps": taggapsProbe, "holegaps": holegapsProbe, "rulegaps": rulegapsProbe, "refreshgaps": refreshgapsProbe,
    "corelast": corelastProbe, "countlast": countlastProbe, "chatlast": chatlastProbe, "peerlast": peerlastProbe,
    "taglast": taglastProbe, "viewlast": viewlastProbe, "messagelast": messagelastProbe,
    "historylast": historylastProbe, "medialast": medialastProbe, "storeedge": storeedgeProbe,
    "valueedge": valueedgeProbe, "interestedge": interestedgeProbe, "mediaedge": mediaedgeProbe,
    "openedge": openedgeProbe, "chataudit": chatauditProbe, "codeaudit": codeauditProbe, "countaudit": countauditProbe,
    "historyaudit": historyauditProbe, "storeaudit": storeauditProbe, "fileaudit": fileauditProbe,
    "mediaaudit": mediaauditProbe, "messageaudit": messageauditProbe, "opaudit": opauditProbe,
    "peeraudit": peerauditProbe, "tagaudit": tagauditProbe, "leasenext": leasenextProbe, "sqlnext": sqlnextProbe,
    "walnext": walnextProbe, "partialnext": partialnextProbe, "snapshotnext": snapshotnextProbe,
    "p1media": phase1MediaProbe, "p1storage": phase1StorageProbe, "p1chattx": phase1ChatTxProbe,
    "p1histmig": phase1HistMigProbe, "p2mediaa": phase2MediaAProbe, "p2mediab": phase2MediaStorageBProbe,
    "p2indexc": phase2IndexCountersCProbe, "p2histd": phase2HistoryMiscDProbe, "p3api": phase3PublicApiProbe,
    "p3mig": phase3MigrationsProbe, "p3fmt": phase3StorageFormatProbe,
]

while let line = readLine() {
    let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String:Any]
    let op = request["op"] as! [Any]
    let target = tracingPhases && ["P1M07", "P2C-PITR-06"].contains(request["case"] as! String) && op[0] as! String != "restart"
    if target { phaseTrace("begin \(request["case"]!) \(request["step"]!)") }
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
                    tx.enumeratePreferencesEntries { values.append(hex($0.data)); return a.count == 1 || values.count < Int(a[1])! }
                    output.append(values)
                case "get": output.append(observed(tx.getPreferencesEntry(key: key(a[1]))))
                case "replace":
                    tx.updatePreferencesEntry(key: key(a[1])) { old in
                        output.append(observed(old))
                        return a.count == 2 ? nil : PreferencesEntry(data: bytes(a[2]))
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
            if op.count == 4 && op[3] as? String == "afterCommit" { tx.afterCommit { _exit(78) } } else { _exit(77) }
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
    case "reachlifetime": reads = reachlifetime(op, box, directory)
    case "misc": reads = miscProbe(op)
    default:
        guard let probe = probes[op[0] as! String] else { fatalError("unknown operation") }
        reads = probe(op)
    }
    if target { phaseTrace("observed") }
    var reply = request
    reply.removeValue(forKey: "op")
    reply["status"] = "ok"
    reply["reads"] = reads
    reply["events"] = events.swap([])
    responseStream.write(try JSONSerialization.data(withJSONObject: reply) + Data([10]))
}
watch?.dispose()
barrier()

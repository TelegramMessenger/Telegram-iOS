import Foundation
@testable import Postbox
import SwiftSignalKit

private struct CorelastValue: Codable {
    let v: Int32
}

func corelastProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "scheduled-trim":
        let start = ProcessInfo.processInfo.systemUptime
        let count = first(box.transaction { tx -> Int in
            let table = tx.postboxImpl!.cachedPeerDataTable
            for n in 1...1025 {
                table.set(id: PeerId(Int64(n)), data: FixtureCachedPeerData(peerIds: [PeerId(Int64(n + 5000))]))
            }
            return table.memoryCacheEntryCount
        })
        let messages = Atomic<[String]>(value: [])
        setPostboxLogger({ message in _ = messages.modify { $0 + [message] } }, sync: {})
        defer { setPostboxLogger({ _ in }, sync: {}) }
        while ProcessInfo.processInfo.systemUptime - start < 301 {
            Thread.sleep(forTimeInterval: 1)
        }
        first(box.transaction { _ -> Void in })
        return first(box.transaction { tx -> [Any] in
            let table = tx.postboxImpl!.cachedPeerDataTable
            let remaining = table.memoryCacheEntryCount
            let rows = (1...1025).map { n in
                table.get(PeerId(Int64(n)))?.peerIds.map { $0.toInt64() }.sorted() as Any
            }
            return [count, messages.with { $0 }, remaining, rows]
        })
    case "cancel-reindex":
        let initial = first(box.transaction { tx -> Bool in
            let table = tx.postboxImpl!.messageHistoryMetadataTable
            let initial = table.shouldReindexUnreadCounts()
            table.setShouldReindexUnreadCounts(value: false)
            return initial
        })
        Thread.sleep(forTimeInterval: PostboxImpl.routineUnreadReindexDelay + 0.5)
        let final = first(box.transaction { tx in tx.postboxImpl!.messageHistoryMetadataTable.shouldReindexUnreadCounts() })
        return [initial, final]
    case "nextIds":
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            return [db.takeNextUniqueId(), db.takeNextUniqueId(), db.takeNextUniqueId()]
        })
    case "reindex":
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        repeat {
            let result = first(box.transaction { tx -> (Int32?,Bool) in
                let table = tx.postboxImpl!.messageHistoryMetadataTable
                return (table.getShouldReindexUnreadCountsState(),table.shouldReindexUnreadCounts())
            })
            if !result.1 || ProcessInfo.processInfo.systemUptime >= deadline {
                return [result.0 as Any,result.1]
            }
            Thread.sleep(forTimeInterval: 0.05)
        } while true
    case "draft":
        let base = PostboxImpl.TypingDraft(id: 5, namespace: 0, stableId: 7, stableVersion: 1, threadId: nil, authorId: PeerId(53), timestamp: 61, text: "a", attributes: [FixtureTag("ff"),FixtureTag("02")], isStopped: false, addedAtTimestamp: 44)
        return op.dropFirst(2).map { name -> Bool in
            var value = base
            switch name as! String {
            case "id": value.id += 1
            case "namespace": value.namespace += 1
            case "stable": value.stableId += 1
            case "version": value.stableVersion += 1
            case "thread": value.threadId = 1
            case "author": value.authorId = PeerId(17)
            case "timestamp": value.timestamp += 1
            case "text": value.text = "A"
            case "stop": value.isStopped = true
            case "count": value.attributes.removeLast()
            case "bytes": value.attributes[1] = FixtureTag("03")
            case "copy": value.attributes[1] = FixtureTag("02")
            case "added": value.addedAtTimestamp += 1
            default: fatalError()
            }
            return value == base
        }
    case "entry":
        _ = FixtureTag.register
        let value = CorelastValue(v: op[2] as! Int32)
        let entry = CodableEntry(value)!
        let pref = PreferencesEntry(value)!
        let old = CodableEntry(legacyValue: FixtureTag("aabb"))
        let empty = CodableEntry(data: Data())
        return [entry.get(CorelastValue.self)?.v as Any, pref.get(CorelastValue.self)?.v as Any, [hex(entry.data), hex(pref.data)],
            observed(PreferencesEntry(nil as CorelastValue?)), pref.relatedResources.count, old.getLegacy(TimingPeer.self)?.id.toInt64() as Any,
            old.getLegacy(FixtureTag.self).map { hex($0.tag.makeData()) } as Any, empty.getLegacy().map { String(describing: type(of: $0)) } as Any,
            empty.getLegacy(FixtureTag.self).map { hex($0.tag.makeData()) } as Any]
    case "cache":
        let a = key("01")
        let b = key("02")
        first(box.transaction { tx in
            tx.setPreferencesEntry(key: a, value: PreferencesEntry(data: bytes("aa")))
            tx.setPreferencesEntry(key: b, value: PreferencesEntry(data: bytes("bb")))
        })
        return first(box.transaction { tx -> [Any] in
            let table = tx.postboxImpl!.preferencesTable
            table.ageMemoryCache()
            let firstValue = observed(tx.getPreferencesEntry(key:a))
            tx.setPreferencesEntry(key:b,value:PreferencesEntry(data:bytes("cc")))
            table.ageMemoryCache()
            let count = table.memoryCacheEntryCount
            table.clearMemoryCache()
            return [firstValue,count,table.memoryCacheEntryCount,observed(tx.getPreferencesEntry(key:b)),observed(tx.getPreferencesEntry(key:a))]
        })
    case "log":
        let events = Atomic<[String]>(value: [])
        postboxLogSync()
        setPostboxLogger({ value in
            if value.hasPrefix("test-") { _ = events.modify { $0 + [value] } }
        }, sync: { _ = events.modify { $0 + ["sync"] } })
        for command in op.dropFirst(2) {
            if let text = command as? String { postboxLog(text) } else { postboxLogSync() }
        }
        setPostboxLogger({ _ in },sync: {})
        return events.swap([])
    default: fatalError()
    }
}

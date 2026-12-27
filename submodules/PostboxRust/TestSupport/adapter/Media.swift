import Foundation
@testable import Postbox
import SwiftSignalKit

private final class ProbeMediaResource: MediaResource {
    let id: MediaResourceId
    let size: Int64?
    init(_ name: String, size: Int64? = nil) {
        self.id = MediaResourceId(name)
        self.size = size
    }
    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private struct ProbeMediaRepresentation: CachedMediaResourceRepresentation {
    let uniqueId: String
    let keepDuration: CachedMediaRepresentationKeepDuration
    func isEqual(to: CachedMediaResourceRepresentation) -> Bool {
        uniqueId == to.uniqueId && keepDuration == to.keepDuration
    }
}

private func probeFileMap(_ actions: ArraySlice<Any>) -> [Any] {
    let manager = MediaBoxFileManager(queue: nil)
    let path = directory + "/probe.map"
    var file = MediaBoxFileMap()
    var output: [Any] = []
    for action in actions {
        let a = action as! [Any]
        func number(_ i: Int) -> Int64 { (a[i] as! NSNumber).int64Value }
        switch a[0] as! String {
        case "fill": file.fill(number(1)..<number(2))
        case "limit": file.truncate(number(1))
        case "progress": file.progressUpdated((a[1] as! NSNumber).floatValue)
        case "reset": file.reset()
        case "contains":
            let result = file.contains(number(1)..<number(2))
            output.append(result.map { [$0.lowerBound, $0.upperBound] as Any } ?? NSNull())
        case "state":
            let ranges = file.ranges.ranges.map { [$0.lowerBound, $0.upperBound] }
            let state: [Any] = [file.sum, file.truncationSize as Any, file.progress as Any, ranges]
            output.append(state)
        case "save": file.serialize(manager: manager, to: path)
        case "load":
            do {
                file = try MediaBoxFileMap.read(manager: manager, path: path)
                output.append(true)
            } catch {
                output.append(false)
            }
        case "damage":
            let url = URL(fileURLWithPath: path)
            var data = try! Data(contentsOf: url)
            data[12] ^= 1
            try! data.write(to: url)
        default: fatalError("unknown media file map operation")
        }
    }
    return output
}

func mediaProbe(_ op: [Any]) -> [Any] {
    let action = op[1] as! String
    if action == "map" { return probeFileMap(op.dropFirst(2)) }
    let media = box.mediaBox
    let name = hex(Data((op[2] as! String).utf8))
    let id = MediaResourceId(name)
    func number(_ i: Int) -> Int64 { (op[i] as! NSNumber).int64Value }
    func observe(_ data: MediaResourceData) -> [Any] {
        [data.complete, data.offset, data.size, data.complete ? media.readContent(data).map(hex) as Any : NSNull()]
    }
    switch action {
    case "put":
        media.storeResourceData(id, data: bytes(op[3] as! String), synchronous: true)
    case "read":
        return observe(first(media.resourceData(id: id, attemptSynchronously: true)))
    case "part":
        let data = bytes(op[4] as! String)
        let lower = number(3)
        media.storeResourceData(id, range: lower..<(lower + Int64(data.count)), data: data)
        _ = first(media.allFileContextResourceIds())
    case "ranges":
        return first(media.resourceRangesStatus(ProbeMediaResource(name))).ranges.map { [$0.lowerBound, $0.upperBound] }
    case "slice":
        let range = number(4)..<number(5)
        let cached = media.internal_resourceDataIsCached(id: id, size: number(3), in: range)
        let (data, complete) = first(media.resourceData(id: id, size: number(3), in: range, notifyAboutIncomplete: true, attemptSynchronously: true))
        return [cached, complete, hex(data)]
    case "fetch":
        let payload = bytes(op[3] as! String)
        let calls = Atomic<[String]>(value: [])
        media.fetchResource = { resource, _, _ in
            _ = calls.modify { $0 + [resource.id.stringRepresentation] }
            return .single(.dataPart(resourceOffset: 0, data: payload, range: 0..<Int64(payload.count), complete: true))
        }
        let resource = ProbeMediaResource(name, size: Int64(payload.count))
        let source = first(media.fetchedResource(resource, parameters: nil, implNext: true)
            |> map { $0 == .remote ? "remote" : "local" }
            |> `catch` { _ -> Signal<String, NoError> in .single("error") })
        return [source, calls.swap([])]
    case "cache", "representation":
        let variant = op[3] as! String
        let duration: CachedMediaRepresentationKeepDuration = (op[4] as! Bool) ? .shortLived : .general
        if action == "cache" {
            let data = bytes(op[5] as! String)
            return [first(Signal<Bool, NoError> { subscriber in
                media.storeCachedResourceRepresentation(name, representationId: variant, keepDuration: duration, data: data) {
                    subscriber.putNext(!$0.isEmpty)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            })]
        }
        let representation = ProbeMediaRepresentation(uniqueId: variant, keepDuration: duration)
        return observe(first(media.cachedResourceRepresentation(ProbeMediaResource(name), representation: representation, complete: true, fetch: false, attemptSynchronously: true)))
    case "remove":
        let keep = (op[3] as! Bool) ? media.keepResource(id: id).start() : nil
        defer { keep?.dispose() }
        return first(media.removeCachedResourcesWithResult([id], force: op[4] as! Bool)).map { $0.stringRepresentation }
    case "copy", "move":
        let dest = MediaResourceId(hex(Data((op[3] as! String).utf8)))
        if action == "copy" {
            media.copyResourceData(from: id, to: dest, synchronous: true)
        } else {
            media.moveResourceData(from: id, to: dest, synchronous: true)
        }
    default: fatalError("unknown media operation")
    }
    return []
}

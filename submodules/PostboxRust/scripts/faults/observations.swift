import Foundation
@testable import Postbox

func clockTimingFault() -> [Any] {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try! files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try! files.removeItem(at: root) }
    var events: [[Any]] = []
    let result = MediaBox.renameUpdatesChangeTime(directory: root.path, afterWait: { _ in
        events.append(["afterWait"])
    }, observeWait: { microseconds in
        events.append(["wait", Int(microseconds)])
    })
    let listing = try! files.contentsOfDirectory(atPath: root.path).sorted()
    return [result, events, listing]
}

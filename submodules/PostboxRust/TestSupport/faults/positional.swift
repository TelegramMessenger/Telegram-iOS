import Darwin
import Foundation
@testable import Postbox

private struct PositionalFaultIO {
    let faultName: String
    let firstTransfer: Int
    private(set) var calls: [[Int64]] = []

    mutating func perform(count: Int, offset: Int64, call: (Int) -> Int) -> Int {
        let attempt = calls.count
        let interruptedAttempt = firstTransfer > 0 ? 1 : 0
        if attempt == interruptedAttempt && ProcessInfo.processInfo.environment["POSTBOX_FAULT"] == faultName {
            calls.append([offset, Int64(count), -1])
            FileHandle.standardError.write(Data("FAULT \(faultName)\n".utf8))
            errno = EINTR
            return -1
        }

        let requested = attempt == 0 && firstTransfer > 0 ? min(firstTransfer, count) : count
        let result = call(requested)
        let savedErrno = errno
        calls.append([offset, Int64(count), Int64(result)])
        errno = savedErrno
        return result
    }
}

private func positionalFaultRead(_ op: [Any], file: URL) -> [Any] {
    let initial = (op[2] as! [NSNumber]).map(\.uint8Value)
    let offset = (op[3] as! NSNumber).int64Value
    let count = (op[4] as! NSNumber).intValue
    let firstTransfer = (op[5] as! NSNumber).intValue
    try! Data(initial).write(to: file)
    let fd = open(file.path, O_RDONLY)
    precondition(fd >= 0)
    defer { close(fd) }

    var io = PositionalFaultIO(faultName: "positional-pread-eintr", firstTransfer: firstTransfer)
    var buffer = [UInt8](repeating: 0, count: count)
    let result = mediaBoxReadFully(fd, &buffer, count, offset) { fd, pointer, count, offset in
        io.perform(count: count, offset: offset) { Darwin.pread(fd, pointer, $0, offset) }
    }
    return [result, buffer, io.calls]
}

private func positionalFaultWrite(_ op: [Any], file: URL) -> [Any] {
    let initial = (op[2] as! [NSNumber]).map(\.uint8Value)
    let offset = (op[3] as! NSNumber).int64Value
    let payload = (op[4] as! [NSNumber]).map(\.uint8Value)
    let firstTransfer = (op[5] as! NSNumber).intValue
    try! Data(initial).write(to: file)
    let fd = open(file.path, O_RDWR)
    precondition(fd >= 0)
    defer { close(fd) }

    var io = PositionalFaultIO(faultName: "positional-pwrite-eintr", firstTransfer: firstTransfer)
    let result = mediaBoxPWriteFully(fd, payload, payload.count, offset) { fd, pointer, count, offset in
        io.perform(count: count, offset: offset) { Darwin.pwrite(fd, pointer, $0, offset) }
    }
    let contents = try! Data(contentsOf: file)
    return [result, Array(contents), io.calls]
}

func positionalFault(_ op: [Any]) -> [Any] {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("postbox-positional-fault-\(UUID().uuidString)", isDirectory: true)
    try! files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try! files.removeItem(at: root) }

    switch op[1] as! String {
    case "pread":
        return positionalFaultRead(op, file: root.appendingPathComponent("media"))
    case "pwrite":
        return positionalFaultWrite(op, file: root.appendingPathComponent("media"))
    default:
        fatalError("Unknown positional fault operation")
    }
}

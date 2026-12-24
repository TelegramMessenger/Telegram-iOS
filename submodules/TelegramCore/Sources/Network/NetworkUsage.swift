import Foundation
import SwiftSignalKit

public struct MTNetworkUsageCalculationInfo {
    let filePath: String
    let incomingWWANKey: Int32
    let outgoingWWANKey: Int32
    let incomingOtherKey: Int32
    let outgoingOtherKey: Int32

    public init(filePath: String, incomingWWANKey: Int32, outgoingWWANKey: Int32, incomingOtherKey: Int32, outgoingOtherKey: Int32) {
        self.filePath = filePath
        self.incomingWWANKey = incomingWWANKey
        self.outgoingWWANKey = outgoingWWANKey
        self.incomingOtherKey = incomingOtherKey
        self.outgoingOtherKey = outgoingOtherKey
    }
}

public enum UsageInterface { case cellular, wifi }

public final class MTNetworkUsageManager {
    private static let queue = DispatchQueue(label: "org.telegram.networkUsage")
    private static var pending: [String: [Int32: Int64]] = [:]
    private let info: MTNetworkUsageCalculationInfo

    public init(info: MTNetworkUsageCalculationInfo) { self.info = info }

    public func addIncomingBytes(_ count: UInt, interface: UsageInterface) {
        add(count, key: interface == .cellular ? info.incomingWWANKey : info.incomingOtherKey)
    }

    public func addOutgoingBytes(_ count: UInt, interface: UsageInterface) {
        add(count, key: interface == .cellular ? info.outgoingWWANKey : info.outgoingOtherKey)
    }

    private func add(_ count: UInt, key: Int32) {
        guard count > 0 else { return }
        let path = info.filePath
        Self.queue.async {
            if Self.pending[path] == nil {
                Self.queue.asyncAfter(deadline: .now() + 1) { _ = Self.flush(path) }
            }
            Self.pending[path, default: [:]][key, default: 0] &+= Int64(clamping: count)
        }
    }

    private static func flush(_ path: String, reset: [NSNumber] = [], set: [NSNumber: NSNumber] = [:], read: [NSNumber] = []) -> [Int32: Int64] {
        var result = Dictionary(uniqueKeysWithValues: read.map { ($0.int32Value, Int64(0)) })
        let fd = open(path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { return result }
        defer { close(fd) }
        // On Windows a file handle that closes on dealloc takes the descriptor over at once, so it can't be locked.
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard flock(fd, LOCK_EX) == 0 else { return result }
        defer { flock(fd, LOCK_UN) }
        func value(_ key: Int32) -> Int64 {
            file.seek(toFileOffset: UInt64(key) * 8)
            return file.readData(ofLength: 8).reversed().reduce(0) { ($0 << 8) | Int64($1) }
        }
        func write(_ key: Int32, _ value: Int64) {
            file.seek(toFileOffset: UInt64(key) * 8)
            file.write(Data((0..<8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }))
        }
        for (key, delta) in pending.removeValue(forKey: path) ?? [:] { write(key, value(key) &+ delta) }
        for key in reset { write(key.int32Value, 0) }
        for (key, number) in set { write(key.int32Value, number.int64Value) }
        for key in read { result[key.int32Value] = value(key.int32Value) }
        return result
    }

    func currentStats(forKeys keys: [NSNumber], reset: [NSNumber], set: [NSNumber: NSNumber]) -> Signal<[Int32: Int64], NoError> {
        Signal { subscriber in
            Self.queue.async {
                subscriber.putNext(Self.flush(self.info.filePath, reset: reset, set: set, read: keys))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
}

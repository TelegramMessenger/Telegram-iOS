#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import Reachability
import SwiftSignalKit
@testable import TelegramCore
#if os(iOS)
import CoreTelephony
import ObjectiveC
#endif

@_silgen_name("MTShortLog") private func z5tShortLog(_ format: NSString)
@_silgen_name("NetworkRegisterLoggingFunction") private func z5tRegisterNetworkLogging()

private func z5tPump(_ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 20.0)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))
    }
}

private func z5tOrNull(_ value: Any?) -> Any {
    return value ?? NSNull()
}

private func z5tJson() -> [String: Any] {
    let surrogate: [unichar] = [0xd800]
    let lone = NSString(characters: surrogate, length: surrogate.count) as String
    let wrapped: [unichar] = [0x5b, 0x22, 0xd800, 0x22, 0x5d]
    let loneDocument = NSString(characters: wrapped, length: wrapped.count) as String
    return [
        "loneString": JSON(string: lone) == nil,
        "loneDocument": JSON(string: loneDocument) == nil,
        "loneRendered": z5tOrNull(JSON.array([.string(lone)]).string),
        "loneDocumentUnits": z5tOrNull(JSON(string: loneDocument)?.string.map { $0.utf16.map { Int($0) } }),
        "rendered": z5tOrNull(JSON.array([.number(1.0), .string("a"), .bool(true), .null]).string),
        "parsed": z5tOrNull(JSON(string: "[2,\"b\"]")?.string)
    ]
}

private func z5tShortLines() throws -> [String: Any] {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("z5t-log-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let logger = TelegramCore.Logger(rootPath: directory.path, basePath: directory.path)
    logger.logToFile = false
    logger.logToConsole = false
    TelegramCore.Logger.setSharedLogger(logger)
    registerLoggingFunctions()
    z5tRegisterNetworkLogging()
    z5tShortLog("z5t first" as NSString)
    z5tShortLog("z5t second" as NSString)
    var events: [(Double, String)]?
    let subscription = logger.collectShortLog().start(next: { events = $0 })
    z5tPump { events != nil }
    subscription.dispose()
    return ["lines": (events ?? []).map { $0.1 }]
}

private func z5tCloudContext() -> [String: Any] {
#if canImport(CloudData)
    let context = makeCloudDataContext(encryptionProvider: SessionContractEncryptionProvider())
    return ["context": z5tOrNull(context.map { String(describing: type(of: $0)) })]
#else
    return ["context": NSNull()]
#endif
}

private func z5tPixelDimensions() -> [String: Any] {
#if os(iOS)
    let dimensions = PixelDimensions(CGSize(width: 12.9, height: -3.5))
    let size = PixelDimensions(width: 7, height: 9).cgSize
    return ["fromSize": [dimensions.width, dimensions.height], "size": [Double(size.width), Double(size.height)]]
#else
    let dimensions = PixelDimensions(width: 12, height: -3)
    return ["fields": [dimensions.width, dimensions.height]]
#endif
}

private func z5tNetworkTypeName(_ type: NetworkType) -> String {
    switch type {
    case .none: return "none"
    case .wifi: return "wifi"
#if os(iOS)
    case let .cellular(cellular): return "cellular-\(cellular)"
#endif
    }
}

private func z5tNetworkType() -> [String: Any] {
    var emitted: [String] = []
    let lock = NSLock()
    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return emitted.count
    }
    var result: [String: Any] = [:]
#if os(iOS)
    var technology = ""
    var reads = 0
    let selector = NSSelectorFromString("serviceCurrentRadioAccessTechnology")
    let method = class_getInstanceMethod(CTTelephonyNetworkInfo.self, selector)!
    let replacement: @convention(block) (AnyObject) -> NSDictionary = { _ in
        lock.lock()
        defer { lock.unlock() }
        reads += 1
        return ["0000000100000001": technology] as NSDictionary
    }
    let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
    defer { method_setImplementation(method, original) }
    func readCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }
    let technologies: [String] = [
        CTRadioAccessTechnologyGPRS, CTRadioAccessTechnologyEdge, CTRadioAccessTechnologyCDMA1x, CTRadioAccessTechnologyLTE,
        CTRadioAccessTechnologyWCDMA, CTRadioAccessTechnologyHSDPA, CTRadioAccessTechnologyHSUPA, CTRadioAccessTechnologyCDMAEVDORev0,
        CTRadioAccessTechnologyCDMAEVDORevA, CTRadioAccessTechnologyCDMAEVDORevB, CTRadioAccessTechnologyeHRPD, ""
    ]
    result["technologies"] = technologies.map { "\(CellularNetworkType(accessTechnology: $0))" }
    result["mapped"] = [Reachability.NetworkType.none, .wifi, .cellular].map { z5tNetworkTypeName(NetworkType(internalType: $0, cellularType: .lte)) }
#else
    result["mapped"] = [Reachability.NetworkType.none, .wifi, .cellular].map { z5tNetworkTypeName(NetworkType(internalType: $0)) }
#endif
    let subscription = currentNetworkType().start(next: { value in
        lock.lock()
        emitted.append(z5tNetworkTypeName(value))
        lock.unlock()
    })
    z5tPump { count() >= 1 }
#if os(iOS)
    for next in [CTRadioAccessTechnologyLTE, CTRadioAccessTechnologyLTE, CTRadioAccessTechnologyEdge] {
        lock.lock()
        technology = next
        lock.unlock()
        let before = readCount()
        NotificationCenter.default.post(name: NSNotification.Name.CTServiceRadioAccessTechnologyDidChange, object: nil)
        z5tPump { readCount() > before }
    }
#endif
    let settled = Date(timeIntervalSinceNow: 0.3)
    z5tPump { Date() >= settled }
    subscription.dispose()
    lock.lock()
    defer { lock.unlock() }
    result["emitted"] = !emitted.isEmpty
    result["known"] = emitted.allSatisfy { $0 == "wifi" || $0 == "none" }
    result["repeats"] = zip(emitted, emitted.dropFirst()).contains { $0 == $1 }
    return result
}

private func z5tRequestDescription() -> [String: Any] {
    let info = NetworkTelemetryRequestInfo(startedAt: 10.5, engine: .rust, role: .worker, datacenterId: 4, method: "upload.getFile")
    let description = NetworkTelemetryRequestDescription(info: info)
    return [
        "info": [description.info.startedAt, description.info.datacenterId, description.info.method] as [Any],
        "bytes": [description.requestBytes, Int(description.expectedBytes)]
    ]
}

func observeLinkedZ5tValues(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "json": return z5tJson()
    case "shortLog": return try z5tShortLines()
    case "cloudContext": return z5tCloudContext()
    case "pixelDimensions": return z5tPixelDimensions()
    case "networkType": return z5tNetworkType()
    case "requestDescription": return z5tRequestDescription()
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif

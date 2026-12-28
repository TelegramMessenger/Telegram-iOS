#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Reachability
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedShaperEvents {
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: [Any]) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    private var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }

    func take(_ expected: Int) -> [Any] {
        let deadline = Date(timeIntervalSinceNow: 20.0)
        while count < expected && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.002)
        }
        Thread.sleep(forTimeInterval: 0.35)
        lock.lock()
        defer { lock.unlock() }
        let result = values
        values = []
        return result
    }
}

private func linkedShaperProfile(_ value: DebugNetworkShaper.Profile?) -> Any {
    guard let value = value else {
        return NSNull()
    }
    return [value.name, value.steps.map { [$0.start, $0.bitsPerSecond] }, value.roundTrip] as [Any]
}

private func linkedShaperTypeName(_ value: NetworkType) -> String {
    switch value {
    case .none:
        return "none"
    case .wifi:
        return "wifi"
    #if os(iOS)
    case .cellular:
        return "cellular"
    #endif
    }
}

private func linkedShaperMappedType(_ value: Reachability.NetworkType) -> NetworkType {
    #if os(iOS)
    return NetworkType(internalType: value, cellularType: .unknown)
    #else
    return NetworkType(internalType: value)
    #endif
}

private func linkedShaperReachabilityName(_ value: Reachability.NetworkType) -> String {
    switch value {
    case .none:
        return "none"
    case .wifi:
        return "wifi"
    case .cellular:
        return "cellular"
    }
}

func observeLinkedNetShaper(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let events = LinkedShaperEvents()
    Logger.shared.tapTags = ["DebugNetworkShaper"]
    Logger.shared.tap = { tag, text in
        events.add(["log", tag, text])
    }
    var shaper: DebugNetworkShaper?
    var disposables: [String: Disposable] = [:]
    var subscribers: [String: Subscriber<Int, String>] = [:]
    defer { disposables.values.forEach { $0.dispose() } }

    var trace: [Any] = []
    for a in input["actions"] as! [[Any]] {
        switch a[0] as! String {
        case "take":
            trace.append(events.take(a[1] as! Int))
        case "named":
            events.add(["named", linkedShaperProfile(DebugNetworkShaper.Profile.named(a[1] as! String))])
        case "shaper":
            let steps = (a[1] as! [[Double]]).map { DebugNetworkShaper.Step(start: $0[0], bitsPerSecond: $0[1]) }
            let profile = DebugNetworkShaper.Profile(name: "test", steps: steps, roundTrip: a[2] as! Double)
            let startTime = (a[3] as? Double) ?? CFAbsoluteTimeGetCurrent()
            shaper = DebugNetworkShaper(profile: profile, startTime: startTime)
        case "hold":
            events.add(["hold", shaper!.holdDuration(bytes: a[1] as! Int, sentAt: a[2] as! Double, now: a[3] as! Double)])
        case "shaped":
            let name = a[1] as! String
            let source = Signal<Int, String> { subscriber in
                subscribers[name] = subscriber
                return ActionDisposable {
                    events.add(["disposed", name])
                }
            }
            disposables[name] = shaper!.shapedResponse(source, responseBytes: { value in
                events.add(["measured", name, value])
                return value
            }).start(next: { value in
                events.add(["value", name, value])
            }, error: { error in
                events.add(["error", name, error])
            }, completed: {
                events.add(["completed", name])
            })
        case "next":
            subscribers[a[1] as! String]!.putNext(a[2] as! Int)
        case "fail":
            subscribers[a[1] as! String]!.putError(a[2] as! String)
        case "complete":
            subscribers[a[1] as! String]!.putCompletion()
        case "dispose":
            disposables.removeValue(forKey: a[1] as! String)!.dispose()
        case "premium":
            NetworkSpeedLimitDebug.simulatesPremiumWait = a[1] as! Bool
            events.add(["premium", NetworkSpeedLimitDebug.simulatesPremiumWait])
        case "watchPremium":
            disposables["premium"] = NetworkSpeedLimitDebug.simulatesPremiumWaitSignal.start(next: { value in
                events.add(["premiumChanged", value])
            })
        case "mediaPart":
            let data = Data((a[1] as! [Int]).map { UInt8($0) })
            events.add(["mediaPart", NetworkSpeedLimitDebug.isMediaPart(payload: data)])
        case "answer":
            let allows = a[1] as! Bool
            let request = NetworkEngineRequest(payload: Data([1]), name: "upload.getFile", parse: { $0 }, shouldContinueAfterError: { context in
                events.add(["policy", context.floodWaitSeconds, context.floodWaitErrorText ?? "", context.internalServerErrorCount])
                return allows
            }, completed: { _ in
                events.add(["policyCompleted"])
            })
            NetworkSpeedLimitDebug.answerPremiumWait(request)
        case "mapTypes":
            let all: [Reachability.NetworkType] = [.none, .wifi, .cellular]
            events.add(["mapped", all.map { [linkedShaperReachabilityName($0), linkedShaperTypeName(linkedShaperMappedType($0))] }])
        case "currentType":
            let reached = Atomic<[Reachability.NetworkType]>(value: [])
            let types = Atomic<[String]>(value: [])
            disposables["reachability"] = Reachability.networkType.start(next: { value in
                events.add(["reachability", linkedShaperReachabilityName(value)])
                let _ = reached.modify { $0 + [value] }
            })
            disposables["type"] = currentNetworkType().start(next: { value in
                events.add(["type", linkedShaperTypeName(value)])
                let _ = types.modify { $0 + [linkedShaperTypeName(value)] }
            })
            let deadline = Date(timeIntervalSinceNow: 20.0)
            var stable = 0
            while stable < 100 && Date() < deadline {
                let source = reached.with { $0.last }
                let shown = types.with { $0.last }
                stable = source != nil && source.map { linkedShaperTypeName(linkedShaperMappedType($0)) } == shown ? stable + 1 : 0
                Thread.sleep(forTimeInterval: 0.01)
            }
            trace.append(events.take(2))
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return trace
}
#endif

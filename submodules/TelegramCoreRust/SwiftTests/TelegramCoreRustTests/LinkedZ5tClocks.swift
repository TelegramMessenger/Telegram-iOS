#if RUST_REFERENCE
import Foundation
import ObjectiveC
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class Z5tUptime {
    private let lock = NSLock()
    private var value: Double = 0.0

    var now: Double {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }
}

private func z5tPumpClock(_ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 20.0)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    }
}

private func z5tSettle() {
    let settled = Date(timeIntervalSinceNow: 0.35)
    z5tPumpClock { Date() >= settled }
}

private func z5tMetricRow(_ metric: TelegramMessageReadMetric) -> [Any] {
    return [metric.messageId.id, metric.timeInViewMs, metric.activeTimeInViewMs, metric.heightToViewportRatio, metric.seenRangeRatio]
}

private func z5tReadMetrics(_ input: [String: Any]) -> Any {
    let uptime = Z5tUptime()
    uptime.now = 1000.0
    let method = class_getInstanceMethod(type(of: ProcessInfo.processInfo), NSSelectorFromString("systemUptime"))!
    let replacement: @convention(block) (AnyObject) -> Double = { _ in uptime.now }
    let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
    defer { method_setImplementation(method, original) }

    let tracker = MessageReadMetricsTracker()
    var completed: [[Any]] = []
    let subscription = tracker.completedMetrics.start(next: { completed.append(z5tMetricRow($0)) })
    defer { subscription.dispose() }
    let messageId = MessageId(peerId: PeerId(5), namespace: Namespaces.Message.Cloud, id: 9)
    let entry = MessageReadMetricsTracker.VisibleMessageEntry(messageId: messageId, visibleTopPx: 0.0, visibleBottomPx: 100.0, postHeightPx: 100.0, viewportHeightPx: 400.0)
    var trace: [Any] = []
    for step in input["steps"] as! [[Any]] {
        switch step[0] as! String {
        case "at":
            uptime.now = (step[1] as! NSNumber).doubleValue
        case "show":
            tracker.updateVisibleMessages([entry])
        case "activity":
            tracker.reportUserActivity()
        case "await":
            z5tPumpClock { completed.count >= (step[1] as! NSNumber).intValue }
        case "settle":
            z5tSettle()
            trace.append(completed)
        case "end":
            trace.append(tracker.endAllPhases().map(z5tMetricRow))
        default:
            trace.append("unknown")
        }
    }
    return trace
}

private func z5tShaper(_ input: [String: Any]) -> Any {
    let arguments = input["arguments"] as! [String]
    let method = class_getInstanceMethod(type(of: ProcessInfo.processInfo), NSSelectorFromString("arguments"))!
    let replacement: @convention(block) (AnyObject) -> NSArray = { _ in arguments as NSArray }
    let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
    defer { method_setImplementation(method, original) }
    let lines = Atomic<[String]>(value: [])
    Logger.shared.tapTags = ["DebugNetworkShaper"]
    Logger.shared.tap = { _, line in _ = lines.modify { $0 + [line] } }
    defer { Logger.shared.tap = nil }
    let shaper = DebugNetworkShaper.shared
    let holds = (input["responses"] as! [[NSNumber]]).map { response -> Any in
        guard let shaper = shaper else { return NSNull() }
        let hold = shaper.holdDuration(bytes: response[0].intValue, sentAt: response[1].doubleValue, now: response[2].doubleValue)
        return Int((hold * 1_000_000.0).rounded())
    }
    return ["created": shaper != nil, "same": DebugNetworkShaper.shared === shaper, "holds": holds, "lines": lines.with { $0 }] as [String: Any]
}

func observeLinkedZ5tClocks(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "readMetrics": return z5tReadMetrics(input)
    case "shaper": return z5tShaper(input)
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif

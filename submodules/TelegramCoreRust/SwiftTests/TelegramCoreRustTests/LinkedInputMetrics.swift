#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func metricsRead<T>(_ input: Any?) throws -> T {
    guard let value = input as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func metricsOptional(_ value: Any?) -> Any { value ?? NSNull() }

private func metricsMessageId(_ id: Int32) -> MessageId {
    MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7)), namespace: Namespaces.Message.Cloud, id: id)
}

private func metricsEntry(_ fields: [String: Any]) throws -> MessageReadMetricsTracker.VisibleMessageEntry {
    let geometry: [Double] = try metricsRead(fields["geometry"])
    let attribution = try (fields["rank"] as? NSNumber).map { rank in
        try EngineFeedAttribution(recommendation: EngineFeedRecommendation(messageId: metricsMessageId(metricsRead(fields["id"])), id: 5, rank: rank.int32Value), role: .card)
    }
    let ranges = (fields["ranges"] as? [[Double]]).map { $0.map { CGFloat($0[0]) ..< CGFloat($0[1]) } }
    return try MessageReadMetricsTracker.VisibleMessageEntry(messageId: metricsMessageId(metricsRead(fields["id"])), visibleTopPx: CGFloat(geometry[0]),
        visibleBottomPx: CGFloat(geometry[1]), postHeightPx: CGFloat(geometry[2]), viewportHeightPx: CGFloat(geometry[3]),
        attribution: attribution, visibleRanges: ranges)
}

private func metricsValue(_ metric: TelegramMessageReadMetric) -> [String: Any] {
    ["message": metric.messageId.id, "time": metric.timeInViewMs, "active": metric.activeTimeInViewMs,
        "height": metric.heightToViewportRatio, "seen": metric.seenRangeRatio,
        "rank": metricsOptional(metric.attribution?.recommendation.rank), "role": metricsOptional(metric.attribution?.role.rawValue),
        "surface": metricsOptional(metric.surface?.rawValue), "stamped": metric.eventTime != nil]
}

func observeLinkedInputMetrics(_ input: [String: Any]) throws -> Any {
    let surface = (input["surface"] as? String).flatMap(EngineFeedSurface.init(rawValue:))
    var tracker: MessageReadMetricsTracker? = MessageReadMetricsTracker(surface: surface)
    var emitted: [TelegramMessageReadMetric] = []
    let listener = tracker?.completedMetrics.start(next: { emitted.append($0) })
    defer { listener?.dispose() }
    var trace: [[[String: Any]]] = []
    var views = Set<Int64>()
    var total = 0
    let steps: [[String: Any]] = try metricsRead(input["steps"])
    for step in steps {
        var returned: [TelegramMessageReadMetric] = []
        switch try metricsRead(step["op"]) as String {
        case "show":
            let entries: [[String: Any]] = try metricsRead(step["entries"])
            tracker?.updateVisibleMessages(try entries.map(metricsEntry))
            continue
        case "sleep":
            Thread.sleep(forTimeInterval: try metricsRead(step["seconds"]))
            continue
        case "run":
            RunLoop.main.run(until: Date(timeIntervalSinceNow: try metricsRead(step["seconds"])))
        case "activity": tracker?.reportUserActivity()
        case "active": tracker?.setIsActive(try metricsRead(step["value"]))
        case "finalize": tracker?.finalizeAll()
        case "end": returned = tracker?.endAllPhases() ?? []
        case "drop": tracker = nil
        default: throw CocoaError(.featureUnsupported)
        }
        let batch = (emitted + returned).sorted { $0.messageId.id < $1.messageId.id }
        views.formUnion(batch.map(\.id))
        total += batch.count
        trace.append(batch.map(metricsValue))
        emitted = []
    }
    return ["trace": trace, "distinctViews": views.count == total] as [String: Any]
}
#endif

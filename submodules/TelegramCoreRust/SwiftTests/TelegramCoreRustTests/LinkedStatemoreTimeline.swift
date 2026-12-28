#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func timelineRecordStep(_ step: [Any], record: inout LaunchSyncTimelineRecord) throws -> Any? {
    let name = step[0] as! String
    let time = (step.count > 1 ? (step[1] as? NSNumber)?.doubleValue : nil) ?? 0
    switch name {
    case "mark":
        return record.mark(LaunchSyncMilestone(rawValue: step[2] as! String)!, at: time).map { $0 as Any } ?? NSNull()
    case "queued":
        return record.notePollQueued(at: time)
    case "answered":
        return record.notePollAnswered(at: time).map { $0 as Any } ?? NSNull()
    case "state":
        return record.noteNetworkState(step[2] as! String, at: time).map { $0 as Any } ?? NSNull()
    case "updating":
        return record.noteChatListUpdating(step[2] as! Bool, at: time).map { $0 as Any } ?? NSNull()
    case "chain":
        return record.noteChainStart(LaunchSyncChainCause(rawValue: step[2] as! String)!, at: time)
    case "path":
        record.setPath(step[2] as! String)
        return nil
    case "count":
        record.startCountingRequests()
        return nil
    case "request":
        record.noteRequest(method: step[2] as! String)
        return nil
    case "summary":
        return record.summaryLine()
    case "kept":
        return [record.polls.map { [$0.queued, $0.answered.map { $0 as Any } ?? NSNull()] as [Any] }, record.networkStates,
            record.chatListUpdating, record.chainStarts.map(\.rawValue), record.processStartMilliseconds] as [Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func timelineShape(_ record: LaunchSyncTimelineRecord) -> [String: Any] {
    let summary = record.summaryLine()
    let head = summary.components(separatedBy: " marks=")[0]
    return ["label": record.label, "head": head, "marks": record.marks.keys.map(\.rawValue).sorted(),
        "polls": record.polls.map { $0.answered != nil }, "states": record.networkStates, "updating": record.chatListUpdating,
        "chains": record.chainStarts.map(\.rawValue)]
}

func observeLinkedStatemoreTimeline(_ input: [String: Any]) throws -> Any {
    if let steps = input["steps"] as? [[Any]] {
        var record = LaunchSyncTimelineRecord(label: input["label"] as! String, processStart: (input["start"] as! NSNumber).doubleValue)
        var results: [Any] = []
        for step in steps {
            if let value = try timelineRecordStep(step, record: &record) {
                results.append(value)
            }
        }
        return ["results": results]
    }
    let _ = contractLogger
    var result: [String: Any] = [:]
    let id = (input["account"] as! NSNumber).int64Value
    let accountId = AccountRecordId(rawValue: id)
    let timeline = LaunchSyncTimeline.forAccount(id: accountId.int64)
    launchSyncMark(accountId: accountId, .primaryReady)
    let first = timelineShape(timeline.record)
    launchSyncMark(accountId: accountId, .accountsPublished)
    result["marked"] = [first, timelineShape(LaunchSyncTimeline.forAccount(id: id).record)]
    result["same"] = [LaunchSyncTimeline.forAccount(id: id) === timeline, LaunchSyncTimeline.forAccount(id: id + 1) === timeline]
    result["applies"] = [LaunchSyncTimeline.applies(supplementary: false), LaunchSyncTimeline.applies(supplementary: true)]
    timeline.setPath("core")
    timeline.noteRequest(method: "early")
    timeline.startCountingRequests()
    timeline.notePollAnswered()
    timeline.notePollQueued()
    timeline.noteRequest(method: "updates.getDifference")
    timeline.notePollAnswered()
    timeline.notePollAnswered()
    timeline.noteNetworkState("connecting")
    timeline.noteNetworkState("connecting")
    timeline.noteChatListUpdating(true)
    timeline.noteChatListUpdating(true)
    timeline.noteChainStart(.launch)
    timeline.mark(.idle)
    result["before"] = timelineShape(timeline.record)
    timeline.noteNetworkState("online")
    timeline.noteRequest(method: "late")
    timeline.notePollQueued()
    result["after"] = timelineShape(timeline.record)
    let started = launchSyncProcessStartTime()
    result["processStarted"] = started.map { $0 > 1_000_000_000 && $0 <= Date().timeIntervalSince1970 } ?? false
    result["label"] = timeline.record.label == "\(id)"
    return result
}
#endif

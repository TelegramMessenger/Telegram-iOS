import XCTest
@testable import TelegramCore

private typealias CalendarInput = [String: Any]

private func calendarPage(_ page: CalendarInput) -> SparseCalendarPagingState.Page {
    let peer = EnginePeer.Id(Int64(page["peer"] as! String)!)
    var days: [Int32: SparseMessageCalendar.Entry] = [:]
    for row in page["days"] as? [[Int32]] ?? [] {
        days[row[0]] = .init(message: .init(
            stableId: 1, stableVersion: 0, id: .init(peerId: peer, namespace: 0, id: 1), globallyUniqueId: nil,
            groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: row[1], flags: [], tags: [], globalTags: [],
            localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [],
            peers: .init(), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:],
            associatedThreadInfo: nil, associatedStories: [:]
        ), count: Int(row[2]))
    }
    let bounds = (page["bounds"] as? [Int32]).map { SparseCalendarPeerBounds(minDate: $0[0], count: $0[1]) }
    return .init(peerId: peer, messagesByDay: days, nextOffset: page["next"] as? Int32, bounds: bounds)
}

final class CalendarTests: XCTestCase {
    func testCalendarPaging() throws {
        try replay("sparse-calendar", evaluate: observeCalendarPaging)
    }

    func observeCalendarPaging(_ x: [String: Any]) throws -> Any {
        func peers(_ input: CalendarInput) -> [EnginePeer.Id] { (input["peers"] as! [String]).map { EnginePeer.Id(Int64($0)!) } }
        var state = SparseCalendarPagingState(mainPeerId: EnginePeer.Id(Int64(x["main"] as! String)!))
        for step in x["steps"] as! [CalendarInput] {
            if let range = step["remove"] as? [Int32] {
                state.removeMessages(minTimestamp: range[0], maxTimestamp: range[1])
            } else {
                state.apply(peerIds: peers(step), pages: (step["pages"] as! [CalendarInput]).map(calendarPage))
            }
        }
        let requests: [[Any]] = state.requests(peerIds: peers(x)).map { [String($0.peerId.toInt64()), $0.offset] }
        let cursors: [[Any]] = state.cursors.map { [String($0.peerId.toInt64()), $0.nextOffset.map { $0 as Any } ?? NSNull()] }
        let days: [[Any]] = state.messagesByDay.sorted { $0.key < $1.key }.map { [$0.key, $0.value.message.timestamp, $0.value.count] }
        return ["loaded": state.hasLoaded, "more": state.hasMore, "min": state.minTimestamp.map { $0 as Any } ?? NSNull(), "requests": requests, "cursors": cursors, "days": days] as [String: Any]
    }
}

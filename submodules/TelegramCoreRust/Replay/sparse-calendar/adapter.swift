typealias PeerId = Int64

enum SparseMessageCalendar {
    struct Entry {
        struct Message {
            let timestamp: Int32
            var index: Int32 { timestamp }
        }
        let message: Message
        let count: Int
    }
}

private typealias CalendarInput = [String: Any]

private func calendarPage(_ page: CalendarInput) -> SparseCalendarPagingState.Page {
    let peer = Int64(page["peer"] as! String)!
    var days: [Int32: SparseMessageCalendar.Entry] = [:]
    for row in page["days"] as? [[Int32]] ?? [] {
        days[row[0]] = .init(message: .init(timestamp: row[1]), count: Int(row[2]))
    }
    let bounds = (page["bounds"] as? [Int32]).map { SparseCalendarPeerBounds(minDate: $0[0], count: $0[1]) }
    return .init(peerId: peer, messagesByDay: days, nextOffset: page["next"] as? Int32, bounds: bounds)
}

func run(_ x: [String: Any]) -> Any {
    func peers(_ input: CalendarInput) -> [PeerId] { (input["peers"] as! [String]).map { Int64($0)! } }
    var state = SparseCalendarPagingState(mainPeerId: Int64(x["main"] as! String)!)
    for step in x["steps"] as! [CalendarInput] {
        if let range = step["remove"] as? [Int32] {
            state.removeMessages(minTimestamp: range[0], maxTimestamp: range[1])
        } else {
            state.apply(peerIds: peers(step), pages: (step["pages"] as! [CalendarInput]).map(calendarPage))
        }
    }
    let requests: [[Any]] = state.requests(peerIds: peers(x)).map { [String($0.peerId), $0.offset] }
    let cursors: [[Any]] = state.cursors.map { [String($0.peerId), $0.nextOffset.map { $0 as Any } ?? NSNull()] }
    let days: [[Any]] = state.messagesByDay.sorted { $0.key < $1.key }.map { [$0.key, $0.value.message.timestamp, $0.value.count] }
    return ["loaded": state.hasLoaded, "more": state.hasMore, "min": state.minTimestamp.map { $0 as Any } ?? NSNull(), "requests": requests, "cursors": cursors, "days": days] as [String: Any]
}

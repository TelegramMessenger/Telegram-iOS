import Foundation

public enum MessageHistoryInput: Equatable, Hashable {
    public struct Tagged: Equatable, Hashable {
        public var tag: MessageTags
        public var appendMessagesFromTheSameGroup: Bool
        
        public init(tag: MessageTags, appendMessagesFromTheSameGroup: Bool) {
            self.tag = tag
            self.appendMessagesFromTheSameGroup = appendMessagesFromTheSameGroup
        }
    }
    
    public struct CustomTagged: Equatable, Hashable {
        public var tag: MemoryBuffer
        public var regularTag: MessageTags?
        
        public init(tag: MemoryBuffer, regularTag: MessageTags?) {
            self.tag = tag
            self.regularTag = regularTag
        }
    }
    
    public enum TagInfo: Equatable, Hashable {
        case tag(Tagged)
        case customTag(CustomTagged)
    }
    
    case automatic(threadId: Int64?, tagInfo: TagInfo?)
    case external(MessageHistoryViewExternalInput, MessageTags?)
    
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .automatic:
            hasher.combine(1)
        case .external:
            hasher.combine(2)
        }
    }
}

private extension MessageHistoryInput {
    func fetch(postbox: PostboxImpl, peerId: PeerId, namespace: MessageId.Namespace, from fromIndex: MessageIndex, includeFrom: Bool, to toIndex: MessageIndex, ignoreMessagesInTimestampRange: ClosedRange<Int32>?, ignoreMessageIds: Set<MessageId>, limit: Int) -> [IntermediateMessage] {
        switch self {
        case let .automatic(threadId, tagInfo):
            var tag: MessageTags?
            var customTag: MemoryBuffer?
            if let tagInfo {
                switch tagInfo {
                case let .tag(value):
                    tag = value.tag
                case let .customTag(value):
                    customTag = value.tag
                    tag = value.regularTag
                }
            }
            
            var shouldAddFromSameGroup = false
            if let tagInfo {
                switch tagInfo {
                case let .tag(value):
                    shouldAddFromSameGroup = value.appendMessagesFromTheSameGroup
                case .customTag:
                    shouldAddFromSameGroup = true
                }
            }
            
            var items = postbox.messageHistoryTable.fetch(peerId: peerId, namespace: namespace, tag: tag, customTag: customTag, threadId: threadId, from: fromIndex, includeFrom: includeFrom || shouldAddFromSameGroup, to: toIndex, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, limit: limit)
            
            if shouldAddFromSameGroup {
                enum Direction {
                    case lowToHigh
                    case highToLow
                }
                func processItem(index: Int, direction: Direction) {
                    guard let _ = items[index].groupInfo else {
                        return
                    }
                    if var group = postbox.messageHistoryTable.getMessageGroup(at: items[index].index, limit: 20), group.count > 1 {
                        switch direction {
                        case .lowToHigh:
                            group = group.filter { item in
                                if includeFrom {
                                    return item.index >= fromIndex && item.index < toIndex
                                } else {
                                    return item.index > fromIndex && item.index < toIndex
                                }
                            }
                        case .highToLow:
                            group = group.filter { item in
                                if includeFrom {
                                    return item.index > toIndex && item.index <= fromIndex
                                } else {
                                    return item.index > toIndex && item.index < fromIndex
                                }
                            }
                        }
                        
                        items.remove(at: index)
                        var insertIndex = index
                        for item in group {
                            if !items.contains(where: { $0.id == item.id }) {
                                items.insert(item, at: insertIndex)
                                insertIndex += 1
                            }
                        }
                        
                        switch direction {
                        case .lowToHigh:
                            items.sort(by: { $0.index < $1.index })
                        case .highToLow:
                            items.sort(by: { $0.index > $1.index })
                        }
                        assert(Set(items.map({ $0.stableId })).count == items.count)
                        
                        if items.count > limit {
                            let overLimit = items.count - limit
                            switch direction {
                            case .lowToHigh:
                                items.removeFirst(overLimit)
                            case .highToLow:
                                items.removeLast(overLimit)
                            }
                        }
                    }
                }
                if fromIndex < toIndex {
                    for i in 0 ..< items.count {
                        processItem(index: i, direction: .lowToHigh)
                    }
                    items = items.filter { item in
                        if includeFrom {
                            return item.index >= fromIndex && item.index < toIndex
                        } else {
                            return item.index > fromIndex && item.index < toIndex
                        }
                    }
                } else {
                    for i in (0 ..< items.count).reversed() {
                        processItem(index: i, direction: .highToLow)
                    }
                    items = items.filter { item in
                        if includeFrom {
                            return item.index > toIndex && item.index <= fromIndex
                        } else {
                            return item.index > toIndex && item.index < fromIndex
                        }
                    }
                }
            }
            return items
        case let .external(input, tag):
            switch input.content {
            case let .thread(peerId, id, _):
                return postbox.messageHistoryTable.fetch(peerId: peerId, namespace: namespace, tag: tag, customTag: nil, threadId: id, from: fromIndex, includeFrom: includeFrom, to: toIndex, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, limit: limit)
            case let .messages(allIndices, _, _):
                if allIndices.isEmpty {
                    return []
                }
                var indices: [MessageIndex] = []
                var startIndex = fromIndex
                var localIncludeFrom = includeFrom
                while true {
                    var sliceIndices: [MessageIndex] = []
                    if fromIndex < toIndex {
                        for i in 0 ..< allIndices.count {
                            var matches = false
                            if localIncludeFrom {
                                if allIndices[i] >= startIndex {
                                    matches = true
                                }
                            } else {
                                if allIndices[i] > startIndex {
                                    matches = true
                                }
                            }
                            if matches {
                                for j in i ..< min(i + limit, allIndices.count) {
                                    sliceIndices.append(allIndices[j])
                                }
                                break
                            }
                        }
                    } else {
                        for i in (0 ..< allIndices.count).reversed() {
                            var matches = false
                            if localIncludeFrom {
                                if allIndices[i] <= startIndex {
                                    matches = true
                                }
                            } else {
                                if allIndices[i] < startIndex {
                                    matches = true
                                }
                            }
                            if matches {
                                for j in (max(i - limit + 1, 0) ... i).reversed() {
                                    sliceIndices.append(allIndices[j])
                                }
                                break
                            }
                        }
                    }
                    if sliceIndices.isEmpty {
                        break
                    }
                    startIndex = sliceIndices[sliceIndices.count - 1]
                    localIncludeFrom = false
                    
                    for index in sliceIndices {
                        if let ignoreMessagesInTimestampRange = ignoreMessagesInTimestampRange {
                            if ignoreMessagesInTimestampRange.contains(index.timestamp) {
                                continue
                            }
                        }
                        if !ignoreMessageIds.isEmpty && ignoreMessageIds.contains(index.id) {
                            continue
                        }
                        indices.append(index)
                    }
                    if indices.count >= limit {
                        break
                    }
                }
                var result: [IntermediateMessage] = []
                if fromIndex < toIndex {
                    assert(indices.sorted() == indices)
                } else {
                    assert(indices.sorted().reversed() == indices)
                }
                for index in indices {
                    if fromIndex < toIndex {
                        if index < fromIndex || index > toIndex {
                            continue
                        }
                    } else {
                        if index < toIndex || index > fromIndex {
                            continue
                        }
                    }
                    if let message = postbox.messageHistoryTable.getMessage(index) {
                        result.append(message)
                    } else {
                        assertionFailure()
                    }
                }
                return result
            }
        }
    }
    
    func getMessageCountInRange(postbox: PostboxImpl, peerId: PeerId, namespace: MessageId.Namespace, lowerBound: MessageIndex, upperBound: MessageIndex) -> Int {
        switch self {
        case let .automatic(threadId, tagInfo):
            if let tagInfo {
                if case let .tag(automatic) = tagInfo {
                    if let threadId = threadId {
                        return postbox.messageHistoryThreadTagsTable.getMessageCountInRange(tag: automatic.tag, threadId: threadId, peerId: peerId, namespace: namespace, lowerBound: lowerBound, upperBound: upperBound)
                    } else {
                        return postbox.messageHistoryTagsTable.getMessageCountInRange(tag: automatic.tag, peerId: peerId, namespace: namespace, lowerBound: lowerBound, upperBound: upperBound)
                    }
                } else if case let .customTag(customTagged) = tagInfo {
                    if let regularTag = customTagged.regularTag {
                        return postbox.messageCustomTagWithTagTable.getMessageCountInRange(threadId: threadId, tag: customTagged.tag, regularTag: regularTag.rawValue, peerId: peerId, namespace: namespace, lowerBound: lowerBound, upperBound: upperBound)
                    } else {
                        // Count should not be required in custom tagged views
                        assertionFailure()
                        return 0
                    }
                } else {
                    assertionFailure()
                    return 0
                }
            } else {
                if let threadId = threadId {
                    return postbox.messageHistoryThreadsTable.getMessageCountInRange(threadId: threadId, peerId: peerId, namespace: namespace, lowerBound: lowerBound, upperBound: upperBound)
                } else {
                    return postbox.messageHistoryTable.getMessageCountInRange(peerId: peerId, namespace: namespace, tag: nil, lowerBound: lowerBound, upperBound: upperBound)
                }
            }
        case .external:
            return 0
        }
    }
}

public struct PeerIdAndNamespace: Hashable {
    public let peerId: PeerId
    public let namespace: MessageId.Namespace
    
    public init(peerId: PeerId, namespace: MessageId.Namespace) {
        self.peerId = peerId
        self.namespace = namespace
    }
}

private func canContainHoles(_ peerIdAndNamespace: PeerIdAndNamespace, input: MessageHistoryInput, seedConfiguration: SeedConfiguration) -> Bool {
    switch input {
    case .automatic:
        guard let messageNamespaces = seedConfiguration.messageHoles[peerIdAndNamespace.peerId.namespace] else {
            return false
        }
        return messageNamespaces[peerIdAndNamespace.namespace] != nil
    case let .external(data, _):
        switch data.content {
        case .thread:
            return true
        case .messages:
            return false
        }
    }
}

private struct MessageMonthIndex: Equatable {
    let year: Int32
    let month: Int32
    
    var timestamp: Int32 {
        var timeinfo = tm()
        timeinfo.tm_year = self.year
        timeinfo.tm_mon = self.month
        return Int32(timegm(&timeinfo))
    }
    
    init(year: Int32, month: Int32) {
        self.year = year
        self.month = month
    }
    
    init(timestamp: Int32) {
        var t = Int(timestamp)
        var timeinfo = tm()
        gmtime_r(&t, &timeinfo)
        self.year = timeinfo.tm_year
        self.month = timeinfo.tm_mon
    }
    
    var successor: MessageMonthIndex {
        if self.month == 11 {
            return MessageMonthIndex(year: self.year + 1, month: 0)
        } else {
            return MessageMonthIndex(year: self.year, month: self.month + 1)
        }
    }
    
    var predecessor: MessageMonthIndex {
        if self.month == 0 {
            return MessageMonthIndex(year: self.year - 1, month: 11)
        } else {
            return MessageMonthIndex(year: self.year, month: self.month - 1)
        }
    }
}

private func monthUpperBoundIndex(peerId: PeerId, namespace: MessageId.Namespace, index: MessageMonthIndex) -> MessageIndex {
    return MessageIndex(id: MessageId(peerId: peerId, namespace: namespace, id: 0), timestamp: index.successor.timestamp)
}

enum HistoryViewAnchor {
    case upperBound
    case lowerBound
    case index(MessageIndex)
    
    func isLower(than otherIndex: MessageIndex, peerId: PeerId, namespace: MessageId.Namespace) -> Bool {
        switch self {
            case .upperBound:
                return false
            case .lowerBound:
                return true
            case let .index(index):
                return index.withPeerId(peerId).withNamespace(namespace) < otherIndex.withPeerId(peerId).withNamespace(namespace)
        }
    }
    
    func internal_isLower(than otherIndex: MessageIndex) -> Bool {
        switch self {
            case .upperBound:
                return false
            case .lowerBound:
                return true
            case let .index(index):
                return index < otherIndex
        }
    }
    
    func isEqualOrLower(than otherIndex: MessageIndex, peerId: PeerId, namespace: MessageId.Namespace) -> Bool {
        switch self {
            case .upperBound:
                return false
            case .lowerBound:
                return true
            case let .index(index):
                return index.withPeerId(peerId).withNamespace(namespace) <= otherIndex.withPeerId(peerId).withNamespace(namespace)
        }
    }
    
    func isGreater(than otherIndex: MessageIndex, peerId: PeerId, namespace: MessageId.Namespace) -> Bool {
        switch self {
            case .upperBound:
                return true
            case .lowerBound:
                return false
            case let .index(index):
                return index.withPeerId(peerId).withNamespace(namespace) > otherIndex.withPeerId(peerId).withNamespace(namespace)
        }
    }
    
    func isEqualOrGreater(than otherIndex: MessageIndex, peerId: PeerId, namespace: MessageId.Namespace) -> Bool {
        switch self {
            case .upperBound:
                return true
            case .lowerBound:
                return false
            case let .index(index):
                return index.withPeerId(peerId).withNamespace(namespace) >= otherIndex.withPeerId(peerId).withNamespace(namespace)
        }
    }
    
    func internal_isGreater(than otherIndex: MessageIndex) -> Bool {
        switch self {
            case .upperBound:
                return true
            case .lowerBound:
                return false
            case let .index(index):
                return index > otherIndex
        }
    }
}

private func binaryInsertionIndex(_ inputArr: [MutableMessageHistoryEntry], searchItem: HistoryViewAnchor, peerId: PeerId, namespace: MessageId.Namespace) -> Int {
    var lo = 0
    var hi = inputArr.count - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        let value = inputArr[mid]
        if searchItem.isGreater(than: value.index, peerId: peerId, namespace: namespace) {
            lo = mid + 1
        } else if searchItem.isLower(than: value.index, peerId: peerId, namespace: namespace) {
            hi = mid - 1
        } else {
            return mid
        }
    }
    return lo
}

func binaryIndexOrLower(_ inputArr: [MessageHistoryEntry], _ searchItem: HistoryViewAnchor, peerId: PeerId, namespace: MessageId.Namespace) -> Int {
    var lo = 0
    var hi = inputArr.count - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        if searchItem.isGreater(than: inputArr[mid].index, peerId: peerId, namespace: namespace) {
            lo = mid + 1
        } else if searchItem.isLower(than: inputArr[mid].index, peerId: peerId, namespace: namespace) {
            hi = mid - 1
        } else {
            return mid
        }
    }
    return hi
}

func binaryIndexOrLower(_ inputArr: [MessageHistoryEntry], _ searchItem: HistoryViewAnchor) -> Int {
    var lo = 0
    var hi = inputArr.count - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        if searchItem.internal_isGreater(than: inputArr[mid].index) {
            lo = mid + 1
        } else if searchItem.internal_isLower(than: inputArr[mid].index) {
            hi = mid - 1
        } else {
            return mid
        }
    }
    return hi
}

func binaryIndexOrLower(_ inputArr: [MessageHistoryMessageEntry], _ searchItem: HistoryViewAnchor, peerId: PeerId, namespace: MessageId.Namespace) -> Int {
    var lo = 0
    var hi = inputArr.count - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        if searchItem.isGreater(than: inputArr[mid].message.index, peerId: peerId, namespace: namespace) {
            lo = mid + 1
        } else if searchItem.isLower(than: inputArr[mid].message.index, peerId: peerId, namespace: namespace) {
            hi = mid - 1
        } else {
            return mid
        }
    }
    return hi
}

func binaryIndexOrLower(_ inputArr: [MutableMessageHistoryEntry], _ searchItem: HistoryViewAnchor) -> Int {
    var lo = 0
    var hi = inputArr.count - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        if searchItem.internal_isGreater(than: inputArr[mid].index) {
            lo = mid + 1
        } else if searchItem.internal_isLower(than: inputArr[mid].index) {
            hi = mid - 1
        } else {
            return mid
        }
    }
    return hi
}

func binaryIndexOrLower(_ inputArr: [MessageHistoryMessageEntry], _ searchItem: HistoryViewAnchor) -> Int {
    var lo = 0
    var hi = inputArr.count - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        if searchItem.internal_isGreater(than: inputArr[mid].message.index) {
            lo = mid + 1
        } else if searchItem.internal_isLower(than: inputArr[mid].message.index) {
            hi = mid - 1
        } else {
            return mid
        }
    }
    return hi
}

private func binaryIndexOrLower(_ inputArr: [MutableMessageHistoryEntry], _ searchItem: HistoryViewAnchor, peerId: PeerId, namespace: MessageId.Namespace) -> Int {
    var lo = 0
    var hi = inputArr.count - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        if searchItem.isGreater(than: inputArr[mid].index, peerId: peerId, namespace: namespace) {
            lo = mid + 1
        } else if searchItem.isLower(than: inputArr[mid].index, peerId: peerId, namespace: namespace) {
            hi = mid - 1
        } else {
            return mid
        }
    }
    return hi
}

private func sampleEntries(orderedEntriesBySpace: [PeerIdAndNamespace: OrderedHistoryViewEntries], anchor: HistoryViewAnchor, halfLimit: Int) -> (lowerOrAtAnchor: [(PeerIdAndNamespace, Int)], higherThanAnchor: [(PeerIdAndNamespace, Int)]) {
    var previousAnchorIndices: [PeerIdAndNamespace: Int] = [:]
    var nextAnchorIndices: [PeerIdAndNamespace: Int] = [:]
    for (space, items) in orderedEntriesBySpace {
        previousAnchorIndices[space] = items.lowerOrAtAnchor.count - 1
        nextAnchorIndices[space] = 0
    }
    
    var backwardsResult: [(PeerIdAndNamespace, Int)] = []
    var result: [(PeerIdAndNamespace, Int)] = []
    
    while true {
        var minSpace: PeerIdAndNamespace?
        for (space, value) in previousAnchorIndices {
            if value != -1 {
                if let minSpaceValue = minSpace {
                    if orderedEntriesBySpace[space]!.lowerOrAtAnchor[value].index > orderedEntriesBySpace[minSpaceValue]!.lowerOrAtAnchor[previousAnchorIndices[minSpaceValue]!].index {
                        minSpace = space
                    }
                } else {
                    minSpace = space
                }
            }
        }
        if let minSpace = minSpace {
            backwardsResult.append((minSpace, previousAnchorIndices[minSpace]!))
            previousAnchorIndices[minSpace]! -= 1
            if backwardsResult.count == halfLimit {
                break
            }
        }
        
        if minSpace == nil {
            break
        }
    }
    
    while true {
        var maxSpace: PeerIdAndNamespace?
        for (space, value) in nextAnchorIndices {
            if value != orderedEntriesBySpace[space]!.higherThanAnchor.count {
                if let maxSpaceValue = maxSpace {
                    if orderedEntriesBySpace[space]!.higherThanAnchor[value].index < orderedEntriesBySpace[maxSpaceValue]!.higherThanAnchor[nextAnchorIndices[maxSpaceValue]!].index {
                        maxSpace = space
                    }
                } else {
                    maxSpace = space
                }
            }
        }
        if let maxSpace = maxSpace {
            result.append((maxSpace, nextAnchorIndices[maxSpace]!))
            nextAnchorIndices[maxSpace]! += 1
            if result.count == halfLimit {
                break
            }
        }
        
        if maxSpace == nil {
            break
        }
    }
    return (backwardsResult.reversed(), result)
}

struct SampledHistoryViewHole: Equatable {
    let peerId: PeerId
    let namespace: MessageId.Namespace
    let tag: MessageTags?
    let customTag: MemoryBuffer?
    let threadId: Int64?
    let indices: IndexSet
    let startId: MessageId.Id
    let endId: MessageId.Id?
    
    init(peerId: PeerId, namespace: MessageId.Namespace, tag: MessageTags?, customTag: MemoryBuffer?, threadId: Int64?, indices: IndexSet, startId: MessageId.Id, endId: MessageId.Id?) {
        self.peerId = peerId
        self.namespace = namespace
        self.tag = tag
        self.customTag = customTag
        self.threadId = threadId
        self.indices = indices
        self.startId = startId
        self.endId = endId
    }
}

private func isIndex(index: MessageIndex, closerTo anchor: HistoryViewAnchor, than other: MessageIndex) -> Bool {
    if index.timestamp != other.timestamp {
        let anchorTimestamp: Int32
        switch anchor {
            case .lowerBound:
                anchorTimestamp = 0
            case .upperBound:
                anchorTimestamp = Int32.max
            case let .index(index):
                anchorTimestamp = index.timestamp
        }
        if abs(anchorTimestamp - index.timestamp) < abs(anchorTimestamp - other.timestamp) {
            return true
        } else {
            return false
        }
    } else if index.id.peerId == other.id.peerId {
        if index.id.namespace == other.id.namespace {
            let anchorId: Int32
            switch anchor {
                case .lowerBound:
                    anchorId = 0
                case .upperBound:
                    anchorId = Int32.max
                case let .index(index):
                    anchorId = index.id.id
            }
            if abs(anchorId - index.id.id) < abs(anchorId - other.id.id) {
                return true
            } else {
                return false
            }
        } else {
            return index.id.namespace < other.id.namespace
        }
    } else {
        return index.id.peerId.toInt64() < other.id.peerId.toInt64()
    }
}

private func sampleHoleRanges(input: MessageHistoryInput, orderedEntriesBySpace: [PeerIdAndNamespace: OrderedHistoryViewEntries], holes: HistoryViewHoles, anchor: HistoryViewAnchor, halfLimit: Int, seedConfiguration: SeedConfiguration) -> (clipRanges: [ClosedRange<MessageIndex>], sampledHole: SampledHistoryViewHole?) {
    var clipRanges: [ClosedRange<MessageIndex>] = []
    var sampledHole: (distanceFromAnchor: Int?, hole: SampledHistoryViewHole)?
    
    var tag: MessageTags?
    var customTag: MemoryBuffer?
    var threadId: Int64?
    switch input {
    case let .automatic(threadIdValue, tagInfo):
        if let tagInfo {
            switch tagInfo {
            case let .tag(value):
                tag = value.tag
            case let .customTag(value):
                customTag = value.tag
                tag = value.regularTag
            }
        }
        threadId = threadIdValue
    case let .external(value, _):
        switch value.content {
        case let .thread(_, id, _):
            threadId = id
        case .messages:
            threadId = nil
        }
    }
    
    for (space, indices) in holes.holesBySpace {
        if indices.isEmpty {
            continue
        }
        switch input {
        case .automatic:
            assert(canContainHoles(space, input: input, seedConfiguration: seedConfiguration))
        case let .external(data, _):
            switch data.content {
            case .thread:
                assert(canContainHoles(space, input: input, seedConfiguration: seedConfiguration))
            case .messages:
                break
            }
        }
        switch anchor {
        case .lowerBound, .upperBound:
            break
        case let .index(index):
            if index.id.peerId == space.peerId && index.id.namespace == space.namespace {
                if indices.contains(Int(index.id.id)) {
                    return ([MessageIndex.absoluteLowerBound() ... MessageIndex.absoluteUpperBound()], SampledHistoryViewHole(peerId: space.peerId, namespace: space.namespace, tag: tag, customTag: customTag, threadId: threadId, indices: indices, startId: index.id.id, endId: nil))
                } else {
                    //print("\(indices.rangeView.map({ $0 })) do not contain \(index.id.id)")
                }
            }
        }
        guard let items = orderedEntriesBySpace[space], (!items.lowerOrAtAnchor.isEmpty || !items.higherThanAnchor.isEmpty) else {
            let holeBounds: (startId: MessageId.Id, endId: MessageId.Id)
            switch anchor {
            case .lowerBound:
                holeBounds = (1, Int32.max - 1)
            case .upperBound, .index:
                holeBounds = (Int32.max - 1, 1)
            }
            
            if case let .index(index) = anchor, index.id.peerId == space.peerId {
                return ([MessageIndex.absoluteLowerBound() ... MessageIndex.absoluteUpperBound()], SampledHistoryViewHole(peerId: space.peerId, namespace: space.namespace, tag: tag, customTag: customTag, threadId: threadId, indices: indices, startId: holeBounds.startId, endId: holeBounds.endId))
            } else {
                sampledHole = (nil, SampledHistoryViewHole(peerId: space.peerId, namespace: space.namespace, tag: tag, customTag: customTag, threadId: threadId, indices: indices, startId: holeBounds.startId, endId: holeBounds.endId))
                continue
            }
        }
        
        var lowerOrAtAnchorHole: (distanceFromAnchor: Int, hole: SampledHistoryViewHole)?
        
        for i in (-1 ..< items.lowerOrAtAnchor.count).reversed() {
            let startingMessageId: MessageId.Id
            if items.higherThanAnchor.isEmpty {
                startingMessageId = Int32.max - 1
            } else {
                startingMessageId = items.higherThanAnchor[0].index.id.id
            }
            let currentMessageId: MessageId.Id
            if i == -1 {
                if items.lowerOrAtAnchor.count >= halfLimit {
                    break
                }
                currentMessageId = 1
            } else {
                currentMessageId = items.lowerOrAtAnchor[i].index.id.id
            }
            let range: ClosedRange<Int>
            if currentMessageId <= startingMessageId {
                range = Int(currentMessageId) ... Int(startingMessageId)
            } else {
                assertionFailure()
                range = Int(startingMessageId) ... Int(currentMessageId)
            }
            if indices.intersects(integersIn: range) {
                let holeStartIndex: Int
                if let value = indices.integerLessThanOrEqualTo(Int(startingMessageId)) {
                    holeStartIndex = value
                } else {
                    holeStartIndex = indices[indices.endIndex]
                }
                
                lowerOrAtAnchorHole = (items.lowerOrAtAnchor.count - i, SampledHistoryViewHole(peerId: space.peerId, namespace: space.namespace, tag: tag, customTag: customTag, threadId: threadId, indices: indices, startId: Int32(holeStartIndex), endId: 1))
                
                if i == -1 {
                    if items.lowerOrAtAnchor.count == 0 {
                        if items.higherThanAnchor.count == 0 {
                            clipRanges.append(MessageIndex.absoluteLowerBound() ... MessageIndex.absoluteUpperBound())
                        } else {
                            let clipIndex = items.higherThanAnchor[0].index.peerLocalPredecessor()
                            clipRanges.append(MessageIndex.absoluteLowerBound() ... clipIndex)
                        }
                    } else {
                        let clipIndex = items.lowerOrAtAnchor[0].index.peerLocalPredecessor()
                        clipRanges.append(MessageIndex.absoluteLowerBound() ... clipIndex)
                    }
                } else {
                    if i == items.lowerOrAtAnchor.count - 1 {
                        if items.higherThanAnchor.count == 0 {
                            clipRanges.append(MessageIndex.absoluteLowerBound() ... MessageIndex.absoluteUpperBound())
                        } else {
                            let clipIndex = items.higherThanAnchor[0].index.peerLocalPredecessor()
                            clipRanges.append(MessageIndex.absoluteLowerBound() ... clipIndex)
                        }
                    } else {
                        let clipIndex: MessageIndex
                        if indices.contains(Int(items.lowerOrAtAnchor[i + 1].index.id.id)) {
                            clipIndex = items.lowerOrAtAnchor[i + 1].index
                        } else {
                            clipIndex = items.lowerOrAtAnchor[i + 1].index.peerLocalPredecessor()
                        }
                        clipRanges.append(MessageIndex.absoluteLowerBound() ... clipIndex)
                    }
                }
                break
            }
        }
        
        var higherThanAnchorHole: (distanceFromAnchor: Int, hole: SampledHistoryViewHole)?
        
        for i in (0 ..< items.higherThanAnchor.count + 1) {
            let startingMessageId: MessageId.Id
            if items.lowerOrAtAnchor.isEmpty {
                startingMessageId = 1
            } else {
                startingMessageId = items.lowerOrAtAnchor[items.lowerOrAtAnchor.count - 1].index.id.id
            }
            let currentMessageId: MessageId.Id
            if i == items.higherThanAnchor.count {
                if items.higherThanAnchor.count >= halfLimit {
                    break
                }
                currentMessageId = Int32.max - 1
            } else {
                currentMessageId = items.higherThanAnchor[i].index.id.id
            }
            let range: ClosedRange<Int>
            if startingMessageId <= currentMessageId {
                range = Int(startingMessageId) ... Int(currentMessageId)
            } else {
                assertionFailure()
                range = Int(currentMessageId) ... Int(startingMessageId)
            }
            if indices.intersects(integersIn: range) {
                let holeStartIndex: Int
                if let value = indices.integerGreaterThanOrEqualTo(Int(startingMessageId)) {
                    holeStartIndex = value
                } else {
                    holeStartIndex = indices[indices.startIndex]
                }
                
                if tag == nil && space.namespace == 0 {
                    assert(true)
                }
                
                higherThanAnchorHole = (i, SampledHistoryViewHole(peerId: space.peerId, namespace: space.namespace, tag: tag, customTag: customTag, threadId: threadId, indices: indices, startId: Int32(holeStartIndex), endId: Int32.max - 1))
                
                if i == items.higherThanAnchor.count {
                    if items.higherThanAnchor.count == 0 {
                        if items.lowerOrAtAnchor.count == 0 {
                            clipRanges.append(MessageIndex.absoluteLowerBound() ... MessageIndex.absoluteUpperBound())
                        } else {
                            let clipIndex = items.lowerOrAtAnchor[items.lowerOrAtAnchor.count - 1].index.peerLocalSuccessor()
                            clipRanges.append(clipIndex ... MessageIndex.absoluteUpperBound())
                        }
                    } else {
                        let clipIndex = items.higherThanAnchor[items.higherThanAnchor.count - 1].index.peerLocalSuccessor()
                        clipRanges.append(clipIndex ... MessageIndex.absoluteUpperBound())
                    }
                } else {
                    if i == 0 {
                        if items.lowerOrAtAnchor.count == 0 {
                            clipRanges.append(MessageIndex.absoluteLowerBound() ... MessageIndex.absoluteUpperBound())
                        } else {
                            let clipIndex = items.lowerOrAtAnchor[items.lowerOrAtAnchor.count - 1].index.peerLocalSuccessor()
                            clipRanges.append(clipIndex ... MessageIndex.absoluteUpperBound())
                        }
                    } else {
                        let clipIndex: MessageIndex
                        if indices.contains(Int(items.higherThanAnchor[i - 1].index.id.id)) {
                            clipIndex = items.higherThanAnchor[i - 1].index
                        } else {
                            clipIndex = items.higherThanAnchor[i - 1].index.peerLocalSuccessor()
                        }
                        clipRanges.append(clipIndex ... MessageIndex.absoluteUpperBound())
                    }
                }
                break
            }
        }
        
        var chosenHole: (distanceFromAnchor: Int, hole: SampledHistoryViewHole)?
        if let lowerOrAtAnchorHole = lowerOrAtAnchorHole, let higherThanAnchorHole = higherThanAnchorHole {
            if items.lowerOrAtAnchor.isEmpty != items.higherThanAnchor.isEmpty {
                if !items.lowerOrAtAnchor.isEmpty {
                    chosenHole = lowerOrAtAnchorHole
                } else {
                    chosenHole = higherThanAnchorHole
                }
            } else {
                if lowerOrAtAnchorHole.distanceFromAnchor < higherThanAnchorHole.distanceFromAnchor {
                    chosenHole = lowerOrAtAnchorHole
                } else {
                    chosenHole = higherThanAnchorHole
                }
            }
        } else if let lowerOrAtAnchorHole = lowerOrAtAnchorHole {
            chosenHole = lowerOrAtAnchorHole
        } else if let higherThanAnchorHole = higherThanAnchorHole {
            chosenHole = higherThanAnchorHole
        }
        
        if let chosenHole = chosenHole {
            if let current = sampledHole {
                if let distance = current.distanceFromAnchor {
                    if chosenHole.distanceFromAnchor < distance {
                        sampledHole = (chosenHole.distanceFromAnchor, chosenHole.hole)
                    }
                }
            } else {
                sampledHole = (chosenHole.distanceFromAnchor, chosenHole.hole)
            }
        }
    }
    return (clipRanges, sampledHole?.hole)
}

struct HistoryViewHoles {
    var holesBySpace: [PeerIdAndNamespace: IndexSet]
    
    mutating func insertHole(space: PeerIdAndNamespace, range: ClosedRange<MessageId.Id>) -> Bool {
        if self.holesBySpace[space] == nil {
            self.holesBySpace[space] = IndexSet()
        }
        let intRange = Int(range.lowerBound) ... Int(range.upperBound)
        if self.holesBySpace[space]!.contains(integersIn: intRange) {
            self.holesBySpace[space]!.insert(integersIn: intRange)
            return true
        } else {
            return false
        }
    }
    
    mutating func removeHole(space: PeerIdAndNamespace, range: ClosedRange<MessageId.Id>) -> Bool {
        if self.holesBySpace[space] != nil {
            let intRange = Int(range.lowerBound) ... Int(range.upperBound)
            if self.holesBySpace[space]!.intersects(integersIn: intRange) {
                self.holesBySpace[space]!.remove(integersIn: intRange)
                return true
            } else {
                return false
            }
        } else {
            return false
        }
    }
}

/// What a loaded view holds back in one space (the no-hidden-gap design's R6): the block of ids it showed (the ids it
/// was handed and those it showed when a hole was added under it) and the ids that may be missing: those of the space's
/// holes, its own and those added since, that are not among its entries.
private struct HistoryViewHoldBack {
    let lowestShownId: Int
    let highestShownId: Int
    let missingIds: IndexSet

    /// Whether `id` lies beyond a hole from the block: an id that may be missing strictly between them.
    func holdsBack(_ id: Int) -> Bool {
        if id > self.highestShownId + 1 {
            return self.missingIds.intersects(integersIn: (self.highestShownId + 1) ..< id)
        } else if id < self.lowestShownId - 1 {
            return self.missingIds.intersects(integersIn: (id + 1) ..< self.lowestShownId)
        } else {
            return false
        }
    }
}

struct OrderedHistoryViewEntries {
    private let spacePeerId: PeerId
    private let spaceNamespace: MessageId.Namespace
    private let anchor: HistoryViewAnchor
    private(set) var lowerOrAtAnchor: [MutableMessageHistoryEntry]
    private(set) var higherThanAnchor: [MutableMessageHistoryEntry]
    /// `fixMonotony` ordered the arrays by id (a message dated out of order with its id): a binary search by index can
    /// then miss an entry that is there, so a lookup by index falls back to a scan (#450).
    private var isOrderedById = false
    
    private(set) var reverseAssociatedIndices: [MessageId: [MessageIndex]] = [:]
    
    fileprivate init(spacePeerId: PeerId, spaceNamespace: MessageId.Namespace, anchor: HistoryViewAnchor, lowerOrAtAnchor: [MutableMessageHistoryEntry], higherThanAnchor: [MutableMessageHistoryEntry]) {
        self.spacePeerId = spacePeerId
        self.spaceNamespace = spaceNamespace
        self.anchor = anchor
        
        self.lowerOrAtAnchor = lowerOrAtAnchor
        self.higherThanAnchor = higherThanAnchor
        
        for entry in lowerOrAtAnchor {
            for id in entry.getAssociatedMessageIds() {
                if self.reverseAssociatedIndices[id] == nil {
                    self.reverseAssociatedIndices[id] = [entry.index]
                } else {
                    self.reverseAssociatedIndices[id]!.append(entry.index)
                }
            }
        }
        for entry in higherThanAnchor {
            for id in entry.getAssociatedMessageIds() {
                if self.reverseAssociatedIndices[id] == nil {
                    self.reverseAssociatedIndices[id] = [entry.index]
                } else {
                    self.reverseAssociatedIndices[id]!.append(entry.index)
                }
            }
        }
        
        #if DEBUG && os(iOS)
//        for entry in self.lowerOrAtAnchor {
//            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
//        }
//        for entry in self.higherThanAnchor {
//            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
//        }
//        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
//            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
//            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
//            assert(upperMin > lowerMax)
//        }
        #endif
    }
    
    mutating func setLowerOrAtAnchorAtArrayIndex(_ index: Int, to value: MutableMessageHistoryEntry) {
        let previousIndex = self.lowerOrAtAnchor[index].index
        let updatedIndex = value.index
        let previousAssociatedIds = self.lowerOrAtAnchor[index].getAssociatedMessageIds()
        let updatedAssociatedIds = value.getAssociatedMessageIds()
        
        self.lowerOrAtAnchor[index] = value
        
        if previousAssociatedIds != updatedAssociatedIds {
            for id in previousAssociatedIds {
                self.reverseAssociatedIndices[id]?.removeAll(where: { $0 == previousIndex })
                if let isEmpty = self.reverseAssociatedIndices[id]?.isEmpty, isEmpty {
                    self.reverseAssociatedIndices.removeValue(forKey: id)
                }
            }
            for id in updatedAssociatedIds {
                if self.reverseAssociatedIndices[id] == nil {
                    self.reverseAssociatedIndices[id] = [updatedIndex]
                } else {
                    self.reverseAssociatedIndices[id]!.append(updatedIndex)
                }
            }
        }
        
        #if DEBUG && os(iOS)
//        for entry in self.lowerOrAtAnchor {
//            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
//        }
//        for entry in self.higherThanAnchor {
//            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
//        }
//        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
//            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
//            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
//            assert(upperMin > lowerMax)
//        }
        #endif
    }
    
    mutating func setHigherThanAnchorAtArrayIndex(_ index: Int, to value: MutableMessageHistoryEntry) {
        let previousIndex = self.higherThanAnchor[index].index
        let updatedIndex = value.index
        let previousAssociatedIds = self.higherThanAnchor[index].getAssociatedMessageIds()
        let updatedAssociatedIds = value.getAssociatedMessageIds()
        
        self.higherThanAnchor[index] = value
        
        if previousAssociatedIds != updatedAssociatedIds {
            for id in previousAssociatedIds {
                self.reverseAssociatedIndices[id]?.removeAll(where: { $0 == previousIndex })
                if let isEmpty = self.reverseAssociatedIndices[id]?.isEmpty, isEmpty {
                    self.reverseAssociatedIndices.removeValue(forKey: id)
                }
            }
            for id in updatedAssociatedIds {
                if self.reverseAssociatedIndices[id] == nil {
                    self.reverseAssociatedIndices[id] = [updatedIndex]
                } else {
                    self.reverseAssociatedIndices[id]!.append(updatedIndex)
                }
            }
        }
        
        #if DEBUG && os(iOS)
//        for entry in self.lowerOrAtAnchor {
//            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
//        }
//        for entry in self.higherThanAnchor {
//            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
//        }
//        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
//            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
//            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
//            assert(upperMin > lowerMax)
//        }
        #endif
    }
    
    mutating func insertLowerOrAtAnchorAtArrayIndex(_ index: Int, value: MutableMessageHistoryEntry) {
        self.lowerOrAtAnchor.insert(value, at: index)
        
        for id in value.getAssociatedMessageIds() {
            if self.reverseAssociatedIndices[id] == nil {
                self.reverseAssociatedIndices[id] = [value.index]
            } else {
                self.reverseAssociatedIndices[id]!.append(value.index)
            }
        }
        
        #if DEBUG && os(iOS)
        for entry in self.lowerOrAtAnchor {
            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        for entry in self.higherThanAnchor {
            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
            assert(upperMin > lowerMax)
        }
        #endif
    }
    
    mutating func insertHigherThanAnchorAtArrayIndex(_ index: Int, value: MutableMessageHistoryEntry) {
        self.higherThanAnchor.insert(value, at: index)
        
        for id in value.getAssociatedMessageIds() {
            if self.reverseAssociatedIndices[id] == nil {
                self.reverseAssociatedIndices[id] = [value.index]
            } else {
                self.reverseAssociatedIndices[id]!.append(value.index)
            }
        }
        
        #if DEBUG && os(iOS)
        for entry in self.lowerOrAtAnchor {
            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        for entry in self.higherThanAnchor {
            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
            assert(upperMin > lowerMax)
        }
        #endif
    }
    
    mutating func removeLowerOrAtAnchorAtArrayIndex(_ index: Int) {
        let previousIndex = self.lowerOrAtAnchor[index].index
        for id in self.lowerOrAtAnchor[index].getAssociatedMessageIds() {
            self.reverseAssociatedIndices[id]?.removeAll(where: { $0 == previousIndex })
            if let isEmpty = self.reverseAssociatedIndices[id]?.isEmpty, isEmpty {
                self.reverseAssociatedIndices.removeValue(forKey: id)
            }
        }
        
        self.lowerOrAtAnchor.remove(at: index)
        
        #if DEBUG && os(iOS)
        for entry in self.lowerOrAtAnchor {
            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        for entry in self.higherThanAnchor {
            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
            assert(upperMin > lowerMax)
        }
        #endif
    }
    
    mutating func removeHigherThanAnchorAtArrayIndex(_ index: Int) {
        let previousIndex = self.higherThanAnchor[index].index
        for id in self.higherThanAnchor[index].getAssociatedMessageIds() {
            self.reverseAssociatedIndices[id]?.removeAll(where: { $0 == previousIndex })
            if let isEmpty = self.reverseAssociatedIndices[id]?.isEmpty, isEmpty {
                self.reverseAssociatedIndices.removeValue(forKey: id)
            }
        }
        
        self.higherThanAnchor.remove(at: index)
        
        #if DEBUG && os(iOS)
        for entry in self.lowerOrAtAnchor {
            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        for entry in self.higherThanAnchor {
            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
            assert(upperMin > lowerMax)
        }
        #endif
    }
    
    mutating func fixMonotony() {
        if self.lowerOrAtAnchor.count > 1 {
            for i in 1 ..< self.lowerOrAtAnchor.count {
                if self.lowerOrAtAnchor[i].index < self.lowerOrAtAnchor[i - 1].index {
                    assertionFailure()
                    break
                }
            }
        }
        if self.higherThanAnchor.count > 1 {
            for i in 1 ..< self.higherThanAnchor.count {
                if self.higherThanAnchor[i].index < self.higherThanAnchor[i - 1].index {
                    assertionFailure()
                    break
                }
            }
        }
        
        var fix = false
        if self.lowerOrAtAnchor.count > 1 {
            for i in 1 ..< self.lowerOrAtAnchor.count {
                if self.lowerOrAtAnchor[i].index.id.id < self.lowerOrAtAnchor[i - 1].index.id.id {
                    fix = true
                    break
                }
            }
        }
        if !fix && self.higherThanAnchor.count > 1 {
            for i in 1 ..< self.higherThanAnchor.count {
                if self.higherThanAnchor[i].index.id.id < self.higherThanAnchor[i - 1].index.id.id {
                    fix = true
                    break
                }
            }
        }
        if fix {
            //assertionFailure()
            self.isOrderedById = true
            self.lowerOrAtAnchor.sort(by: { $0.index.id.id < $1.index.id.id })
            self.higherThanAnchor.sort(by: { $0.index.id.id < $1.index.id.id })
        }
        
        #if DEBUG && os(iOS)
        for entry in self.lowerOrAtAnchor {
            assert(self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        for entry in self.higherThanAnchor {
            assert(!self.anchor.isEqualOrGreater(than: entry.index, peerId: self.spacePeerId, namespace: self.spaceNamespace))
        }
        if !self.lowerOrAtAnchor.isEmpty && !self.higherThanAnchor.isEmpty {
            let lowerMax = self.lowerOrAtAnchor.map(\.index.id.id).max()!
            let upperMin = self.higherThanAnchor.map(\.index.id.id).min()!
            assert(upperMin > lowerMax)
        }
        #endif
    }
    
    /// Where the entry with this index is: which array, and its position there.
    private func position(of index: MessageIndex) -> (isLowerOrAtAnchor: Bool, position: Int)? {
        if let entryIndex = binarySearch(self.lowerOrAtAnchor, extract: { $0.index }, searchItem: index) {
            return (true, entryIndex)
        } else if let entryIndex = binarySearch(self.higherThanAnchor, extract: { $0.index }, searchItem: index) {
            return (false, entryIndex)
        } else if self.isOrderedById {
            if let entryIndex = self.lowerOrAtAnchor.firstIndex(where: { $0.index == index }) {
                return (true, entryIndex)
            } else if let entryIndex = self.higherThanAnchor.firstIndex(where: { $0.index == index }) {
                return (false, entryIndex)
            }
        }
        return nil
    }
    
    /// The index of the entry holding this message, whatever its timestamp, in a space ordered by id: only there can a
    /// lookup by index miss it, and a copy of a message stored again at another index outlive its removal. Nil elsewhere.
    func indexInSpaceOrderedById(ofMessageId id: MessageId) -> MessageIndex? {
        guard self.isOrderedById else {
            return nil
        }
        if let entry = self.lowerOrAtAnchor.first(where: { $0.index.id == id }) ?? self.higherThanAnchor.first(where: { $0.index.id == id }) {
            return entry.index
        }
        return nil
    }
    
    func find(index: MessageIndex) -> MutableMessageHistoryEntry? {
        guard let (isLowerOrAtAnchor, entryIndex) = self.position(of: index) else {
            return nil
        }
        return isLowerOrAtAnchor ? self.lowerOrAtAnchor[entryIndex] : self.higherThanAnchor[entryIndex]
    }
    
    func indicesForAssociatedMessageId(_ id: MessageId) -> [MessageIndex]? {
        return self.reverseAssociatedIndices[id]
    }
    
    var first: MutableMessageHistoryEntry? {
        return self.lowerOrAtAnchor.first ?? self.higherThanAnchor.first
    }
    
    mutating func mutableScan(_ f: (MutableMessageHistoryEntry) -> MutableMessageHistoryEntry?) -> Bool {
        var anyUpdated = false
        for i in 0 ..< self.lowerOrAtAnchor.count {
            if let updated = f(self.lowerOrAtAnchor[i]) {
                self.setLowerOrAtAnchorAtArrayIndex(i, to: updated)
                anyUpdated = true
            }
        }
        for i in 0 ..< self.higherThanAnchor.count {
            if let updated = f(self.higherThanAnchor[i]) {
                self.setHigherThanAnchorAtArrayIndex(i, to: updated)
                anyUpdated = true
            }
        }
        return anyUpdated
    }
    
    mutating func update(index: MessageIndex, _ f: (MutableMessageHistoryEntry) -> MutableMessageHistoryEntry?) -> Bool {
        guard let (isLowerOrAtAnchor, entryIndex) = self.position(of: index) else {
            return false
        }
        if isLowerOrAtAnchor {
            if let updated = f(self.lowerOrAtAnchor[entryIndex]) {
                self.setLowerOrAtAnchorAtArrayIndex(entryIndex, to: updated)
                return true
            }
        } else {
            if let updated = f(self.higherThanAnchor[entryIndex]) {
                self.setHigherThanAnchorAtArrayIndex(entryIndex, to: updated)
                return true
            }
        }
        return false
    }
    
    mutating func remove(index: MessageIndex) -> Bool {
        guard let (isLowerOrAtAnchor, entryIndex) = self.position(of: index) else {
            return false
        }
        if isLowerOrAtAnchor {
            self.removeLowerOrAtAnchorAtArrayIndex(entryIndex)
        } else {
            self.removeHigherThanAnchorAtArrayIndex(entryIndex)
        }
        return true
    }
}

struct HistoryViewLoadedSample {
    let anchor: HistoryViewAnchor
    let entries: [MessageHistoryMessageEntry]
    let unrenderedEntries: [MutableMessageHistoryEntry]
    let holesToLower: Bool
    let holesToHigher: Bool
    let hole: SampledHistoryViewHole?
}

public enum HistoryViewInputTag: Equatable, Hashable {
    case tag(MessageTags)
    case customTag(MemoryBuffer, MessageTags?)
}

final class HistoryViewLoadedState {
    let anchor: HistoryViewAnchor
    let namespaces: MessageIdNamespaces
    let input: MessageHistoryInput
    let statistics: MessageHistoryViewOrderStatistics
    let ignoreMessagesInTimestampRange: ClosedRange<Int32>?
    let ignoreMessageIds: Set<MessageId>
    let halfLimit: Int
    let seedConfiguration: SeedConfiguration
    /// The peers whose histories the view shows: one, or a channel and the group it was
    /// migrated from (`.associated`).
    let peerIds: [PeerId]
    var orderedEntriesBySpace: [PeerIdAndNamespace: OrderedHistoryViewEntries]
    var threadSummaries: [Int64: Int32]
    var holes: HistoryViewHoles
    var spacesWithRemovals = Set<PeerIdAndNamespace>()
    /// Holes added after the view was made. They clip nothing from the anchor (what the view shows stays, and their fill
    /// comes from the view the chat makes anew on their `.FillHole` update); they only hold back an entry that lies
    /// beyond one of them from what the view showed (R6, `HistoryViewHoldBack`).
    private var lateHoles: [PeerIdAndNamespace: IndexSet] = [:]
    /// What the last sample showed.
    private var lastSampledIds = Set<MessageId>()
    /// What the view showed when a hole was added under it, and has shown since while such a hole stands: the block a
    /// hold-back is judged from.
    private var shownWhenHoled = Set<MessageId>()

    init(anchor: HistoryViewAnchor, tag: HistoryViewInputTag?, appendMessagesFromTheSameGroup: Bool, namespaces: MessageIdNamespaces, statistics: MessageHistoryViewOrderStatistics, ignoreMessagesInTimestampRange: ClosedRange<Int32>?, ignoreMessageIds: Set<MessageId>, halfLimit: Int, locations: MessageHistoryViewInput, postbox: PostboxImpl, holes: HistoryViewHoles) {
        precondition(halfLimit >= 3)
        self.anchor = anchor
        self.namespaces = namespaces
        self.statistics = statistics
        self.ignoreMessagesInTimestampRange = ignoreMessagesInTimestampRange
        self.ignoreMessageIds = ignoreMessageIds
        self.halfLimit = halfLimit
        self.seedConfiguration = postbox.seedConfiguration
        self.orderedEntriesBySpace = [:]
        self.threadSummaries = [:]
        self.holes = holes
        
        var peerIds: [PeerId] = []
        var spaces: [PeerIdAndNamespace] = []
        
        let input: MessageHistoryInput
        switch locations {
        case let .single(peerId, threadId):
            peerIds.append(peerId)
            input = .automatic(threadId: threadId, tagInfo: tag.flatMap { tag in
                switch tag {
                case let .tag(value):
                    return MessageHistoryInput.TagInfo.tag(MessageHistoryInput.Tagged(tag: value, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup))
                case let .customTag(value, regularValue):
                    return MessageHistoryInput.TagInfo.customTag(MessageHistoryInput.CustomTagged(tag: value, regularTag: regularValue))
                }
            })
        case let .associated(peerId, associatedId):
            peerIds.append(peerId)
            if let associatedId = associatedId {
                peerIds.append(associatedId.peerId)
            }
            input = .automatic(threadId: nil, tagInfo: tag.flatMap { tag in
                switch tag {
                case let .tag(value):
                    return MessageHistoryInput.TagInfo.tag(MessageHistoryInput.Tagged(tag: value, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup))
                case let .customTag(value, regularValue):
                    return MessageHistoryInput.TagInfo.customTag(MessageHistoryInput.CustomTagged(tag: value, regularTag: regularValue))
                }
            })
        case let .external(external):
            switch external.content {
            case let .thread(peerId, _, _):
                peerIds.append(peerId)
                input = .external(external, tag.flatMap { tag in
                    switch tag {
                    case let .tag(value):
                        return value
                    case .customTag:
                        assertionFailure()
                        return nil
                    }
                })
            case .messages:
                input = .external(external, tag.flatMap { tag in
                    switch tag {
                    case let .tag(value):
                        return value
                    case .customTag:
                        assertionFailure()
                        return nil
                    }
                })
                spaces.append(PeerIdAndNamespace(peerId: PeerId(namespace: PeerId.Namespace.max, id: PeerId.Id.max), namespace: 0))
            }
        }
        self.input = input
        self.peerIds = peerIds
        
        for peerId in peerIds {
            for namespace in postbox.messageHistoryIndexTable.existingNamespaces(peerId: peerId) {
                if namespaces.contains(namespace) {
                    spaces.append(PeerIdAndNamespace(peerId: peerId, namespace: namespace))
                }
            }
        }
        
        for space in spaces {
            self.fillSpace(space: space, postbox: postbox)
        }
    }
    
    private func fillSpace(space: PeerIdAndNamespace, postbox: PostboxImpl) {
        let anchorIndex: MessageIndex
        let lowerBound = MessageIndex.lowerBound(peerId: space.peerId, namespace: space.namespace)
        let upperBound = MessageIndex.upperBound(peerId: space.peerId, namespace: space.namespace)
        switch self.anchor {
            case let .index(index):
                anchorIndex = index.withPeerId(space.peerId).withNamespace(space.namespace)
            case .lowerBound:
                anchorIndex = lowerBound
            case .upperBound:
                anchorIndex = upperBound
        }
        
        var lowerOrAtAnchorMessages: [MutableMessageHistoryEntry] = []
        var higherThanAnchorMessages: [MutableMessageHistoryEntry] = []
        
        if let currentEntries = self.orderedEntriesBySpace[space] {
            lowerOrAtAnchorMessages = currentEntries.lowerOrAtAnchor.reversed()
            higherThanAnchorMessages = currentEntries.higherThanAnchor
        }
        
        func mapEntry(_ message: IntermediateMessage) -> MutableMessageHistoryEntry {
            return .IntermediateMessageEntry(message, nil, nil)
        }
        
        if lowerOrAtAnchorMessages.count < self.halfLimit {
            let nextLowerIndex: (index: MessageIndex, includeFrom: Bool)
            if let lastMessage = lowerOrAtAnchorMessages.min(by: { $0.index < $1.index }) {
                nextLowerIndex = (lastMessage.index, false)
            } else {
                nextLowerIndex = (anchorIndex, true)
            }
            lowerOrAtAnchorMessages.append(contentsOf: self.input.fetch(postbox: postbox, peerId: space.peerId, namespace: space.namespace, from: nextLowerIndex.index, includeFrom: nextLowerIndex.includeFrom, to: lowerBound, ignoreMessagesInTimestampRange: self.ignoreMessagesInTimestampRange, ignoreMessageIds: self.ignoreMessageIds, limit: self.halfLimit - lowerOrAtAnchorMessages.count).map(mapEntry))
        }
        if higherThanAnchorMessages.count < self.halfLimit {
            let nextHigherIndex: MessageIndex
            if let lastMessage = higherThanAnchorMessages.max(by: { $0.index < $1.index }) {
                nextHigherIndex = lastMessage.index
            } else {
                nextHigherIndex = anchorIndex
            }
            higherThanAnchorMessages.append(contentsOf: self.input.fetch(postbox: postbox, peerId: space.peerId, namespace: space.namespace, from: nextHigherIndex, includeFrom: false, to: upperBound, ignoreMessagesInTimestampRange: self.ignoreMessagesInTimestampRange, ignoreMessageIds: self.ignoreMessageIds, limit: self.halfLimit - higherThanAnchorMessages.count).map(mapEntry))
        }
        
        lowerOrAtAnchorMessages.reverse()
        
        assert(lowerOrAtAnchorMessages.count <= self.halfLimit)
        assert(higherThanAnchorMessages.count <= self.halfLimit)
        
        var entries = OrderedHistoryViewEntries(spacePeerId: space.peerId, spaceNamespace: space.namespace, anchor: self.anchor, lowerOrAtAnchor: lowerOrAtAnchorMessages, higherThanAnchor: higherThanAnchorMessages)
        
        if case .automatic = self.input, self.statistics.contains(.combinedLocation), let first = entries.first {
            let messageIndex = first.index
            let previousCount = self.input.getMessageCountInRange(postbox: postbox, peerId: space.peerId, namespace: space.namespace, lowerBound: MessageIndex.lowerBound(peerId: space.peerId, namespace: space.namespace), upperBound: messageIndex)
            let nextCount = self.input.getMessageCountInRange(postbox: postbox, peerId: space.peerId, namespace: space.namespace, lowerBound: messageIndex, upperBound: MessageIndex.upperBound(peerId: space.peerId, namespace: space.namespace))
            var initialLocation = MessageHistoryEntryLocation(index: previousCount - 1, count: previousCount + nextCount - 1)
            // A view over a channel and the group it was migrated from numbers its messages
            // across both (the gallery's "N of M"): the other peer's messages before this one
            // come first, and all of them count. Other namespaces of the same peer keep their
            // own numbering, as before.
            for peerId in self.peerIds where peerId != space.peerId {
                for namespace in postbox.messageHistoryIndexTable.existingNamespaces(peerId: peerId) where self.namespaces.contains(namespace) {
                    let lowerBound = MessageIndex.lowerBound(peerId: peerId, namespace: namespace)
                    let upperBound = MessageIndex.upperBound(peerId: peerId, namespace: namespace)
                    let before = self.input.getMessageCountInRange(postbox: postbox, peerId: peerId, namespace: namespace, lowerBound: lowerBound, upperBound: messageIndex.withPeerId(peerId).withNamespace(namespace))
                    let total = self.input.getMessageCountInRange(postbox: postbox, peerId: peerId, namespace: namespace, lowerBound: lowerBound, upperBound: upperBound)
                    initialLocation = MessageHistoryEntryLocation(index: initialLocation.index + before, count: initialLocation.count + total)
                }
            }
            var nextLocation = initialLocation
            
            let _ = entries.mutableScan { entry in
                let currentLocation = nextLocation
                nextLocation = nextLocation.successor
                switch entry {
                case let .IntermediateMessageEntry(message, _, monthLocation):
                    return .IntermediateMessageEntry(message, currentLocation, monthLocation)
                case let .MessageEntry(entry, reloadAssociatedMessages, reloadPeers):
                    return .MessageEntry(MessageHistoryMessageEntry(message: entry.message, location: currentLocation, monthLocation: entry.monthLocation, attributes: entry.attributes), reloadAssociatedMessages: reloadAssociatedMessages, reloadPeers: reloadPeers)
                }
            }
        }

        
        if canContainHoles(space, input: self.input, seedConfiguration: self.seedConfiguration) {
            entries.fixMonotony()
        }
        self.orderedEntriesBySpace[space] = entries
    }
    
    func insertHole(space: PeerIdAndNamespace, range: ClosedRange<MessageId.Id>) -> Bool {
        assert(canContainHoles(space, input: self.input, seedConfiguration: self.seedConfiguration))
        if self.holes.insertHole(space: space, range: range) {
            return true
        }
        let intRange = Int(range.lowerBound) ... Int(range.upperBound)
        if let current = self.lateHoles[space], current.contains(integersIn: intRange) {
            return false
        }
        self.lateHoles[space, default: IndexSet()].insert(integersIn: intRange)
        self.shownWhenHoled.formUnion(self.lastSampledIds)
        return true
    }

    func removeHole(space: PeerIdAndNamespace, range: ClosedRange<MessageId.Id>) -> Bool {
        assert(canContainHoles(space, input: self.input, seedConfiguration: self.seedConfiguration))
        var removed = self.holes.removeHole(space: space, range: range)
        let intRange = Int(range.lowerBound) ... Int(range.upperBound)
        if var late = self.lateHoles[space], late.intersects(integersIn: intRange) {
            late.remove(integersIn: intRange)
            self.lateHoles[space] = late.isEmpty ? nil : late
            removed = true
        }
        return removed
    }

    /// Per space, what the view holds back (R6): with a block of ids it was handed or showed when a hole was added under
    /// it, among its entries, and a hole in the space. An id of the hole is missing unless the view shows its entry: an
    /// entry a hole clips (stored inside a hole the view was made with, not kept) is no more shown than an unstored one.
    private func holdBacks(keptMessageIds: Set<MessageId>, clipRanges: [ClosedRange<MessageIndex>]) -> [PeerIdAndNamespace: HistoryViewHoldBack] {
        let shownIds = self.shownWhenHoled.isEmpty ? keptMessageIds : keptMessageIds.union(self.shownWhenHoled)
        if shownIds.isEmpty {
            return [:]
        }
        var result: [PeerIdAndNamespace: HistoryViewHoldBack] = [:]
        for (space, entries) in self.orderedEntriesBySpace {
            var holes = self.holes.holesBySpace[space] ?? IndexSet()
            if let late = self.lateHoles[space] {
                holes.formUnion(late)
            }
            if holes.isEmpty {
                continue
            }
            var lowest: Int?
            var highest: Int?
            for list in [entries.lowerOrAtAnchor, entries.higherThanAnchor] {
                for entry in list {
                    let id = Int(entry.index.id.id)
                    if keptMessageIds.contains(entry.index.id) || !clipRanges.contains(where: { $0.contains(entry.index) }) {
                        holes.remove(id)
                    }
                    if shownIds.contains(entry.index.id) {
                        lowest = min(lowest ?? id, id)
                        highest = max(highest ?? id, id)
                    }
                }
            }
            if let lowest, let highest {
                result[space] = HistoryViewHoldBack(lowestShownId: lowest, highestShownId: highest, missingIds: holes)
            }
        }
        return result
    }

    func updateTimestamp(postbox: PostboxImpl, index: MessageIndex, timestamp: Int32) -> Bool {
        let space = PeerIdAndNamespace(peerId: index.id.peerId, namespace: index.id.namespace)
        if self.orderedEntriesBySpace[space] == nil {
            return false
        }
        guard let entry = self.orderedEntriesBySpace[space]!.find(index: index) else {
            return false
        }
        var updated = false
        if self.remove(index: index) {
            updated = true
        }
        if self.add(entry: entry.updatedTimestamp(timestamp)) {
            updated = true
        }
        return updated
    }
    
    func updateGroupInfo(mapping: [MessageId: MessageGroupInfo]) -> Bool {
        var mappingsBySpace: [PeerIdAndNamespace: [MessageId.Id: MessageGroupInfo]] = [:]
        for (id, info) in mapping {
            let space = PeerIdAndNamespace(peerId: id.peerId, namespace: id.namespace)
            if mappingsBySpace[space] == nil {
                mappingsBySpace[space] = [:]
            }
            mappingsBySpace[space]![id.id] = info
        }
        var updated = false
        for (space, spaceMapping) in mappingsBySpace {
            if self.orderedEntriesBySpace[space] == nil {
                continue
            }
            let spaceUpdated = self.orderedEntriesBySpace[space]!.mutableScan({ entry in
                if let groupInfo = spaceMapping[entry.index.id.id] {
                    updated = true
                    switch entry {
                        case let .IntermediateMessageEntry(message, location, monthLocation):
                            return .IntermediateMessageEntry(message.withUpdatedGroupInfo(groupInfo), location, monthLocation)
                        case let .MessageEntry(messageEntry, reloadAssociatedMessages, reloadPeers):
                            return .MessageEntry(MessageHistoryMessageEntry(message: messageEntry.message.withUpdatedGroupInfo(groupInfo), location: messageEntry.location, monthLocation: messageEntry.monthLocation, attributes: messageEntry.attributes), reloadAssociatedMessages: reloadAssociatedMessages, reloadPeers: reloadPeers)
                    }
                }
                return nil
            })
            if spaceUpdated {
                updated = true
            }
        }
        return updated
    }
    
    func updateEmbeddedMedia(index: MessageIndex, buffer: ReadBuffer) -> Bool {
        let space = PeerIdAndNamespace(peerId: index.id.peerId, namespace: index.id.namespace)
        if self.orderedEntriesBySpace[space] == nil {
            return false
        }
        
        return self.orderedEntriesBySpace[space]!.update(index: index, { entry in
            switch entry {
                case let .IntermediateMessageEntry(message, location, monthLocation):
                    return .IntermediateMessageEntry(message.withUpdatedEmbeddedMedia(buffer), location, monthLocation)
                case let .MessageEntry(messageEntry, reloadAssociatedMessages, reloadPeers):
                    return .MessageEntry(MessageHistoryMessageEntry(message: messageEntry.message, location: messageEntry.location, monthLocation: messageEntry.monthLocation, attributes: messageEntry.attributes), reloadAssociatedMessages: reloadAssociatedMessages, reloadPeers: reloadPeers)
            }
        })
    }
    
    func updateMedia(updatedMedia: [MediaId: Media?]) -> Bool {
        var updated = false
        for space in self.orderedEntriesBySpace.keys {
            let spaceUpdated = self.orderedEntriesBySpace[space]!.mutableScan({ entry in
                switch entry {
                    case let .MessageEntry(value, reloadAssociatedMessages, reloadPeers):
                        let message = value.message
                        var reloadPeers = reloadPeers
                        
                        if message.referencesAnyMedia(in: updatedMedia) {
                            var messageMedia: [Media] = []
                            for media in message.media {
                                if let mediaId = media.id, let updated = updatedMedia[mediaId] {
                                    if let updated = updated {
                                        if media.peerIds != updated.peerIds {
                                            reloadPeers = true
                                        }
                                        messageMedia.append(updated)
                                    }
                                } else {
                                    messageMedia.append(media)
                                }
                            }
                            let updatedMessage = Message(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: message.customTags, forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: messageMedia, peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: message.associatedMessageIds, associatedMedia: message.associatedMedia, associatedThreadInfo: message.associatedThreadInfo, associatedStories: message.associatedStories)
                            return .MessageEntry(MessageHistoryMessageEntry(message: updatedMessage, location: value.location, monthLocation: value.monthLocation, attributes: value.attributes), reloadAssociatedMessages: reloadAssociatedMessages, reloadPeers: reloadPeers)
                        }
                    case .IntermediateMessageEntry:
                        break
                }
                return nil
            })
            if spaceUpdated {
                updated = true
            }
        }
        return updated
    }
    
    func updateStories(postbox: PostboxImpl, updatedStories: Set<StoryId>) -> Bool {
        var updated = false
        for space in self.orderedEntriesBySpace.keys {
            let spaceUpdated = self.orderedEntriesBySpace[space]!.mutableScan({ entry in
                switch entry {
                    case let .MessageEntry(value, reloadAssociatedMessages, reloadPeers):
                        let message = value.message
                        var rebuild = false
                        for media in message.media {
                            for storyId in media.storyIds {
                                if updatedStories.contains(storyId) {
                                    rebuild = true
                                    break
                                }
                            }
                        }
                        for attribute in message.attributes {
                            for storyId in attribute.associatedStoryIds {
                                if updatedStories.contains(storyId) {
                                    rebuild = true
                                    break
                                }
                            }
                        }
                        
                        if rebuild {
                            let messageMedia: [Media] = message.media
                            var associatedStories: [StoryId: CodableEntry] = [:]
                            for media in message.media {
                                for storyId in media.storyIds {
                                    if associatedStories[storyId] == nil, let value = postbox.storyTable.get(id: storyId) {
                                        associatedStories[storyId] = value
                                    }
                                }
                            }
                            for attribute in message.attributes {
                                for storyId in attribute.associatedStoryIds {
                                    if associatedStories[storyId] == nil, let value = postbox.storyTable.get(id: storyId) {
                                        associatedStories[storyId] = value
                                    }
                                }
                            }
                            let updatedMessage = Message(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: message.customTags, forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: messageMedia, peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: message.associatedMessageIds, associatedMedia: message.associatedMedia, associatedThreadInfo: message.associatedThreadInfo, associatedStories: associatedStories)
                            return .MessageEntry(MessageHistoryMessageEntry(message: updatedMessage, location: value.location, monthLocation: value.monthLocation, attributes: value.attributes), reloadAssociatedMessages: reloadAssociatedMessages, reloadPeers: reloadPeers)
                        }
                    case .IntermediateMessageEntry:
                        break
                }
                return nil
            })
            if spaceUpdated {
                updated = true
            }
        }
        return updated
    }
    
    func updatePeers(postbox: PostboxImpl, updatedPeers: [PeerId: Peer]) -> Bool {
        var updated = false
        for space in self.orderedEntriesBySpace.keys {
            let spaceUpdated = self.orderedEntriesBySpace[space]!.mutableScan({ entry in
                switch entry {
                case let .MessageEntry(value, reloadAssociatedMessages, reloadPeers):
                    let message = value.message
                    var rebuild = false
                    var peers = message.peers
                    var author = message.author
                    for (peerId, _) in message.peers {
                        if let updatedPeer = updatedPeers[peerId] {
                            peers[peerId] = updatedPeer
                            rebuild = true
                        }
                    }
                    if let authorValue = author, let updatedAuthor = updatedPeers[authorValue.id] {
                        author = updatedAuthor
                        rebuild = true
                    }
                    var associatedMessages = message.associatedMessages
                    for (id, associatedMessage) in message.associatedMessages {
                        var peers = associatedMessage.peers
                        var author = associatedMessage.author
                        var associatedRebuild = false
                        for (peerId, _) in associatedMessage.peers {
                            if let updatedPeer = updatedPeers[peerId] {
                                peers[peerId] = updatedPeer
                                associatedRebuild = true
                            }
                        }
                        if let authorValue = author, let updatedAuthor = updatedPeers[authorValue.id] {
                            author = updatedAuthor
                            associatedRebuild = true
                        }
                        if associatedRebuild {
                            associatedMessages[id] = associatedMessage.withUpdatedPeers(peers).withUpdatedAuthor(author)
                            rebuild = true
                        }
                    }
                    
                    if rebuild {
                        let updatedMessage = message.withUpdatedPeers(peers).withUpdatedAuthor(author).withUpdatedAssociatedMessages(associatedMessages)
                        return .MessageEntry(MessageHistoryMessageEntry(message: updatedMessage, location: value.location, monthLocation: value.monthLocation, attributes: value.attributes), reloadAssociatedMessages: reloadAssociatedMessages, reloadPeers: reloadPeers)
                    }
                case .IntermediateMessageEntry:
                    break
                }
                return nil
            })
            if spaceUpdated {
                updated = true
            }
        }
        return updated
    }
    
    func add(entry: MutableMessageHistoryEntry) -> Bool {
        let space = PeerIdAndNamespace(peerId: entry.index.id.peerId, namespace: entry.index.id.namespace)
        
        var updated = false
        
        // The view holds each message once (#450): in a space ordered by id a lookup by index can miss, so a copy of this
        // message at another index (stored again under a new timestamp, its removal missed) is stale and goes, also when
        // the new one is ignored, and the space is refilled from the table at the next sample. A copy at this index is
        // replaced in place, wherever the space's order put it.
        if let existingIndex = self.orderedEntriesBySpace[space]?.indexInSpaceOrderedById(ofMessageId: entry.index.id) {
            if existingIndex == entry.index {
                assertionFailure("Inserting an existing index is not allowed")
                let _ = self.orderedEntriesBySpace[space]!.update(index: existingIndex, { _ in entry })
                return true
            } else if self.remove(index: existingIndex) {
                updated = true
            }
        }
        
        if let ignoreMessagesInTimestampRange = self.ignoreMessagesInTimestampRange {
            if ignoreMessagesInTimestampRange.contains(entry.index.timestamp) {
                return updated
            }
        }
        if !self.ignoreMessageIds.isEmpty && self.ignoreMessageIds.contains(entry.index.id) {
            return updated
        }
        
        if self.orderedEntriesBySpace[space] == nil {
            self.orderedEntriesBySpace[space] = OrderedHistoryViewEntries(spacePeerId: space.peerId, spaceNamespace: space.namespace, anchor: self.anchor, lowerOrAtAnchor: [], higherThanAnchor: [])
        }
        
        if let associatedIndices = self.orderedEntriesBySpace[space]!.indicesForAssociatedMessageId(entry.index.id) {
            for associatedIndex in associatedIndices {
                let _ = self.orderedEntriesBySpace[space]!.update(index: associatedIndex, { current in
                    switch current {
                    case .IntermediateMessageEntry:
                        return current
                    case let .MessageEntry(messageEntry, _, reloadPeers):
                        updated = true
                        return .MessageEntry(messageEntry, reloadAssociatedMessages: true, reloadPeers: reloadPeers)
                    }
                })
            }
        }
        
        if self.anchor.isEqualOrGreater(than: entry.index, peerId: space.peerId, namespace: space.namespace) {
            let insertionIndex = binaryInsertionIndex(self.orderedEntriesBySpace[space]!.lowerOrAtAnchor, extract: { $0.index }, searchItem: entry.index)
            
            if insertionIndex < self.orderedEntriesBySpace[space]!.lowerOrAtAnchor.count {
                if self.orderedEntriesBySpace[space]!.lowerOrAtAnchor[insertionIndex].index == entry.index {
                    assertionFailure("Inserting an existing index is not allowed")
                    self.orderedEntriesBySpace[space]!.setLowerOrAtAnchorAtArrayIndex(insertionIndex, to: entry)
                    return true
                }
            }
            
            if insertionIndex == 0 && self.orderedEntriesBySpace[space]!.lowerOrAtAnchor.count >= self.halfLimit {
                return updated
            }
            self.orderedEntriesBySpace[space]!.insertLowerOrAtAnchorAtArrayIndex(insertionIndex, value: entry)
            if self.orderedEntriesBySpace[space]!.lowerOrAtAnchor.count > self.halfLimit {
                self.orderedEntriesBySpace[space]!.removeLowerOrAtAnchorAtArrayIndex(0)
            }
            return true
        } else {
            let insertionIndex = binaryInsertionIndex(self.orderedEntriesBySpace[space]!.higherThanAnchor, extract: { $0.index }, searchItem: entry.index)
            
            if insertionIndex < self.orderedEntriesBySpace[space]!.higherThanAnchor.count {
                if self.orderedEntriesBySpace[space]!.higherThanAnchor[insertionIndex].index == entry.index {
                    assertionFailure("Inserting an existing index is not allowed")
                    self.orderedEntriesBySpace[space]!.setHigherThanAnchorAtArrayIndex(insertionIndex, to: entry)
                    return true
                }
            }
            
            if insertionIndex == self.orderedEntriesBySpace[space]!.higherThanAnchor.count && self.orderedEntriesBySpace[space]!.higherThanAnchor.count >= self.halfLimit {
                return updated
            }
            self.orderedEntriesBySpace[space]!.insertHigherThanAnchorAtArrayIndex(insertionIndex, value: entry)
            if self.orderedEntriesBySpace[space]!.higherThanAnchor.count > self.halfLimit {
                self.orderedEntriesBySpace[space]!.removeHigherThanAnchorAtArrayIndex(self.orderedEntriesBySpace[space]!.higherThanAnchor.count - 1)
            }
            return true
        }
    }
    
    func addAssociated(entry: MutableMessageHistoryEntry) -> Bool {
        var updated = false
        
        for (space, _) in self.orderedEntriesBySpace {
            if let associatedIndices = self.orderedEntriesBySpace[space]!.indicesForAssociatedMessageId(entry.index.id) {
                for associatedIndex in associatedIndices {
                    let _ = self.orderedEntriesBySpace[space]!.update(index: associatedIndex, { current in
                        switch current {
                        case .IntermediateMessageEntry:
                            return current
                        case let .MessageEntry(messageEntry, _, reloadPeers):
                            updated = true
                            return .MessageEntry(messageEntry, reloadAssociatedMessages: true, reloadPeers: reloadPeers)
                        }
                    })
                }
            }
        }
        
        return updated
    }
    
    func remove(index: MessageIndex) -> Bool {
        let space = PeerIdAndNamespace(peerId: index.id.peerId, namespace: index.id.namespace)
        if self.orderedEntriesBySpace[space] == nil {
            return false
        }
        
        var updated = false
        
        if let associatedIndices = self.orderedEntriesBySpace[space]!.indicesForAssociatedMessageId(index.id) {
            for associatedIndex in associatedIndices {
                let _ = self.orderedEntriesBySpace[space]!.update(index: associatedIndex, { current in
                    switch current {
                    case .IntermediateMessageEntry:
                        return current
                    case let .MessageEntry(messageEntry, reloadAssociatedMessages, reloadPeers):
                        updated = true
                        
                        if let associatedMessages = messageEntry.message.associatedMessages.filteredOut(keysIn: [index.id]) {
                            return .MessageEntry(MessageHistoryMessageEntry(message: messageEntry.message.withUpdatedAssociatedMessages(associatedMessages), location: messageEntry.location, monthLocation: messageEntry.monthLocation, attributes: messageEntry.attributes), reloadAssociatedMessages: reloadAssociatedMessages, reloadPeers: reloadPeers)
                        } else {
                            return current
                        }
                    }
                })
            }
        }
        
        if self.orderedEntriesBySpace[space]!.remove(index: index) {
            self.spacesWithRemovals.insert(space)
            updated = true
        }
        
        return updated
    }
    
    func completeAndSample(postbox: PostboxImpl, clipHoles: Bool, keptMessageIds: Set<MessageId>, renderEntries: Bool = true) -> HistoryViewLoadedSample {
        if !self.spacesWithRemovals.isEmpty {
            var refilledSpaces = self.spacesWithRemovals
            if self.peerIds.count > 1 && self.statistics.contains(.combinedLocation) {
                // Every space's locations count the other peers' messages (`fillSpace`), so a
                // removal in one of them renumbers all of them.
                refilledSpaces.formUnion(self.orderedEntriesBySpace.keys)
            }
            for space in refilledSpaces {
                self.fillSpace(space: space, postbox: postbox)
            }
            self.spacesWithRemovals.removeAll()
        }
        let combinedSpacesAndIndicesByDirection = sampleEntries(orderedEntriesBySpace: self.orderedEntriesBySpace, anchor: self.anchor, halfLimit: self.halfLimit)
        let (clipRanges, sampledHole) = sampleHoleRanges(input: self.input, orderedEntriesBySpace: self.orderedEntriesBySpace, holes: self.holes, anchor: self.anchor, halfLimit: self.halfLimit, seedConfiguration: self.seedConfiguration)
        let holdBacks = clipHoles ? self.holdBacks(keptMessageIds: keptMessageIds, clipRanges: clipRanges) : [:]

        /*switch self.input {
        case .external:
            if sampledHole == nil {
                assert(true)
            }
        default:
            break
        }*/
        
        var holesToLower = false
        var holesToHigher = false
        var result: [MessageHistoryMessageEntry] = []
        var unrendered: [MutableMessageHistoryEntry] = []
        
        if combinedSpacesAndIndicesByDirection.lowerOrAtAnchor.isEmpty && combinedSpacesAndIndicesByDirection.higherThanAnchor.isEmpty {
            if !clipRanges.isEmpty {
                holesToLower = true
                holesToHigher = true
            }
        } else {
            let directions = [combinedSpacesAndIndicesByDirection.lowerOrAtAnchor, combinedSpacesAndIndicesByDirection.higherThanAnchor]
            for directionIndex in 0 ..< directions.count {
                outer: for i in 0 ..< directions[directionIndex].count {
                    let (space, index) = directions[directionIndex][i]
                    
                    let entry: MutableMessageHistoryEntry
                    if directionIndex == 0 {
                        entry = self.orderedEntriesBySpace[space]!.lowerOrAtAnchor[index]
                    } else {
                        entry = self.orderedEntriesBySpace[space]!.higherThanAnchor[index]
                    }
                    
                    // A kept message (one the chat showed before it made this view anew) is never clipped: a hole
                    // added under an open chat must not hide what it shows. The hole is still sampled for its fill.
                    // An entry beyond a hole from what the view showed is held back (R6): no message is shown with a
                    // missing one between it and the others.
                    if clipHoles && (!clipRanges.isEmpty || !holdBacks.isEmpty) && !keptMessageIds.contains(entry.index.id) {
                        let entryIndex = entry.index
                        var clipped = clipRanges.contains(where: { $0.contains(entryIndex) })
                        if !clipped, let holdBack = holdBacks[space] {
                            clipped = holdBack.holdsBack(Int(entryIndex.id.id))
                        }
                        if clipped {
                            if directionIndex == 0 && i == 0 {
                                holesToLower = true
                            }
                            if directionIndex == 1 && i == directions[directionIndex].count - 1 {
                                holesToHigher = true
                            }
                            continue outer
                        }
                    }
                    
                    if !renderEntries {
                        unrendered.append(entry)
                        continue outer
                    }
                    
                    switch entry {
                        case let .MessageEntry(value, reloadAssociatedMessages, reloadPeers):
                            var updatedMessage = value.message
                            if reloadAssociatedMessages {
                                let associatedMessages = postbox.messageHistoryTable.renderAssociatedMessages(associatedMessageIds: value.message.associatedMessageIds, peerTable: postbox.peerTable, storyTable: postbox.storyTable, threadIndexTable: postbox.messageHistoryThreadIndexTable)
                                updatedMessage = value.message.withUpdatedAssociatedMessages(associatedMessages)
                            }
                            if reloadPeers {
                                updatedMessage = postbox.messageHistoryTable.renderMessagePeers(updatedMessage, peerTable: postbox.peerTable)
                            }
                            
                            if value.message !== updatedMessage {
                                let updatedValue = MessageHistoryMessageEntry(message: updatedMessage, location: value.location, monthLocation: value.monthLocation, attributes: value.attributes)
                                if directionIndex == 0 {
                                    self.orderedEntriesBySpace[space]!.setLowerOrAtAnchorAtArrayIndex(index, to: .MessageEntry(updatedValue, reloadAssociatedMessages: false, reloadPeers: false))
                                } else {
                                    self.orderedEntriesBySpace[space]!.setHigherThanAnchorAtArrayIndex(index, to: .MessageEntry(updatedValue, reloadAssociatedMessages: false, reloadPeers: false))
                                }
                                result.append(updatedValue)
                            } else {
                                result.append(value)
                            }
                        case let .IntermediateMessageEntry(message, location, monthLocation):
                            let renderedMessage = postbox.messageHistoryTable.renderMessage(message, peerTable: postbox.peerTable, threadIndexTable: postbox.messageHistoryThreadIndexTable, storyTable: postbox.storyTable)
                            var authorIsContact = false
                            if let author = renderedMessage.author {
                                authorIsContact = postbox.contactsTable.isContact(peerId: author.id)
                            }
                            let entry = MessageHistoryMessageEntry(message: renderedMessage, location: location, monthLocation: monthLocation, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: authorIsContact))
                            if directionIndex == 0 {
                                self.orderedEntriesBySpace[space]!.setLowerOrAtAnchorAtArrayIndex(index, to: .MessageEntry(entry, reloadAssociatedMessages: false, reloadPeers: false))
                            } else {
                                self.orderedEntriesBySpace[space]!.setHigherThanAnchorAtArrayIndex(index, to: .MessageEntry(entry, reloadAssociatedMessages: false, reloadPeers: false))
                            }
                            result.append(entry)
                    }
                }
            }
        }
        
        //assert(Set(result.map({ $0.message.stableId })).count == result.count)
        // A view that does not render its entries (`renderEntries: false`) shows them all the same.
        self.lastSampledIds = Set(result.map { $0.message.id })
        self.lastSampledIds.formUnion(unrendered.map { $0.index.id })
        // While a hole added under the view stands, what it shows joins the block a hold-back is judged from: a message
        // stored later beyond that hole from it, below as well as above, stays back as one beyond what it showed when
        // the hole came.
        if !self.lateHoles.isEmpty {
            self.shownWhenHoled.formUnion(self.lastSampledIds)
        }
        return HistoryViewLoadedSample(anchor: self.anchor, entries: result, unrenderedEntries: unrendered, holesToLower: holesToLower, holesToHigher: holesToHigher, hole: sampledHole)
    }
}

private func fetchHoles(postbox: PostboxImpl, locations: MessageHistoryViewInput, tag: HistoryViewInputTag?, namespaces: MessageIdNamespaces) -> [PeerIdAndNamespace: IndexSet] {
    var peerIds: [PeerId] = []
    var threadId: Int64?
    switch locations {
    case let .single(peerId, threadIdValue):
        peerIds.append(peerId)
        threadId = threadIdValue
    case let .associated(peerId, associatedId):
        peerIds.append(peerId)
        if let associatedId = associatedId {
            peerIds.append(associatedId.peerId)
        }
    case let .external(input):
        switch input.content {
        case let .thread(peerId, _, _):
            peerIds.append(peerId)
        case let .messages(_, holes, _):
            let key = PeerIdAndNamespace(peerId: PeerId(namespace: PeerId.Namespace.max, id: PeerId.Id.max), namespace: 0)
            if let namespaceHoles = holes[0] {
                return [key: namespaceHoles]
            } else {
                return [:]
            }
        }
    }
    switch locations {
    case .single, .associated:
        var holesBySpace: [PeerIdAndNamespace: IndexSet] = [:]
        switch tag {
        case .tag, .none:
            let holeSpace: MessageHistoryHoleSpace
            if case let .tag(value) = tag {
                holeSpace = .tag(value)
            } else {
                holeSpace = .everywhere
            }
            
            for peerId in peerIds {
                if let threadId = threadId {
                    for namespace in postbox.messageHistoryThreadHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, holeSpace: holeSpace) {
                        if namespaces.contains(namespace) {
                            let indices = postbox.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: holeSpace, range: 1 ... (Int32.max - 1))
                            if !indices.isEmpty {
                                let peerIdAndNamespace = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
                                assert(canContainHoles(peerIdAndNamespace, input: .automatic(threadId: threadId, tagInfo: tag.flatMap { tag in
                                    switch tag {
                                    case let .tag(value):
                                        return MessageHistoryInput.TagInfo.tag(MessageHistoryInput.Tagged(tag: value, appendMessagesFromTheSameGroup: false))
                                    case .customTag:
                                        assertionFailure()
                                        return nil
                                    }
                                }), seedConfiguration: postbox.seedConfiguration))
                                holesBySpace[peerIdAndNamespace] = indices
                            }
                        }
                    }
                } else {
                    for namespace in postbox.messageHistoryHoleIndexTable.existingNamespaces(peerId: peerId, holeSpace: holeSpace) {
                        if namespaces.contains(namespace) {
                            let indices = postbox.messageHistoryHoleIndexTable.closest(peerId: peerId, namespace: namespace, space: holeSpace, range: 1 ... (Int32.max - 1))
                            if !indices.isEmpty {
                                let peerIdAndNamespace = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
                                assert(canContainHoles(peerIdAndNamespace, input: .automatic(threadId: nil, tagInfo: tag.flatMap { tag in
                                    switch tag {
                                    case let .tag(value):
                                        return MessageHistoryInput.TagInfo.tag(MessageHistoryInput.Tagged(tag: value, appendMessagesFromTheSameGroup: false))
                                    case .customTag:
                                        assertionFailure()
                                        return nil
                                    }
                                }), seedConfiguration: postbox.seedConfiguration))
                                holesBySpace[peerIdAndNamespace] = indices
                            }
                        }
                    }
                }
            }
        case let .customTag(customTag, regularTag):
            if let regularTag {
                for peerId in peerIds {
                    for namespace in postbox.messageCustomTagWithTagHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag.rawValue) {
                        if namespaces.contains(namespace) {
                            let indices = postbox.messageCustomTagWithTagHoleIndexTable.closest(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, namespace: namespace, range: 1 ... (Int32.max - 1))
                            if !indices.isEmpty {
                                let peerIdAndNamespace = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
                                assert(canContainHoles(peerIdAndNamespace, input: .automatic(threadId: threadId, tagInfo: MessageHistoryInput.TagInfo.customTag(MessageHistoryInput.CustomTagged(tag: customTag, regularTag: regularTag))), seedConfiguration: postbox.seedConfiguration))
                                holesBySpace[peerIdAndNamespace] = indices
                            }
                        }
                    }
                }
            } else {
                for peerId in peerIds {
                    for namespace in postbox.messageCustomTagHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, tag: customTag) {
                        if namespaces.contains(namespace) {
                            let indices = postbox.messageCustomTagHoleIndexTable.closest(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: 1 ... (Int32.max - 1))
                            if !indices.isEmpty {
                                let peerIdAndNamespace = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
                                assert(canContainHoles(peerIdAndNamespace, input: .automatic(threadId: threadId, tagInfo: MessageHistoryInput.TagInfo.customTag(MessageHistoryInput.CustomTagged(tag: customTag, regularTag: regularTag))), seedConfiguration: postbox.seedConfiguration))
                                holesBySpace[peerIdAndNamespace] = indices
                            }
                        }
                    }
                }
            }
        }
        
        return holesBySpace
    case let .external(input):
        switch input.content {
        case let .thread(_, _, holes):
            var holesBySpace: [PeerIdAndNamespace: IndexSet] = [:]
            for peerId in peerIds {
                for (namespace, indices) in holes {
                    if namespaces.contains(namespace) {
                        if !indices.isEmpty {
                            let peerIdAndNamespace = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
                            assert(canContainHoles(peerIdAndNamespace, input: .external(input, tag.flatMap { tag in
                                switch tag {
                                case let .tag(value):
                                    return value
                                case .customTag:
                                    assertionFailure()
                                    return nil
                                }
                            }), seedConfiguration: postbox.seedConfiguration))
                            holesBySpace[peerIdAndNamespace] = indices
                        }
                    }
                }
            }
            return holesBySpace
        case .messages:
            return [:]
        }
    }
}

enum HistoryViewLoadingSample {
    case ready(HistoryViewAnchor, HistoryViewHoles)
    case loadHole(PeerId, MessageId.Namespace, HistoryViewInputTag?, Int64?, MessageId.Id)
}

final class HistoryViewLoadingState {
    var messageId: MessageId
    let tag: HistoryViewInputTag?
    let threadId: Int64?
    let halfLimit: Int
    var holes: HistoryViewHoles
    /// Whether `checkAndSample` renders the anchor message (and its album) while the hole still covers it.
    let includeAnchorWhileLoading: Bool
    /// The anchor's index and rendered entries, set by `checkAndSample` while the hole covers the anchor;
    /// empty when the message is not stored or the flag is off.
    private(set) var anchorIndex: MessageIndex?
    private(set) var anchorEntries: [MessageHistoryMessageEntry] = []
    
    init(postbox: PostboxImpl, locations: MessageHistoryViewInput, tag: HistoryViewInputTag?, threadId: Int64?, namespaces: MessageIdNamespaces, messageId: MessageId, halfLimit: Int, includeAnchorWhileLoading: Bool = false) {
        self.messageId = messageId
        self.tag = tag
        self.threadId = threadId
        self.halfLimit = halfLimit
        self.includeAnchorWhileLoading = includeAnchorWhileLoading
        self.holes = HistoryViewHoles(holesBySpace: fetchHoles(postbox: postbox, locations: locations, tag: tag, namespaces: namespaces))
    }
    
    func insertHole(space: PeerIdAndNamespace, range: ClosedRange<MessageId.Id>) -> Bool {
        return self.holes.insertHole(space: space, range: range)
    }
    
    func removeHole(space: PeerIdAndNamespace, range: ClosedRange<MessageId.Id>) -> Bool {
        return self.holes.removeHole(space: space, range: range)
    }
    
    func checkAndSample(postbox: PostboxImpl) -> HistoryViewLoadingSample {
        while true {
            if let indices = self.holes.holesBySpace[PeerIdAndNamespace(peerId: self.messageId.peerId, namespace: self.messageId.namespace)] {
                if indices.contains(Int(messageId.id)) {
                    self.sampleAnchorEntries(postbox: postbox)
                    return .loadHole(messageId.peerId, messageId.namespace, self.tag, self.threadId, messageId.id)
                }
            }
            
            if let index = postbox.messageHistoryIndexTable.getIndex(self.messageId) {
                return .ready(.index(index), self.holes)
            }
            if let nextHigherIndex = postbox.messageHistoryIndexTable.indexForId(higherThan: self.messageId) {
                self.messageId = nextHigherIndex.id
            } else {
                return .ready(.upperBound, self.holes)
            }
        }
    }
    
    /// Renders the stored anchor and its album the way loaded entries are rendered, so a consumer can
    /// show the cached message before the hole around it is filled.
    private func sampleAnchorEntries(postbox: PostboxImpl) {
        self.anchorIndex = nil
        self.anchorEntries = []
        guard self.includeAnchorWhileLoading, let index = postbox.messageHistoryIndexTable.getIndex(self.messageId), let message = postbox.messageHistoryTable.getMessage(index) else {
            return
        }
        self.anchorIndex = index
        let group = postbox.messageHistoryTable.getMessageGroup(at: index, limit: 20) ?? [message]
        var entries: [MessageHistoryMessageEntry] = []
        for intermediate in group {
            let rendered = postbox.messageHistoryTable.renderMessage(intermediate, peerTable: postbox.peerTable, threadIndexTable: postbox.messageHistoryThreadIndexTable, storyTable: postbox.storyTable)
            var authorIsContact = false
            if let author = rendered.author {
                authorIsContact = postbox.contactsTable.isContact(peerId: author.id)
            }
            entries.append(MessageHistoryMessageEntry(message: rendered, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: authorIsContact)))
        }
        self.anchorEntries = entries.sorted(by: { $0.message.index < $1.message.index })
    }
}

enum HistoryViewSample {
    case loaded(HistoryViewLoadedSample)
    case loading(HistoryViewLoadingSample)
}

enum HistoryViewState {
    case loaded(HistoryViewLoadedState)
    case loading(HistoryViewLoadingState)
    
    init(postbox: PostboxImpl, inputAnchor: HistoryViewInputAnchor, tag: HistoryViewInputTag?, appendMessagesFromTheSameGroup: Bool, namespaces: MessageIdNamespaces, statistics: MessageHistoryViewOrderStatistics, ignoreMessagesInTimestampRange: ClosedRange<Int32>?, ignoreMessageIds: Set<MessageId>, halfLimit: Int, locations: MessageHistoryViewInput, includeAnchorWhileLoading: Bool = false) {
        switch inputAnchor {
        case let .index(index):
            self = .loaded(HistoryViewLoadedState(anchor: .index(index), tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: HistoryViewHoles(holesBySpace: fetchHoles(postbox: postbox, locations: locations, tag: tag, namespaces: namespaces))))
        case .lowerBound:
            self = .loaded(HistoryViewLoadedState(anchor: .lowerBound, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: HistoryViewHoles(holesBySpace: fetchHoles(postbox: postbox, locations: locations, tag: tag, namespaces: namespaces))))
        case .upperBound:
            self = .loaded(HistoryViewLoadedState(anchor: .upperBound, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: HistoryViewHoles(holesBySpace: fetchHoles(postbox: postbox, locations: locations, tag: tag, namespaces: namespaces))))
        case .unread:
            let anchorPeerId: PeerId
            switch locations {
            case let .single(peerId, threadId):
                anchorPeerId = peerId
                if threadId != nil {
                    self = .loaded(HistoryViewLoadedState(anchor: .upperBound, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: HistoryViewHoles(holesBySpace: fetchHoles(postbox: postbox, locations: locations, tag: tag, namespaces: namespaces))))
                    return
                }
            case let .associated(peerId, _):
                anchorPeerId = peerId
            case .external:
                self = .loaded(HistoryViewLoadedState(anchor: .upperBound, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: HistoryViewHoles(holesBySpace: fetchHoles(postbox: postbox, locations: locations, tag: tag, namespaces: namespaces))))
                return
            }
            if postbox.chatListIndexTable.get(peerId: anchorPeerId).includedIndex(peerId: anchorPeerId) != nil, let combinedState = postbox.readStateTable.getCombinedState(anchorPeerId) {
                var messageId: MessageId?
                var anchor: HistoryViewAnchor?
            loop: for (namespace, state) in combinedState.states {
                switch state {
                case let .idBased(maxIncomingReadId, _, _, count, _):
                    if count == 0 {
                        anchor = .upperBound
                        break loop
                    } else {
                        messageId = MessageId(peerId: anchorPeerId, namespace: namespace, id: maxIncomingReadId)
                        break loop
                    }
                case let .indexBased(maxIncomingReadIndex, _, count, _):
                    if count == 0 {
                        anchor = .upperBound
                        break loop
                    } else {
                        anchor = .index(maxIncomingReadIndex)
                        break loop
                    }
                }
            }
                if let messageId = messageId {
                    let loadingState = HistoryViewLoadingState(postbox: postbox, locations: locations, tag: tag, threadId: nil, namespaces: namespaces, messageId: messageId, halfLimit: halfLimit)
                    let sampledState = loadingState.checkAndSample(postbox: postbox)
                    switch sampledState {
                    case let .ready(anchor, holes):
                        self = .loaded(HistoryViewLoadedState(anchor: anchor, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: holes))
                    case .loadHole:
                        self = .loading(loadingState)
                    }
                } else {
                    self = .loaded(HistoryViewLoadedState(anchor: anchor ?? .upperBound, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: HistoryViewHoles(holesBySpace: fetchHoles(postbox: postbox, locations: locations, tag: tag, namespaces: namespaces))))
                }
            } else {
                preconditionFailure()
            }
        case let .message(messageId):
            var threadId: Int64?
            switch locations {
            case let .single(_, threadIdValue):
                threadId = threadIdValue
            case let .external(input):
                switch input.content {
                case let .thread(_, id, _):
                    threadId = id
                case .messages:
                    break
                }
            default:
                break
            }
            let loadingState = HistoryViewLoadingState(postbox: postbox, locations: locations, tag: tag, threadId: threadId, namespaces: namespaces, messageId: messageId, halfLimit: halfLimit, includeAnchorWhileLoading: includeAnchorWhileLoading)
            let sampledState = loadingState.checkAndSample(postbox: postbox)
            switch sampledState {
            case let .ready(anchor, holes):
                self = .loaded(HistoryViewLoadedState(anchor: anchor, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, statistics: statistics, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, halfLimit: halfLimit, locations: locations, postbox: postbox, holes: holes))
            case .loadHole:
                self = .loading(loadingState)
            }
        }
    }
    
    func sample(postbox: PostboxImpl, clipHoles: Bool, keptMessageIds: Set<MessageId>, renderEntries: Bool = true) -> HistoryViewSample {
        switch self {
        case let .loading(loadingState):
            return .loading(loadingState.checkAndSample(postbox: postbox))
        case let .loaded(loadedState):
            return .loaded(loadedState.completeAndSample(postbox: postbox, clipHoles: clipHoles, keptMessageIds: keptMessageIds, renderEntries: renderEntries))
        }
    }
}

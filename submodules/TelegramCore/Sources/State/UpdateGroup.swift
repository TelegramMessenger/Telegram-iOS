import Foundation
internal import TelegramApi
import Postbox

enum UpdateGroup {
    case withPts(updates: [Api.Update], users: [Api.User], chats: [Api.Chat])
    case withQts(updates: [Api.Update], users: [Api.User], chats: [Api.Chat])
    case withSeq(updates: [Api.Update], seqRange: SequenceSpan, date: Int32, users: [Api.User], chats: [Api.Chat])
    case withDate(updates: [Api.Update], date: Int32, users: [Api.User], chats: [Api.Chat])
    /// A session reset or `updatesTooLong`: updates may have been lost. Carries the requests the reset leaves valid
    /// (`NetworkSessionResetValidRequests`; `.none` for `updatesTooLong`).
    case reset(NetworkSessionResetValidRequests)
    case updatePts(pts: Int32, ptsCount: Int32)
    case updateChannelPts(channelId: Int64, pts: Int32, ptsCount: Int32)
    case ensurePeerHasLocalState(id: PeerId)
    
    var updates: [Api.Update] {
        switch self {
            case let .withPts(updates, _, _):
                return updates
            case let .withDate(updates, _, _, _):
                return updates
            case let .withQts(updates, _, _):
                return updates
            case let .withSeq(updates, _, _, _, _):
                return updates
            case .reset, .updatePts, .updateChannelPts, .ensurePeerHasLocalState:
                return []
        }
    }
    
    var users: [Api.User] {
        switch self {
            case let .withPts(_, users, _):
                return users
            case let .withDate(_, _, users, _):
                return users
            case let .withQts(_, users, _):
                return users
            case let .withSeq(_, _, _, users, _):
                return users
            case .reset, .updatePts, .updateChannelPts, .ensurePeerHasLocalState:
                return []
        }
    }
    
    var chats: [Api.Chat] {
        switch self {
            case let .withPts(_, _, chats):
                return chats
            case let .withDate(_, _, _, chats):
                return chats
            case let .withQts(_, _, chats):
                return chats
            case let .withSeq(_, _, _, _, chats):
                return chats
            case .reset, .updatePts, .updateChannelPts, .ensurePeerHasLocalState:
                return []
        }
    }
}

extension UpdateGroup {
    /// The group without the updates `predicate` picks; its sequence fields, chats and users kept.
    func withoutUpdates(where predicate: (Api.Update) -> Bool) -> UpdateGroup {
        switch self {
        case let .withPts(updates, users, chats):
            return .withPts(updates: updates.filter { !predicate($0) }, users: users, chats: chats)
        case let .withQts(updates, users, chats):
            return .withQts(updates: updates.filter { !predicate($0) }, users: users, chats: chats)
        case let .withSeq(updates, seqRange, date, users, chats):
            return .withSeq(updates: updates.filter { !predicate($0) }, seqRange: seqRange, date: date, users: users, chats: chats)
        case let .withDate(updates, date, users, chats):
            return .withDate(updates: updates.filter { !predicate($0) }, date: date, users: users, chats: chats)
        case .reset, .updatePts, .updateChannelPts, .ensurePeerHasLocalState:
            return self
        }
    }
}

/// The pts span of a common-box update that carries one.
func apiUpdatePtsRange(_ update: Api.Update) -> SequenceSpan? {
    switch update {
        case let .updateDeleteMessages(updateDeleteMessagesData):
            let (pts, ptsCount) = (updateDeleteMessagesData.pts, updateDeleteMessagesData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateNewMessage(updateNewMessageData):
            let (pts, ptsCount) = (updateNewMessageData.pts, updateNewMessageData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateReadHistoryInbox(updateReadHistoryInboxData):
            let (pts, ptsCount) = (updateReadHistoryInboxData.pts, updateReadHistoryInboxData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateReadHistoryOutbox(updateReadHistoryOutboxData):
            let (pts, ptsCount) = (updateReadHistoryOutboxData.pts, updateReadHistoryOutboxData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateEditMessage(updateEditMessageData):
            let (pts, ptsCount) = (updateEditMessageData.pts, updateEditMessageData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateReadMessagesContents(updateReadMessagesContentsData):
            let (pts, ptsCount) = (updateReadMessagesContentsData.pts, updateReadMessagesContentsData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateWebPage(updateWebPageData):
            let (pts, ptsCount) = (updateWebPageData.pts, updateWebPageData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateFolderPeers(updateFolderPeersData):
            let (pts, ptsCount) = (updateFolderPeersData.pts, updateFolderPeersData.ptsCount)
            if ptsCount != 0 {
                return SequenceSpan(end: pts, count: ptsCount)
            } else {
                return nil
            }
        case let .updatePinnedMessages(updatePinnedMessagesData):
            let (pts, ptsCount) = (updatePinnedMessagesData.pts, updatePinnedMessagesData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        case let .updateMessageWidgetData(updateMessageWidgetDataData):
            let (pts, ptsCount) = (updateMessageWidgetDataData.pts, updateMessageWidgetDataData.ptsCount)
            return SequenceSpan(end: pts, count: ptsCount)
        default:
            return nil
    }
}

/// The qts span of an update that carries one.
func apiUpdateQtsRange(_ update: Api.Update) -> SequenceSpan? {
    switch update {
        case let .updateNewEncryptedMessage(updateNewEncryptedMessageData):
            let qts = updateNewEncryptedMessageData.qts
            return SequenceSpan(end: qts, count: 1)
        case _:
            return nil
    }
}

struct PtsUpdate {
    let update: Api.Update?
    let ptsRange: SequenceSpan
    let users: [Api.User]
    let chats: [Api.Chat]
}

struct QtsUpdate {
    let update: Api.Update
    let qtsRange: SequenceSpan
    let users: [Api.User]
    let chats: [Api.Chat]
}

struct SeqUpdates {
    let updates: [Api.Update]
    let seqRange: SequenceSpan
    let date: Int32
    let users: [Api.User]
    let chats: [Api.Chat]
}

func ptsUpdates(_ groups: [UpdateGroup]) -> [PtsUpdate] {
    var result: [PtsUpdate] = []
    
    for group in groups {
        switch group {
        case let .withPts(updates, users, chats):
            for update in updates {
                if let ptsRange = apiUpdatePtsRange(update) {
                    result.append(PtsUpdate(update: update, ptsRange: ptsRange, users: users, chats: chats))
                }
            }
        case let .updatePts(pts, ptsCount):
                result.append(PtsUpdate(update: nil, ptsRange: SequenceSpan(end: pts, count: ptsCount), users: [], chats: []))
        case _:
            break
        }
    }
    
    result.sort(by: { $0.ptsRange.end < $1.ptsRange.end })
    
    return result
}

func qtsUpdates(_ groups: [UpdateGroup]) -> [QtsUpdate] {
    var result: [QtsUpdate] = []
    
    for group in groups {
        switch group {
            case let .withQts(updates, users, chats):
                for update in updates {
                    if let qtsRange = apiUpdateQtsRange(update) {
                        result.append(QtsUpdate(update: update, qtsRange: qtsRange, users: users, chats: chats))
                    }
                }
                break
            case _:
                break
        }
    }
    
    result.sort(by: { $0.qtsRange.end < $1.qtsRange.end })
    
    return result
}

func seqGroups(_ groups: [UpdateGroup]) -> [SeqUpdates] {
    var result: [SeqUpdates] = []
    
    for group in groups {
        switch group {
            case let .withSeq(updates, seqRange, date, users, chats):
                result.append(SeqUpdates(updates: updates, seqRange: seqRange, date: date, users: users, chats: chats))
            case _:
                break
        }
    }
    
    return result
}

func dateGroups(_ groups: [UpdateGroup]) -> [UpdateGroup] {
    var result: [UpdateGroup] = []
    
    for group in groups {
        switch group {
            case .withDate:
                result.append(group)
            case _:
                break
        }
    }
    
    return result
}

func groupUpdates(_ updates: [Api.Update], users: [Api.User], chats: [Api.Chat], date: Int32, seqRange: SequenceSpan?) -> [UpdateGroup] {
    var updatesWithPts: [Api.Update] = []
    var updatesWithQts: [Api.Update] = []
    var otherUpdates: [Api.Update] = []
    
    for update in updates {
        if let _ = apiUpdatePtsRange(update) {
            updatesWithPts.append(update)
        } else if let _ = apiUpdateQtsRange(update) {
            updatesWithQts.append(update)
        } else {
            otherUpdates.append(update)
        }
    }
    
    var groups: [UpdateGroup] = []
    if updatesWithPts.count != 0 {
        groups.append(.withPts(updates: updatesWithPts, users: users, chats: chats))
    }
    if updatesWithQts.count != 0 {
        groups.append(.withQts(updates: updatesWithQts, users: users, chats: chats))
    }
    
    if let seqRange = seqRange {
        groups.append(.withSeq(updates: otherUpdates, seqRange: seqRange, date: date, users: users, chats: chats))
    } else {
        groups.append(.withDate(updates: otherUpdates, date: date, users: users, chats: chats))
    }
    
    return groups
}

import Foundation
import TelegramCore
import AccountContext
import ChatHistoryEntry
import ChatMessageItemCommon
import TelegramPresentationData

func supportInsertUnreadEntry(entries: inout [ChatHistoryEntry], afterIncomingId unreadEntryAfterIncomingId: Int32, presentationData: ChatPresentationData) {
    var previousIndex: EngineMessage.Index?
    for i in entries.indices {
        let messages: [EngineRawMessage]
        switch entries[i] {
        case let .MessageEntry(message, _, _, _, _, _):
            messages = [message]
        case let .MessageGroupEntry(_, groupMessages, _):
            messages = groupMessages.map { $0.0 }
        default:
            continue
        }
        if messages.contains(where: { $0.id.namespace == Namespaces.Message.Cloud && $0.flags.contains(.Incoming) && $0.id.id > unreadEntryAfterIncomingId }) {
            if let previousIndex {
                entries.insert(.UnreadEntry(previousIndex, presentationData), at: i)
            }
            break
        }
        previousIndex = messages.map({ $0.index }).max() ?? previousIndex
    }
}

func supportExpandTrailingTags(entries: inout [ChatHistoryEntry], context: AccountContext, reachesStart: Bool, reachesEnd: Bool) {
    guard let supportContext = context.supportContext, supportContext.currentTrailingTags else {
        return
    }
    let hasTrailingTags: (EngineRawMessage) -> Bool = { message in
        return message.effectivelyIncoming(context.account.peerId) && trailingHashtagFooter(text: message.text, entities: message.textEntitiesAttribute?.entities ?? [], isCaption: !message.media.isEmpty) != nil
    }
    var taggedPositions: [Int] = []
    var unreadDividerPosition: Int?
    for i in entries.indices {
        switch entries[i] {
        case let .MessageEntry(message, _, _, _, _, _):
            if hasTrailingTags(message) {
                taggedPositions.append(i)
            }
        case let .MessageGroupEntry(_, messages, _):
            if messages.contains(where: { hasTrailingTags($0.0) }) {
                taggedPositions.append(i)
            }
        case .UnreadEntry:
            unreadDividerPosition = i
        default:
            break
        }
    }
    let expandedPositions = trailingTagsExpandedPositions(
        taggedPositions: taggedPositions,
        unreadDividerPosition: unreadDividerPosition,
        collapsesMiddle: supportContext.currentCollapseMiddleTags,
        reachesStart: reachesStart,
        reachesEnd: reachesEnd
    )
    for i in expandedPositions {
        switch entries[i] {
        case let .MessageEntry(message, presentationData, isRead, location, selection, attributes):
            var attributes = attributes
            attributes.expandsTrailingTags = true
            entries[i] = .MessageEntry(message, presentationData, isRead, location, selection, attributes)
        case let .MessageGroupEntry(groupStableId, messages, presentationData):
            if let index = messages.lastIndex(where: { hasTrailingTags($0.0) }) {
                var messages = messages
                messages[index].3.expandsTrailingTags = true
                entries[i] = .MessageGroupEntry(groupStableId, messages, presentationData)
            }
        default:
            break
        }
    }
}

import Foundation
import Postbox

/// The server's copy of a message the account already stores, keeping what the server's copy does not carry:
/// the outgoing live-location tag, the stored Incoming flag, a non-empty translation (a text, or a rich message's page)
/// while the text, the entities and a rich message's page's blocks are unchanged, a resolved fact check over a pending one with
/// the same hash, and unlocked paid media.
/// (`SeedConfiguration.mergeMessageAttributes`, which Postbox applies to every update, keeps the rest.)
/// Used by edit updates and by feed pages, which refresh posts the account may already store.
func mergedServerMessageUpdate(previous previousMessage: Message, updated message: StoreMessage) -> StoreMessage {
    var updatedFlags = message.flags
    var updatedLocalTags = message.localTags
    var updatedAttributes = message.attributes
    if previousMessage.localTags.contains(.OutgoingLiveLocation) {
        updatedLocalTags.insert(.OutgoingLiveLocation)
    }
    if previousMessage.flags.contains(.Incoming) {
        updatedFlags.insert(.Incoming)
    } else {
        updatedFlags.remove(.Incoming)
    }

    if previousMessage.text == message.text {
        let previousEntities = previousMessage.textEntitiesAttribute?.entities ?? []
        let updatedEntities = (message.attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities ?? []
        // Not an empty one (an empty `translateText` result, stored as is): the bubble shimmers while its translation is
        // empty, and the history never asks again for a message whose translation has its target. A rich message's
        // translation is its page, stored with no text (`translateRichMessage`), and is kept while the page's blocks (its
        // texts, and its media by id) are the same: an edit of the page alone keeps the plain text, and a copy differing
        // elsewhere (a photo's refreshed file reference) is no edit. Compared as the server sends the page
        // (`instantPage`): the stored one may also carry its full version, which the server's copy never has.
        if previousEntities == updatedEntities, let translation = previousMessage.attributes.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute, !translation.text.isEmpty || translation.instantPage != nil, richPageBlocksAreUnchanged(previous: previousMessage.attributes, updated: message.attributes) {
            if message.attributes.firstIndex(where: { $0 is TranslationMessageAttribute }) == nil {
                updatedAttributes.append(translation)
            }
        }
    }

    if let previousFactCheckAttribute = previousMessage.attributes.first(where: { $0 is FactCheckMessageAttribute }) as? FactCheckMessageAttribute, let updatedFactCheckAttribute = message.attributes.first(where: { $0 is FactCheckMessageAttribute }) as? FactCheckMessageAttribute {
        if case .Pending = updatedFactCheckAttribute.content, updatedFactCheckAttribute.hash == previousFactCheckAttribute.hash {
            updatedAttributes.removeAll(where: { $0 is FactCheckMessageAttribute })
            updatedAttributes.append(previousFactCheckAttribute)
        }
    }

    updatedAttributes = mergedServerReactionAttributes(previous: previousMessage.attributes, updated: updatedAttributes)

    var updatedMedia = message.media
    if let previousPaidContent = previousMessage.media.first(where: { $0 is TelegramMediaPaidContent }) as? TelegramMediaPaidContent, case .full = previousPaidContent.extendedMedia.first {
        updatedMedia = previousMessage.media
    }

    return message.withUpdatedLocalTags(updatedLocalTags).withUpdatedFlags(updatedFlags).withUpdatedAttributes(updatedAttributes).withUpdatedMedia(updatedMedia)
}

private func mergedServerReactionAttributes(previous: [MessageAttribute], updated: [MessageAttribute]) -> [MessageAttribute] {
    var result = updated
    for attribute in previous {
        if attribute is PendingReactionsMessageAttribute, !result.contains(where: { $0 is PendingReactionsMessageAttribute }) {
            result.append(attribute)
        } else if attribute is PendingStarsReactionsMessageAttribute, !result.contains(where: { $0 is PendingStarsReactionsMessageAttribute }) {
            result.append(attribute)
        }
    }
    guard let previousReactions = previous.first(where: { $0 is ReactionsMessageAttribute }) as? ReactionsMessageAttribute,
          previousReactions.reactions.contains(where: { $0.isSelected }),
          let index = result.firstIndex(where: { $0 is ReactionsMessageAttribute }),
          let updatedReactions = result[index] as? ReactionsMessageAttribute,
          !updatedReactions.reactions.contains(where: { $0.isSelected }) else {
        return result
    }
    var reactions = updatedReactions.reactions
    var changed = false
    for i in 0 ..< reactions.count {
        guard let own = previousReactions.reactions.first(where: { $0.value == reactions[i].value }), let chosenOrder = own.chosenOrder, reactions[i].count >= own.count else {
            continue
        }
        reactions[i].chosenOrder = chosenOrder
        changed = true
    }
    if changed {
        result[index] = ReactionsMessageAttribute(canViewList: updatedReactions.canViewList, isTags: updatedReactions.isTags, reactions: reactions, recentPeers: updatedReactions.recentPeers, topPeers: updatedReactions.topPeers)
    }
    return result
}

/// Whether a rich message's page blocks are the same in the stored message and the server's copy (both without a page
/// counts as the same). The stored blocks have been through Postbox's coding and the copy's have not, and a block can
/// come back from it unlike itself (an embedded post with no webpage: nil from the server, `MediaId(0, 0)` decoded),
/// so the copy's are compared as they would be stored. Also the rule of a history fill's copy (`keptTranslation`).
func richPageBlocksAreUnchanged(previous: [MessageAttribute], updated: [MessageAttribute]) -> Bool {
    let previousBlocks = (previous.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute)?.instantPage.blocks
    guard let updatedBlocks = (updated.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute)?.instantPage.blocks else {
        return previousBlocks == nil
    }
    guard let previousBlocks else {
        return false
    }
    let encoder = PostboxEncoder()
    encoder.encodeObjectArray(updatedBlocks, forKey: "b")
    let storedUpdatedBlocks: [InstantPageBlock] = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())).decodeObjectArrayWithDecoderForKey("b")
    return previousBlocks == storedUpdatedBlocks
}

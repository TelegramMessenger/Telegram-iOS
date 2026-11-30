import Foundation
import TelegramCore

/// A post's text cut to `maxLength` UTF-16 units (the unit entity ranges count in), with its entities cut to
/// match. A feed row shows three lines and is built on the main thread as it scrolls in, where building and
/// typesetting the whole of a long post cost as much as the rest of the row.
///
/// The cut never splits a composed character. An entity that runs past it is shortened, except a custom emoji
/// or a formatted date, which stand for their whole range and are dropped.
public func newsPreviewTextPrefix(_ text: String, entities: [MessageTextEntity], maxLength: Int) -> (text: String, entities: [MessageTextEntity]) {
    let string = text as NSString
    guard string.length > maxLength else {
        return (text, entities)
    }
    let cut = string.rangeOfComposedCharacterSequence(at: max(0, maxLength)).location
    var result: [MessageTextEntity] = []
    for entity in entities {
        if entity.range.lowerBound >= cut {
            continue
        }
        if entity.range.upperBound <= cut {
            result.append(entity)
            continue
        }
        switch entity.type {
        case .CustomEmoji, .FormattedDate:
            continue
        default:
            result.append(MessageTextEntity(range: entity.range.lowerBound ..< cut, type: entity.type))
        }
    }
    return (string.substring(to: cut), result)
}

/// Where a search result's preview text starts (UTF-16), so that its first match is on the row's lines: the chat list's
/// rule (`ChatListItem`). A match in the first 24 characters keeps the start; a later one starts the text at the nearest
/// word more than 12 characters before it, or at the start when there is none.
public func newsSearchSnippetStart(_ text: String, firstMatchOffset: Int) -> Int {
    guard firstMatchOffset > 24 else {
        return 0
    }
    let string = text as NSString
    let origin = min(firstMatchOffset, string.length)
    var start = 0
    string.enumerateSubstrings(in: NSRange(location: 0, length: origin), options: [.byWords, .reverse]) { _, range, _, stop in
        if origin - range.location > 12 || range.location == 0 {
            start = range.location
            stop.pointee = true
        }
    }
    return start
}

/// A post's text from `start` UTF-16 units on, with its entities moved to match. A start inside a composed character
/// moves past it; an entity across the start is shortened, except a custom emoji or a formatted date, which stand for
/// their whole range and are dropped.
public func newsPreviewTextSuffix(_ text: String, entities: [MessageTextEntity], from start: Int) -> (text: String, entities: [MessageTextEntity]) {
    let string = text as NSString
    guard start > 0 else {
        return (text, entities)
    }
    guard start < string.length else {
        return ("", [])
    }
    let composed = string.rangeOfComposedCharacterSequence(at: start)
    let cut = composed.location == start ? start : composed.location + composed.length
    var result: [MessageTextEntity] = []
    for entity in entities {
        if entity.range.upperBound <= cut {
            continue
        }
        if entity.range.lowerBound >= cut {
            result.append(MessageTextEntity(range: (entity.range.lowerBound - cut) ..< (entity.range.upperBound - cut), type: entity.type))
            continue
        }
        switch entity.type {
        case .CustomEmoji, .FormattedDate:
            continue
        default:
            result.append(MessageTextEntity(range: 0 ..< (entity.range.upperBound - cut), type: entity.type))
        }
    }
    return (string.substring(from: cut), result)
}

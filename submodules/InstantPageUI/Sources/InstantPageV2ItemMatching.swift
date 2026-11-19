import Foundation
import TelegramCore

/// Which item of a page's previous layout each item of its next layout continues: the one whose view it takes over
/// (`InstantPageV2View.update`) and whose reveal position it keeps (`instantPageV2RevealedCount(carrying:…)`).
///
/// A streamed reply's page is laid out anew with every draft and with the final message, which can add, drop or move
/// blocks anywhere: the final message quotes the prompt above the reply and drops the thinking block. Matching by
/// position would pair the reply's paragraph with the quote's text. The items are matched by an order-preserving diff
/// instead (Myers, `difference(from:by:)`), in four passes, each within the gaps the ones before it leave:
/// 1. the same content: the same text; the same media (by id, or by `InstantPageMedia.index` for media without one);
///    the same details block (`index`);
/// 2. content that continues: text that starts with the other's (a paragraph growing as the reply streams in, or a
///    draft shorter than the one before); media under the same index (the Local→Cloud flip rewrites every media id);
/// 3. text that continues once formatting is set aside: its letters and digits start with the other's. A draft can
///    show what the final message formats (markdown markers, a list item's dash), or the reverse;
/// 4. items whose views hold nothing tied to content (thinking, dividers, list markers, quote bars and frames, tables,
///    buttons), by kind: they pair up between the content around them. A thinking block's title changes in place.
///
/// Text that changed otherwise, and other media, are new items.
///
/// Returns, for each new item, the index of the old item it continues, or nil for a new item.
func instantPageV2MatchItems(from old: [InstantPageV2LaidOutItem], to new: [InstantPageV2LaidOutItem]) -> [Int?] {
    var result: [Int?] = Array(repeating: nil, count: new.count)
    if old.isEmpty || new.isEmpty {
        return result
    }
    let oldSignatures = old.map(InstantPageV2ItemSignature.init)
    let newSignatures = new.map(InstantPageV2ItemSignature.init)
    instantPageV2MatchInGaps(&result, old: oldSignatures, new: newSignatures, by: { $0.isSame(as: $1) })
    instantPageV2MatchInGaps(&result, old: oldSignatures, new: newSignatures, by: { $0.isContinued(by: $1) })
    instantPageV2MatchInGaps(&result, old: oldSignatures, new: newSignatures, by: { $0.isContinuedIgnoringFormatting(by: $1) })
    instantPageV2MatchInGaps(&result, old: oldSignatures, new: newSignatures, by: { $0.isOfTheSameKindWithoutContent(as: $1) })
    return result
}

/// Pairs, by `areEquivalent`, the items between each two consecutive pairs `result` already holds (and before the
/// first and after the last).
private func instantPageV2MatchInGaps(_ result: inout [Int?], old: [InstantPageV2ItemSignature], new: [InstantPageV2ItemSignature], by areEquivalent: (InstantPageV2ItemSignature, InstantPageV2ItemSignature) -> Bool) {
    func matchGap(old oldRange: Range<Int>, new newRange: Range<Int>, into result: inout [Int?]) {
        if oldRange.isEmpty || newRange.isEmpty {
            return
        }
        let difference = new[newRange].difference(from: old[oldRange], by: areEquivalent)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case let .remove(offset, _, _):
                removed.insert(offset)
            case let .insert(offset, _, _):
                inserted.insert(offset)
            }
        }
        // What the difference neither removes nor inserts is kept, in the same order on both sides.
        var oldOffset = 0
        for newOffset in 0 ..< newRange.count where !inserted.contains(newOffset) {
            while removed.contains(oldOffset) {
                oldOffset += 1
            }
            result[newRange.lowerBound + newOffset] = oldRange.lowerBound + oldOffset
            oldOffset += 1
        }
    }

    let pairs = result.enumerated().compactMap { newIndex, oldIndex in oldIndex.map { (old: $0, new: newIndex) } }
    var oldStart = 0
    var newStart = 0
    for pair in pairs {
        matchGap(old: oldStart ..< pair.old, new: newStart ..< pair.new, into: &result)
        oldStart = pair.old + 1
        newStart = pair.new + 1
    }
    matchGap(old: oldStart ..< old.count, new: newStart ..< new.count, into: &result)
}

/// What `instantPageV2MatchItems` compares an item by. A class, for the letters of its text, which only the third pass
/// reads and only for the items the passes before it leave.
private final class InstantPageV2ItemSignature {
    enum Kind {
        case text, codeBlock, thinking, divider, listMarker, blockQuoteBar, quoteFrame, shape, imageOrnament
        case mediaPlaceholder, mediaImage, mediaVideo, mediaMap, mediaCoverImage, mediaAudio, document, slideshow
        case details, table, anchor, formula, inlineButton, buttonRow, unsupportedContent
    }

    enum Identity {
        case text(String)
        case media(index: Int, id: EngineMedia.Id?)
        case details(index: Int)
        case none
    }

    let kind: Kind
    let identity: Identity

    /// The letters and digits of the item's text, in order, after a leading list marker: what is left of it without
    /// formatting.
    private(set) lazy var letters: String? = {
        guard case let .text(text) = self.identity else {
            return nil
        }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars[instantPageV2IndexAfterListMarker(text.unicodeScalars)...] where CharacterSet.alphanumerics.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }()

    init(_ item: InstantPageV2LaidOutItem) {
        switch item {
        case let .text(text):
            self.kind = .text
            self.identity = .text(text.textItem.attributedString.string)
        case let .codeBlock(block):
            self.kind = .codeBlock
            self.identity = .text(block.textItem.attributedString.string)
        case let .mediaImage(media):
            self.kind = .mediaImage
            self.identity = .media(index: media.media.index, id: media.media.media.id)
        case let .mediaVideo(media):
            self.kind = .mediaVideo
            self.identity = .media(index: media.media.index, id: media.media.media.id)
        case let .mediaMap(media):
            self.kind = .mediaMap
            self.identity = .media(index: media.media.index, id: media.media.media.id)
        case let .mediaCoverImage(media):
            self.kind = .mediaCoverImage
            self.identity = .media(index: media.media.index, id: media.media.media.id)
        case let .mediaAudio(media):
            self.kind = .mediaAudio
            self.identity = .media(index: media.media.index, id: media.media.media.id)
        case let .document(document):
            self.kind = .document
            self.identity = .media(index: document.media.index, id: document.media.media.id)
        case let .details(details):
            self.kind = .details
            self.identity = .details(index: details.index)
        case .thinking:
            self.kind = .thinking
            self.identity = .none
        case .divider:
            self.kind = .divider
            self.identity = .none
        case .listMarker:
            self.kind = .listMarker
            self.identity = .none
        case .blockQuoteBar:
            self.kind = .blockQuoteBar
            self.identity = .none
        case .quoteFrame:
            self.kind = .quoteFrame
            self.identity = .none
        case .shape:
            self.kind = .shape
            self.identity = .none
        case .imageOrnament:
            self.kind = .imageOrnament
            self.identity = .none
        case .mediaPlaceholder:
            self.kind = .mediaPlaceholder
            self.identity = .none
        case .slideshow:
            self.kind = .slideshow
            self.identity = .none
        case .table:
            self.kind = .table
            self.identity = .none
        case .anchor:
            self.kind = .anchor
            self.identity = .none
        case .formula:
            self.kind = .formula
            self.identity = .none
        case .inlineButton:
            self.kind = .inlineButton
            self.identity = .none
        case .buttonRow:
            self.kind = .buttonRow
            self.identity = .none
        case .unsupportedContent:
            self.kind = .unsupportedContent
            self.identity = .none
        }
    }

    func isSame(as other: InstantPageV2ItemSignature) -> Bool {
        if self.kind != other.kind {
            return false
        }
        switch (self.identity, other.identity) {
        case let (.text(lhs), .text(rhs)):
            return lhs == rhs
        case let (.media(lhsIndex, lhsId), .media(rhsIndex, rhsId)):
            if let lhsId, let rhsId {
                return lhsId == rhsId
            }
            return lhsId == nil && rhsId == nil && lhsIndex == rhsIndex
        case let (.details(lhs), .details(rhs)):
            return lhs == rhs
        default:
            return false
        }
    }

    func isContinued(by other: InstantPageV2ItemSignature) -> Bool {
        if self.kind != other.kind {
            return false
        }
        switch (self.identity, other.identity) {
        case let (.text(lhs), .text(rhs)):
            return rhs.hasPrefix(lhs) || lhs.hasPrefix(rhs)
        case let (.media(lhsIndex, _), .media(rhsIndex, _)):
            return lhsIndex == rhsIndex
        default:
            return false
        }
    }

    func isContinuedIgnoringFormatting(by other: InstantPageV2ItemSignature) -> Bool {
        if self.kind != other.kind {
            return false
        }
        // Text with no letters at all (an emoji, a dash) would continue anything.
        guard let lhs = self.letters, let rhs = other.letters, !lhs.isEmpty, !rhs.isEmpty else {
            return false
        }
        return rhs.hasPrefix(lhs) || lhs.hasPrefix(rhs)
    }

    func isOfTheSameKindWithoutContent(as other: InstantPageV2ItemSignature) -> Bool {
        if self.kind != other.kind {
            return false
        }
        if case .none = self.identity, case .none = other.identity {
            return true
        }
        return false
    }
}

/// Where the text of a markdown list item starts: after a leading `- `, `* `, `+ `, `• ` or `12. ` / `12) ` marker and a
/// `[ ] ` / `[x] ` checkbox, as a draft shows them before the final message lays the list out. The start of the text when
/// there is none.
private func instantPageV2IndexAfterListMarker(_ scalars: String.UnicodeScalarView) -> String.UnicodeScalarView.Index {
    let whitespace = CharacterSet.whitespaces
    var index = scalars.startIndex
    func skipWhitespace(from start: String.UnicodeScalarView.Index) -> String.UnicodeScalarView.Index? {
        var position = start
        while position < scalars.endIndex, whitespace.contains(scalars[position]) {
            position = scalars.index(after: position)
        }
        return position == start ? nil : position
    }
    index = skipWhitespace(from: index) ?? index

    var afterMarker: String.UnicodeScalarView.Index?
    if index < scalars.endIndex, "-*+•".unicodeScalars.contains(scalars[index]) {
        afterMarker = skipWhitespace(from: scalars.index(after: index))
    } else {
        var position = index
        var digits = 0
        while position < scalars.endIndex, digits < 9, CharacterSet.decimalDigits.contains(scalars[position]) {
            position = scalars.index(after: position)
            digits += 1
        }
        if digits > 0, position < scalars.endIndex, scalars[position] == "." || scalars[position] == ")" {
            afterMarker = skipWhitespace(from: scalars.index(after: position))
        }
    }
    guard let afterMarker else {
        return scalars.startIndex
    }
    index = afterMarker

    // A checkbox: `[ ]`, `[x]` or `[X]`, then whitespace.
    var position = index
    let checkbox: [Unicode.Scalar] = ["[", " ", "]"]
    for (offset, expected) in checkbox.enumerated() {
        guard position < scalars.endIndex else {
            return index
        }
        let scalar = scalars[position]
        let matches = offset == 1 ? (scalar == " " || scalar == "x" || scalar == "X") : scalar == expected
        if !matches {
            return index
        }
        position = scalars.index(after: position)
    }
    return skipWhitespace(from: position) ?? index
}

import Foundation
import UIKit
import TelegramCore
import Display
import libprisma
import SwiftSignalKit
import TelegramPresentationData

/// `range` widened so that neither end falls between the two halves of a surrogate pair. `range` must lie inside
/// `string`; an empty range only has its location moved.
///
/// Entity offsets are counted in text that may not be the text being rendered (a sender can send any offsets, and
/// text decoded differently from how they were counted shifts them all), so an end can land inside an emoji. A
/// substring cut there holds a lone surrogate, which has no UTF-8 form: Objective-C consumers get NULL from
/// `UTF8String` (issue #260).
func rangeWideningSplitSurrogatePairs(_ range: NSRange, in string: NSString) -> NSRange {
    let length = string.length
    var lowerBound = range.location
    var upperBound = range.location + range.length
    guard lowerBound >= 0, lowerBound <= upperBound, upperBound <= length else {
        return range
    }
    func splitsSurrogatePair(_ index: Int) -> Bool {
        return index > 0 && index < length && UTF16.isTrailSurrogate(string.character(at: index)) && UTF16.isLeadSurrogate(string.character(at: index - 1))
    }
    let isEmpty = lowerBound == upperBound
    if splitsSurrogatePair(lowerBound) {
        lowerBound -= 1
    }
    if isEmpty {
        return NSRange(location: lowerBound, length: 0)
    }
    if splitsSurrogatePair(upperBound) {
        upperBound += 1
    }
    return NSRange(location: lowerBound, length: upperBound - lowerBound)
}

public func chatInputStateStringWithAppliedEntities(_ text: String, entities: [MessageTextEntity]) -> NSAttributedString {
    var nsString: NSString?
    let string = NSMutableAttributedString(string: text)
    var skipEntity = false
    let stringLength = string.length
    for i in 0 ..< entities.count {
        if skipEntity {
            skipEntity = false
            continue
        }
        let entity = entities[i]
        var range = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
        if nsString == nil {
            nsString = text as NSString
        }
        if range.location < 0 || range.location >= stringLength {
            continue
        }
        if range.location + range.length > stringLength {
            range.length = stringLength - range.location
        }
        range = rangeWideningSplitSurrogatePairs(range, in: nsString!)
        switch entity.type {
        case .Url, .Email, .PhoneNumber, .Mention, .Hashtag, .BotCommand:
            break
        case .Bold:
            string.addAttribute(ChatTextInputAttributes.bold, value: true as NSNumber, range: range)
        case .Italic:
            string.addAttribute(ChatTextInputAttributes.italic, value: true as NSNumber, range: range)
        case let .TextMention(peerId):
            string.addAttribute(ChatTextInputAttributes.textMention, value: ChatTextInputTextMentionAttribute(peerId: peerId), range: range)
        case let .TextUrl(url):
            string.addAttribute(ChatTextInputAttributes.textUrl, value: ChatTextInputTextUrlAttribute(url: url), range: range)
        case let .FormattedDate(_, date):
            string.addAttribute(ChatTextInputAttributes.date, value: ChatTextInputTextDateAttribute(date: date), range: range)
        case .Code:
            string.addAttribute(ChatTextInputAttributes.monospace, value: true as NSNumber, range: range)
        case .Strikethrough:
            string.addAttribute(ChatTextInputAttributes.strikethrough, value: true as NSNumber, range: range)
        case .Underline:
            string.addAttribute(ChatTextInputAttributes.underline, value: true as NSNumber, range: range)
        case .Spoiler:
            string.addAttribute(ChatTextInputAttributes.spoiler, value: true as NSNumber, range: range)
        case let .CustomEmoji(_, fileId):
            string.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: nil), range: range)
        case let .Pre(language):
            string.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .code(language: language), isCollapsed: false), range: range)
        case let .BlockQuote(isCollapsed):
            string.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .quote, isCollapsed: isCollapsed), range: range)
            default:
                break
        }
    }
    
    while true {
        var found = false
        string.enumerateAttribute(ChatTextInputAttributes.block, in: NSRange(location: 0, length: string.length), using: { value, range, stop in
            if let value = value as? ChatTextInputTextQuoteAttribute, value.isCollapsed {
                found = true
                let blockString = string.attributedSubstring(from: range)
                string.replaceCharacters(in: range, with: "")
                string.insert(NSAttributedString(string: " ", attributes: [
                    ChatTextInputAttributes.collapsedBlock: blockString
                ]), at: range.lowerBound)
                stop.pointee = true
            }
        })
        if !found {
            break
        }
    }
    
    return string
}

private let syntaxHighlighter = Syntaxer()

private func isValidMessageSyntaxHighlightRange(_ range: Range<Int>, expectedLength: Int) -> Bool {
    return range.lowerBound >= 0 && range.upperBound <= expectedLength && range.lowerBound < range.upperBound
}

private func validatedCachedMessageSyntaxHighlight(_ highlight: MessageSyntaxHighlight, expectedLength: Int, language: String) -> MessageSyntaxHighlight? {
    for entity in highlight.entities {
        if !isValidMessageSyntaxHighlightRange(entity.range, expectedLength: expectedLength) {
            return nil
        }
    }
    return highlight
}

private func generateMessageSyntaxHighlight(spec: CachedMessageSyntaxHighlight.Spec, theme: SyntaxterTheme) -> MessageSyntaxHighlight {
    let expectedLength = (spec.text as NSString).length
    guard let syntaxHighlighter else {
        return MessageSyntaxHighlight(entities: [])
    }
    // NORMALIZE before the engine sees it. libprisma's grammar lookup (`LanguageTree::find`) is an exact
    // std::map lookup and its keys are lowercase, so "Swift" or " swift " resolves to NO grammar, returns
    // the text untokenized, and silently yields zero entities — a code block that simply never highlights.
    // Languages historically arrived lowercase from markdown fences, which is why this stayed hidden; a
    // code block's language field carries what its author typed.
    let engineLanguage = normalizedCodeBlockLanguage(spec.language) ?? spec.language
    guard let highlightedString = syntaxHighlighter.syntax(spec.text, language: engineLanguage, theme: theme) else {
        return MessageSyntaxHighlight(entities: [])
    }
    guard highlightedString.length == expectedLength else {
        return MessageSyntaxHighlight(entities: [])
    }
    
    var entities: [MessageSyntaxHighlight.Entity] = []
    var hasInvalidRange = false
    highlightedString.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: highlightedString.length), using: { value, subRange, stop in
        let range = subRange.lowerBound ..< subRange.upperBound
        if !isValidMessageSyntaxHighlightRange(range, expectedLength: expectedLength) {
            hasInvalidRange = true
            stop.pointee = true
            return
        }
        if let value = value as? UIColor, value != .black {
            entities.append(MessageSyntaxHighlight.Entity(color: Int32(bitPattern: value.rgb), range: range))
        }
    })
    if hasInvalidRange {
        return MessageSyntaxHighlight(entities: [])
    }
    return MessageSyntaxHighlight(entities: entities)
}

/// Applies the length-changing entity substitutions (currently only `.FormattedDate`) to `string`
/// and reports, for every entity, the range it occupies afterwards — `nil` for an entity that does
/// not land inside the resulting string.
///
/// Callers must use the returned ranges rather than the entities' own offsets: those are offsets
/// into the *source* text, and a substitution invalidates every offset that follows it.
///
/// `formattedDateReplacement` returns the rendered date, or `nil` to leave the entity's text as is.
/// It is a parameter so that this pass stays independent of presentation data (and testable).
func adjustedEntityRangesApplyingSubstitutions(
    _ string: NSMutableAttributedString,
    entities: [MessageTextEntity],
    baseAttributes: [NSAttributedString.Key: Any],
    formattedDateReplacement: (MessageTextEntityType.DateTimeFormat, Int32) -> String?
) -> [NSRange?] {
    var adjustedRanges: [NSRange?] = Array(repeating: nil, count: entities.count)
    var rangeDelta = 0

    // The array order is not the text order: `addLocallyGeneratedEntities` appends the entities it
    // detects (phone numbers, timecodes) after the ones the server sent. A substitution shifts
    // everything that starts after it, so the running delta only describes an entity correctly if
    // the entities are visited in text order.
    let textOrder = entities.indices.sorted(by: { lhs, rhs in
        if entities[lhs].range.lowerBound != entities[rhs].range.lowerBound {
            return entities[lhs].range.lowerBound < entities[rhs].range.lowerBound
        }
        return lhs < rhs
    })

    for index in textOrder {
        let entity = entities[index]
        let originalRange = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
        var range = NSRange(location: originalRange.location + rangeDelta, length: originalRange.length)
        let stringLength = string.length
        // A negative location means the entity began inside text that an earlier substitution
        // replaced, so it has nothing left to point at.
        if range.location < 0 || range.location > stringLength {
            continue
        } else if range.location + range.length > stringLength {
            range.length = stringLength - range.location
        }
        range = rangeWideningSplitSurrogatePairs(range, in: string.mutableString)

        switch entity.type {
        case let .FormattedDate(format, date):
            if let format, let replacement = formattedDateReplacement(format, date) {
                let replacementString = NSAttributedString(string: replacement, attributes: baseAttributes)
                string.replaceCharacters(in: range, with: replacementString)
                let newRange = NSRange(location: range.location, length: (replacement as NSString).length)
                adjustedRanges[index] = newRange
                rangeDelta += newRange.length - range.length
            } else {
                adjustedRanges[index] = range
            }
        default:
            adjustedRanges[index] = range
        }
    }
    return adjustedRanges
}

/// A range from `adjustedEntityRangesApplyingSubstitutions` limited to `string`, or nil if it starts past the end.
///
/// Checked again, because a substitution visited after an entity that encloses it moves that entity's end (into an
/// emoji, possibly) without adjusting it.
func entityRangeInSubstitutedString(_ range: NSRange, in string: NSMutableAttributedString) -> NSRange? {
    let stringLength = string.length
    if range.location > stringLength {
        return nil
    }
    var range = range
    if range.location + range.length > stringLength {
        range.length = stringLength - range.location
    }
    return rangeWideningSplitSurrogatePairs(range, in: string.mutableString)
}

/// Attaches `ChatTextInputAttributes.customEmoji` to the ranges covered by `.CustomEmoji` entities.
///
/// Only for strings that were *not* produced by `stringWithAppliedEntities` — that function already
/// applies the attribute itself, using ranges adjusted for its own substitutions.
public func stringWithAppliedCustomEmojiEntities(_ string: NSAttributedString, entities: [MessageTextEntity], message: EngineRawMessage?) -> NSAttributedString {
    let updatedString = NSMutableAttributedString(attributedString: string)

    for entity in entities {
        guard case let .CustomEmoji(_, fileId) = entity.type else {
            continue
        }

        // An entity's offsets describe the text it was computed against, which is not necessarily
        // the text being rendered — a live typing draft streams text and entities as separate
        // values, and a peer can send either of them malformed. Ranges that do not fit are dropped
        // rather than clamped: half of a surrogate pair is not an emoji.
        let range = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
        if range.location < 0 || range.length <= 0 || range.upperBound > updatedString.length {
            continue
        }

        let mediaId = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)
        updatedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: message?.associatedMedia[mediaId] as? TelegramMediaFile), range: range)
    }

    return updatedString
}

public func stringWithAppliedEntities(_ text: String, entities: [MessageTextEntity], strings: PresentationStrings? = nil, dateTimeFormat: PresentationDateTimeFormat? = nil, baseColor: UIColor, linkColor: UIColor, baseQuoteTintColor: UIColor? = nil, baseQuoteSecondaryTintColor: UIColor? = nil, baseQuoteTertiaryTintColor: UIColor? = nil, codeBlockTitleColor: UIColor? = nil, codeBlockAccentColor: UIColor? = nil, codeBlockBackgroundColor: UIColor? = nil, codeBlockFillColor: UIColor? = nil, baseFont: UIFont, linkFont: UIFont, boldFont: UIFont, italicFont: UIFont, boldItalicFont: UIFont, fixedFont: UIFont, blockQuoteFont: UIFont, blockFonts: ChatMessageTextFonts? = nil, underlineLinks: Bool = true, external: Bool = false, message: EngineRawMessage?, entityFiles: [EngineMedia.Id: TelegramMediaFile] = [:], adjustQuoteFontSize: Bool = false, cachedMessageSyntaxHighlight: CachedMessageSyntaxHighlight? = nil, codeSyntaxPalette: MessageSyntaxHighlightPalette? = nil, paragraphAlignment: NSTextAlignment? = nil) -> NSAttributedString {
    let baseQuoteTintColor = baseQuoteTintColor ?? baseColor
    
    var nsString: NSString?
    let baseAttributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key.font: baseFont, NSAttributedString.Key.foregroundColor: baseColor]
    let string = NSMutableAttributedString(string: text, attributes: baseAttributes)
    var skipEntity = false
    var underlineAllLinks = false
    if linkColor.argb == baseColor.argb {
        underlineAllLinks = true
    }
    
    let adjustedRanges = adjustedEntityRangesApplyingSubstitutions(string, entities: entities, baseAttributes: baseAttributes, formattedDateReplacement: { format, date in
        guard let strings, let dateTimeFormat else {
            return nil
        }
        return stringForEntityFormattedDate(timestamp: date, format: format, strings: strings, dateTimeFormat: dateTimeFormat)
    })

    var fontAttributeMask: [ChatTextFontAttributes] = Array(repeating: [], count: string.length)
    let addFontAttributes: (NSRange, ChatTextFontAttributes) -> Void = { range, attributes in
        for i in range.lowerBound ..< range.upperBound {
            fontAttributeMask[i].formUnion(attributes)
        }
    }
    
    for i in 0 ..< entities.count {
        if skipEntity {
            skipEntity = false
            continue
        }
        let entity = entities[i]
        guard let adjustedRange = adjustedRanges[i], let range = entityRangeInSubstitutedString(adjustedRange, in: string) else {
            continue
        }
        switch entity.type {
            case .Url:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if underlineLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                if nsString == nil {
                    nsString = string.string as NSString
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), value: nsString!.substring(with: range), range: range)
            case .Email:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = string.string as NSString
                }
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), value: "mailto:\(nsString!.substring(with: range))", range: range)
            case .PhoneNumber:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = string.string as NSString
                }
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), value: "tel:\(nsString!.substring(with: range))", range: range)
            case let .TextUrl(url):
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = string.string as NSString
                }
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                if external {
                    string.addAttribute(NSAttributedString.Key.link, value: url, range: range)
                } else {
                    string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), value: url, range: range)
                }
            case .Bold:
                addFontAttributes(range, .bold)
            case .Italic:
                addFontAttributes(range, .italic)
            case .Mention:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                if linkFont !== baseFont {
                    string.addAttribute(NSAttributedString.Key.font, value: linkFont, range: range)
                }
                if nsString == nil {
                    nsString = string.string as NSString
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerTextMention), value: nsString!.substring(with: range), range: range)
            case .Strikethrough:
                string.addAttribute(NSAttributedString.Key.strikethroughStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
            case .Underline:
                string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
            case let .TextMention(peerId):
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                if linkFont !== baseFont {
                    string.addAttribute(NSAttributedString.Key.font, value: linkFont, range: range)
                }
                if nsString == nil {
                    nsString = string.string as NSString
                }
                let mention = nsString!.substring(with: range)
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerMention), value: TelegramPeerMention(peerId: peerId, mention: mention), range: range)
            case .Hashtag:
                if nsString == nil {
                    nsString = string.string as NSString
                }
                let hashtag = nsString!.substring(with: range)
                if i + 1 != entities.count {
                    if case .Mention = entities[i + 1].type {
                        guard let nextRange = adjustedRanges[i + 1] else {
                            break
                        }
                        if nextRange.location == range.location + range.length + 1 && nsString!.character(at: range.location + range.length) == 43 {
                            skipEntity = true
                            if nextRange.length > 0 {
                                let peerName: String = nsString!.substring(with: rangeWideningSplitSurrogatePairs(NSRange(location: nextRange.location + 1, length: nextRange.length - 1), in: nsString!))
                                
                                let combinedRange = NSRange(location: range.location, length: nextRange.location + nextRange.length - range.location)
                                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: combinedRange)
                                if linkColor.isEqual(baseColor) {
                                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: combinedRange)
                                }
                                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Hashtag), value: TelegramHashtag(peerName: peerName, hashtag: hashtag), range: combinedRange)
                            }
                        }
                    }
                }
                if !skipEntity {
                    var hashtagValue = hashtag
                    var peerNameValue: String?
                    if hashtagValue.contains("@") {
                        let components = hashtagValue.components(separatedBy: "@")
                        if components.count == 2, let firstComponent = components.first, let lastComponent = components.last, !firstComponent.isEmpty && !lastComponent.isEmpty {
                            hashtagValue = firstComponent
                            peerNameValue = lastComponent
                        }
                    }
                    
                    string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                    if underlineLinks && underlineAllLinks {
                        string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                    }
                    string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Hashtag), value: TelegramHashtag(peerName: peerNameValue, hashtag: hashtagValue), range: range)
                }
            case .BotCommand:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                if nsString == nil {
                    nsString = string.string as NSString
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.BotCommand), value: nsString!.substring(with: range), range: range)
            case .Code:
                addFontAttributes(range, .monospace)
                if nsString == nil {
                    nsString = string.string as NSString
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Code), value: nsString!.substring(with: range), range: range)
            case let .Pre(language):
                addFontAttributes(range, .monospace)
                addFontAttributes(range, .blockQuote)
                if nsString == nil {
                    nsString = string.string as NSString
                }
                if let codeBlockTitleColor, let codeBlockAccentColor, let codeBlockBackgroundColor {
                    var title: NSAttributedString?
                    if let language, !language.isEmpty {
                        let titleFont = blockFonts?.bold ?? boldFont
                        title = NSAttributedString(string: language.capitalized, font: titleFont.withSize(round(titleFont.pointSize * 0.8235294117647058)), textColor: codeBlockTitleColor)
                    }
                    string.addAttribute(NSAttributedString.Key(rawValue: "Attribute__Blockquote"), value: TextNodeBlockQuoteData(kind: .code(language: language), title: title, color: codeBlockAccentColor, secondaryColor: nil, tertiaryColor: nil, backgroundColor: codeBlockBackgroundColor, fillColor: codeBlockFillColor, isCollapsible: false), range: range)
                }
            case let .BlockQuote(isCollapsed):
                addFontAttributes(range, .blockQuote)
                
                string.addAttribute(NSAttributedString.Key(rawValue: "Attribute__Blockquote"), value: TextNodeBlockQuoteData(kind: .quote, title: nil, color: baseQuoteTintColor, secondaryColor: baseQuoteSecondaryTintColor, tertiaryColor: baseQuoteTertiaryTintColor, backgroundColor: baseQuoteTintColor.withMultipliedAlpha(0.1), isCollapsible: isCollapsed), range: range)
            case .BankCard:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                if nsString == nil {
                    nsString = string.string as NSString
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.BankCard), value: nsString!.substring(with: range), range: range)
            case .TonAddress:
                let sourceText = text as NSString
                guard range.length > 0, range.length == entity.range.count,
                      entity.range.lowerBound >= 0, entity.range.upperBound <= sourceText.length else {
                    continue
                }
                let address = sourceText.substring(with: NSRange(location: entity.range.lowerBound, length: entity.range.count))
                if nsString == nil {
                    nsString = string.string as NSString
                }
                guard nsString!.substring(with: range) == address else {
                    continue
                }
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.TonAddress), value: TelegramTonAddress(address: address, range: range), range: range)
            case .Spoiler:
                if external {
                    string.addAttribute(NSAttributedString.Key.backgroundColor, value: UIColor.gray, range: range)
                } else {
                    string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler), value: true as NSNumber, range: range)
                }
            case let .FormattedDate(_, date):
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if underlineLinks && underlineAllLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
                string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Date), value: date, range: range)
            case let .Custom(type):
                if type == ApplicationSpecificEntityType.Timecode {
                    string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                    if underlineLinks && underlineAllLinks {
                        string.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                    }
                    if nsString == nil {
                        nsString = string.string as NSString
                    }
                    let text = nsString!.substring(with: range)
                    if let time = parseTimecodeString(text) {
                        string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Timecode), value: TelegramTimecode(time: time, text: text), range: range)
                    }
                } else if type == ApplicationSpecificEntityType.Button {
                    string.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Button), value: true as NSNumber, range: range)
                    addFontAttributes(range, .smaller)
                }
            case let .CustomEmoji(_, fileId):
                let mediaId = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)
                var emojiFile: TelegramMediaFile?
                if let file = message?.associatedMedia[mediaId] as? TelegramMediaFile {
                    emojiFile = file
                } else {
                    emojiFile = entityFiles[mediaId]
                }
                string.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: emojiFile), range: range)
            default:
                break
        }
        
        func setFont(range: NSRange, fontAttributes: ChatTextFontAttributes) {
            var font: UIFont
            
            var isQuote = false
            var fontAttributes = fontAttributes
            if fontAttributes.contains(.blockQuote) {
                fontAttributes.remove(.blockQuote)
                isQuote = true
            }
            // A quote keeps the block family when the body is set in another one (New York without bubbles).
            let quoteFonts = isQuote ? blockFonts : nil
            if fontAttributes == [.bold, .italic] {
                font = quoteFonts?.boldItalic ?? boldItalicFont
            } else if fontAttributes == [.bold] {
                font = quoteFonts?.bold ?? boldFont
            } else if fontAttributes == [.italic] {
                font = quoteFonts?.italic ?? italicFont
            } else if fontAttributes == [.monospace] {
                font = fixedFont
            } else if fontAttributes == [.smaller] {
                let smallerBaseFont = quoteFonts?.regular ?? baseFont
                font = smallerBaseFont.withSize(floor(smallerBaseFont.pointSize * 0.9))
            } else {
                font = quoteFonts?.regular ?? baseFont
            }
            
            if adjustQuoteFontSize, isQuote {
                font = font.withSize(round(font.pointSize * 0.8235294117647058))
            }
            
            string.addAttribute(.font, value: font, range: range)
        }
        
        var currentAttributeSpan: (startIndex: Int, attributes: ChatTextFontAttributes)?
        for i in 0 ..< fontAttributeMask.count {
            if fontAttributeMask[i] != currentAttributeSpan?.attributes {
                if let currentAttributeSpan {
                    setFont(range: NSRange(location: currentAttributeSpan.startIndex, length: i - currentAttributeSpan.startIndex), fontAttributes: currentAttributeSpan.attributes)
                }
                currentAttributeSpan = (i, fontAttributeMask[i])
            }
        }
        if let currentAttributeSpan {
            setFont(range: NSRange(location: currentAttributeSpan.startIndex, length: fontAttributeMask.count - currentAttributeSpan.startIndex), fontAttributes: currentAttributeSpan.attributes)
        }
    }
    
    string.enumerateAttribute(NSAttributedString.Key("Attribute__Blockquote"), in: NSRange(location: 0, length: string.length), using: { value, range, _ in
        guard let value = value as? TextNodeBlockQuoteData, case let .code(language) = value.kind, let language, !language.isEmpty else {
            return
        }
        
        let codeText = (string.string as NSString).substring(with: range)
        if let cachedMessageSyntaxHighlight, let entry = cachedMessageSyntaxHighlight.values[CachedMessageSyntaxHighlight.Spec(language: language, text: codeText)] {
            if let validatedEntry = validatedCachedMessageSyntaxHighlight(entry, expectedLength: range.length, language: language) {
                for entity in validatedEntry.entities {
                    let color = codeSyntaxPalette?.color(forStoredColor: entity.color) ?? UIColor(rgb: UInt32(bitPattern: entity.color))
                    string.addAttribute(.foregroundColor, value: color, range: NSRange(location: range.location + entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound))
                }
            }
        }
    })
    
    if let paragraphAlignment = paragraphAlignment {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = paragraphAlignment
        string.addAttribute(.paragraphStyle, value: paragraphStyle, range: NSMakeRange(0, string.length))
    }
    
    return string
}

public final class MessageSyntaxHighlight: Codable, Equatable {
    public struct Entity: Codable, Equatable {
        private enum CodingKeys: String, CodingKey {
            case color = "c"
            case rangeLow = "r"
            case rangeLength = "rl"
        }
        
        public var color: Int32
        public var range: Range<Int>
        
        public init(color: Int32, range: Range<Int>) {
            self.color = color
            self.range = range
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            self.color = try container.decode(Int32.self, forKey: .color)
            let rangeLow = Int(try container.decode(Int32.self, forKey: .rangeLow))
            let rangeLength = Int(try container.decode(Int32.self, forKey: .rangeLength))
            self.range = rangeLow ..< (rangeLow + rangeLength)
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            try container.encode(self.color, forKey: .color)
            try container.encode(Int32(self.range.lowerBound), forKey: .rangeLow)
            try container.encode(Int32(self.range.upperBound - self.range.lowerBound), forKey: .rangeLength)
        }
    }
    
    private enum CodingKeys: String, CodingKey {
        case entities = "e"
    }
    
    public let entities: [Entity]
    
    public init(entities: [Entity]) {
        self.entities = entities
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        self.entities = try container.decode([Entity].self, forKey: .entities)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        try container.encode(self.entities, forKey: .entities)
    }
    
    public static func ==(lhs: MessageSyntaxHighlight, rhs: MessageSyntaxHighlight) -> Bool {
        if lhs.entities != rhs.entities {
            return false
        }
        return true
    }
}

public final class CachedMessageSyntaxHighlight: Codable, Equatable {
    public struct Spec: Hashable, Codable {
        private enum CodingKeys: String, CodingKey {
            case language = "l"
            case text = "t"
        }
        
        public var language: String
        public var text: String
        
        public init(language: String, text: String) {
            self.language = language
            self.text = text
        }
    }
    
    private enum CodingKeys: String, CodingKey {
        case values = "v"
    }
    
    private struct CodingValueEntry: Codable {
        private enum CodingKeys: String, CodingKey {
            case key = "k"
            case value = "v"
        }
        
        let key: Spec
        let value: MessageSyntaxHighlight
        
        init(key: Spec, value: MessageSyntaxHighlight) {
            self.key = key
            self.value = value
        }
        
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            self.key = try container.decode(Spec.self, forKey: .key)
            self.value = try container.decode(MessageSyntaxHighlight.self, forKey: .value)
        }
        
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            try container.encode(self.key, forKey: .key)
            try container.encode(self.value, forKey: .value)
        }
    }
    
    public let values: [Spec: MessageSyntaxHighlight]
    
    public init(values: [Spec: MessageSyntaxHighlight]) {
        self.values = values
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        let valueEntries = try container.decode([CodingValueEntry].self, forKey: .values)
        var values: [Spec: MessageSyntaxHighlight] = [:]
        for entry in valueEntries {
            values[entry.key] = entry.value
        }
        self.values = values
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        let valueEntries = self.values.map { CodingValueEntry(key: $0.key, value: $0.value) }
        try container.encode(valueEntries, forKey: .values)
    }
    
    public static func ==(lhs: CachedMessageSyntaxHighlight, rhs: CachedMessageSyntaxHighlight) -> Bool {
        if lhs.values != rhs.values {
            return false
        }
        return true
    }
}

private let messageSyntaxHighlightQueue = Queue(name: "MessageSyntaxHighlight")

public func extractMessageSyntaxHighlightSpecs(text: String, entities: [MessageTextEntity]) -> [CachedMessageSyntaxHighlight.Spec] {
    if entities.isEmpty {
        return []
    }
    var result: [CachedMessageSyntaxHighlight.Spec] = []
    let nsString = text as NSString
    for entity in entities {
        if case let .Pre(language) = entity.type, let language, !language.isEmpty {
            let lowerBound = max(0, entity.range.lowerBound)
            let upperBound = min(nsString.length, entity.range.upperBound)
            if lowerBound < upperBound {
                let range = rangeWideningSplitSurrogatePairs(NSRange(location: lowerBound, length: upperBound - lowerBound), in: nsString)
                result.append(CachedMessageSyntaxHighlight.Spec(language: language, text: nsString.substring(with: range)))
            }
        }
    }
    
    return result
}

private let internalFixedCodeFont = Font.regular(17.0)

public func asyncUpdateMessageSyntaxHighlight(engine: TelegramEngine, messageId: EngineMessage.Id, current: CachedMessageSyntaxHighlight?, specs: [CachedMessageSyntaxHighlight.Spec]) -> Signal<Never, NoError> {
    if let current {
        var hasMissingOrInvalidSpec = false
        for spec in specs {
            let expectedLength = (spec.text as NSString).length
            guard let value = current.values[spec], validatedCachedMessageSyntaxHighlight(value, expectedLength: expectedLength, language: spec.language) != nil else {
                hasMissingOrInvalidSpec = true
                break
            }
        }
        if !hasMissingOrInvalidSpec {
            return .complete()
        }
    }
    
    return Signal { subscriber in
        var updated: [CachedMessageSyntaxHighlight.Spec: MessageSyntaxHighlight] = [:]
        
        let theme = SyntaxterTheme(dark: false, textColor: .black, textFont: internalFixedCodeFont, italicFont: internalFixedCodeFont, mediumFont: internalFixedCodeFont)
        
        for spec in specs {
            let expectedLength = (spec.text as NSString).length
            if let value = current?.values[spec] {
                updated[spec] = validatedCachedMessageSyntaxHighlight(value, expectedLength: expectedLength, language: spec.language) ?? MessageSyntaxHighlight(entities: [])
            } else if let theme {
                updated[spec] = generateMessageSyntaxHighlight(spec: spec, theme: theme)
            }
        }
        
        if let entry = EngineCodableEntry(CachedMessageSyntaxHighlight(values: updated)) {
            // Merge: replacing the whole dictionary would erase the message's other derived keys ("mps", "widget").
            return engine.messages.updateLocallyDerivedData(messageId: messageId, update: { current in
                return derivedDataSetting(current, key: "code", to: entry)
            }).start(completed: {
                subscriber.putCompletion()
            })
        } else {
            return EmptyDisposable
        }
    }
    |> runOn(messageSyntaxHighlightQueue)
}

public func asyncStanaloneSyntaxHighlight(current: CachedMessageSyntaxHighlight?, specs: [CachedMessageSyntaxHighlight.Spec]) -> Signal<CachedMessageSyntaxHighlight, NoError> {
    if let current {
        var hasMissingOrInvalidSpec = false
        for spec in specs {
            let expectedLength = (spec.text as NSString).length
            guard let value = current.values[spec], validatedCachedMessageSyntaxHighlight(value, expectedLength: expectedLength, language: spec.language) != nil else {
                hasMissingOrInvalidSpec = true
                break
            }
        }
        if !hasMissingOrInvalidSpec {
            return .single(current)
        }
    }
    
    return Signal { subscriber in
        var updated: [CachedMessageSyntaxHighlight.Spec: MessageSyntaxHighlight] = [:]
        
        let theme = SyntaxterTheme(dark: false, textColor: .black, textFont: internalFixedCodeFont, italicFont: internalFixedCodeFont, mediumFont: internalFixedCodeFont)
        
        for spec in specs {
            let expectedLength = (spec.text as NSString).length
            if let value = current?.values[spec] {
                updated[spec] = validatedCachedMessageSyntaxHighlight(value, expectedLength: expectedLength, language: spec.language) ?? MessageSyntaxHighlight(entities: [])
            } else if let theme {
                updated[spec] = generateMessageSyntaxHighlight(spec: spec, theme: theme)
            }
        }
        
        subscriber.putNext(CachedMessageSyntaxHighlight(values: updated))
        subscriber.putCompletion()
        
        return EmptyDisposable
    }
    |> runOn(messageSyntaxHighlightQueue)
}

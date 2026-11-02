import Foundation
import TelegramCore

/// Decides whether a `ChatInputContent` produced by parsing pasted plain text as markdown carries
/// formatting or structure that ordinary plain-text paste would NOT already produce.
///
/// Returns `false` (treat as plain, let the default paste path handle it) when the content is nothing
/// but unformatted `.body` paragraphs (an empty one included) — the default paste path already reproduces
/// blank-line-separated plain text. Returns `true` when any block is non-paragraph, any paragraph is a heading or a list
/// item, or any run carries a non-default inline attribute (bold/italic/mono/strike/underline/spoiler/
/// formula/entity).
public func pastedMarkdownContentIsRicherThanPlain(_ content: ChatInputContent) -> Bool {
    let plainAttributes = ChatInputInlineAttributes()
    for block in content.blocks {
        guard case let .paragraph(paragraph) = block else {
            return true
        }
        if paragraph.style != .body || paragraph.list != nil {
            return true
        }
        if paragraph.runs.contains(where: { $0.attributes != plainAttributes }) {
            return true
        }
    }
    return false
}

/// Pasted markdown parsed with `MarkdownSourceLineBreaks.keep` carries every blank line of the source as an
/// empty body paragraph, and they stay the blank lines they were (#70). Content sent as text + entities keeps every
/// one: an empty paragraph is one more "\n". Content that needs a rich message (a heading, a list, a table, …) keeps
/// those between two body paragraphs, list items included, where the renderer leaves almost no gap (1pt between
/// paragraphs, a list's item spacing next to a list). Beside a heading, a code block, a quote, a display formula or
/// any other block the renderer already sets apart, a blank line would double the gap and is dropped; so is one
/// between two items of one list, which would split it (an ordered one numbering from 1 again).
///
/// `entityExpressibleOptions` are the host's reading of "sent as text + entities": the attachment menu's editor
/// sends a quote as a rich message (`.quotesRequireRichContent`), the chat composer as an entity.
public func pastedMarkdownContentResolvingBlankLines(_ content: ChatInputContent, entityExpressibleOptions: ChatInputContent.EntityExpressibleOptions = []) -> ChatInputContent {
    func isBlankLine(_ block: ChatInputBlock) -> Bool {
        if case let .paragraph(paragraph) = block, paragraph.style == .body, paragraph.list == nil, paragraph.runs.allSatisfy({ $0.text.isEmpty }) {
            return true
        }
        return false
    }
    /// A paragraph the renderer lays out as text: a body paragraph or list item, not a heading or a display formula.
    func textParagraph(_ block: ChatInputBlock?) -> ChatInputParagraph? {
        guard case let .paragraph(paragraph)? = block, paragraph.style == .body, standaloneFormulaLatex(from: paragraph) == nil else {
            return nil
        }
        return paragraph
    }
    let withoutBlankLines = ChatInputContent(schemaVersion: content.schemaVersion, blocks: content.blocks.filter { !isBlankLine($0) })
    if withoutBlankLines.isEntityExpressible(options: entityExpressibleOptions) {
        return content
    }

    var blocks: [ChatInputBlock] = []
    for (index, block) in content.blocks.enumerated() {
        if isBlankLine(block) {
            guard let previous = blocks.last, !isBlankLine(previous), let previousParagraph = textParagraph(previous) else {
                continue
            }
            guard let nextParagraph = textParagraph(content.blocks[(index + 1)...].first(where: { !isBlankLine($0) })) else {
                continue
            }
            if let previousList = previousParagraph.list, let nextList = nextParagraph.list, previousList.marker == nextList.marker {
                continue
            }
        }
        blocks.append(block)
    }
    return ChatInputContent(schemaVersion: content.schemaVersion, blocks: blocks)
}

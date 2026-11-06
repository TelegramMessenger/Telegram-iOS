import Foundation
import UIKit

/// Paragraph spacing (after one paragraph, or before the next) that reads as a blank line. Keep in step with
/// `RTFDocumentParser.blankLineSpacingTwips` (RichTextEditorCore): WebKit's paragraph margins (≥ 12pt) and
/// Word's default 8pt after a paragraph pass, Google Docs' 6pt after a heading does not.
private let pastedParagraphGapBlankLineSpacing: CGFloat = 8.0

/// Pasted rich text (RTF, HTML) flattens to plain text with one "\n" per paragraph. A copied web page — a
/// ChatGPT reply in Safari — separates its paragraphs with margins only, which arrive as `NSParagraphStyle`
/// spacing and would be lost; this inserts a blank line wherever the spacing between two non-blank paragraphs
/// reaches `pastedParagraphGapBlankLineSpacing`. Never between two items of a list, never next to a paragraph
/// of nothing but whitespace (an empty one, a page's `<p>&nbsp;</p>` spacer: no gap becomes two blank lines).
/// Paragraphs are split at "\n" only: a U+2028 line break (`<br>`) stays inside its paragraph.
///
/// The pasted blank lines are then tidied as every paste path does (#70, MR !136 review): none right under a heading
/// or a label line (`pastedRichTextParagraphIsHeadingLike`), whose content follows it directly, never two in a row,
/// none at either end. Keep in step with `pastedMarkdownContentResolvingBlankLines` and RichTextEditorCore's
/// `RTFDocumentParser.normalizeBlankLines`.
public func attributedStringWithParagraphSpacingAsBlankLines(_ string: NSAttributedString) -> NSAttributedString {
    let text = string.string as NSString
    var paragraphs: [NSRange] = []
    var location = 0
    while true {
        let newline = text.range(of: "\n", options: .literal, range: NSRange(location: location, length: text.length - location))
        if newline.location == NSNotFound {
            paragraphs.append(NSRange(location: location, length: text.length - location))
            break
        }
        paragraphs.append(NSRange(location: location, length: newline.location - location))
        location = newline.location + 1
    }

    func isBlank(_ paragraph: NSRange) -> Bool {
        return text.substring(with: paragraph).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    func paragraphStyle(_ paragraph: NSRange) -> NSParagraphStyle? {
        guard paragraph.location < text.length else {
            return nil
        }
        return string.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
    }
    func isGap(_ previous: NSRange, _ next: NSRange) -> Bool {
        let previousStyle = paragraphStyle(previous)
        let nextStyle = paragraphStyle(next)
        if let previousStyle, let nextStyle, !previousStyle.textLists.isEmpty, !nextStyle.textLists.isEmpty {
            return false
        }
        return max(previousStyle?.paragraphSpacing ?? 0.0, nextStyle?.paragraphSpacingBefore ?? 0.0) >= pastedParagraphGapBlankLineSpacing
    }

    // The size most of the regular (not bold) text is set in, or of all the text when it is all bold: a bold paragraph
    // at that size is a bold sentence, not a heading.
    var lengthByPointSize: [CGFloat: Int] = [:]
    var regularLengthByPointSize: [CGFloat: Int] = [:]
    string.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
        if let font = value as? UIFont {
            let length = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).count
            lengthByPointSize[font.pointSize, default: 0] += length
            if !font.fontDescriptor.symbolicTraits.contains(.traitBold) {
                regularLengthByPointSize[font.pointSize, default: 0] += length
            }
        }
    }
    func largestShare(_ lengthBySize: [CGFloat: Int]) -> CGFloat? {
        return lengthBySize.filter({ $0.value > 0 }).max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key
    }
    let bodyPointSize = largestShare(regularLengthByPointSize) ?? largestShare(lengthByPointSize)

    enum Line {
        case paragraph(NSRange)
        case sourceBlankLine(NSRange)
        case insertedBlankLine
    }
    var lines: [Line] = []
    for paragraph in paragraphs {
        let blank = isBlank(paragraph)
        guard case let .paragraph(previous)? = lines.last else {
            // At the start, or after a blank line: only text goes on.
            if !blank {
                lines.append(.paragraph(paragraph))
            }
            continue
        }
        let underAHeading = pastedRichTextParagraphIsHeadingLike(string, range: previous, bodyPointSize: bodyPointSize)
        if blank {
            if !underAHeading {
                lines.append(.sourceBlankLine(paragraph))
            }
        } else {
            if !underAHeading && isGap(previous, paragraph) {
                lines.append(.insertedBlankLine)
            }
            lines.append(.paragraph(paragraph))
        }
    }
    while let last = lines.last {
        if case .paragraph = last {
            break
        }
        lines.removeLast()
    }

    // Each line keeps its source text and the "\n" that ended it in the source; an inserted blank line and the break
    // after it carry no formatting.
    let result = NSMutableAttributedString()
    for (index, line) in lines.enumerated() {
        let isLast = index == lines.count - 1
        switch line {
        case let .paragraph(range), let .sourceBlankLine(range):
            result.append(string.attributedSubstring(from: range))
            if !isLast {
                let terminator = range.location + range.length
                result.append(terminator < text.length ? string.attributedSubstring(from: NSRange(location: terminator, length: 1)) : NSAttributedString(string: "\n"))
            }
        case .insertedBlankLine:
            result.append(NSAttributedString(string: "\n"))
        }
    }
    return result
}

/// A paragraph a pasted blank line under it is dropped for: one line (no U+2028) that is a label — it ends with ":"
/// and is bold throughout or short (32 characters) — or bold throughout at a heading size (18pt or more, a page's
/// `<h1>`–`<h3>`) other than the body's (a bold sentence on a large-type page is not a heading). A list item never
/// is. Keep in step with `pastedParagraphIsLabelLine`.
func pastedRichTextParagraphIsHeadingLike(_ string: NSAttributedString, range: NSRange, bodyPointSize: CGFloat?) -> Bool {
    guard range.length > 0 else {
        return false
    }
    let paragraphText = (string.string as NSString).substring(with: range)
    let trimmed = paragraphText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !paragraphText.contains("\u{2028}") else {
        return false
    }
    if let style = string.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle, !style.textLists.isEmpty {
        return false
    }
    var isBoldThroughout = true
    var largestPointSize: CGFloat = 0.0
    string.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
        guard !(string.string as NSString).substring(with: subrange).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        if let font = value as? UIFont {
            largestPointSize = max(largestPointSize, font.pointSize)
            if !font.fontDescriptor.symbolicTraits.contains(.traitBold) {
                isBoldThroughout = false
            }
        } else {
            isBoldThroughout = false
        }
    }
    if trimmed.count > 1, trimmed.hasSuffix(":"), isBoldThroughout || trimmed.count <= 32 {
        return true
    }
    return isBoldThroughout && largestPointSize >= 18.0 && largestPointSize != bodyPointSize
}

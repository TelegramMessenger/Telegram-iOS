import Foundation
import UIKit
import CoreText
import Display

/// How many lines a transcription's preview shows; a text of no more lines has none and shows whole.
let transcriptionPreviewLineCount = 3

/// The transcription text's layout at `width`: whole, or for its preview one line more than the preview shows (which says
/// whether there is more of it). Either way its first lines are broken and drawn the same, so that opening the preview
/// moves nothing. The playback word highlight lays the text out again with the same arguments.
func transcriptionTextLayoutArguments(string: NSAttributedString?, width: CGFloat, isPreview: Bool) -> TextNodeLayoutArguments {
    return TextNodeLayoutArguments(attributedString: string, backgroundColor: nil, maximumNumberOfLines: isPreview ? transcriptionPreviewLineCount + 1 : 0, truncationType: .end, constrainedSize: CGSize(width: width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets())
}

/// Where the text starts in `width`: at its right for a right-to-left one, whose lines are aligned to the laid-out text's
/// right edge, which its preview and its whole text have at different widths. By the first line, which both have.
func transcriptionTextOffset(layout: TextNodeLayout, width: CGFloat) -> CGFloat {
    var firstLine: CTLine?
    layout.enumerateRenderedLines(in: CGRect(origin: CGPoint(), size: layout.size)) { line, _ in
        firstLine = firstLine ?? line
    }
    // As the text node decides it: by the line's first run.
    guard let firstLine, let firstRun = (CTLineGetGlyphRuns(firstLine) as? [CTRun])?.first, CTRunGetStatus(firstRun).contains(.rightToLeft) else {
        return 0.0
    }
    return max(0.0, floorToScreenPixels(width - layout.size.width))
}

/// A transcription longer than its preview's three lines (the mockups of 2026-12-15): where they fade out, and the "Show
/// transcript" pill over the third. In the text's coordinates.
struct TranscriptionPreview: Equatable {
    static let pillHeight: CGFloat = 30.0
    /// The least between the pill and a date beside it.
    static let dateSpacing: CGFloat = 8.0
    private static let pillInset: CGFloat = 4.0

    /// The second line's top, above which the text is at full strength.
    let fadeTop: CGFloat
    /// The third line's top.
    let lastLineTop: CGFloat
    /// The third line's bottom, where nothing is left of it.
    let textHeight: CGFloat

    /// nil for a text no longer than its preview. `layout`: the text's, whole or as the preview lays it out.
    init?(layout: TextNodeLayout) {
        var baselines: [CGFloat] = []
        layout.enumerateRenderedLines(in: CGRect(origin: CGPoint(), size: layout.size)) { _, origin in
            baselines.append(origin.y)
        }
        guard baselines.count > transcriptionPreviewLineCount else {
            return nil
        }
        self.fadeTop = floor(baselines[1] - baselines[0])
        self.lastLineTop = floor(baselines[transcriptionPreviewLineCount - 1] - baselines[0])
        self.textHeight = floor(baselines[transcriptionPreviewLineCount] - baselines[0])
    }

    /// The preview's height in the bubble: two lines and the pill.
    var height: CGFloat {
        return self.lastLineTop + TranscriptionPreview.pillInset * 2.0 + TranscriptionPreview.pillHeight
    }

    /// The pill, centred at `centerX`, moved left where `dateFrame` is beside it (a date on a line of its own below it
    /// isn't), but not past `minX`.
    func pillFrame(width: CGFloat, centerX: CGFloat, minX: CGFloat, dateFrame: CGRect?) -> CGRect {
        var frame = CGRect(x: floorToScreenPixels(centerX - width / 2.0), y: self.lastLineTop + TranscriptionPreview.pillInset, width: width, height: TranscriptionPreview.pillHeight)
        if let dateFrame, !dateFrame.isEmpty, dateFrame.minY < frame.maxY, dateFrame.maxY > frame.minY {
            frame.origin.x = min(frame.minX, dateFrame.minX - TranscriptionPreview.dateSpacing - width)
        }
        frame.origin.x = max(minX, frame.minX)
        return frame
    }

    /// What of the text the preview draws: all above the fade, nothing below it, and nothing under the pill, which is
    /// translucent. `size`: the mask's, its left edge `inset` left of the text.
    func maskImage(size: CGSize, inset: CGFloat, pillFrame: CGRect) -> UIImage? {
        return generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            let colors = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) else {
                return
            }
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: self.fadeTop), end: CGPoint(x: 0.0, y: self.textHeight), options: [.drawsBeforeStartLocation])
            let hole = pillFrame.offsetBy(dx: inset, dy: 0.0)
            context.setBlendMode(.clear)
            context.addPath(UIBezierPath(roundedRect: hole, cornerRadius: hole.height / 2.0).cgPath)
            context.fillPath()
        })
    }
}

/// An in-chat search's query in the shown transcription, matched as text bubbles match it (`findSubstringRanges`): one rect
/// set a match, in the layout's coordinates. `hidden`: with a `preview`, a match past its second line, where the text is
/// faded or not there, which the text opened shows.
func transcriptionSearchMatches(layout: TextNodeLayout, preview: TranscriptionPreview?, query: String) -> (rects: [[CGRect]], hidden: Bool) {
    guard let text = layout.attributedString?.string, !text.isEmpty, !query.isEmpty else {
        return ([], false)
    }
    let (ranges, searchText) = findSubstringRanges(in: text, query: query)
    var rects: [[CGRect]] = []
    var hidden = false
    for range in ranges {
        if let lineRects = layout.rangeRects(in: NSRange(range, in: searchText))?.rects, !lineRects.isEmpty {
            rects.append(lineRects)
            if let preview, lineRects.contains(where: { $0.midY > preview.lastLineTop }) {
                hidden = true
            }
        } else {
            hidden = true
        }
    }
    return (rects, hidden)
}

/// Whether an in-chat search's query is in `text`, a transcription that isn't shown.
func transcriptionMatches(text: String, query: String) -> Bool {
    return !query.isEmpty && !findSubstringRanges(in: text, query: query).0.isEmpty
}

/// The tint behind the word being said, `range` of the laid-out text: a little wider than the word, one rect a line it is
/// on; none for a word the layout doesn't show.
func transcriptionWordTintRects(layout: TextNodeLayout, range: NSRange) -> [CGRect] {
    return (layout.rangeRects(in: range)?.rects ?? []).filter({ !$0.isEmpty }).map { $0.insetBy(dx: -3.0, dy: 0.0) }
}

/// When an in-chat search opens a transcription: a match its preview hides, or one in a transcription the chevron folded
/// away, opens it, once a query, and folding it while a query is searched keeps it folded for that query (else the next
/// highlight pass would open it again at once).
struct TranscriptionSearchOpening: Equatable {
    /// The query the text was opened or closed for.
    private var handledQuery: String?

    /// Whether the text opens now for `query`, whose match it hides; once true for a query, false for it after. `isWhole`:
    /// there is nothing to open. Only the result being looked at opens, and one stepped to opens then: another one growing
    /// beside it would push it away.
    mutating func opens(query: String, isCurrentResult: Bool, matchHidden: Bool, isWhole: Bool) -> Bool {
        guard isCurrentResult, matchHidden, !isWhole, query != self.handledQuery else {
            return false
        }
        self.handledQuery = query
        return true
    }

    /// Folded by the chevron, with `query` searched (nil: no search).
    mutating func folded(during query: String?) {
        if let query {
            self.handledQuery = query
        }
    }

    /// The search ended, or the node shows another message.
    mutating func reset() {
        self.handledQuery = nil
    }
}

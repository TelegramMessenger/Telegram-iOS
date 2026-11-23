import Foundation

public enum RTFImport {
    /// What a gap between two top-level paragraphs that exists only as paragraph spacing (`\saN` after the first,
    /// `\sbN` before the second) of at least `RTFDocumentParser.blankLineSpacingTwips` becomes. WebKit writes a copied
    /// page's paragraph margins that way (a ChatGPT or Claude reply: `<p>`, `<h3>`, `<li>`). Items of one list stay
    /// on consecutive lines, and a gap that already is an empty paragraph gains no second one (#70).
    public enum ParagraphSpacing {
        /// Paragraphs follow each other.
        case ignored
        /// Every such gap is an empty paragraph: a paste that flattens to text (the legacy composer).
        /// Both modes then tidy the pasted blank lines: none right under a heading or a bold label line ("Комплектация:"),
        /// never two in a row, none at either end (`normalizeBlankLines`).
        case blankLines
        /// As `blankLines`, but only between two body paragraphs, list items included: a heading or a code block is
        /// already set apart by the rich renderer's block spacing, which a blank line beside it would double.
        case blankLinesBetweenBodyParagraphs
    }

    public static func document(fromRTF data: Data, paragraphSpacing: ParagraphSpacing = .ignored) -> Document? {
        // Cheap guard: must look like RTF.
        guard data.starts(with: Array("{\\rtf".utf8)) || String(decoding: data.prefix(16), as: UTF8.self).contains("{\\rtf") else { return nil }
        let parser = RTFDocumentParser()
        parser.paragraphSpacing = paragraphSpacing
        let blocks = parser.parse(RTFTokenizer.tokenize(data))
        return blocks.isEmpty ? nil : Document(blocks: blocks)
    }
}

/// Per-group character formatting + destination context.
private struct RTFState {
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var fontIndex = 0
    var fontSizeHalfPoints = 24      // default 12pt
    var skipDestination = false      // inside fonttbl/colortbl/stylesheet/info/pict/ignorable
    var inFontTable = false
    var inFieldInst = false          // inside \*\fldinst — capture text to fldInstText
    var inFieldResult = false        // inside \fldrslt — emit text with link attr
    var inListText = false           // inside \listtext or \pntext — capture marker, suppress output
}

final class RTFDocumentParser {
    /// 8pt: WebKit's paragraph margins (≥ 12pt) and Word's default 8pt after a paragraph read as a blank line,
    /// Google Docs' 6pt after a heading does not.
    static let blankLineSpacingTwips = 160

    var paragraphSpacing: RTFImport.ParagraphSpacing = .ignored

    private var stack: [RTFState] = [RTFState()]
    private var state: RTFState {
        get { stack[stack.count - 1] }
        set { stack[stack.count - 1] = newValue }
    }
    private var monoFonts: Set<Int> = []     // \fN indices that are monospace
    private var fontTableName = ""           // accumulates the current \fN name while reading fonttbl
    private var fontTableIndex = 0
    private var fontTableModern = false

    // List state (per-paragraph, not group-scoped).
    private var curListLevel: Int? = nil     // set by \ilvlN or \lsN
    private var curListMarkerText = ""       // text captured inside \listtext / \pntext
    private var curSawListText = false       // a \listtext/\pntext marker group was seen this paragraph

    // Paragraph spacing in twips (paragraph formatting: kept across \par, reset by \pard).
    private var curSpaceBefore = 0           // \sbN
    private var curSpaceAfter = 0            // \saN
    // The last top-level text block's spacing after it and whether it was a list item; nil after an empty
    // paragraph or a table, or before the first block (no blank line goes there).
    private var previousBlockGap: (spaceAfter: Int, isListItem: Bool)? = nil
    // The blank lines `paragraphSpacing` inserted, by block index.
    private var gapBlankLineIndices: [Int] = []
    // Each top-level text paragraph's point size (at its end, which its style is read from) and how much of its
    // text is set in each size, by block index (`readHeadingsAgainstBodySize`).
    private var paragraphPointSizes: [Int: (pt: Int, lengthBySize: [Int: Int])] = [:]
    // Label lines ("Комплектация:"), and the main size of each paragraph bold throughout (`normalizeBlankLines`).
    private var labelParagraphIDs: Set<BlockID> = []
    private var boldParagraphSizes: [BlockID: Int] = [:]
    // The body size `readHeadingsAgainstBodySize` read headings against, when it did.
    private var scaledBodySize: Int?
    // How much of the current paragraph's text is set in each point size; cleared whenever `runs` is emptied.
    private var curLengthBySize: [Int: Int] = [:]
    // `\cocoatextscaling1`: the sizes are iOS-scaled (UIKit's and WebKit's RTF on iOS).
    private var textIsScaled = false

    // Field handling state (parser-level, not group-scoped).
    private var fldInstText = ""             // accumulates \fldinst text
    private var fldInstDepth = 0            // stack.count when \fldinst was entered
    private var fldRsltDepth = 0            // stack.count when \fldrslt was entered
    private var pendingFieldURL: String?     // URL parsed from fldinst, used during fldrslt
    private var resultURL: String?           // active link URL while inside fldrslt

    // Custom emoji tg:// URL prefix (keep in sync with TextFormat/CustomEmojiMarkdownMarker.swift).
    private static let emojiPrefix = "tg://emoji?id="

    // Current paragraph being built.
    private var runs: [TextRun] = [] {
        didSet {
            if runs.isEmpty { curLengthBySize = [:] }
        }
    }
    private var curText = ""
    private var curAttrs = CharacterAttributes()
    var blocks: [Block] = []

    // Table state machine.
    // `inTable` latches true once any table structure is open and stays true until `flushTableIfAny()`.
    // `currentParagraphInTable` tracks whether the CURRENT paragraph is a table cell paragraph (set by
    // `\intbl`, cleared by `\pard` and after a cell/row flush). This lets `\par`/`\pard` distinguish
    // "still inside a cell" from "table ended, this is a following body paragraph".
    private var inTable = false
    private var currentParagraphInTable = false
    private var rowIsHeader = false
    /// The paragraph's table nesting level (`\itapN`; `\pard` resets it). A nested table's row definition
    /// (Cocoa writes `\itap2\trowd\cellx…` inside the outer row, after the outer row's own `\cellx`es) is
    /// not the outer table's: nested tables are flattened into their cell's text, so their `\trowd`,
    /// `\trhdr` and `\cellx` are ignored rather than replacing the outer row's edges.
    /// Producers (Cocoa, Word) start every outer row and cell with `\pard` or `\itap1`; one that did not
    /// would reuse the previous row's edges (never fewer columns than cells: `flushRowInTable` adds them).
    private var tableNestingLevel = 0
    private var cellEdges: [Int] = []
    private var curCellBlocks: [Block] = []
    private var curRowCells: [Cell] = []
    private var tableRows: [Row] = []
    private var tableColumns: [ColumnSpec] = []

    func parse(_ tokens: [RTFToken]) -> [Block] {
        for tok in tokens { handle(tok) }
        flushTableIfAny()
        flushParagraph()
        readHeadingsAgainstBodySize()
        if paragraphSpacing == .blankLinesBetweenBodyParagraphs {
            dropGapBlankLinesBesideNonBodyBlocks()
        }
        if paragraphSpacing != .ignored {
            normalizeBlankLines()
        }
        return blocks
    }

    /// A pasted fragment's blank lines (#70): none right under a heading or label, which its content follows directly
    /// (as WhatsApp shows a reply), never two in a row, none at either end. A blank line is an empty or whitespace-only
    /// body paragraph, the page's spacer included. Keep in step with TextFormat's `pastedMarkdownContentResolvingBlankLines`
    /// and `attributedStringWithParagraphSpacingAsBlankLines`.
    private func normalizeBlankLines() {
        func isBlankLine(_ block: Block) -> Bool {
            guard case .paragraph(let paragraph) = block, paragraph.style == .body, paragraph.list == nil else { return false }
            return paragraph.runs.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        func isHeadingLike(_ block: Block) -> Bool {
            guard case .paragraph(let paragraph) = block, paragraph.list == nil else { return false }
            if paragraph.style != .body || labelParagraphIDs.contains(paragraph.id) {
                return true
            }
            // A bold paragraph that is body text only because of the body-size reading (a Safari `<h3>`, smaller than
            // the page's body) is still a heading; one at the body size itself is a bold sentence.
            if let scaledBodySize, let size = boldParagraphSizes[paragraph.id] {
                return size >= 18 && size != scaledBodySize
            }
            return false
        }
        var result: [Block] = []
        for block in blocks {
            if isBlankLine(block) {
                guard let previous = result.last, !isBlankLine(previous), !isHeadingLike(previous) else { continue }
            }
            result.append(block)
        }
        while let last = result.last, isBlankLine(last) {
            result.removeLast()
        }
        blocks = result
    }

    /// One line of text that ends with ":" and is bold throughout: "**Комплектация:**", "**Position:**" — a label its
    /// content follows. A plain line that ends with ":", however short, is the author's text and keeps the blank line
    /// under it. Keep in step with TextFormat's `pastedParagraphIsLabelLine`.
    static func isLabelLine(_ runs: [TextRun]) -> Bool {
        let text = runs.map(\.text).joined()
        guard !text.contains("\n"), !text.contains("\u{2028}") else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 1, trimmed.hasSuffix(":") else { return false }
        return isBoldThroughout(runs)
    }

    static func isBoldThroughout(_ runs: [TextRun]) -> Bool {
        return runs.allSatisfy { $0.attributes.bold || $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// RTF sizes are absolute, and a paragraph of 18pt or more reads as a heading (against RTF's 12pt default). iOS
    /// scales them (`\cocoatextscaling1`): Safari writes a copied page's body at 20–23pt and its `<h3>` smaller, which
    /// would read as headings throughout. In scaled text, a paragraph no larger than the body size is body text. The
    /// body size is the size most of the text is set in, run by run (WebKit ends a list item at a smaller size than
    /// its text), and must be at least 18pt and either hold half the text in two paragraphs or more (with no text
    /// paragraph below 18pt), or sit right
    /// under a smaller paragraph of 18pt or more, or be larger than list items of 18pt or more (a heading, or a list,
    /// smaller than its body only happens on a scaled-up page). So a copy that is mostly headings keeps them, and so
    /// does a lone paragraph; unscaled RTF keeps the absolute reading.
    private func readHeadingsAgainstBodySize() {
        guard textIsScaled, paragraphPointSizes.count >= 2 else { return }
        func largestShare(_ lengthBySize: [Int: Int]) -> Int? {
            // The most text; on a tie, the smaller size.
            return lengthBySize.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key
        }
        var lengthBySize: [Int: Int] = [:]
        for entry in paragraphPointSizes.values {
            lengthBySize.merge(entry.lengthBySize, uniquingKeysWith: +)
        }
        guard let bodySize = largestShare(lengthBySize), bodySize >= 18 else { return }
        // Each text paragraph's main size, in document order, and whether it is a list item.
        let paragraphs: [(size: Int, isListItem: Bool)] = paragraphPointSizes.keys.sorted().compactMap { index in
            guard let size = largestShare(paragraphPointSizes[index]?.lengthBySize ?? [:]) else { return nil }
            if case .paragraph(let paragraph) = blocks[index] {
                return (size, paragraph.list != nil)
            }
            return (size, false)
        }
        // A page with a text paragraph below 18pt is not scaled up: its large paragraphs are headings, however much
        // text they hold.
        let holdsTheBody = (lengthBySize[bodySize] ?? 0) * 2 >= lengthBySize.values.reduce(0, +) && paragraphs.filter({ $0.size == bodySize }).count >= 2 && !paragraphs.contains(where: { $0.size < 18 })
        let hasASmallerHeadingOrList = paragraphs.indices.contains { i in
            guard paragraphs[i].size >= 18, paragraphs[i].size < bodySize else { return false }
            return paragraphs[i].isListItem || (i + 1 < paragraphs.count && paragraphs[i + 1].size == bodySize)
        }
        guard holdsTheBody || hasASmallerHeadingOrList else { return }
        scaledBodySize = bodySize
        for (index, entry) in paragraphPointSizes where entry.pt <= bodySize {
            if case .paragraph(var paragraph) = blocks[index], paragraph.style != .body {
                paragraph.style = .body
                blocks[index] = .paragraph(paragraph)
            }
        }
    }

    /// `.blankLinesBetweenBodyParagraphs`: an inserted blank line stays only between two body paragraphs (list items
    /// included), once headings are known.
    private func dropGapBlankLinesBesideNonBodyBlocks() {
        func isBodyParagraph(_ index: Int) -> Bool {
            guard index >= 0, index < blocks.count, case .paragraph(let paragraph) = blocks[index] else { return false }
            return paragraph.style == .body
        }
        for index in gapBlankLineIndices.reversed() where !(isBodyParagraph(index - 1) && isBodyParagraph(index + 1)) {
            blocks.remove(at: index)
        }
    }

    private func attrsForState() -> CharacterAttributes {
        var a = CharacterAttributes()
        a.bold = state.bold
        a.italic = state.italic
        a.underline = state.underline
        a.strikethrough = state.strike
        a.inlineCode = monoFonts.contains(state.fontIndex)
        if state.inFieldResult, let url = resultURL {
            a.link = url
        }
        return a
    }

    private func flushRun() {
        if !curText.isEmpty {
            runs.append(TextRun(text: curText, attributes: curAttrs))
            curText = ""
        }
    }

    private func appendText(_ s: String) {
        curLengthBySize[state.fontSizeHalfPoints / 2, default: 0] += s.count
        let a = attrsForState()
        if a != curAttrs { flushRun(); curAttrs = a }
        curText += s
    }

    /// Emits the pending paragraph. `allowEmpty` is set by an explicit `\par` (a paragraph terminator),
    /// so a blank line survives as an empty body paragraph; the implicit end-of-document flush leaves it
    /// false so a document with no trailing `\par` gains no spurious empty final paragraph.
    func flushParagraph(allowEmpty: Bool = false) {
        flushRun()
        // While inside a table, content belongs to cells — do not emit a top-level block.
        if inTable { runs = []; return }
        guard !runs.isEmpty else {
            if allowEmpty {
                blocks.append(.paragraph(ParagraphBlock(id: .generate(), style: .body, runs: [])))
                previousBlockGap = nil
            }
            runs = []
            curListLevel = nil
            curListMarkerText = ""
            curSawListText = false
            return
        }
        // A paragraph of nothing but whitespace (a page's `<p>&nbsp;</p>` or `<p><br></p>` spacer) already is the
        // blank line between its neighbours: none is added beside it.
        let isBlankLine = runs.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // Code: every run mono → merge into a trailing code block.
        if runs.allSatisfy({ $0.attributes.inlineCode }) {
            let stripped = runs.map { TextRun(text: $0.text, attributes: CharacterAttributes()) }
            if case .code(var last)? = blocks.last {
                last.runs.append(TextRun(text: "\n")); last.runs.append(contentsOf: stripped)
                blocks[blocks.count - 1] = .code(last)
            } else {
                if !isBlankLine { appendBlankLineForParagraphGap(isListItem: false) }
                blocks.append(.code(CodeBlock(id: .generate(), runs: stripped)))
            }
            previousBlockGap = isBlankLine ? nil : (curSpaceAfter, false)
            runs = []; return
        }
        let pt = state.fontSizeHalfPoints / 2
        // A whitespace-only spacer is a blank line, whatever size it is set in: never a heading.
        let style: ParagraphStyleName = isBlankLine ? .body : pt >= 23 ? .heading1 : pt >= 20 ? .heading2 : pt >= 18 ? .heading3 : .body
        var list: ListMembership? = nil
        if curListLevel != nil || curSawListText {
            let lvl = curListLevel ?? 0
            let m = curListMarkerText.trimmingCharacters(in: .whitespaces)
            let marker: ListMarker = m.first.map { "0123456789".contains($0) } == true ? .ordered : .bullet
            list = ListMembership(marker: marker, level: lvl)
        }
        // Emoji checkbox → checklist. Prefer a checkbox in the \listtext marker; else detect at the start of the
        // paragraph text (the editor's own export emits the emoji as paragraph text, with no \listtext).
        if let det = ChecklistEmojiMarker.strippingMarker(curListMarkerText) {
            list = ListMembership(marker: .checklist, level: curListLevel ?? 0, checked: det.checked)
        } else if let first = runs.first, let det = ChecklistEmojiMarker.strippingMarker(first.text) {
            list = ListMembership(marker: .checklist, level: curListLevel ?? 0, checked: det.checked)
            if det.remainder.isEmpty {
                runs.removeFirst()
            } else {
                runs[0] = TextRun(text: det.remainder, attributes: first.attributes)
            }
        }
        if !isBlankLine {
            appendBlankLineForParagraphGap(isListItem: list != nil)
            paragraphPointSizes[blocks.count] = (pt, curLengthBySize)
        }
        let paragraph = ParagraphBlock(id: .generate(), style: style, list: list, runs: runs)
        if list == nil {
            if RTFDocumentParser.isLabelLine(runs) {
                labelParagraphIDs.insert(paragraph.id)
            }
            if RTFDocumentParser.isBoldThroughout(runs) {
                // The size most of its text is set in (on a tie, the smaller), or the size at its end.
                boldParagraphSizes[paragraph.id] = curLengthBySize.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key ?? pt
            }
        }
        blocks.append(.paragraph(paragraph))
        previousBlockGap = isBlankLine ? nil : (curSpaceAfter, list != nil)
        runs = []
        curListLevel = nil
        curListMarkerText = ""
        curSawListText = false
    }

    /// `paragraphSpacing`: an empty paragraph before the block being appended when the spacing between it and the
    /// previous one reads as a blank line (see `RTFImport.ParagraphSpacing`). After a list the paragraph's own space
    /// after counts too: WebKit keeps an `<li>`'s margins but drops the list's, so the paragraph after a list of plain
    /// items has no space before it, only the spacing every paragraph of the page has after it.
    private func appendBlankLineForParagraphGap(isListItem: Bool) {
        guard paragraphSpacing != .ignored, let previous = previousBlockGap else { return }
        if previous.isListItem && isListItem { return }
        var spacing = max(previous.spaceAfter, curSpaceBefore)
        if previous.isListItem { spacing = max(spacing, curSpaceAfter) }
        guard spacing >= RTFDocumentParser.blankLineSpacingTwips else { return }
        gapBlankLineIndices.append(blocks.count)
        blocks.append(.paragraph(ParagraphBlock(id: .generate(), style: .body, runs: [])))
    }

    private func handle(_ tok: RTFToken) {
        switch tok {
        case .groupStart:
            stack.append(state)
        case .groupEnd:
            // Finish reading a fonttbl entry if we were in one.
            if state.inFontTable { commitFontEntry() }

            // Check if we're closing the \fldinst group.
            if state.inFieldInst && stack.count == fldInstDepth {
                // Parse the URL from accumulated fldinst text.
                pendingFieldURL = parseHyperlinkURL(from: fldInstText)
                fldInstText = ""
            }

            // Check if we're closing the \fldrslt group.
            if state.inFieldResult && stack.count == fldRsltDepth {
                // If the resultURL is a tg://emoji marker, convert the accumulated
                // link run to an emoji run.
                let closingURL = resultURL
                resultURL = nil
                if let url = closingURL, let eid = emojiID(from: url) {
                    convertLastRunsToEmojiRun(linkURL: url, emojiID: eid)
                }
            }

            if stack.count > 1 { stack.removeLast() }
        case .controlSymbol(let c):
            if c == "*" { state.skipDestination = true }     // ignorable destination
        case .controlWord(let name, let param):
            handleControl(name, param)
        case .text(let s):
            if state.inFontTable { fontTableName += s; return }
            if state.inFieldInst { fldInstText += s; return }
            if state.inListText { curListMarkerText += s; return }
            if state.skipDestination { return }
            appendText(s)
        }
    }

    private func handleControl(_ name: String, _ param: Int?) {
        switch name {
        case "fonttbl":
            state.inFontTable = true
            state.skipDestination = true
            fontTableName = ""
            fontTableModern = false
        case "colortbl", "stylesheet", "info", "pict", "themedata", "datastore",
             "listtable", "listoverridetable", "generator":
            state.skipDestination = true
        case "listtext", "pntext":
            // Destination whose TEXT is the list marker glyph (e.g. "•" or "1.").
            // Capture its text into curListMarkerText; do NOT skip or emit it normally.
            state.inListText = true
            state.skipDestination = false
            curListMarkerText = ""
            curSawListText = true
        case "ilvl":
            curListLevel = param ?? 0
        case "ls":
            if curListLevel == nil { curListLevel = 0 }
        case "field":
            break        // container; child groups carry the work
        case "fldinst":
            // Cancel the ignorable-destination flag set by the preceding \*.
            state.skipDestination = false
            state.inFieldInst = true
            fldInstDepth = stack.count
            fldInstText = ""
        case "fldrslt":
            flushRun()
            resultURL = pendingFieldURL
            pendingFieldURL = nil
            state.inFieldResult = true
            fldRsltDepth = stack.count
        case "f":
            if state.inFontTable {
                commitFontEntry()
                fontTableIndex = param ?? 0
                fontTableName = ""
                fontTableModern = false
            } else {
                state.fontIndex = param ?? 0
                flushRunBoundary()
            }
        case "fmodern":
            if state.inFontTable { fontTableModern = true }
        case "fs":
            state.fontSizeHalfPoints = param ?? 24
            flushRunBoundary()
        case "b":
            setFlag(\.bold, param)
        case "i":
            setFlag(\.italic, param)
        case "ul":
            setFlag(\.underline, param)
        case "ulnone":
            state.underline = false
            flushRunBoundary()
        case "strike":
            setFlag(\.strike, param)
        case "plain":
            state.bold = false
            state.italic = false
            state.underline = false
            state.strike = false
            flushRunBoundary()
        case "itap":
            tableNestingLevel = param ?? 1
        case "trowd" where tableNestingLevel > 1, "trhdr" where tableNestingLevel > 1, "cellx" where tableNestingLevel > 1:
            break
        case "trowd":
            // A pre-table paragraph (Cocoa/TextEdit emits NO \par before \trowd) must be flushed as its own
            // top-level block BEFORE the table starts, else its pending runs leak into the first cell.
            // Guard on `!inTable` so this fires only on the FIRST \trowd of a table, not per-row.
            if !inTable { flushParagraph() }
            inTable = true; cellEdges = []; rowIsHeader = false
            // \trowd starts a new row descriptor but does NOT mark the current paragraph as in-cell;
            // that happens on \intbl.
        case "trhdr":
            rowIsHeader = true
        case "cellx":
            if let e = param { cellEdges.append(e) }
        case "intbl":
            inTable = true
            currentParagraphInTable = true
        case "cell":
            flushCellInTable()
            currentParagraphInTable = false
        case "row":
            flushRowInTable()
            currentParagraphInTable = false
        case "par":
            if currentParagraphInTable {
                // This \par is a paragraph break INSIDE a table cell.
                flushRun()
                if !runs.isEmpty { curCellBlocks.append(.paragraph(ParagraphBlock(id: .generate(), runs: runs))); runs = [] }
                curListLevel = nil; curListMarkerText = ""
            } else {
                // Not in a cell paragraph — the table (if any) has ended; flush it first, then
                // emit this as a top-level paragraph. An explicit `\par` preserves a blank line.
                flushTableIfAny()
                flushParagraph(allowEmpty: true)   // resets curListLevel/curListMarkerText
            }
        case "pard":
            // \pard resets paragraph formatting. Clear the per-paragraph in-cell flag.
            let wasInCellParagraph = currentParagraphInTable
            currentParagraphInTable = false
            tableNestingLevel = 0
            if wasInCellParagraph {
                // \pard inside a cell: flush any accumulated in-cell runs but remain in the table.
                // The next \intbl will re-establish the cell context.
                flushRun()
                if !runs.isEmpty { curCellBlocks.append(.paragraph(ParagraphBlock(id: .generate(), runs: runs))); runs = [] }
                curListLevel = nil; curListMarkerText = ""
            } else if !inTable {
                // Outside a table: flush any pending table (safety) and any pending paragraph.
                // Handles RTF that uses \pard as a paragraph separator without a preceding \par.
                flushTableIfAny()
                flushParagraph()   // resets curListLevel/curListMarkerText
            }
            // else: inTable is true but currentParagraphInTable was already false — this is a \pard
            // at the start of a new cell (Word's \pard\intbl pattern). The next \intbl will restore
            // currentParagraphInTable. Do NOT flush the table here; let \par handle it.

            // Read by the flushes above (the paragraph \pard ends); the new paragraph sets its own.
            curSpaceBefore = 0
            curSpaceAfter = 0
        case "tab":
            // \tab inside a \listtext / \pntext group is a marker separator — suppress it.
            if !state.inListText { appendText("\t") }
        case "line":
            appendText("\n")
        case "cocoatextscaling":
            textIsScaled = (param ?? 0) == 1
        case "sa":
            // Not a stylesheet entry's or another skipped destination's spacing: only the body's.
            if !state.skipDestination { curSpaceAfter = max(0, param ?? 0) }
        case "sb":
            if !state.skipDestination { curSpaceBefore = max(0, param ?? 0) }
        default:
            break        // unknown control word → no-op
        }
    }

    private func setFlag(_ kp: WritableKeyPath<RTFState, Bool>, _ param: Int?) {
        stack[stack.count - 1][keyPath: kp] = (param != 0)
        flushRunBoundary()
    }

    private func flushRunBoundary() {
        let a = attrsForState()
        if a != curAttrs { flushRun(); curAttrs = a }
    }

    private func commitFontEntry() {
        let n = fontTableName.replacingOccurrences(of: ";", with: "")
        let lower = n.lowercased()
        let mono = fontTableModern || ["courier", "menlo", "consolas", "monaco", "mono"].contains { lower.contains($0) }
        if mono { monoFonts.insert(fontTableIndex) }
        fontTableName = ""
    }

    // MARK: - Field / hyperlink helpers

    /// Extracts the URL from an RTF HYPERLINK instruction string, e.g.:
    ///   `HYPERLINK "https://example.com"` → `"https://example.com"`
    /// Tolerant of leading whitespace and uses first/last `"` as delimiters.
    private func parseHyperlinkURL(from text: String) -> String? {
        guard let first = text.firstIndex(of: "\""),
              let last = text.lastIndex(of: "\""),
              first < last else { return nil }
        let url = String(text[text.index(after: first)..<last])
        return url.isEmpty ? nil : url
    }

    /// If `url` is a `tg://emoji?id=<id>` marker, returns the id (up to first `&`).
    private func emojiID(from url: String) -> String? {
        guard url.hasPrefix(Self.emojiPrefix) else { return nil }
        var id = String(url.dropFirst(Self.emojiPrefix.count))
        if let amp = id.firstIndex(of: "&") { id = String(id[..<amp]) }
        return id.isEmpty ? nil : id
    }

    // MARK: - Table flush helpers

    private func flushCellInTable() {
        flushRun()
        if !runs.isEmpty {
            curCellBlocks.append(.paragraph(ParagraphBlock(id: .generate(), runs: runs)))
            runs = []
        }
        let cellBlocks: [Block] = curCellBlocks.isEmpty
            ? [.paragraph(ParagraphBlock(id: .generate(), runs: []))]
            : curCellBlocks
        curRowCells.append(Cell(id: .generate(), blocks: cellBlocks))
        curCellBlocks = []
    }

    private func flushRowInTable() {
        // A column per `\cellx` edge, and one for every cell beyond them: a later row with more edges, a cell
        // without its `\cellx`, or a nested table's `\cellx`es replacing its outer row's (Cocoa writes the
        // nested row's definition after the outer one's) would leave a row with more cells than columns,
        // which the editor cannot lay out (#295). A column with no edge of its own gets the default width.
        while tableColumns.count < max(cellEdges.count, curRowCells.count) {
            let i = tableColumns.count
            let width = i < cellEdges.count ? Double(cellEdges[i] - (i > 0 ? cellEdges[i - 1] : 0)) / 20.0 : 0.0
            tableColumns.append(ColumnSpec(width: width))
        }
        if !curRowCells.isEmpty {
            tableRows.append(Row(id: .generate(), isHeader: rowIsHeader, cells: curRowCells))
        }
        curRowCells = []
    }

    private func flushTableIfAny() {
        guard !tableRows.isEmpty else {
            // Even if no rows, make sure table state is fully cleared if `inTable` was latched.
            if inTable {
                inTable = false
                currentParagraphInTable = false
                cellEdges = []
                curCellBlocks = []
                curRowCells = []
                rowIsHeader = false
            }
            return
        }
        blocks.append(.table(TableBlock(id: .generate(), columns: tableColumns, rows: tableRows)))
        previousBlockGap = nil
        // Reset ALL table accumulators so a following \trowd starts clean.
        tableRows = []
        tableColumns = []
        cellEdges = []
        curCellBlocks = []
        curRowCells = []
        rowIsHeader = false
        inTable = false
        currentParagraphInTable = false
    }

    /// After a `\fldrslt` group closes with an emoji marker URL, replace any link
    /// runs that were accumulated during the fldrslt with a single U+FFFC emoji run.
    private func convertLastRunsToEmojiRun(linkURL: String, emojiID: String) {
        // Flush whatever text was buffered at closing time.
        flushRun()

        // Collect text from the link runs produced during fldrslt (altText).
        let altText = runs
            .filter { $0.attributes.link == linkURL }
            .map(\.text).joined()

        // Remove those link runs from the paragraph.
        runs.removeAll { $0.attributes.link == linkURL }

        // Emit a single U+FFFC emoji run.
        var emojiAttrs = CharacterAttributes()
        emojiAttrs.emoji = EmojiRef(
            id: emojiID,
            instanceID: BlockID.generate().rawValue,
            altText: altText.isEmpty ? nil : altText
        )
        runs.append(TextRun(text: "\u{FFFC}", attributes: emojiAttrs))
        curText = ""
        curAttrs = attrsForState()
    }
}

import Foundation
#if !STANDALONE_REPLAY
@testable import TelegramCore
#endif

func observeComposer(_ input: [String: Any]) -> Any {
    let author = [ChatInputRun(text: "Ada")]
    let list = ChatInputListMembership(marker: .checklist, level: 2, checked: true)
    let original = ChatInputInlineAttributes(bold: true, entity: .url("old"))
    let inserted = ChatInputInlineAttributes(italic: true, entity: .date(42))
    let blocks = (input["blocks"] as! [[String]]).map { pair -> ChatInputBlock in
        let runs = [ChatInputRun(text: pair[1], attributes: original)]
        let paragraph = ChatInputBlock.paragraph(ChatInputParagraph(runs: runs))
        let inner = ChatInputContent(blocks: [paragraph])
        switch pair[0] {
        case "body": return paragraph
        case "heading": return .paragraph(ChatInputParagraph(style: .heading2, list: list, runs: runs))
        case "code": return .code(ChatInputCode(language: "rust", runs: runs))
        case "pull": return .pullQuote(ChatInputPullQuote(runs: runs, author: author))
        case "quote", "closed": return .blockQuote(ChatInputBlockQuote(content: inner, collapsed: pair[0] == "closed", author: author))
        case "details": return .details(ChatInputDetails(content: inner, title: author, expanded: false))
        case "table": return .table(ChatInputTable(rows: [ChatInputTableRow(cells: [ChatInputTableCell(runs: runs)])]))
        default: preconditionFailure()
        }
    }
    let model = ChatInputContent(schemaVersion: 7, blocks: blocks)
    let range = NSRange(location: input["at"] as! Int, length: input["length"] as! Int)
    let edits = (input["insert"] as! [String]).map { ChatInputRun(text: $0, attributes: inserted) }
    let (content, caret) = model.replacingFlatRange(range, with: edits)
    func describe(_ blocks: [ChatInputBlock]) -> [[Any]] {
        return blocks.map { block -> [Any] in
            let kind: String
            let runs: [ChatInputRun]
            switch block {
            case let .paragraph(p):
                kind = p.style == .heading2 && p.list == list ? "heading" : p.style == .body && p.list == nil ? "body" : "other"
                runs = p.runs
            case let .code(c): kind = c.language ?? ""; runs = c.runs
            case let .pullQuote(q): kind = q.author == author ? "pull" : "other"; runs = q.runs
            case let .blockQuote(q):
                return [q.collapsed ? "closed" : "quote", q.author == author, describe(q.content.blocks)]
            case let .details(d):
                return ["details", d.title == author && !d.expanded, describe(d.content.blocks)]
            case let .table(t): kind = "table"; runs = t.rows.flatMap { $0.cells.flatMap { $0.runs } }
            default: return ["other"]
            }
            return [kind] + runs.map { ($0.attributes == original ? "=" : $0.attributes == inserted ? "+" : "?") + $0.text }
        }
    }
    let encoded = try! JSONEncoder().encode(content)
    let decoded = try! JSONDecoder().decode(ChatInputContent.self, from: encoded)
    let entities = (0...content.length).map { offset -> String in
        switch content.entityAt(flatOffset: offset) {
        case .date(42): return "+"
        case .url("old"): return "="
        case nil: return "-"
        default: return "?"
        }
    }.joined()
    return [content.plainText, caret, describe(content.blocks), entities, decoded == content && content.schemaVersion == 7] as [Any]
}

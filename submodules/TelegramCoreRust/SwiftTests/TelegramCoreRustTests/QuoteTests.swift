import XCTest
@testable import TelegramCore

final class QuoteTests: XCTestCase {
    func testQuoteRangesAndSelectionBoundaries() throws {
        try replay("reply-quote", evaluate: observeQuoteRangesAndSelectionBoundaries)
    }

    func observeQuoteRangesAndSelectionBoundaries(_ input: [String: Any]) throws -> Any {
        func nodeId(_ fields: [Any]) -> InstantPageTextNodeId {
            let path = fields[0] as! [Int]
            let part: InstantPageTextNodeId.Part
            switch fields[1] as! String {
            case "text": part = .text
            case "captionText": part = .captionText
            case "captionCredit": part = .captionCredit
            case "title": part = .title
            case "cell": part = .cell(row: fields[2] as! Int, column: fields[3] as! Int)
            default: preconditionFailure("Unknown quote node part")
            }
            return InstantPageTextNodeId(blockPath: path, part: part)
        }

        func nodeRecord(_ id: InstantPageTextNodeId) -> [Any] {
            switch id.part {
            case .text: return [id.blockPath, "text"]
            case .captionText: return [id.blockPath, "captionText"]
            case .captionCredit: return [id.blockPath, "captionCredit"]
            case .title: return [id.blockPath, "title"]
            case let .cell(row, column): return [id.blockPath, "cell", row, column]
            }
        }

        let nodes = (input["nodes"] as! [[String: Any]]).map { record in
            InstantPageQuotableNode(id: nodeId(record["id"] as! [Any]), text: .plain(record["text"] as! String))
        }
        if let quote = input["quote"] as? String {
            let offset = (input["offset"] as? String).map { Int($0)! }
            let hits = richReplyQuoteNodeRanges(nodes: nodes, quoteText: quote, offset: offset)
            return hits.map { hit -> [Any] in
                [nodeRecord(hit.id), [String(hit.range.lowerBound), String(hit.range.upperBound)]]
            }
        }
        let runs = (input["runs"] as! [[String: Any]]).map { record -> (id: InstantPageTextNodeId, range: Range<Int>) in
            let range = record["range"] as! [String]
            return (nodeId(record["id"] as! [Any]), Int(range[0])! ..< Int(range[1])!)
        }
        guard let selection = richQuoteSelectionBoundaries(nodes: nodes, runs: runs) else { return NSNull() }
        return [selection.start, selection.end].map { boundary -> [Any] in
            [nodeRecord(boundary.node), String(boundary.flatOffset)]
        }
    }
}

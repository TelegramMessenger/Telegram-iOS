#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func msgPagesHex(_ value: TypeConstructorDescription?) -> Any {
    guard let value else { return NSNull() }
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return buffer.makeData().map { String(format: "%02x", $0) }.joined()
}

private func msgPagesItems(_ block: InstantPageBlock) -> String {
    guard case let .list(items, _) = block else { return "" }
    return items.map { "\($0.num ?? "-")/\($0.checked.map { "\($0)" } ?? "-")" }.joined(separator: " ")
}

private func msgPagesBlock(_ block: InstantPageBlock, paths: Set<[Int]>, out: Api.PageBlock?) -> Any {
    [[msgStoreDump(block) ?? "-", paths.map { "\($0)" }.sorted().joined(), msgPagesItems(block)].joined(separator: "|"), msgPagesHex(out)] as [Any]
}

func observeLinkedMsgPages(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    let parsed = (input["bytes"] as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
    switch input["op"] as! String {
    case "block", "remap":
        guard let api = parsed as? Api.PageBlock else { return "unparsed" }
        var paths = Set<[Int]>()
        let block: InstantPageBlock
        if input["op"] as! String == "remap" {
            block = InstantPageBlock(apiBlock: api)
        } else {
            block = InstantPageBlock(apiBlock: api, path: [], noAnimatePaths: &paths)
        }
        var remap: [MediaId: Int64] = [:]
        if let from = input["from"] as? [[Int]], let to = input["to"] as? [Int] {
            for (key, value) in zip(from, to) {
                remap[MediaId(namespace: key[0] == 1 ? Namespaces.Media.CloudImage : Namespaces.Media.CloudFile, id: Int64(key[1]))] = Int64(value)
            }
        }
        return msgPagesBlock(block, paths: paths, out: remap.isEmpty ? block.apiInputBlock() : block.apiInputBlock(mediaIdRemap: remap))
    case "heading":
        let block = InstantPageBlock.heading(text: .plain("h"), level: Int32(input["level"] as! Int))
        return msgPagesBlock(block, paths: [], out: block.apiInputBlock())
    case "unknownItems":
        let block = InstantPageBlock.list(items: [.unknown], ordered: input["ordered"] as! Bool)
        return msgPagesBlock(block, paths: [], out: block.apiInputBlock())
    case "text":
        guard let api = parsed as? Api.RichText else { return "unparsed" }
        let value = RichText(apiText: api)
        return [msgStoreDump(value) ?? "-", msgPagesHex(value.apiRichText())] as [Any]
    case "keyboardAction":
        guard let api = parsed as? Api.ButtonType else { return "unparsed" }
        let button = InstantPageButton(text: .plain("k"), action: ReplyMarkupButtonAction.from(apiType: api).action, color: nil, isLink: false)
        return [msgStoreDump(button) ?? "-", msgPagesHex(button.apiPageButton())] as [Any]
    case "page":
        guard let api = parsed as? Api.Page else { return "unparsed" }
        let page = InstantPage(apiPage: api)
        let media = page.media.map { "\(msgStoreDump($0.key) ?? "-")=\(msgStoreDump($0.value) ?? "-")" }.sorted().joined(separator: " ")
        let head = "\(page.url)|\(page.isComplete)|\(page.rtl)|\(page.views.map { "\($0)" } ?? "-")"
        let body = page.blocks.map { msgStoreDump($0) ?? "-" }.joined(separator: " ")
        return [[head, body, page.noAnimatePaths.map { "\($0)" }.sorted().joined(), media].joined(separator: "|"), NSNull()] as [Any]
    default:
        return "unknown"
    }
}
#endif

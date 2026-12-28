#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias ContentFields = [String: Any]

private func contentRead<T>(_ input: Any?) throws -> T {
    guard let value = input as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func contentOptional(_ value: Any?) -> Any { value ?? NSNull() }

private func contentNumber(_ input: Any?) throws -> Int64 {
    let number: NSNumber = try contentRead(input)
    return number.int64Value
}

private let contentFlags = ["bold", "italic", "monospace", "strikethrough", "underline", "spoiler"]

private func contentFile(_ id: Int64, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
        mimeType: "application/octet-stream", size: nil, attributes: attributes, alternativeRepresentations: [])
}

func contentMedia(_ input: Any?) throws -> Media {
    let fields: [Any] = try contentRead(input)
    let kind: String = try contentRead(fields[0])
    if kind == "map" {
        let latitude: Double = try contentRead(fields[1])
        let longitude: Double = try contentRead(fields[2])
        return TelegramMediaMap(latitude: latitude, longitude: longitude, heading: nil, accuracyRadius: nil, venue: nil)
    }
    let id = try contentNumber(fields[1])
    var dimensions: PixelDimensions?
    if fields.count > 3 {
        dimensions = try PixelDimensions(width: Int32(contentNumber(fields[2])), height: Int32(contentNumber(fields[3])))
    }
    switch kind {
    case "image":
        let representations = dimensions.map {
            [TelegramMediaImageRepresentation(dimensions: $0, resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)]
        } ?? []
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: representations,
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "video":
        return contentFile(id, attributes: dimensions.map { [.Video(duration: 1.0, size: $0, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)] } ?? [])
    case "audio":
        return contentFile(id, attributes: [.Audio(isVoice: true, duration: 2, title: nil, performer: nil, waveform: nil)])
    case "document":
        return contentFile(id, attributes: [.FileName(fileName: "a.bin")])
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func contentMediaValue(_ media: Media) -> [Any] {
    if let map = media as? TelegramMediaMap {
        return ["map", map.latitude, map.longitude]
    }
    if let image = media as? TelegramMediaImage {
        var result: [Any] = ["image", image.imageId.id]
        if let size = image.representations.last?.dimensions { result += [size.width, size.height] }
        return result
    }
    if let file = media as? TelegramMediaFile {
        if file.isVoice { return ["audio", file.fileId.id] }
        if let size = file.dimensions { return ["video", file.fileId.id, size.width, size.height] }
        if file.fileName != nil { return ["document", file.fileId.id] }
        return ["video", file.fileId.id]
    }
    return [String(describing: type(of: media))]
}

func contentAction(_ input: Any?) throws -> ReplyMarkupButtonAction {
    let fields: [Any] = try contentRead(input)
    switch try contentRead(fields[0]) as String {
    case "url": return try .url(contentRead(fields[1]))
    case "profile": return try .openUserProfile(peerId: PeerId(contentNumber(fields[1])))
    case "text": return .text
    case "disabled": return .disabled
    default: throw CocoaError(.featureUnsupported)
    }
}

func contentActionValue(_ action: ReplyMarkupButtonAction) -> [Any] {
    switch action {
    case let .url(url): return ["url", url]
    case let .openUserProfile(peerId): return ["profile", peerId.toInt64()]
    case .text: return ["text"]
    case .disabled: return ["disabled"]
    default: return [String(describing: action)]
    }
}

private func contentButton(_ input: Any?) throws -> ChatInputButton {
    let fields: ContentFields = try contentRead(input)
    let color = try (fields["color"] as? NSNumber).map { try contentRead(ReplyMarkupButton.Style.Color(rawValue: $0.int32Value)) as ReplyMarkupButton.Style.Color }
    return try ChatInputButton(label: contentRuns(fields["label"]), action: contentAction(fields["action"]), color: color, isLink: contentRead(fields["link"]))
}

private func contentButtonValue(_ button: ChatInputButton) -> ContentFields {
    ["label": contentRunsValue(button.label), "action": contentActionValue(button.action),
        "color": contentOptional(button.color?.rawValue), "link": button.isLink]
}

private func contentRun(_ input: Any) throws -> ChatInputRun {
    if let text = input as? String { return ChatInputRun(text: text) }
    let fields: ContentFields = try contentRead(input)
    let names = fields["a"] as? [String] ?? []
    var attributes = ChatInputInlineAttributes(bold: names.contains("bold"), italic: names.contains("italic"), monospace: names.contains("monospace"),
        strikethrough: names.contains("strikethrough"), underline: names.contains("underline"), spoiler: names.contains("spoiler"),
        formula: fields["formula"] as? String)
    if let id = fields["mention"] {
        attributes.entity = try .mention(PeerId(contentNumber(id)))
    } else if let url = fields["url"] as? String {
        attributes.entity = .url(url)
    } else if let date = fields["date"] {
        attributes.entity = try .date(Int32(contentNumber(date)))
    } else if let emoji = fields["emoji"] as? [Any] {
        let id = try contentNumber(emoji[0])
        let file = try contentRead(emoji[2]) as Bool ? contentFile(id, attributes: []) : nil
        attributes.entity = try .customEmoji(fileId: id, file: file, enableAnimation: contentRead(emoji[1]))
    } else if let button = fields["button"] {
        attributes.entity = try .button(contentButton(button))
    }
    return try ChatInputRun(text: contentRead(fields["t"]), attributes: attributes)
}

private func contentRuns(_ input: Any?) throws -> [ChatInputRun] {
    let values: [Any] = input == nil ? [] : try contentRead(input)
    return try values.map(contentRun)
}

private func contentRunValue(_ run: ChatInputRun) -> Any {
    let attributes = run.attributes
    let values = [attributes.bold, attributes.italic, attributes.monospace, attributes.strikethrough, attributes.underline, attributes.spoiler]
    let names = zip(contentFlags, values).compactMap { $0.1 ? $0.0 : nil }
    var result: ContentFields = [:]
    if !names.isEmpty { result["a"] = names }
    if let formula = attributes.formula { result["formula"] = formula }
    switch attributes.entity {
    case let .mention(id): result["mention"] = id.toInt64()
    case let .url(url): result["url"] = url
    case let .date(date): result["date"] = date
    case let .customEmoji(id, file, animated): result["emoji"] = [id, animated, file != nil] as [Any]
    case let .button(button): result["button"] = contentButtonValue(button)
    case nil: break
    }
    if result.isEmpty { return run.text }
    result["t"] = run.text
    return result
}

private func contentRunsValue(_ runs: [ChatInputRun]) -> [Any] { runs.map(contentRunValue) }

private func contentStyle(_ input: Any?) throws -> ChatInputParagraphStyle {
    switch try contentNumber(input) {
    case 0: return .body
    case 1: return .heading1
    case 2: return .heading2
    default: return .heading3
    }
}

private func contentStyleValue(_ style: ChatInputParagraphStyle) -> Int {
    switch style {
    case .body: return 0
    case .heading1: return 1
    case .heading2: return 2
    case .heading3: return 3
    }
}

private func contentBlock(_ input: Any) throws -> ChatInputBlock {
    let fields: ContentFields = try contentRead(input)
    if let runs = fields["p"] {
        var list: ChatInputListMembership?
        if let values = fields["list"] as? [Any] {
            list = try ChatInputListMembership(marker: contentRead(ChatInputListMarker(rawValue: Int32(contentNumber(values[0])))),
                level: Int32(contentNumber(values[1])), checked: values.count > 2 ? values[2] as? Bool : nil)
        }
        let style = try fields["style"].map(contentStyle) ?? .body
        return try .paragraph(ChatInputParagraph(style: style, list: list, runs: contentRuns(runs)))
    }
    if let runs = fields["code"] {
        return try .code(ChatInputCode(language: fields["lang"] as? String, runs: contentRuns(runs)))
    }
    if let runs = fields["pull"] {
        return try .pullQuote(ChatInputPullQuote(runs: contentRuns(runs), author: contentRuns(fields["author"])))
    }
    if let blocks = fields["quote"] {
        return try .blockQuote(ChatInputBlockQuote(content: contentBody(blocks), collapsed: contentRead(fields["collapsed"]), author: contentRuns(fields["author"])))
    }
    if let blocks = fields["details"] {
        return try .details(ChatInputDetails(content: contentBody(blocks), title: contentRuns(fields["title"]), expanded: contentRead(fields["expanded"])))
    }
    if let buttons = fields["buttons"] as? [Any] {
        let alignment = try contentRead(InstantPageButtonRowAlignment(rawValue: Int32(contentNumber(fields["align"])))) as InstantPageButtonRowAlignment
        return try .buttonRow(ChatInputButtonRow(buttons: buttons.map(contentButton), alignment: alignment))
    }
    if let items = fields["media"] as? [ContentFields] {
        let values = try items.map { item -> ChatInputMediaItem in
            let size: [Double] = try contentRead(item["size"])
            return try ChatInputMediaItem(media: contentMedia(item["media"]),
                kind: contentRead(ChatInputMediaKind(rawValue: Int32(contentNumber(item["kind"])))),
                naturalSize: ChatInputSize(width: size[0], height: size[1]), isSpoiler: item["spoiler"] as? Bool ?? false)
        }
        return try .media(ChatInputMedia(items: values, displayWidth: fields["width"] as? Double,
            alignment: contentRead(ChatInputMediaAlignment(rawValue: Int32(contentNumber(fields["align"])))),
            displayMode: contentRead(ChatInputMediaDisplayMode(rawValue: contentRead(fields["mode"]))),
            caption: contentRuns(fields["caption"])))
    }
    let table: ContentFields = try contentRead(fields["table"])
    let columns: [Double] = try contentRead(table["columns"])
    let rows: [ContentFields] = try contentRead(table["rows"])
    let values = try rows.map { row -> ChatInputTableRow in
        let cells: [ContentFields] = try contentRead(row["cells"])
        return try ChatInputTableRow(height: row["height"] as? Double, isHeader: row["header"] as? Bool ?? false, cells: cells.map { cell in
            let background = (cell["bg"] as? [Double]).map { ChatInputColor(red: $0[0], green: $0[1], blue: $0[2], alpha: $0[3]) }
            return try ChatInputTableCell(runs: contentRuns(cell["runs"]), background: background,
                horizontalAlignment: contentRead(ChatInputTextAlignment(rawValue: Int32(contentNumber(cell["h"])))),
                verticalAlignment: contentRead(ChatInputTableVerticalAlignment(rawValue: Int32(contentNumber(cell["v"])))),
                isHeader: contentRead(cell["header"]), colspan: Int(contentNumber(cell["col"])), rowspan: Int(contentNumber(cell["row"])))
        })
    }
    return try .table(ChatInputTable(columns: columns.map { ChatInputColumnSpec(width: $0) }, rows: values,
        compact: contentRead(table["compact"]), bordered: contentRead(table["bordered"])))
}

func contentBody(_ input: Any?) throws -> ChatInputContent {
    let values: [Any] = try contentRead(input)
    return try ChatInputContent(blocks: values.map(contentBlock))
}

private func contentBlockValue(_ block: ChatInputBlock) -> ContentFields {
    switch block {
    case let .paragraph(value):
        var result: ContentFields = ["p": contentRunsValue(value.runs)]
        if value.style != .body { result["style"] = contentStyleValue(value.style) }
        if let list = value.list {
            var values: [Any] = [list.marker.rawValue, list.level]
            if let checked = list.checked { values.append(checked) }
            result["list"] = values
        }
        return result
    case let .code(value):
        return ["code": contentRunsValue(value.runs), "lang": contentOptional(value.language)]
    case let .pullQuote(value):
        return ["pull": contentRunsValue(value.runs), "author": contentRunsValue(value.author)]
    case let .blockQuote(value):
        return ["quote": contentBodyValue(value.content), "collapsed": value.collapsed, "author": contentRunsValue(value.author)]
    case let .details(value):
        return ["details": contentBodyValue(value.content), "title": contentRunsValue(value.title), "expanded": value.expanded]
    case let .buttonRow(value):
        return ["buttons": value.buttons.map(contentButtonValue), "align": value.alignment.rawValue]
    case let .media(value):
        let items = value.items.map { item -> ContentFields in
            ["kind": item.kind.rawValue, "media": contentMediaValue(item.media), "size": [item.naturalSize.width, item.naturalSize.height], "spoiler": item.isSpoiler]
        }
        return ["media": items, "width": contentOptional(value.displayWidth), "align": value.alignment.rawValue,
            "mode": value.displayMode.rawValue, "caption": contentRunsValue(value.caption)]
    case let .table(value):
        let rows = value.rows.map { row -> ContentFields in
            let cells = row.cells.map { cell -> ContentFields in
                ["runs": contentRunsValue(cell.runs), "bg": contentOptional(cell.background.map { [$0.red, $0.green, $0.blue, $0.alpha] }),
                    "h": cell.horizontalAlignment.rawValue, "v": cell.verticalAlignment.rawValue, "header": cell.isHeader,
                    "col": cell.colspan, "row": cell.rowspan]
            }
            return ["height": contentOptional(row.height), "cells": cells, "header": row.isHeader]
        }
        return ["table": ["columns": value.columns.map(\.width), "rows": rows, "compact": value.compact, "bordered": value.bordered] as ContentFields]
    }
}

func contentBodyValue(_ content: ChatInputContent) -> [Any] { content.blocks.map(contentBlockValue) }

private struct ContentKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private struct ContentTree: Encodable {
    let value: Any

    func encode(to encoder: Encoder) throws {
        if let fields = value as? ContentFields {
            var container = encoder.container(keyedBy: ContentKey.self)
            for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
                let key = ContentKey(stringValue: name)
                if let marked = value as? ContentFields, marked.count == 1, let first = marked.first, first.key.hasPrefix("$") {
                    switch first.key {
                    case "$i64": try container.encode(contentNumber(first.value), forKey: key)
                    case "$double": try container.encode(contentRead(first.value) as Double, forKey: key)
                    case "$media": try container.encode(PostboxEncoder().encodeObjectToRawData(contentMedia(first.value)), forKey: key)
                    case "$action": try container.encode(PostboxEncoder().encodeObjectToRawData(contentAction(first.value)), forKey: key)
                    default: throw CocoaError(.featureUnsupported)
                    }
                } else if let text = value as? String {
                    try container.encode(text, forKey: key)
                } else if let number = value as? NSNumber {
                    if CFGetTypeID(number) == CFBooleanGetTypeID() {
                        try container.encode(number.boolValue, forKey: key)
                    } else {
                        try container.encode(number.int32Value, forKey: key)
                    }
                } else if let list = value as? [Any] {
                    try container.encode(list.map(ContentTree.init), forKey: key)
                } else {
                    try container.encode(ContentTree(value: value), forKey: key)
                }
            }
        } else {
            throw CocoaError(.featureUnsupported)
        }
    }
}

private func contentStored(_ content: ChatInputContent) throws -> ChatInputContent {
    try AdaptedPostboxDecoder().decode(ChatInputContent.self, from: AdaptedPostboxEncoder().encode(content))
}

private func contentPositionValue(_ position: ChatInputPosition) -> [Any] {
    [position.path.map { [$0.blockIndex, $0.slot] }, position.offset]
}

private func contentEntityValue(_ entity: ChatInputInlineEntity?) -> Any {
    guard let entity else { return NSNull() }
    return contentRunValue(ChatInputRun(text: "", attributes: ChatInputInlineAttributes(entity: entity)))
}

private func contentQuery(_ content: ChatInputContent) -> ContentFields {
    ["plain": content.plainText, "length": content.length, "empty": content.isEmpty, "blank": content.isEmptyWhitespaceTrimmed,
        "entities": content.isEntityExpressible(), "strict": content.isEntityExpressible(options: .quotesRequireRichContent),
        "media": content.allMedia.map { contentMediaValue($0._asMedia()) },
        "unresolved": content.unresolvedCustomEmojiFileIds().sorted()]
}

func observeLinkedInputContent(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    switch input["op"] as? String {
    case "store":
        let content = try contentBody(input["blocks"])
        let stored = try contentStored(content)
        return ["equal": stored == content, "blocks": contentBodyValue(stored), "version": stored.schemaVersion] as ContentFields
    case "legacy":
        let tree = ContentTree(value: try contentRead(input["tree"]) as ContentFields)
        let decoded = try AdaptedPostboxDecoder().decode(ChatInputContent.self, from: AdaptedPostboxEncoder().encode(tree))
        return ["blocks": contentBodyValue(decoded), "version": decoded.schemaVersion] as ContentFields
    case "query":
        return contentQuery(try contentBody(input["blocks"]))
    case "resolve":
        let content = try contentBody(input["blocks"])
        let ids: [NSNumber] = try contentRead(input["files"])
        let files = Dictionary(uniqueKeysWithValues: ids.map { ($0.int64Value, contentFile($0.int64Value, attributes: [])) })
        let resolved = content.resolvingCustomEmojiFiles(files)
        return ["blocks": contentBodyValue(resolved), "unresolved": resolved.unresolvedCustomEmojiFileIds().sorted()] as ContentFields
    case "flat":
        let content = try contentBody(input["blocks"])
        let offsets: [Int] = try contentRead(input["offsets"])
        let paths: [[Any]] = try contentRead(input["positions"])
        let positions = try paths.map { fields -> ChatInputPosition in
            let steps: [Int] = try contentRead(fields[0])
            return try ChatInputPosition(path: steps.map { ChatInputPathStep(blockIndex: $0) }, offset: contentRead(fields[1]))
        }
        return ["positions": offsets.map { contentPositionValue(content.position(forFlatOffset: $0)) },
            "offsets": positions.map { content.flatOffset(for: $0) },
            "entities": offsets.map { contentEntityValue(content.entityAt(flatOffset: $0)) },
            "ranges": offsets.map { offset -> [Int] in
                let selection = ChatInputSelection(nsRange: NSRange(location: offset, length: 2), in: content)
                let range = selection.nsRange(in: content)
                return [range.location, range.length, selection.isCollapsed ? 1 : 0]
            }] as ContentFields
    case "replace":
        let content = try contentBody(input["blocks"])
        let edits: [ContentFields] = try contentRead(input["edits"])
        return try edits.map { edit -> ContentFields in
            let range: [Int] = try contentRead(edit["range"])
            let result = try content.replacingFlatRange(NSRange(location: range[0], length: range[1]), with: contentRuns(edit["runs"]))
            return ["caret": result.caret, "blocks": result.content == content ? "same" as Any : contentBodyValue(result.content) as Any]
        }
    case "language":
        let values: [Any] = try contentRead(input["values"])
        return values.map { contentOptional(chatInputCodeLanguageForSending($0 as? String)) }
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

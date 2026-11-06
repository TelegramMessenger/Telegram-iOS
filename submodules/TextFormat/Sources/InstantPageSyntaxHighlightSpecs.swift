import Foundation
import TelegramCore

/// A code block's language, trimmed and lowercased, or nil when it carries none usable. Both the spec
/// extractor and every apply site must run a language through THIS before keying the cache, or a page
/// whose language is "Swift" stores under "swift" and looks up under "Swift" and never hits.
public func normalizedCodeBlockLanguage(_ language: String?) -> String? {
    guard let language else {
        return nil
    }
    let normalized = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized.isEmpty ? nil : normalized
}

/// Every distinct (language, code) pair in a page, in document order, for the syntax-highlight cache.
/// Recurses every block that nests blocks — INCLUDING `blockQuote`, which the private BrowserUI copy this
/// replaces did not, so code inside a quote was highlighted nowhere. `pullQuote` carries `RichText` rather
/// than blocks, so it correctly stays in `default`.
public func instantPageSyntaxHighlightSpecs(for blocks: [InstantPageBlock]) -> [CachedMessageSyntaxHighlight.Spec] {
    var specs: [CachedMessageSyntaxHighlight.Spec] = []
    var seen = Set<CachedMessageSyntaxHighlight.Spec>()

    func collect(blocks: [InstantPageBlock]) {
        for block in blocks {
            switch block {
            case let .preformatted(text, language):
                guard let language = normalizedCodeBlockLanguage(language), !text.plainText.isEmpty else {
                    continue
                }
                let spec = CachedMessageSyntaxHighlight.Spec(language: language, text: text.plainText)
                if seen.insert(spec).inserted {
                    specs.append(spec)
                }
            case let .cover(block):
                collect(blocks: [block])
            case let .postEmbed(_, _, _, _, _, blocks, _):
                collect(blocks: blocks)
            case let .collage(items, _):
                collect(blocks: items)
            case let .slideshow(items, _):
                collect(blocks: items)
            case let .details(_, blocks, _):
                collect(blocks: blocks)
            case let .list(items, _):
                for item in items {
                    if case let .blocks(blocks, _, _) = item {
                        collect(blocks: blocks)
                    }
                }
            case let .blockQuote(blocks, _, _):
                collect(blocks: blocks)
            default:
                break
            }
        }
    }

    collect(blocks: blocks)
    return specs
}

/// The highlight to lay a page's code out with: for each of `specs`, the entry the first of `caches` holds for
/// it, or else the entry of the longest code in the same language that its text starts with. That is a streamed
/// code block's earlier draft: its colours still describe the start of the longer text (their ranges lie within
/// it), the reveal hides the rest, and the new text's own entry replaces it once computed. Nil when none of
/// `specs` has an entry.
public func instantPageSyntaxHighlight(for specs: [CachedMessageSyntaxHighlight.Spec], from caches: [CachedMessageSyntaxHighlight?]) -> CachedMessageSyntaxHighlight? {
    var values: [CachedMessageSyntaxHighlight.Spec: MessageSyntaxHighlight] = [:]
    for spec in specs {
        if let exact = caches.lazy.compactMap({ $0?.values[spec] }).first {
            values[spec] = exact
            continue
        }
        var longestPrefix: (length: Int, value: MessageSyntaxHighlight)?
        for cache in caches {
            guard let cache else {
                continue
            }
            for (known, value) in cache.values where known.language == spec.language && spec.text.hasPrefix(known.text) {
                let length = (known.text as NSString).length
                if longestPrefix.map({ length > $0.length }) ?? true {
                    longestPrefix = (length, value)
                }
            }
        }
        if let longestPrefix {
            values[spec] = longestPrefix.value
        }
    }
    return values.isEmpty ? nil : CachedMessageSyntaxHighlight(values: values)
}

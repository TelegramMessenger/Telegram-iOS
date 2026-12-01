import Foundation
import TelegramCore
import InstantPageUI
import XPostPreview

/// Builds a native client-side `TelegramMediaWebpage` + `InstantPage` directly from an `XPost`.
public enum XInstantPageBuilder {
    public static func build(post: XPost, originalUrl: String? = nil) -> TelegramMediaWebpage {
        let orig = originalUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let pageUrl = (orig?.isEmpty == false) ? orig! : post.canonicalUrl
        var mediaMap: [EngineMedia.Id: EngineRawMedia] = [:]
        var nextId: Int64 = 1

        func regImage(_ url: String, w: Int, h: Int) -> EngineMedia.Id {
            let id = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: nextId); nextId += 1
            mediaMap[id] = TelegramMediaImage(
                imageId: id,
                representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: Int32(clamping: max(0, w)), height: Int32(clamping: max(0, h))), resource: InstantPageExternalMediaResource(url: url), progressiveSizes: [], immediateThumbnailData: nil)],
                immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []
            )
            return id
        }

        func cap(_ s: String?) -> InstantPageCaption { InstantPageCaption(text: (s?.isEmpty == false) ? .plain(s!) : .empty, credit: .empty) }
        func concat(_ parts: [RichText]) -> RichText { parts.isEmpty ? .empty : (parts.count == 1 ? parts[0] : .concat(parts)) }
        func authorDisplay(_ p: XPost) -> String {
            let n = !p.authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, h = !p.authorScreenName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return n && h ? "\(p.authorName) (@\(p.authorScreenName))" : (n ? p.authorName : (h ? "@\(p.authorScreenName)" : "X"))
        }
        func fmtCount(_ n: Int64) -> String {
            n >= 999_950 ? String(format: "%.1fM", Double(n) / 1_000_000.0) : (n >= 10_000 ? String(format: "%.1fK", Double(n) / 1_000.0) : "\(n)")
        }
        func richText(_ text: String, _ ents: [XTextEntity]) -> RichText {
            guard !text.isEmpty else { return .empty }
            guard !ents.isEmpty else { return .plain(text) }
            let sc = Array(text.unicodeScalars)
            var parts: [RichText] = [], cur = 0
            for e in ents where e.start >= cur && e.start < sc.count && e.end > e.start && e.end <= sc.count {
                if e.start > cur { parts.append(.plain(String(String.UnicodeScalarView(sc[cur..<e.start])))) }
                let raw = String(String.UnicodeScalarView(sc[e.start..<e.end]))
                let label = (e.kind == .url && !e.displayText.isEmpty) ? e.displayText : raw
                parts.append(!e.url.isEmpty ? .url(text: .plain(label), url: e.url, webpageId: nil) : .plain(label))
                cur = e.end
            }
            if cur < sc.count { parts.append(.plain(String(String.UnicodeScalarView(sc[cur..<sc.count])))) }
            return concat(parts)
        }
        func photoBlock(_ url: String, w: Int, h: Int, caption: String? = nil, clickUrl: String? = nil) -> InstantPageBlock {
            .image(id: regImage(url, w: w, h: h), caption: cap(caption), url: clickUrl, webpageId: nil, spoiler: false)
        }
        func appendMedia(for p: XPost, into blocks: inout [InstantPageBlock]) {
            let videos = Dictionary(uniqueKeysWithValues: XVideoVariantSelector.selectAllVideos(from: p, includeQuoted: false).map { ($0.mediaIndex, $0) })
            var pending: [InstantPageBlock] = []
            func flush() {
                if pending.count == 1 { blocks.append(pending[0]) }
                else if pending.count > 1 { blocks.append(.collage(items: pending, caption: cap(nil))) }
                pending.removeAll(keepingCapacity: true)
            }
            for (i, m) in p.media.enumerated() {
                if !m.isAvailable { flush(); blocks.append(.paragraph(.italic(.plain("[\(m.unavailabilityReason ?? "Media unavailable")]")))) }
                else if m.type == .photo { if !m.mediaUrl.isEmpty { pending.append(photoBlock(m.mediaUrl, w: m.width, h: m.height, caption: m.altText)) } }
                else {
                    flush()
                    if let sel = videos[i + 1] {
                        let w = sel.width > 0 ? sel.width : 1280, h = sel.height > 0 ? sel.height : 720
                        let poster = sel.posterUrl ?? (m.mediaUrl.isEmpty ? nil : m.mediaUrl)
                        let coverId = poster.flatMap { $0.isEmpty ? nil : regImage($0, w: w, h: h) }
                        var bits: [String] = []
                        if sel.isGif { bits.append("GIF") }
                        else if sel.durationMillis > 0 { let s = sel.durationMillis / 1000; bits.append(String(format: "%d:%02d", s / 60, s % 60)) }
                        if let alt = m.altText?.trimmingCharacters(in: .whitespacesAndNewlines), !alt.isEmpty { bits.append(alt) }
                        blocks.append(.webEmbed(url: sel.url, html: nil, dimensions: PixelDimensions(width: Int32(clamping: w), height: Int32(clamping: h)), caption: cap(bits.isEmpty ? nil : bits.joined(separator: " · ")), stretchToWidth: true, allowScrolling: false, coverId: coverId))
                    } else if !m.mediaUrl.isEmpty {
                        blocks.append(photoBlock(m.mediaUrl, w: m.width, h: m.height, caption: m.altText, clickUrl: p.canonicalUrl))
                    }
                }
            }
            flush()
        }
        func quoteBlock(heading: String, post q: XPost, capLabel: String) -> InstantPageBlock {
            var parts: [RichText] = [.bold(.plain(heading))]
            if !q.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(.plain("\n")); parts.append(richText(q.plainText, q.entities)) }
            else if !q.media.isEmpty { parts.append(.plain("\n")); parts.append(.italic(.plain("[Media post]"))) }
            return .blockQuote(blocks: [.paragraph(concat(parts))], caption: .url(text: .plain(capLabel), url: q.canonicalUrl, webpageId: nil), collapsed: nil)
        }

        var blocks: [InstantPageBlock] = []
        if let parent = post.parentPost { blocks.append(quoteBlock(heading: "Replying to \(authorDisplay(parent))", post: parent, capLabel: "View parent post on X")) }

        let baseName = !post.authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? post.authorName : (post.authorScreenName.isEmpty ? "X" : "@\(post.authorScreenName)")
        blocks.append(.title(.plain(post.isVerified ? "\(baseName) ✓" : baseName)))
        blocks.append(.authorDate(author: post.authorScreenName.isEmpty ? .plain("X") : .url(text: .plain("@\(post.authorScreenName)"), url: "https://x.com/\(post.authorScreenName)", webpageId: nil), date: Int32(clamping: max(0, post.createdAtEpochSeconds ?? 0))))

        if !post.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { blocks.append(.paragraph(richText(post.plainText, post.entities))) }
        if post.isTruncatedNoteTweet { blocks.append(.paragraph(.concat([.italic(.plain("Long post truncated — ")), .url(text: .plain("Read full post on X"), url: post.canonicalUrl, webpageId: nil)]))) }
        appendMedia(for: post, into: &blocks)

        if let quoted = post.quotedPost {
            blocks.append(quoteBlock(heading: authorDisplay(quoted), post: quoted, capLabel: "Quoted post on X"))
            appendMedia(for: quoted, into: &blocks)
        }
        if let poll = post.poll, !poll.choices.isEmpty {
            let lines = poll.choices.map { c -> String in
                let pct = poll.totalVotes > 0 ? Int((Double(c.count) * 100.0 / Double(poll.totalVotes)).rounded()) : 0
                return poll.totalVotes > 0 ? "• \(c.label) — \(pct)% (\(fmtCount(c.count)))" : "• \(c.label) — \(pct)%"
            }
            let summary = "\(fmtCount(poll.totalVotes)) \(poll.totalVotes == 1 ? "vote" : "votes") · \(poll.isFinal ? "Final results" : "Active poll")"
            blocks.append(.blockQuote(blocks: [.paragraph(.plain((lines + [summary]).joined(separator: "\n")))], caption: .plain("Poll"), collapsed: nil))
        }
        if let card = post.linkCard {
            if let img = card.imageUrl, !img.isEmpty { blocks.append(photoBlock(img, w: card.imageWidth ?? 0, h: card.imageHeight ?? 0, clickUrl: card.url)) }
            var parts: [RichText] = []
            if !card.title.isEmpty { parts.append(.url(text: .bold(.plain(card.title)), url: card.url, webpageId: nil)) }
            if let d = card.description, !d.isEmpty { if !parts.isEmpty { parts.append(.plain("\n")) }; parts.append(.plain(d)) }
            let domLabel = (card.domain?.isEmpty == false) ? card.domain! : card.url
            blocks.append(.blockQuote(blocks: [.paragraph(parts.isEmpty ? .url(text: .plain(card.url), url: card.url, webpageId: nil) : concat(parts))], caption: .url(text: .plain(domLabel), url: card.url, webpageId: nil), collapsed: nil))
        }

        blocks.append(.divider)
        var fp: [RichText] = []
        if post.favoriteCount > 0 { fp.append(.plain("♥ \(fmtCount(post.favoriteCount))")) }
        if post.conversationCount > 0 { if !fp.isEmpty { fp.append(.plain("  ·  ")) }; fp.append(.plain("💬 \(fmtCount(post.conversationCount))")) }
        if !fp.isEmpty { fp.append(.plain("  ·  ")) }
        fp.append(.url(text: .plain("View on X"), url: post.canonicalUrl, webpageId: nil))
        blocks.append(.footer(concat(fp)))

        let title = authorDisplay(post)
        return TelegramMediaWebpage(
            webpageId: EngineMedia.Id(namespace: 0, id: 0),
            content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: pageUrl, displayUrl: pageUrl, hash: 0, type: "article", websiteName: "X", title: title,
                text: post.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : post.plainText,
                embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: title,
                isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [],
                instantPage: InstantPage(blocks: blocks, media: mediaMap.mapValues(EngineMedia.init), isComplete: true, rtl: post.isRtl, url: pageUrl, views: nil)
            ))
        )
    }
}

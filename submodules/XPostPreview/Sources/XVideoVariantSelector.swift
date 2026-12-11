import Foundation

public enum XVideoVariantSelector {
    public static let defaultMaxEdge = 1920
    public static let defaultMaxBitrate = 6_000_000

    public static func extractDimensions(from urlString: String) -> (width: Int, height: Int)? {
        let segs = (URLComponents(string: urlString)?.path ?? urlString).split(separator: "/").map(String.init)
        for s in segs {
            let parts = s.lowercased().split(separator: "x", omittingEmptySubsequences: false)
            if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 { return (w, h) }
        }
        return nil
    }

    public static func selectVariant(from media: XMedia, mediaIndex: Int = 1, isFromQuotedPost: Bool = false) -> XSelectedVideo? {
        guard (media.type == .video || media.type == .animatedGif) && media.isAvailable else { return nil }
        var mp4s: [XVideoVariant] = [], hls: XVideoVariant?
        for v in media.variants {
            guard let c = URLComponents(string: v.url.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let s = c.scheme?.lowercased(), s == "http" || s == "https", let h = c.host, !h.isEmpty else { continue }
            let ct = v.contentType.lowercased()
            if ct.hasPrefix("video/mp4") || (ct.isEmpty && XPostUrlParser.classifyVideoUrl(v.url) == .mp4) { mp4s.append(v) }
            else if hls == nil && (ct.contains("mpegurl") || XPostUrlParser.classifyVideoUrl(v.url) == .hls) { hls = v }
        }
        let isGif = media.type == .animatedGif
        let chosen: XVideoVariant?
        if !mp4s.isEmpty {
            let eligible = isGif ? mp4s : mp4s.filter { v in
                let edge = self.edge(v)
                return (edge == nil || edge! <= self.defaultMaxEdge) && max(0, v.bitrate ?? 0) <= self.defaultMaxBitrate
            }
            chosen = !eligible.isEmpty
                ? eligible.max { (max(0, $0.bitrate ?? 0), self.edge($0) ?? 0) < (max(0, $1.bitrate ?? 0), self.edge($1) ?? 0) }
                : mp4s.min { (($0.bitrate ?? 0) > 0 ? $0.bitrate! : Int.max, self.edge($0) ?? Int.max) < (($1.bitrate ?? 0) > 0 ? $1.bitrate! : Int.max, self.edge($1) ?? Int.max) }
        } else { chosen = hls }
        guard let sel = chosen else { return nil }
        let isHls = sel.contentType.lowercased().contains("mpegurl") || XPostUrlParser.classifyVideoUrl(sel.url) == .hls
        let dims = (media.width > 0 && media.height > 0) ? (media.width, media.height) : ((sel.width ?? 0) > 0 && (sel.height ?? 0) > 0 ? (sel.width!, sel.height!) : (self.extractDimensions(from: sel.url) ?? (0, 0)))
        return XSelectedVideo(url: sel.url, contentType: isHls ? "application/x-mpegURL" : "video/mp4", fallbackHlsUrl: isHls ? nil : hls?.url,
                              posterUrl: media.mediaUrl.isEmpty ? nil : media.mediaUrl, width: dims.0, height: dims.1,
                              durationMillis: isGif ? 0 : media.durationMillis, bitrate: max(0, sel.bitrate ?? 0),
                              isGif: isGif, isLooping: isGif, isMuted: isGif, isFromQuotedPost: isFromQuotedPost, mediaIndex: mediaIndex)
    }

    public static func selectPrimaryVideo(from post: XPost, mediaIndex: Int? = nil, includeQuoted: Bool = true) -> XSelectedVideo? {
        if let idx = mediaIndex, idx >= 1 && idx <= post.media.count, let t = self.selectVariant(from: post.media[idx - 1], mediaIndex: idx) { return t }
        return self.selectAllVideos(from: post, includeQuoted: includeQuoted).first
    }

    public static func selectAllVideos(from post: XPost, includeQuoted: Bool = true) -> [XSelectedVideo] {
        var out = post.media.enumerated().compactMap { self.selectVariant(from: $1, mediaIndex: $0 + 1, isFromQuotedPost: false) }
        if includeQuoted, let q = post.quotedPost {
            out.append(contentsOf: q.media.enumerated().compactMap { self.selectVariant(from: $1, mediaIndex: $0 + 1, isFromQuotedPost: true) })
        }
        return out
    }

    private static func edge(_ v: XVideoVariant) -> Int? {
        if let w = v.width, let h = v.height, w > 0, h > 0 { return max(w, h) }
        return self.extractDimensions(from: v.url).map { max($0.width, $0.height) }
    }
}

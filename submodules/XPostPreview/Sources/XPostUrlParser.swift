import Foundation

public enum XPostUrlParser {
    private static let hosts: Set<String> = ["x.com", "www.x.com", "mobile.x.com", "m.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com", "m.twitter.com"]
    private static let reserved: Set<String> = ["i", "search", "home", "explore", "notifications", "messages", "settings", "compose", "login", "signup", "hashtag", "intent", "share", "tos", "privacy", "account", "status", "statuses"]
    private static let tails: Set<String> = ["analytics", "likes", "quotes", "retweets", "history", "hidden"]

    public static func isValidTweetId(_ id: String) -> Bool {
        let u = id.utf8
        guard u.count >= 1 && u.count <= 19, let f = u.first, f >= 0x31 && f <= 0x39, u.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return false }
        return (Int64(id) ?? 0) > 0
    }

    public static func parse(_ rawUrl: String) -> XPostReference? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let c = URLComponents(string: trimmed), let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              c.user == nil && c.password == nil, let host = c.host?.lowercased(), self.hosts.contains(host),
              c.port == nil || (scheme == "https" && c.port == 443) || (scheme == "http" && c.port == 80),
              c.percentEncodedPath.range(of: "%2f", options: .caseInsensitive) == nil, !c.path.contains("//") else { return nil }
        var p = c.path
        if p.hasPrefix("/") { p.removeFirst() }
        if p.hasSuffix("/") { p.removeLast() }
        guard !p.isEmpty else { return nil }
        let seg = p.split(separator: "/", omittingEmptySubsequences: false).map(String.init), lo = seg.map { $0.lowercased() }
        let user: String?, id: String, isArticle: Bool, tail: Int
        if lo.count >= 4 && lo[0] == "i" && lo[1] == "web" && (lo[2] == "status" || lo[2] == "statuses") {
            user = nil; id = seg[3]; isArticle = false; tail = 4
        } else if lo.count >= 3 && lo[0] == "i" && (lo[1] == "status" || lo[1] == "statuses") {
            user = nil; id = seg[2]; isArticle = false; tail = 3
        } else if lo.count >= 3 && self.isUser(seg[0]) && (lo[1] == "status" || lo[1] == "statuses" || lo[1] == "article") {
            user = seg[0]; id = seg[2]; isArticle = lo[1] == "article"; tail = 3
        } else { return nil }
        guard self.isValidTweetId(id) else { return nil }

        var hint: XMediaTypeHint = .none, idx: Int?
        let rem = seg.count - tail
        if rem == 1 { guard self.tails.contains(lo[tail]) else { return nil } }
        else if rem == 2 {
            let k = lo[tail]
            guard (k == "video" || k == "photo") && seg[tail + 1] != "." && seg[tail + 1] != ".." else { return nil }
            if let n = Int(seg[tail + 1]), n > 0, !seg[tail + 1].hasPrefix("0"), seg[tail + 1].utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) {
                hint = k == "video" ? .video : .photo; idx = n
            }
        } else if rem > 2 { return nil }
        return XPostReference(tweetId: id, username: user, mediaTypeHint: hint, mediaIndex: idx, isArticlePath: isArticle)
    }

    public static func isXStatusUrl(_ rawUrl: String) -> Bool { self.parse(rawUrl) != nil }

    public static func classifyVideoUrl(_ rawUrl: String) -> XVideoUrlKind {
        let t = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let c = URLComponents(string: t), let s = c.scheme?.lowercased(), s == "http" || s == "https", let h = c.host, !h.isEmpty else { return .unsupported }
        let last = c.path.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if last.hasSuffix(".mp4") && last.count > 4 { return .mp4 }
        if last.hasSuffix(".m3u8") && last.count > 5 { return .hls }
        return self.parse(t) != nil ? .xStatus : .unsupported
    }

    private static func isUser(_ s: String) -> Bool {
        let u = s.utf8
        return u.count >= 1 && u.count <= 50 && !self.reserved.contains(s.lowercased())
            && u.allSatisfy { ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x5F }
    }
}

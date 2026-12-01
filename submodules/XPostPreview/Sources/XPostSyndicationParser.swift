import Foundation

public enum XPostSyndicationParser {
    private static let rtlLangs: Set<String> = ["ar", "he", "fa", "ur", "ps", "sd", "yi", "ug", "ku"]
    private static let cardImgKeys = ["photo_image_full_size_large", "summary_photo_image_large", "thumbnail_image_large", "player_image_large", "photo_image_full_size", "summary_photo_image", "thumbnail_image"]

    public static func parse(jsonString: String, fallbackTweetId: String? = nil) throws -> XPost {
        guard let data = jsonString.data(using: .utf8) else { throw XPostError.parseError(message: "Invalid UTF-8") }
        return try self.parse(data: data, fallbackTweetId: fallbackTweetId)
    }

    public static func parse(data: Data, fallbackTweetId: String? = nil) throws -> XPost {
        guard !data.isEmpty, let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw XPostError.parseError(message: "Invalid JSON")
        }
        return try self.buildPost(from: dict, fallbackId: fallbackTweetId, depth: 0)
    }

    private static func buildPost(from raw: [String: Any], fallbackId: String?, depth: Int) throws -> XPost {
        if raw.isEmpty { throw XPostError.unavailable(reason: "Empty response") }
        if (raw["__typename"] as? String) == "TweetTombstone" || raw["tombstone"] != nil {
            let tb = raw["tombstone"] as? [String: Any]
            let msg = (((tb?["text"] as? [String: Any])?["text"] as? String) ?? (tb?["text"] as? String)).map { self.decodeHtml($0).0 }
            throw XPostError.unavailable(reason: msg)
        }
        let id: String
        if let s = (raw["id_str"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), XPostUrlParser.isValidTweetId(s) { id = s }
        else if let fb = fallbackId, XPostUrlParser.isValidTweetId(fb), raw["text"] != nil || raw["user"] != nil { id = fb }
        else { throw XPostError.parseError(message: "Missing id_str") }

        let user = raw["user"] as? [String: Any]
        let screen = (user?["screen_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = self.decodeHtml((user?["name"] as? String) ?? screen).0
        let verified = (user?["verified"] as? Bool == true) || (user?["is_blue_verified"] as? Bool == true) || self.nonEmpty(user?["verified_type"] as? String) != nil
        let (plain, ents) = self.normalizeText(raw)
        let quoted = depth < 2 ? (raw["quoted_tweet"] as? [String: Any]).flatMap { try? self.buildPost(from: $0, fallbackId: nil, depth: depth + 1) } : nil
        let parent = depth < 2 ? (raw["parent"] as? [String: Any]).flatMap { try? self.buildPost(from: $0, fallbackId: nil, depth: depth + 1) } : nil
        let (poll, card) = self.parseCard(raw)
        let lang = self.nonEmpty(raw["lang"] as? String)
        let primaryLang = lang?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""

        return XPost(
            id: id, canonicalUrl: "https://x.com/\(screen.isEmpty ? "i" : screen)/status/\(id)", authorName: name, authorScreenName: screen,
            isVerified: verified, createdAtEpochSeconds: (raw["created_at"] as? String).flatMap(self.parseDate), isRtl: self.rtlLangs.contains(primaryLang),
            plainText: plain, entities: ents, media: self.parseMedia(raw), quotedPost: quoted, parentPost: parent, poll: poll, linkCard: card,
            isTruncatedNoteTweet: raw["note_tweet"] != nil && !(raw["note_tweet"] is NSNull),
            favoriteCount: max(0, self.i64(raw["favorite_count"]) ?? 0),
            conversationCount: max(0, self.i64(raw["conversation_count"]) ?? self.i64(raw["reply_count"]) ?? 0)
        )
    }

    private static func normalizeText(_ raw: [String: Any]) -> (String, [XTextEntity]) {
        guard let text = raw["text"] as? String, !text.isEmpty else { return ("", []) }
        let sc = Array(text.unicodeScalars)
        var s = 0, e = sc.count, hasRange = false
        if let r = raw["display_text_range"] as? [Any], r.count >= 2, let a = self.i32(r[0]), let b = self.i32(r[1]) {
            hasRange = true; s = max(0, min(a, sc.count)); e = max(s, min(b, sc.count))
        }
        let ent = raw["entities"] as? [String: Any]
        var selfUrls = Set<String>()
        for arr in [raw["mediaDetails"] as? [[String: Any]], ent?["media"] as? [[String: Any]]] {
            for m in arr ?? [] { if let u = self.nonEmpty(m["url"] as? String) { selfUrls.insert(u) } }
        }
        var sliced = String(String.UnicodeScalarView(sc[s..<e]))
        if !hasRange && !selfUrls.isEmpty {
            var stripped = true
            while stripped {
                stripped = false
                let t = sliced.trimmingCharacters(in: .whitespacesAndNewlines)
                for u in selfUrls where t.hasSuffix(u) {
                    let pre = t.dropLast(u.count)
                    if pre.isEmpty || pre.last?.isWhitespace == true { sliced = String(pre).trimmingCharacters(in: .whitespacesAndNewlines); stripped = true; break }
                }
            }
            e = s + sliced.unicodeScalars.count
        }
        guard !sliced.isEmpty else { return ("", []) }
        let (plain, map) = self.decodeHtml(sliced)
        let pCount = plain.unicodeScalars.count
        guard let entDict = ent, pCount > 0 else { return (plain, []) }

        var rawEnts: [XTextEntity] = []
        func collect(_ list: [[String: Any]]?, _ kind: XTextEntityKind, _ key: String) {
            for item in list ?? [] {
                guard let idx = item["indices"] as? [Any], idx.count >= 2, let a = self.i32(idx[0]), let b = self.i32(idx[1]), a >= s && a < e && b > a else { continue }
                let rs = a - s, re = min(b, e) - s
                guard rs >= 0 && re < map.count, map[re] > map[rs] && map[re] <= pCount else { continue }
                let val = self.nonEmpty(item[key] as? String)
                let url: String, disp: String
                switch kind {
                case .mention: guard let v = val else { continue }; disp = "@\(v)"; url = "https://x.com/\(v)"
                case .hashtag: guard let v = val else { continue }; disp = "#\(v)"; url = "https://x.com/hashtag/\(v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v)"
                case .cashtag: guard let v = val else { continue }; disp = "$\(v)"; url = "https://x.com/search?q=%24\(v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v)"
                case .url:
                    if let v = val, selfUrls.contains(v) { continue }
                    guard let t = self.nonEmpty(item["expanded_url"] as? String) ?? val else { continue }
                    url = t; disp = self.nonEmpty(item["display_url"] as? String) ?? t
                }
                rawEnts.append(XTextEntity(kind: kind, start: map[rs], end: map[re], url: url, displayText: disp))
            }
        }
        collect(entDict["user_mentions"] as? [[String: Any]], .mention, "screen_name")
        collect(entDict["hashtags"] as? [[String: Any]], .hashtag, "text")
        collect(entDict["symbols"] as? [[String: Any]], .cashtag, "text")
        collect(entDict["urls"] as? [[String: Any]], .url, "url")
        rawEnts.sort { $0.start != $1.start ? $0.start < $1.start : ($0.end - $0.start) > ($1.end - $1.start) }
        var out: [XTextEntity] = [], last = 0
        for item in rawEnts where item.start >= last { out.append(item); last = item.end }
        return (plain, out)
    }

    private static func decodeHtml(_ input: String) -> (String, [Int]) {
        let sc = Array(input.unicodeScalars)
        var map = Array(repeating: 0, count: sc.count + 1), out: [Unicode.Scalar] = [], i = 0
        while i < sc.count {
            map[i] = out.count
            if sc[i] == "&", i + 1 <= min(sc.count - 1, i + 12), let semi = (i + 1...min(sc.count - 1, i + 12)).first(where: { sc[$0] == ";" }) {
                let name = String(String.UnicodeScalarView(sc[(i + 1)..<semi]))
                let repl: String?
                switch name {
                case "amp": repl = "&"; case "lt": repl = "<"; case "gt": repl = ">"; case "quot": repl = "\""; case "apos", "#39": repl = "'"; case "nbsp": repl = "\u{00A0}"
                default:
                    if name.hasPrefix("#") && name.count >= 2 {
                        let b = name.dropFirst()
                        let v = (b.first == "x" || b.first == "X") ? UInt32(b.dropFirst(), radix: 16) : UInt32(b, radix: 10)
                        repl = v.flatMap { $0 > 0 ? Unicode.Scalar($0).map(String.init) : nil }
                    } else { repl = nil }
                }
                if let r = repl { for k in i...semi { map[k] = out.count }; out.append(contentsOf: r.unicodeScalars); i = semi + 1; continue }
            }
            out.append(sc[i]); i += 1
        }
        map[sc.count] = out.count
        return (String(String.UnicodeScalarView(out)), map)
    }

    private static func parseMedia(_ raw: [String: Any]) -> [XMedia] {
        if let details = raw["mediaDetails"] as? [[String: Any]], !details.isEmpty {
            return details.compactMap { m in
                guard let ts = (m["type"] as? String)?.lowercased(),
                      let type: XMediaType = ts == "photo" ? .photo : (ts == "video" ? .video : (ts == "animated_gif" ? .animatedGif : nil)) else { return nil }
                let url = (m["media_url_https"] as? String) ?? ""
                let orig = m["original_info"] as? [String: Any], sizes = m["sizes"] as? [String: Any]
                let sz = (sizes?["large"] as? [String: Any]) ?? (sizes?["medium"] as? [String: Any])
                var w = max(0, self.i32(orig?["width"]) ?? self.i32(sz?["w"]) ?? 0), h = max(0, self.i32(orig?["height"]) ?? self.i32(sz?["h"]) ?? 0)
                let av = m["ext_media_availability"] as? [String: Any], st = self.nonEmpty(av?["status"] as? String)
                let avail = st == nil || st!.lowercased() == "available"
                let vi = m["video_info"] as? [String: Any], vars = self.parseVariants(vi?["variants"] as? [[String: Any]])
                if (w <= 0 || h <= 0), let best = vars.max(by: { max($0.width ?? 0, $0.height ?? 0) < max($1.width ?? 0, $1.height ?? 0) }) { w = best.width ?? 0; h = best.height ?? 0 }
                if url.isEmpty && vars.isEmpty { return nil }
                return XMedia(id: (m["id_str"] as? String) ?? "", type: type, mediaUrl: url, width: w, height: h, altText: self.nonEmpty(m["ext_alt_text"] as? String),
                              durationMillis: type == .animatedGif ? 0 : max(0, self.i32(vi?["duration_millis"]) ?? 0), variants: vars, isAvailable: avail, unavailabilityReason: avail ? nil : (self.nonEmpty(av?["reason"] as? String) ?? st))
            }
        }
        var out: [XMedia] = ((raw["photos"] as? [[String: Any]]) ?? []).compactMap { p in
            guard let u = self.nonEmpty(p["url"] as? String) else { return nil }
            return XMedia(type: .photo, mediaUrl: u, width: max(0, self.i32(p["width"]) ?? 0), height: max(0, self.i32(p["height"]) ?? 0))
        }
        if let v = raw["video"] as? [String: Any] {
            let vars = self.parseVariants(v["variants"] as? [[String: Any]])
            if !vars.isEmpty {
                let gif = (v["contentType"] as? String)?.lowercased() == "gif"
                let best = vars.max { max($0.width ?? 0, $0.height ?? 0) < max($1.width ?? 0, $1.height ?? 0) }
                out.append(XMedia(type: gif ? .animatedGif : .video, mediaUrl: (v["poster"] as? String) ?? "", width: best?.width ?? 0, height: best?.height ?? 0,
                                  durationMillis: gif ? 0 : max(0, self.i32(v["durationMs"]) ?? self.i32(v["duration_millis"]) ?? 0), variants: vars))
            }
        }
        return out
    }

    private static func parseVariants(_ arr: [[String: Any]]?) -> [XVideoVariant] {
        (arr ?? []).compactMap { v in
            guard let ct = self.nonEmpty(v["content_type"] as? String) ?? self.nonEmpty(v["type"] as? String),
                  let u = self.nonEmpty(v["url"] as? String) ?? self.nonEmpty(v["src"] as? String) else { return nil }
            let d = XVideoVariantSelector.extractDimensions(from: u)
            return XVideoVariant(contentType: ct, url: u, bitrate: self.i32(v["bitrate"]), width: d?.width, height: d?.height)
        }
    }

    private static func parseCard(_ raw: [String: Any]) -> (XPoll?, XLinkCard?) {
        guard let card = raw["card"] as? [String: Any], let bv = card["binding_values"] as? [String: Any] else { return (nil, nil) }
        if ((card["name"] as? String)?.lowercased().hasPrefix("poll") == true) || bv["choice1_label"] != nil {
            var choices: [XPollChoice] = [], total: Int64 = 0
            for i in 1...4 {
                guard let l = self.nonEmpty((bv["choice\(i)_label"] as? [String: Any])?["string_value"] as? String) else { continue }
                let e = bv["choice\(i)_count"] as? [String: Any], cnt = max(0, self.i64(e?["string_value"]) ?? self.i64(e?["integer_value"]) ?? 0)
                choices.append(XPollChoice(label: self.decodeHtml(l).0, count: cnt))
                total = (Int64.max - total < cnt) ? Int64.max : total + cnt
            }
            return choices.isEmpty ? (nil, nil) : (XPoll(choices: choices, totalVotes: total, isFinal: ((bv["counts_are_final"] as? [String: Any])?["boolean_value"] as? Bool) ?? false), nil)
        }
        var tco: [String: String] = [:]
        for u in ((raw["entities"] as? [String: Any])?["urls"] as? [[String: Any]]) ?? [] {
            if let s = self.nonEmpty(u["url"] as? String), let e = self.nonEmpty(u["expanded_url"] as? String) { tco[s] = e }
        }
        let bStr: (String) -> String? = { self.nonEmpty((bv[$0] as? [String: Any])?["string_value"] as? String) }
        let title = bStr("title").map { self.decodeHtml($0).0 }, desc = bStr("description").map { self.decodeHtml($0).0 }, dom = bStr("vanity_url") ?? bStr("domain")
        let resolvedUrl = (bStr("card_url") ?? self.nonEmpty(card["url"] as? String)).map { tco[$0] ?? $0 }
        var img: String?, iw: Int?, ih: Int?
        for k in self.cardImgKeys {
            if let iv = (bv[k] as? [String: Any])?["image_value"] as? [String: Any], let u = self.nonEmpty(iv["url"] as? String) {
                img = u; iw = self.i32(iv["width"]); ih = self.i32(iv["height"]); break
            }
        }
        guard let url = resolvedUrl, title != nil || desc != nil || img != nil else { return (nil, nil) }
        return (nil, XLinkCard(title: title ?? dom ?? url, description: desc, domain: dom, url: url, imageUrl: img, imageWidth: iw, imageHeight: ih))
    }

    private static func parseDate(_ raw: String) -> Int64? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: t) { return Int64(d.timeIntervalSince1970) }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: t) { return Int64(d.timeIntervalSince1970) }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.timeZone = TimeZone(secondsFromGMT: 0); df.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        return df.date(from: t).map { Int64($0.timeIntervalSince1970) }
    }
    private static func nonEmpty(_ s: String?) -> String? { guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }; return t }
    private static func i32(_ v: Any?) -> Int? { (v as? Int) ?? (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    private static func i64(_ v: Any?) -> Int64? { (v as? Int64) ?? (v as? Int).map(Int64.init) ?? (v as? NSNumber)?.int64Value ?? (v as? String).flatMap { Int64($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
}

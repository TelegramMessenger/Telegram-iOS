import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public final class XPostSyndicationClient: @unchecked Sendable {
    public static let defaultBaseUrl = "https://cdn.syndication.twimg.com"
    public static let shared = XPostSyndicationClient()
    private static let base36: [Character] = Array("0123456789abcdefghijklmnopqrstuvwxyz")

    private struct CacheEntry { let result: Result<XPost, XPostError>; let expiresAt: TimeInterval; var seq: UInt64 }
    private let baseUrl: String, maxCache: Int, posTTL: TimeInterval, negTTL: TimeInterval, timeout: TimeInterval
    private let now: @Sendable () -> TimeInterval, session: URLSession
    private let lock = NSLock()
    private var cache: [String: CacheEntry] = [:], seq: UInt64 = 0, inFlight: [String: [@Sendable (Result<XPost, XPostError>) -> Void]] = [:]

    public init(baseUrl: String = XPostSyndicationClient.defaultBaseUrl, maxCacheEntries: Int = 128, positiveCacheTTL: TimeInterval = 600, negativeCacheTTL: TimeInterval = 60, timeoutInterval: TimeInterval = 10, now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }) {
        var b = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        self.baseUrl = b.isEmpty ? Self.defaultBaseUrl : b
        self.maxCache = max(0, maxCacheEntries); self.posTTL = max(0, positiveCacheTTL); self.negTTL = max(0, negativeCacheTTL)
        self.timeout = max(1, timeoutInterval); self.now = now
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false; cfg.httpCookieAcceptPolicy = .never; cfg.httpCookieStorage = nil; cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData; cfg.timeoutIntervalForRequest = self.timeout
        self.session = URLSession(configuration: cfg)
    }
    deinit { self.session.finishTasksAndInvalidate() }

    public static func computeToken(tweetId: String) -> String {
        guard XPostUrlParser.isValidTweetId(tweetId), let idD = Double(tweetId), idD.isFinite, idD > 0 else { return "" }
        let v = (idD / 1e15) * Double.pi
        guard v.isFinite && v > 0 && v.nextUp.isFinite else { return "" }
        var intPart = floor(v), frac = v - intPart, delta = max(Double.leastNonzeroMagnitude, 0.5 * (v.nextUp - v)), fracDigits: [Int] = [], carry = false
        if frac >= delta {
            while fracDigits.count < 256 {
                frac *= 36; delta *= 36
                var d = Int(frac); frac -= Double(d)
                if (frac > 0.5 || (frac == 0.5 && (d & 1) != 0)) && (frac + delta > 1.0) {
                    d += 1
                    if d == 36 {
                        while fracDigits.last == 35 { fracDigits.removeLast() }
                        if let i = fracDigits.indices.last { fracDigits[i] += 1 } else { carry = true }
                    } else { fracDigits.append(d) }
                    break
                }
                fracDigits.append(d)
                if frac < delta { break }
            }
        }
        if carry { intPart += 1 }
        var intDigits: [Int] = [], iv = intPart
        while iv >= 1 { let rem = iv.truncatingRemainder(dividingBy: 36); intDigits.append(Int(rem)); iv = floor((iv - rem) / 36) }
        return String((intDigits.reversed() + fracDigits).compactMap { ($0 > 0 && $0 < 36) ? self.base36[$0] : nil })
    }

    public func cachedPost(for tweetId: String) -> XPost? {
        self.lock.lock(); defer { self.lock.unlock() }
        guard var e = self.cache[tweetId] else { return nil }
        if e.expiresAt <= self.now() { self.cache.removeValue(forKey: tweetId); return nil }
        if case let .success(p) = e.result { self.seq &+= 1; e.seq = self.seq; self.cache[tweetId] = e; return p }
        return nil
    }

    public func fetch(tweetId: String, lang: String = "en", completion: @escaping @Sendable (Result<XPost, XPostError>) -> Void) {
        guard XPostUrlParser.isValidTweetId(tweetId) else { completion(.failure(.invalidTweetId)); return }
        self.lock.lock()
        let t = self.now()
        if var e = self.cache[tweetId] {
            if e.expiresAt > t { self.seq &+= 1; e.seq = self.seq; self.cache[tweetId] = e; self.lock.unlock(); completion(e.result); return }
            self.cache.removeValue(forKey: tweetId)
        }
        if self.inFlight[tweetId] != nil { self.inFlight[tweetId]?.append(completion); self.lock.unlock(); return }
        self.inFlight[tweetId] = [completion]
        self.lock.unlock()

        let token = Self.computeToken(tweetId: tweetId)
        var comps = URLComponents(string: "\(self.baseUrl)/tweet-result")
        let safeLang = lang.trimmingCharacters(in: .whitespacesAndNewlines)
        comps?.queryItems = [URLQueryItem(name: "id", value: tweetId), URLQueryItem(name: "lang", value: safeLang.isEmpty ? "en" : safeLang), URLQueryItem(name: "token", value: token)]
        guard !token.isEmpty, let url = comps?.url else { self.complete(tweetId, .failure(.networkError(message: "Bad URL"))); return }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: self.timeout)
        req.httpShouldHandleCookies = false; req.setValue("application/json", forHTTPHeaderField: "Accept"); req.setValue("Telegram/12.0", forHTTPHeaderField: "User-Agent")
        self.session.dataTask(with: req) { [self] data, resp, err in
            let res: Result<XPost, XPostError>
            if let err = err { res = .failure(.networkError(message: err.localizedDescription)) }
            else if let http = resp as? HTTPURLResponse {
                switch http.statusCode {
                case 200:
                    if let d = data, !d.isEmpty {
                        do { res = .success(try XPostSyndicationParser.parse(data: d)) }
                        catch let e as XPostError { res = .failure(e) }
                        catch { res = .failure(.parseError(message: error.localizedDescription)) }
                    } else { res = .failure(.parseError(message: "Empty body")) }
                case 400: res = .failure(.invalidTweetId)
                case 404, 410: res = .failure(.notFound)
                case 429: res = .failure(.rateLimited(retryAfterSeconds: http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)))
                default: res = .failure(.networkError(message: "HTTP \(http.statusCode)"))
                }
            } else { res = .failure(.networkError(message: "Invalid response")) }
            self.complete(tweetId, res)
        }.resume()
    }

    public func fetch(tweetId: String, lang: String = "en") async throws -> XPost {
        try await withCheckedThrowingContinuation { cont in self.fetch(tweetId: tweetId, lang: lang) { cont.resume(with: $0) } }
    }

    private func complete(_ tweetId: String, _ result: Result<XPost, XPostError>) {
        self.lock.lock()
        let t = self.now()
        if self.maxCache > 0 {
            let ttl: TimeInterval
            switch result {
            case .success: ttl = self.posTTL
            case .failure(.notFound), .failure(.unavailable): ttl = self.negTTL
            default: ttl = 0
            }
            if ttl > 0 {
                if self.cache[tweetId] == nil && self.cache.count >= self.maxCache {
                    for (k, v) in self.cache where v.expiresAt <= t { self.cache.removeValue(forKey: k) }
                    while self.cache.count >= self.maxCache, let oldest = self.cache.min(by: { $0.value.seq < $1.value.seq })?.key { self.cache.removeValue(forKey: oldest) }
                }
                self.seq &+= 1
                self.cache[tweetId] = CacheEntry(result: result, expiresAt: t + ttl, seq: self.seq)
            }
        }
        let waiters = self.inFlight.removeValue(forKey: tweetId) ?? []
        self.lock.unlock()
        waiters.forEach { $0(result) }
    }
}

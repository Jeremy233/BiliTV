import CryptoKit
import Foundation

/// WBI request signing (`w_rid` / `wts`). See docs/api-notes.md.
public enum WBISigner {
    static let mixinKeyEncTab: [Int] = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
        33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40,
        61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11,
        36, 20, 34, 44, 52,
    ]

    public static func mixinKey(imgKey: String, subKey: String) -> String {
        let raw = Array((imgKey + subKey).utf8)
        let bytes = mixinKeyEncTab.compactMap { $0 < raw.count ? raw[$0] : nil }.prefix(32)
        return String(decoding: bytes, as: UTF8.self)
    }

    /// RFC 3986 unreserved set, ASCII only – matches JS `encodeURIComponent` once `!'()*` are stripped.
    private static let unreserved: CharacterSet = {
        var s = CharacterSet()
        s.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return s
    }()

    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
    }

    /// Sorted, encoded query string (without signature) exactly as hashed.
    public static func canonicalQuery(_ params: [String: String]) -> String {
        params
            .map { ($0.key, $0.value.filter { !"!'()*".contains($0) }) }
            .sorted { $0.0 < $1.0 }
            .map { "\(encode($0.0))=\(encode($0.1))" }
            .joined(separator: "&")
    }

    /// Returns the params with `wts` and `w_rid` added.
    public static func sign(_ params: [String: String], imgKey: String, subKey: String,
                            wts: Int = Int(Date().timeIntervalSince1970)) -> [String: String] {
        var p = params
        p["wts"] = String(wts)
        let query = canonicalQuery(p)
        let digest = Insecure.MD5.hash(data: Data((query + mixinKey(imgKey: imgKey, subKey: subKey)).utf8))
        var out = p.mapValues { $0.filter { !"!'()*".contains($0) } }
        out["w_rid"] = digest.map { String(format: "%02x", $0) }.joined()
        return out
    }

    /// Extracts `7cd0…077c` from `https://i0.hdslb.com/bfs/wbi/7cd0…077c.png`.
    static func key(fromURL s: String) -> String {
        let last = s.split(separator: "/").last.map(String.init) ?? s
        return last.split(separator: ".").first.map(String.init) ?? last
    }
}

/// Caches img/sub keys; refreshes when older than `maxAge` or on a different Beijing-time day.
actor WBIKeyCache {
    struct Keys: Sendable { let img: String; let sub: String; let fetchedAt: Date }

    private var keys: Keys?
    private var inFlight: Task<Keys, Error>?
    private let maxAge: TimeInterval
    private let fetch: @Sendable () async throws -> (String, String)

    init(maxAge: TimeInterval = 12 * 3600, fetch: @escaping @Sendable () async throws -> (String, String)) {
        self.maxAge = maxAge
        self.fetch = fetch
    }

    private static let beijing: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func isFresh(_ k: Keys, now: Date) -> Bool {
        now.timeIntervalSince(k.fetchedAt) < maxAge && Self.beijing.isDate(k.fetchedAt, inSameDayAs: now)
    }

    func current() async throws -> Keys {
        if let k = keys, isFresh(k, now: Date()) { return k }
        if let t = inFlight { return try await t.value }
        let fetch = self.fetch
        let t = Task { () throws -> Keys in
            let (img, sub) = try await fetch()
            return Keys(img: img, sub: sub, fetchedAt: Date())
        }
        inFlight = t
        defer { inFlight = nil }
        let k = try await t.value
        keys = k
        return k
    }

    /// Remember keys we got for free (e.g. from a nav call made for other reasons).
    func store(img: String, sub: String) {
        keys = Keys(img: img, sub: sub, fetchedAt: Date())
    }

    func invalidate() { keys = nil }
}

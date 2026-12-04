import Foundation

/// One rule of the logged-in account's danmaku blocklist (web player 弹幕屏蔽设定),
/// from `x/dm/filter/user`.
public struct DanmakuFilterRule: Sendable, Hashable, Codable {
    public enum Kind: Int, Sendable, Codable {
        /// Plain substring match on the content.
        case keyword = 0
        /// Regular expression on the content (stored without the surrounding `/…/`).
        case regex = 1
        /// The sender's `midHash` (CRC32 of the uid, lower-case hex).
        case user = 2
    }

    public var id: Int64
    public var kind: Kind
    public var filter: String

    public init(id: Int64 = 0, kind: Kind, filter: String) {
        self.id = id; self.kind = kind; self.filter = filter
    }
}

/// `data` of `x/dm/filter/user`: `{"rule": [{id, mid, type, filter, comment, ctime, mtime}], "section": …, "limit": …}`.
struct DanmakuFilterPayload: Decodable {
    struct Rule: Decodable {
        let id: Int64?
        let type: Int?
        let filter: String?
    }
    let rule: [Rule]?
}

extension DanmakuFilterPayload {
    var rules: [DanmakuFilterRule] {
        (rule ?? []).compactMap { r in
            guard let t = r.type, let kind = DanmakuFilterRule.Kind(rawValue: t),
                  let f = r.filter, !f.isEmpty else { return nil }
            return DanmakuFilterRule(id: r.id ?? 0, kind: kind, filter: f)
        }
    }
}

extension BiliClient {
    /// The logged-in account's danmaku blocklist (keywords, regexes and blocked users) as set in
    /// the web player. Needs login (-101 otherwise).
    public func danmakuFilterRules() async throws -> [DanmakuFilterRule] {
        try await get(DanmakuFilterPayload.self, "https://api.bilibili.com/x/dm/filter/user").rules
    }

    /// Decodes a raw `x/dm/filter/user` response (exposed for tests).
    static func decodeDanmakuFilter(_ data: Data) throws -> [DanmakuFilterRule] {
        try JSONDecoder().decode(Envelope<DanmakuFilterPayload>.self, from: data).unwrap().rules
    }
}

public enum DanmakuHash {
    /// Bilibili's `midHash`: CRC32 (IEEE) of the decimal uid, as lower-case hex without padding.
    public static func midHash(_ mid: Int) -> String {
        String(crc32(Array(String(mid).utf8)), radix: 16)
    }

    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

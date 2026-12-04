import Foundation

// The account's own danmaku block list, which the player applies when 同步账号屏蔽词 is on:
// `x/dm/filter/user`. Login only: an anonymous GET answered -101 账号未登录 (2026-12-03). The shape
// (`rule[]{id type filter comment ctime mtime}`, type 0 keyword, 1 regular expression, 2 user) comes
// from the community API documentation; a filled answer was never seen.

/// Keywords and patterns whose comments the account hides.
public struct DanmakuBlocklist: Sendable, Hashable {
    /// A comment containing one of these is hidden.
    public let keywords: [String]
    /// Regular expressions, without the surrounding slashes the site shows.
    public let patterns: [String]

    public init(keywords: [String] = [], patterns: [String] = []) {
        self.keywords = keywords
        self.patterns = patterns
    }

    public var isEmpty: Bool { keywords.isEmpty && patterns.isEmpty }
}

struct DanmakuFilterDTO: Decodable {
    struct Rule: Decodable {
        let type: FlexInt?
        let filter: String?
    }
    let rule: LossyArray<Rule>?

    /// User rules (type 2) are left out: they match a hash of the sender that `Danmaku` does not carry.
    var blocklist: DanmakuBlocklist {
        let rules = rule?.elements ?? []
        func filters(_ type: Int) -> [String] {
            rules.filter { $0.type?.value == type }.compactMap { $0.filter?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let patterns = filters(1).map { p in
            p.count > 2 && p.hasPrefix("/") && p.hasSuffix("/") ? String(p.dropFirst().dropLast()) : p
        }
        return DanmakuBlocklist(keywords: filters(0), patterns: patterns)
    }
}

extension BiliClient {
    /// The danmaku block list of the signed-in account. Needs login (-101 otherwise).
    public func danmakuBlocklist() async throws -> DanmakuBlocklist {
        try await get(DanmakuFilterDTO.self, "https://api.bilibili.com/x/dm/filter/user").blocklist
    }
}

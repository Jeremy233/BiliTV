import Foundation
import BiliKit

/// User preferences for the danmaku overlay, modelled on the web player's 弹幕设置 panel.
/// Stored in UserDefaults (one key each, `danmaku.*`); edited in 设置 and in the player's 弹幕 menu.
struct DanmakuSettings: Equatable {
    enum Area: String, CaseIterable, Identifiable {
        case quarter, half, threeQuarters, full
        var id: String { rawValue }
        var label: String {
            switch self {
            case .quarter: "1/4 屏"
            case .half: "半屏"
            case .threeQuarters: "3/4 屏"
            case .full: "满屏"
            }
        }
        /// Share of the player height the lanes may use.
        var fraction: Double {
            switch self {
            case .quarter: 0.25
            case .half: 0.5
            case .threeQuarters: 0.75
            case .full: 0.95
            }
        }
    }

    /// 描边类型.
    enum Outline: String, CaseIterable, Identifiable {
        case heavy, stroke, shadow
        var id: String { rawValue }
        var label: String {
            switch self {
            case .heavy: "重墨"
            case .stroke: "描边"
            case .shadow: "45° 投影"
            }
        }
    }

    /// 屏蔽类型.
    enum BlockType: String, CaseIterable, Identifiable {
        case scroll, top, bottom, color, advanced
        var id: String { rawValue }
        var label: String {
            switch self {
            case .scroll: "滚动"
            case .top: "顶部"
            case .bottom: "底部"
            case .color: "彩色"
            case .advanced: "高级"
            }
        }
    }

    enum Keys {
        static let enabled = "danmaku.enabled"
        static let opacity = "danmaku.opacity"
        static let fontScale = "danmaku.fontScale"
        static let maxOnScreen = "danmaku.maxOnScreen"
        static let area = "danmaku.area"
        static let preventOverlap = "danmaku.preventOverlap"
        static let speed = "danmaku.speed"
        static let bold = "danmaku.bold"
        static let outline = "danmaku.outline"
        static let cloudLevel = "danmaku.cloudLevel"
        static func block(_ t: BlockType) -> String { "danmaku.block.\(t.rawValue)" }
        static let keywords = "danmaku.keywords"
        static let blockedUsers = "danmaku.blockedUsers"
        static let syncAccount = "danmaku.syncAccount"
        static let accountRules = "danmaku.accountRules"
        static let accountSyncedAt = "danmaku.accountSyncedAt"
    }

    static let opacityOptions: [Double] = [1.0, 0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2]
    static let fontScaleOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    /// 同屏数量; 0 = unlimited.
    static let maxOnScreenOptions: [Int] = [30, 60, 100, 200, 400, 0]
    /// Seconds a scrolling comment takes to cross the screen (弹幕速度, slow → fast).
    static let speedOptions: [Double] = [12, 10, 8, 6, 4.5]
    /// 智能云屏蔽: 0 = off, else hide comments whose weight is below the level.
    static let cloudLevelOptions: [Int] = Array(0...10)

    static func speedLabel(_ seconds: Double) -> String {
        switch seconds {
        case 11...: "极慢"
        case 9..<11: "较慢"
        case 7..<9: "适中"
        case 5..<7: "较快"
        default: "极快"
        }
    }
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    static func countLabel(_ n: Int) -> String { n == 0 ? "不限" : "\(n) 条" }
    static func cloudLabel(_ level: Int) -> String { level == 0 ? "关" : "\(level) 级" }

    var enabled = true
    var opacity = 0.85
    var fontScale = 1.0
    var maxOnScreen = 100
    var area = Area.full
    /// 防重叠: drop what doesn't fit instead of overlapping.
    var preventOverlap = true
    var scrollDuration = 8.0
    var bold = true
    var outline = Outline.heavy
    var cloudLevel = 0
    var blocked: Set<BlockType> = []

    /// Local 关键词屏蔽 entries; `/…/` is a regular expression (as in the web player).
    var keywords: [String] = []
    /// Local 用户屏蔽 entries (uids as typed).
    var blockedUsers: [String] = []
    /// Also apply the logged-in account's web blocklist (synced read-only).
    var syncAccount = true

    func isBlocked(_ t: BlockType) -> Bool { blocked.contains(t) }
    mutating func setBlocked(_ t: BlockType, _ on: Bool) { if on { blocked.insert(t) } else { blocked.remove(t) } }

    /// 恢复默认: appearance and type filters go back to defaults; the block lists stay.
    func resetToDefaults() -> DanmakuSettings {
        var d = DanmakuSettings()
        d.keywords = keywords
        d.blockedUsers = blockedUsers
        d.syncAccount = syncAccount
        return d
    }

    static func load(_ d: UserDefaults = .standard) -> DanmakuSettings {
        var s = DanmakuSettings()
        func bool(_ k: String, _ v: inout Bool) { if d.object(forKey: k) != nil { v = d.bool(forKey: k) } }
        func double(_ k: String, _ v: inout Double) { if d.object(forKey: k) != nil { v = d.double(forKey: k) } }
        func int(_ k: String, _ v: inout Int) { if d.object(forKey: k) != nil { v = d.integer(forKey: k) } }
        bool(Keys.enabled, &s.enabled)
        double(Keys.opacity, &s.opacity)
        double(Keys.fontScale, &s.fontScale)
        int(Keys.maxOnScreen, &s.maxOnScreen)
        if let raw = d.string(forKey: Keys.area), let a = Area(rawValue: raw) { s.area = a }
        bool(Keys.preventOverlap, &s.preventOverlap)
        double(Keys.speed, &s.scrollDuration)
        bool(Keys.bold, &s.bold)
        if let raw = d.string(forKey: Keys.outline), let o = Outline(rawValue: raw) { s.outline = o }
        int(Keys.cloudLevel, &s.cloudLevel)
        for t in BlockType.allCases where d.bool(forKey: Keys.block(t)) { s.blocked.insert(t) }
        s.keywords = d.stringArray(forKey: Keys.keywords) ?? []
        s.blockedUsers = d.stringArray(forKey: Keys.blockedUsers) ?? []
        bool(Keys.syncAccount, &s.syncAccount)
        // Clamp values from older builds / launch arguments.
        s.opacity = min(1, max(0.05, s.opacity))
        s.fontScale = min(3, max(0.3, s.fontScale))
        s.scrollDuration = min(20, max(3, s.scrollDuration))
        s.cloudLevel = min(10, max(0, s.cloudLevel))
        return s
    }

    /// The stored settings plus the `-danmaku off|on` test launch argument.
    static func forPlayback(_ d: UserDefaults = .standard) -> DanmakuSettings {
        var s = load(d)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-danmaku"), i + 1 < args.count { s.enabled = args[i + 1].lowercased() != "off" }
        return s
    }

    func save(_ d: UserDefaults = .standard) {
        d.set(enabled, forKey: Keys.enabled)
        d.set(opacity, forKey: Keys.opacity)
        d.set(fontScale, forKey: Keys.fontScale)
        d.set(maxOnScreen, forKey: Keys.maxOnScreen)
        d.set(area.rawValue, forKey: Keys.area)
        d.set(preventOverlap, forKey: Keys.preventOverlap)
        d.set(scrollDuration, forKey: Keys.speed)
        d.set(bold, forKey: Keys.bold)
        d.set(outline.rawValue, forKey: Keys.outline)
        d.set(cloudLevel, forKey: Keys.cloudLevel)
        for t in BlockType.allCases { d.set(blocked.contains(t), forKey: Keys.block(t)) }
        d.set(keywords, forKey: Keys.keywords)
        d.set(blockedUsers, forKey: Keys.blockedUsers)
        d.set(syncAccount, forKey: Keys.syncAccount)
    }
}

/// The account's web blocklist, cached in UserDefaults between syncs.
enum DanmakuAccountRules {
    static func load(_ d: UserDefaults = .standard) -> [DanmakuFilterRule] {
        guard let data = d.data(forKey: DanmakuSettings.Keys.accountRules) else { return [] }
        return (try? JSONDecoder().decode([DanmakuFilterRule].self, from: data)) ?? []
    }

    static var syncedAt: Date? { UserDefaults.standard.object(forKey: DanmakuSettings.Keys.accountSyncedAt) as? Date }

    static func store(_ rules: [DanmakuFilterRule], _ d: UserDefaults = .standard) {
        d.set(try? JSONEncoder().encode(rules), forKey: DanmakuSettings.Keys.accountRules)
        d.set(Date(), forKey: DanmakuSettings.Keys.accountSyncedAt)
    }

    /// Fetches and caches the blocklist; returns nil (keeping the cache) when not logged in / offline.
    @discardableResult
    static func sync(using service: any DanmakuService) async -> [DanmakuFilterRule]? {
        do {
            let rules = try await service.filterRules()
            store(rules)
            print("[Danmaku] synced account blocklist: \(rules.count) rules")
            return rules
        } catch {
            print("[Danmaku] blocklist sync failed: \(error)")
            return nil
        }
    }

    static func summary(_ rules: [DanmakuFilterRule]) -> String {
        let users = rules.filter { $0.kind == .user }.count
        return "\(rules.count - users) 个关键词 · \(users) 个用户"
    }
}

/// Everything that decides whether one comment is hidden, compiled once per settings change.
struct DanmakuFilter {
    private let blocked: Set<DanmakuSettings.BlockType>
    private let cloudLevel: Int32
    private let keywords: [String]
    private let regexes: [NSRegularExpression]
    private let userHashes: Set<String>

    init(_ s: DanmakuSettings, accountRules: [DanmakuFilterRule]) {
        blocked = s.blocked
        cloudLevel = Int32(s.cloudLevel)
        var keywords: [String] = [], regexes: [NSRegularExpression] = [], users = Set<String>()
        func addRegex(_ p: String) {
            if let r = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) { regexes.append(r) }
        }
        for k in s.keywords {
            let t = k.trimmingCharacters(in: .whitespaces)
            if t.count > 2, t.hasPrefix("/"), t.hasSuffix("/") { addRegex(String(t.dropFirst().dropLast())) }
            else if !t.isEmpty { keywords.append(t.lowercased()) }
        }
        for u in s.blockedUsers { if let mid = Int(u.trimmingCharacters(in: .whitespaces)) { users.insert(DanmakuHash.midHash(mid)) } }
        if s.syncAccount {
            for r in accountRules {
                switch r.kind {
                case .keyword: keywords.append(r.filter.lowercased())
                case .regex:
                    let p = r.filter.count > 2 && r.filter.hasPrefix("/") && r.filter.hasSuffix("/") ? String(r.filter.dropFirst().dropLast()) : r.filter
                    addRegex(p)
                case .user: users.insert(r.filter.lowercased())
                }
            }
        }
        self.keywords = keywords
        self.regexes = regexes
        userHashes = users
    }

    func hides(_ d: Danmaku) -> Bool {
        switch d.displayMode {
        case .scroll?, .reverse?: if blocked.contains(.scroll) { return true }
        case .top?: if blocked.contains(.top) { return true }
        case .bottom?: if blocked.contains(.bottom) { return true }
        case .advanced?: if blocked.contains(.advanced) { return true }
        default: return true
        }
        if blocked.contains(.color), d.color & 0xFFFFFF != 0xFFFFFF { return true }
        if cloudLevel > 0, d.weight < cloudLevel { return true }
        if !userHashes.isEmpty, userHashes.contains(d.midHash) { return true }
        if !keywords.isEmpty || !regexes.isEmpty {
            let text = d.content.lowercased()
            for k in keywords where text.contains(k) { return true }
            let range = NSRange(d.content.startIndex..., in: d.content)
            for r in regexes where r.firstMatch(in: d.content, range: range) != nil { return true }
        }
        return false
    }
}

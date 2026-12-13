import Foundation
import BiliKit

/// Text for the home screen: relative times, the hero's lines, the hero title's line break.
enum HomeFormat {
    /// "刚刚", "12 分钟前", "5 小时前", "昨天", "3 天前", "11月20日": how long ago a video was published.
    static func ago(_ date: Date?) -> String? {
        guard let date else { return nil }
        let now = Date.now
        let seconds = now.timeIntervalSince(date)
        let calendar = Calendar.current
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600)) 小时前" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let days = daysBetween(date, now)
        if days < 7 { return "\(days) 天前" }
        return monthDay(date)
    }

    /// "昨晚", "3 天前", "上周": when something was last watched.
    static func watched(_ date: Date) -> String {
        let now = Date.now
        let calendar = Calendar.current
        let evening = calendar.component(.hour, from: date) >= 18
        if calendar.isDate(date, inSameDayAs: now) { return evening ? "今晚" : "今天" }
        if calendar.isDateInYesterday(date) { return evening ? "昨晚" : "昨天" }
        let days = daysBetween(date, now)
        switch days {
        case ..<7: return "\(days) 天前"
        case 7..<14: return "上周"
        case 14..<21: return "两周前"
        case 21..<28: return "三周前"
        default: return monthDay(date)
        }
    }

    /// "昨晚在手机上看到 12:48": where the history left off, after 继续观看 in the hero.
    static func resumeLine(device: String?, viewedAt: Date?, progress: Int?) -> String? {
        guard let progress, progress > 0 else { return nil }
        let when = viewedAt.map(watched) ?? ""
        let place = device.map { "在\($0)上" } ?? ""
        return "\(when)\(place)看到 \(BiliFormat.duration(progress))"
    }

    /// The hero's information line (SPEC 6.1): the 合集 or the uploader, the play count, and which
    /// episode or part. "探索世界 4K HDR · 435万 播放 · 第 22 集", "山海纪行 · 88万 播放 · 24 分钟",
    /// "番剧 · 第 7 话 回声之海".
    static func heroMeta(_ item: HomeStageItem, details: HomeStageDetails?) -> String {
        var parts: [String] = []
        if let lead = details?.collection ?? item.ownerName ?? item.badge { parts.append(lead) }
        if let views = details?.views ?? item.card?.viewsText.map({ "\($0) 播放" }) { parts.append(views) }
        if let episode = details?.episode {
            parts.append("第 \(episode) 集")
        } else if let subtitle = item.subtitle {
            parts.append(subtitle)
        } else if item.progress == nil, let duration = item.duration {
            // Nothing to resume: how long it is. A resumed item says what is left beside its progress.
            parts.append(length(duration))
        }
        return parts.joined(separator: " · ")
    }

    /// "剩余 18 分钟", "剩余 1 小时 12 分钟".
    static func remaining(progress: Int, duration: Int) -> String {
        "剩余 \(length(duration - progress))"
    }

    /// "18 分钟", "1 小时 12 分钟", "2 小时", rounded to the minute and at least one.
    static func length(_ seconds: Int) -> String {
        let minutes = max(1, Int((Double(seconds) / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes) 分钟" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(rest) 分钟"
    }

    /// Breaks a hero title after its first "，" or "：" when both halves fit on a line of their own,
    /// so a two-line title splits where the sentence pauses rather than wherever the width runs out.
    /// A pause after one or two characters does not count: "我，" stood alone on the first line.
    static func heroTitle(_ title: String, lineLength: Int = 12) -> String {
        guard let mark = title.indices.first(where: { (title[$0] == "，" || title[$0] == "：") && title[...$0].count > 3 })
        else { return title }
        let head = title[...mark], tail = title[title.index(after: mark)...]
        guard !tail.isEmpty, head.count <= lineLength, tail.count <= lineLength else { return title }
        return "\(head)\n\(tail)"
    }

    private static func daysBetween(_ date: Date, _ now: Date) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }

    private static func monthDay(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }
}

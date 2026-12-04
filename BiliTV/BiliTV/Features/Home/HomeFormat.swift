import Foundation
import BiliKit

/// Text for the home screen: relative times, resume lines, the stage title's line break.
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

    /// "昨晚", "3 天前", "上周": when something was last watched, as the kicker of the stage says it.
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

    /// "手机 · 昨晚看到 12:48".
    static func resumeLine(device: String?, viewedAt: Date?, progress: Int?) -> String? {
        guard let progress, progress > 0 else { return nil }
        let when = viewedAt.map { watched($0) + "看到" } ?? "看到"
        let position = "\(when) \(BiliFormat.duration(progress))"
        guard let device else { return position }
        return "\(device) · \(position)"
    }

    /// "11月20日发布", "2023年5月4日发布".
    static func publishedLine(_ date: Date) -> String {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let prefix = year == calendar.component(.year, from: .now) ? "" : "\(year)年"
        return "\(prefix)\(monthDay(date))发布"
    }

    /// "剩余 18 分钟", "剩余 1 小时 12 分钟".
    static func remaining(progress: Int, duration: Int) -> String {
        let minutes = max(1, Int((Double(duration - progress) / 60).rounded()))
        guard minutes >= 60 else { return "剩余 \(minutes) 分钟" }
        let rest = minutes % 60
        return rest == 0 ? "剩余 \(minutes / 60) 小时" : "剩余 \(minutes / 60) 小时 \(rest) 分钟"
    }

    /// Breaks a stage title after its first "，" or "：" when both halves fit on a line of their own,
    /// so a two-line title splits where the sentence pauses rather than wherever the width runs out.
    static func stageTitle(_ title: String, lineLength: Int = 12) -> String {
        guard let mark = title.firstIndex(where: { $0 == "，" || $0 == "：" }) else { return title }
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

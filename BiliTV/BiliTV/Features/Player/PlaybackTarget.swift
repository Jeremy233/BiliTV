import Foundation
import AVFoundation
import BiliKit

/// What the player plays: one part of a video, or one episode of a season.
enum PlaybackTarget: Hashable {
    /// `page` is 1-based.
    case video(bvid: String, page: Int)
    case episode(epID: Int)

    /// Nil for a live room, which has a player of its own.
    init?(_ kind: PlayRequest.Kind) {
        switch kind {
        case let .video(bvid, page):
            // `-route play:ep<id>` plays an episode: the shared route only knows videos.
            if bvid.hasPrefix("ep"), let id = Int(bvid.dropFirst(2)) { self = .episode(epID: id) }
            else { self = .video(bvid: bvid, page: page ?? 1) }
        case let .episode(epID, _): self = .episode(epID: epID)
        case .live: return nil
        }
    }

    var bvid: String? { if case let .video(bvid, _) = self { bvid } else { nil } }
    var episodeID: Int? { if case let .episode(id) = self { id } else { nil } }
}

/// The item the "接下来播放" card offers, and where it comes from.
struct PlayerNextUp: Equatable {
    let target: PlaybackTarget
    let title: String
    let cover: URL?
    /// Seconds to start from (a queue entry with watch progress).
    var startPosition: Double? = nil
    /// The rest of a "播放全部" queue after this one.
    var queue: [PlayRequest]? = nil

    static func == (a: PlayerNextUp, b: PlayerNextUp) -> Bool { a.target == b.target }
}

/// What the player shows at the end of an item.
enum PlayerEnding: Equatable {
    /// "接下来播放": the card, from five seconds before the end. Its ring closes over `countdown`
    /// seconds, and the next item starts as this one ends.
    case nextUp(PlayerNextUp, countdown: Double)
    /// Nothing follows, autoplay is off, or the card was turned down: 播放结束, with 重播 and the
    /// recommendations.
    case finished
}

/// What happens when an item ends (the 更多 menu's 播放方式).
enum PlayerPlayMode: String, CaseIterable, Identifiable {
    case autoNext, pauseAtEnd, loopOne
    var id: String { rawValue }
    var label: String {
        switch self {
        case .autoNext: "自动连播"
        case .pauseAtEnd: "播完暂停"
        case .loopOne: "单集循环"
        }
    }
}

/// 睡眠定时.
enum PlayerSleepTimer: Equatable, Identifiable {
    case endOfItem
    case minutes(Int)
    var id: String { label }
    var label: String {
        switch self {
        case .endOfItem: "播完本集"
        case let .minutes(m): "\(m) 分钟"
        }
    }
    static let choices: [PlayerSleepTimer] = [.endOfItem, .minutes(15), .minutes(30), .minutes(60)]
}

extension PreparedPlayback {
    /// The picture as the title area names it after the subtitle (SPEC 6.14): resolution with a
    /// frame rate above 30, then the dynamic range. "4K 60 · 杜比视界", "1080P 60", "720P".
    var pictureText: String? {
        var parts: [String] = []
        if let h = videoHeight, h > 0 {
            var resolution = switch h {
            case 2000...: "4K"
            case 1400..<2000: "2K"
            case 1000..<1400: "1080P"
            case 700..<1000: "720P"
            default: "\(h)P"
            }
            if let fps = frameRate, fps > 31 { resolution += " \(Int(fps.rounded()))" }
            parts.append(resolution)
        }
        switch quality {
        case VideoQuality.dolbyVision.rawValue: parts.append("杜比视界")
        case VideoQuality.hdr.rawValue: parts.append("HDR")
        default: break
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Why playback failed, for the error state: the reason and, when there is one, the code.
func playbackErrorText(_ error: Error) -> String {
    if let bili = error as? BiliError {
        switch bili {
        case let .api(code, message): return message.isEmpty ? "播放地址获取失败（\(code)）" : "\(message)（\(code)）"
        case let .http(status): return "服务器拒绝了请求（HTTP \(status)）"
        case .riskControl: return "请求被风控拦截，请稍后再试（-352）"
        case .emptyPayload, .invalidResponse: return "服务器返回了无法识别的内容"
        case let .keychain(status): return "无法读取登录信息（\(status)）"
        }
    }
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain { return "网络连接失败（\(ns.code)）" }
    if ns.domain == AVFoundationErrorDomain { return "视频无法播放（\(ns.code)）" }
    return "\(error.localizedDescription)（\(ns.code)）"
}

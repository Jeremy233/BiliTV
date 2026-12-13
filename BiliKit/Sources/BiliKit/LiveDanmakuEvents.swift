import Foundation

/// A danmaku (弹幕) sent in a live room.
public struct LiveDanmaku: Sendable, Hashable {
    public let text: String
    /// 0xRRGGBB.
    public let color: UInt32
    /// 1 scroll, 4 bottom, 5 top (the values of ``Danmaku/Mode``).
    public let mode: Int
    /// Not masked for anonymous viewers (checked 2026-12-02).
    public let senderName: String

    public init(text: String, color: UInt32, mode: Int, senderName: String) {
        self.text = text; self.color = color; self.mode = mode; self.senderName = senderName
    }
}

/// A paid, pinned message (醒目留言).
public struct LiveSuperChat: Sendable, Hashable, Identifiable {
    public let id: Int
    public let text: String
    /// In yuan.
    public let price: Int
    public let senderName: String
    public let senderFace: URL?
    /// How long the site keeps it pinned, in seconds.
    public let duration: Int

    public init(id: Int, text: String, price: Int, senderName: String, senderFace: URL?, duration: Int) {
        self.id = id; self.text = text; self.price = price; self.senderName = senderName
        self.senderFace = senderFace; self.duration = duration
    }
}

/// Something that happened in a live room.
public enum LiveEvent: Sendable, Hashable {
    /// The server accepted the connection. Sent again after every reconnect.
    case connected
    case danmaku(LiveDanmaku)
    case superChat(LiveSuperChat)
    /// The viewer count the room page shows: `text` is e.g. "1.2万人看过".
    case viewers(count: Int, text: String)
    case liveStarted
    /// The streamer stopped, or the broadcast was cut off.
    case liveEnded
    case titleChanged(String)
}

extension LiveEvent {
    /// Decodes the JSON body of a command packet; `nil` for commands the UI doesn't use.
    init?(command body: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let cmd = obj["cmd"] as? String else { return nil }
        let data = obj["data"] as? [String: Any] ?? [:]
        // Some commands carry suffixes, e.g. "DANMU_MSG:4:0:2:2:2:0".
        switch cmd.split(separator: ":").first.map(String.init) ?? cmd {
        case "DANMU_MSG":
            guard let d = Self.danmaku(obj["info"] as? [Any] ?? []) else { return nil }
            self = .danmaku(d)
        case "SUPER_CHAT_MESSAGE":
            guard let text = data["message"] as? String else { return nil }
            // The site reads `uinfo.base`; `user_info` is the older spelling.
            let base = (data["uinfo"] as? [String: Any])?["base"] as? [String: Any] ?? [:]
            let legacy = data["user_info"] as? [String: Any] ?? [:]
            self = .superChat(LiveSuperChat(id: Self.int(data["id"]) ?? 0, text: text, price: Self.int(data["price"]) ?? 0,
                                            senderName: base["name"] as? String ?? legacy["uname"] as? String ?? "",
                                            senderFace: BiliFormat.imageURL(base["face"] as? String ?? legacy["face"] as? String),
                                            duration: Self.int(data["time"]) ?? 0))
        case "WATCHED_CHANGE":
            guard let text = data["text_large"] as? String else { return nil }
            self = .viewers(count: Self.int(data["num"]) ?? 0, text: BiliFormat.siteCount(text))
        case "LIVE":
            self = .liveStarted
        case "PREPARING", "CUT_OFF":
            self = .liveEnded
        case "ROOM_CHANGE":
            guard let title = data["title"] as? String else { return nil }
            self = .titleChanged(title)
        default:
            return nil
        }
    }

    /// `info[0]` holds mode (1), font size (2) and colour (3), and at 15 a `user` object;
    /// `info[1]` is the text; `info[2]` is `[uid, name, …]`.
    private static func danmaku(_ info: [Any]) -> LiveDanmaku? {
        guard info.count > 2, let text = info[1] as? String else { return nil }
        let meta = info[0] as? [Any] ?? []
        let user = info[2] as? [Any] ?? []
        let base = ((meta.count > 15 ? meta[15] as? [String: Any] : nil)?["user"] as? [String: Any])?["base"] as? [String: Any]
        let name = (user.count > 1 ? user[1] as? String : nil).flatMap { $0.isEmpty ? nil : $0 } ?? base?["name"] as? String
        return LiveDanmaku(text: text, color: UInt32(truncatingIfNeeded: meta.count > 3 ? int(meta[3]) ?? 0xFFFFFF : 0xFFFFFF),
                           mode: meta.count > 1 ? int(meta[1]) ?? 1 : 1, senderName: name ?? "")
    }

    /// JSON numbers, or numbers sent as strings.
    private static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
}

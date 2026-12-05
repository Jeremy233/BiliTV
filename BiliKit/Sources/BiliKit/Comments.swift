import Foundation

// Video comments as the current web player loads them: `x/v2/reply/wbi/main` (cursor paging,
// sorted 最热 or 最新) and `x/v2/reply/reply` (the replies under one comment, page numbers).
// Logged out, Bilibili answers only the first three comments plus the pinned one and marks the list
// as ended; replies under one comment page normally. Both send the anonymous `buvid3` device cookie
// the site issues (`ensureBuvid`): without it `x/v2/reply/reply` answered -352.

// MARK: - Models

public enum CommentSort: Sendable, Hashable, CaseIterable {
    case hot
    case newest

    public var title: String {
        switch self {
        case .hot: "最热"
        case .newest: "最新"
        }
    }

    var mode: String {
        switch self {
        case .hot: "3"
        case .newest: "2"
        }
    }
}

/// Continuation token for the next page of comments.
public struct CommentCursor: Sendable, Hashable {
    let offset: String

    public init(offset: String) { self.offset = offset }
}

/// A comment plus what the TV UI shows around it.
public struct CommentEntry: Sendable, Hashable, Identifiable {
    public var id: Int { comment.id }
    public let comment: Comment
    public let mid: Int
    public let level: Int
    /// 置顶 (by the uploader or an admin).
    public let isPinned: Bool
    /// "UP主觉得很赞".
    public let upLiked: Bool
    /// The uploader replied under this comment.
    public let upReplied: Bool
    /// Written by the uploader.
    public let isByUploader: Bool
    public let pictures: [URL]
    /// "3天前发布", as the site words it; empty if not sent.
    public let timeText: String
    /// "共69条回复"; `nil` without replies.
    public let replyText: String?
    /// Labels the site puts on the comment, e.g. "UP主觉得很赞".
    public let labels: [String]
    /// Video positions written in the text (such as 12:48), for jumping there.
    public let timestamps: [CommentTimestamp]
    /// The pictures of the emotes written in the text, by their code: "[大哭]".
    public let emotes: [String: URL]

    public init(comment: Comment, mid: Int, level: Int = 0, isPinned: Bool = false, upLiked: Bool = false,
                upReplied: Bool = false, isByUploader: Bool = false, pictures: [URL] = [], timeText: String = "",
                replyText: String? = nil, labels: [String] = [], timestamps: [CommentTimestamp] = [],
                emotes: [String: URL] = [:]) {
        self.comment = comment; self.mid = mid; self.level = level; self.isPinned = isPinned; self.upLiked = upLiked
        self.upReplied = upReplied; self.isByUploader = isByUploader; self.pictures = pictures; self.timeText = timeText
        self.replyText = replyText; self.labels = labels; self.timestamps = timestamps; self.emotes = emotes
    }
}

public struct CommentTimestamp: Sendable, Hashable {
    /// As written: "12:48", "1:02:03", "2#4:33".
    public let text: String
    public let seconds: Int
    /// 1-based part for the "P#mm:ss" form.
    public let part: Int?

    public init(text: String, seconds: Int, part: Int? = nil) { self.text = text; self.seconds = seconds; self.part = part }
}

public struct CommentFeed: Sendable {
    /// Pinned comments; only on the first page.
    public let pinned: [CommentEntry]
    public let comments: [CommentEntry]
    /// All comments of the video, replies included.
    public let total: Int
    /// `nil` at the end.
    public let next: CommentCursor?

    public init(pinned: [CommentEntry], comments: [CommentEntry], total: Int, next: CommentCursor?) {
        self.pinned = pinned; self.comments = comments; self.total = total; self.next = next
    }
}

public struct CommentReplyPage: Sendable {
    public let root: CommentEntry?
    public let replies: [CommentEntry]
    public let total: Int
    public let nextPage: Int?

    public init(root: CommentEntry?, replies: [CommentEntry], total: Int, nextPage: Int?) {
        self.root = root; self.replies = replies; self.total = total; self.nextPage = nextPage
    }
}

// MARK: - Timestamps in text

extension CommentTimestamp {
    /// Finds "mm:ss", "h:mm:ss" and "P#mm:ss" (full-width colons too) in comment text.
    static func find(in text: String) -> [CommentTimestamp] {
        guard text.contains(":") || text.contains("："),
              let regex = try? NSRegularExpression(pattern: #"(?<![0-9:：#])(?:([0-9]{1,3})#)?([0-9]{1,3}(?:[:：][0-9]{2}){1,2})(?![0-9:：])"#)
        else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let clock = ns.substring(with: m.range(at: 2))
            let fields = clock.split(whereSeparator: { $0 == ":" || $0 == "：" }).compactMap { Int($0) }
            guard fields.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
            let seconds = fields.reduce(0) { $0 * 60 + $1 }
            let part = m.range(at: 1).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: 1)))
            return CommentTimestamp(text: ns.substring(with: m.range), seconds: seconds, part: part)
        }
    }
}

// MARK: - Decoding

struct ReplyDTO: Decodable {
    struct Member: Decodable {
        struct Level: Decodable { let current_level: FlexInt? }
        let mid: FlexInt?
        let uname: String?
        let avatar: String?
        let level_info: Level?
    }
    struct Content: Decodable {
        struct Picture: Decodable { let img_src: String? }
        struct Emote: Decodable { let url: String? }
        let message: String?
        let pictures: LossyArray<Picture>?
        /// "[大哭]": its picture.
        let emote: [String: Emote]?
    }
    struct UpAction: Decodable { let like: FlexBool?; let reply: FlexBool? }
    struct Control: Decodable {
        let is_up_top: FlexBool?
        let is_admin_top: FlexBool?
        let time_desc: String?
        let sub_reply_entry_text: String?
    }
    struct Label: Decodable { let text_content: String? }

    let rpid: FlexInt?
    let mid: FlexInt?
    let ctime: FlexInt?
    let like: FlexInt?
    let rcount: FlexInt?
    let member: Member?
    let content: Content?
    let replies: LossyArray<ReplyDTO>?
    let up_action: UpAction?
    let reply_control: Control?
    let card_label: LossyArray<Label>?

    var comment: Comment? {
        guard let id = rpid?.value else { return nil }
        return Comment(id: id, userName: member?.uname ?? "", avatar: BiliFormat.imageURL(member?.avatar),
                       message: content?.message ?? "", likes: like?.value ?? 0,
                       time: Date(timeIntervalSince1970: TimeInterval(ctime?.value ?? 0)), replyCount: rcount?.value ?? 0,
                       replies: (replies?.elements ?? []).compactMap(\.comment))
    }

    func entry(uploaderMID: Int?, pinned: Bool = false) -> CommentEntry? {
        guard let comment else { return nil }
        let mid = mid?.value ?? member?.mid?.value ?? 0
        let labels = (card_label?.elements ?? []).compactMap(\.text_content).filter { !$0.isEmpty }
        let replyText = comment.replyCount > 0 ? (reply_control?.sub_reply_entry_text ?? "共\(comment.replyCount)条回复") : nil
        return CommentEntry(comment: comment, mid: mid, level: member?.level_info?.current_level?.value ?? 0,
                            isPinned: pinned || reply_control?.is_up_top?.value == true || reply_control?.is_admin_top?.value == true,
                            upLiked: up_action?.like?.value ?? false, upReplied: up_action?.reply?.value ?? false,
                            isByUploader: uploaderMID.map { $0 != 0 && $0 == mid } ?? false,
                            pictures: (content?.pictures?.elements ?? []).compactMap { BiliFormat.imageURL($0.img_src) },
                            timeText: reply_control?.time_desc ?? "", replyText: replyText, labels: labels,
                            timestamps: CommentTimestamp.find(in: comment.message),
                            emotes: (content?.emote ?? [:]).compactMapValues { BiliFormat.imageURL($0.url) })
    }
}

struct ReplyMainDTO: Decodable {
    struct Cursor: Decodable {
        struct Pagination: Decodable { let next_offset: String? }
        let is_end: FlexBool?
        let all_count: FlexInt?
        let pagination_reply: Pagination?
    }
    struct Upper: Decodable { let mid: FlexInt? }

    let cursor: Cursor?
    let replies: LossyArray<ReplyDTO>?
    let top_replies: LossyArray<ReplyDTO>?
    let upper: Upper?

    var feed: CommentFeed {
        let up = upper?.mid?.value
        let pinned = (top_replies?.elements ?? []).compactMap { $0.entry(uploaderMID: up, pinned: true) }
        let pinnedIDs = Set(pinned.map(\.id))
        let comments = (replies?.elements ?? []).compactMap { $0.entry(uploaderMID: up) }.filter { !pinnedIDs.contains($0.id) }
        let offset = cursor?.pagination_reply?.next_offset ?? ""
        let ended = cursor?.is_end?.value ?? true
        return CommentFeed(pinned: pinned, comments: comments, total: cursor?.all_count?.value ?? comments.count,
                           next: ended || offset.isEmpty || comments.isEmpty ? nil : CommentCursor(offset: offset))
    }
}

struct ReplyThreadDTO: Decodable {
    struct Page: Decodable { let num: FlexInt?; let size: FlexInt?; let count: FlexInt? }
    struct Upper: Decodable { let mid: FlexInt? }
    let page: Page?
    let replies: LossyArray<ReplyDTO>?
    let root: ReplyDTO?
    let upper: Upper?

    func replyPage(requested pn: Int) -> CommentReplyPage {
        let up = upper?.mid?.value
        let replies = (replies?.elements ?? []).compactMap { $0.entry(uploaderMID: up) }
        let total = page?.count?.value ?? replies.count
        let size = page?.size?.value ?? 20
        let more = !replies.isEmpty && pn * size < total
        return CommentReplyPage(root: root?.entry(uploaderMID: up), replies: replies, total: total, nextPage: more ? pn + 1 : nil)
    }
}

// MARK: - Requests

extension BiliClient {
    /// Comments of a video. Pass the previous page's `next` to continue.
    public func videoComments(aid: Int, sort: CommentSort = .hot, after cursor: CommentCursor? = nil) async throws -> CommentFeed {
        try await ensureBuvid()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let pagination = String(decoding: try encoder.encode(["offset": cursor?.offset ?? ""]), as: UTF8.self)
        return try await getSigned(ReplyMainDTO.self, "https://api.bilibili.com/x/v2/reply/wbi/main", query: [
            "oid": String(aid), "type": "1", "mode": sort.mode, "pagination_str": pagination,
            "plat": "1", "web_location": "1315875",
        ]).feed
    }

    /// The replies under one comment (`root` = its id), oldest first.
    public func commentReplies(aid: Int, root: Int, page: Int = 1, pageSize: Int = 20) async throws -> CommentReplyPage {
        // Without the anonymous `buvid3` device cookie this endpoint answered -352 (2026-12-03).
        try await ensureBuvid()
        return try await get(ReplyThreadDTO.self, "https://api.bilibili.com/x/v2/reply/reply", query: [
            "oid": String(aid), "type": "1", "root": String(root), "ps": String(pageSize), "pn": String(page),
        ]).replyPage(requested: page)
    }
}

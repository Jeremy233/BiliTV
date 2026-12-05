import Foundation

// The user's 追番 / 追剧 list and the follow actions. All need login, so none of this was seen
// with real data: the request and the item fields are what space.bilibili.com's own code sends
// and reads (checked 2026-12-02); anonymously the list answers 53013 用户隐私设置未公开. The
// write endpoints were never called.

/// Which follow list: 追番 (anime) or 追剧 (film, TV, documentary, variety).
public enum PGCFollowKind: Int, Sendable, CaseIterable, Identifiable {
    case anime = 1, drama = 2

    public var id: Int { rawValue }
    public var title: String { self == .anime ? "追番" : "追剧" }
}

/// 想看 / 在看 / 看过.
public enum PGCFollowStatus: Int, Sendable, CaseIterable, Identifiable {
    case wantToWatch = 1, watching = 2, watched = 3

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .wantToWatch: "想看"
        case .watching: "在看"
        case .watched: "看过"
        }
    }
}

public struct PGCFollowItem: Sendable, Hashable, Identifiable {
    public var id: Int { card.seasonID }
    public let card: PGCSeasonCard
    public let status: PGCFollowStatus?
    /// The user's progress as Bilibili words it ("看到第3话"), when sent.
    public let watchProgress: String?

    public init(card: PGCSeasonCard, status: PGCFollowStatus?, watchProgress: String?) {
        self.card = card; self.status = status; self.watchProgress = watchProgress
    }
}

public struct PGCFollowPage: Sendable {
    public let items: [PGCFollowItem]
    public let total: Int
    public let nextPage: Int?
    public init(items: [PGCFollowItem], total: Int, nextPage: Int?) { self.items = items; self.total = total; self.nextPage = nextPage }
}

/// `x/space/bangumi/follow/list` `data`.
struct PGCFollowListDTO: Decodable {
    struct Item: Decodable {
        struct NewEp: Decodable { let index_show: String? }
        let season_id: FlexInt?
        let season_type: FlexInt?
        let title: String?
        let translated_title: String?
        let summary: String?
        let cover: String?
        let badge_info: PGCBadgeInfo?
        let new_ep: NewEp?
        let follow_status: FlexInt?
        let progress: String?
    }
    let list: LossyArray<Item>?
    let total: FlexInt?

    func page(requested pn: Int, pageSize: Int) -> PGCFollowPage {
        let raw = list?.elements ?? []
        let items: [PGCFollowItem] = raw.compactMap { i in
            guard let id = i.season_id?.value, let title = PGCDecode.nonEmpty(i.translated_title) ?? i.title else { return nil }
            let card = PGCSeasonCard(seasonID: id, title: title, cover: BiliFormat.imageURL(i.cover),
                                     badge: PGCDecode.badge(i.badge_info), subtitle: PGCDecode.nonEmpty(i.summary),
                                     progressText: PGCDecode.nonEmpty(i.new_ep?.index_show), seasonType: i.season_type?.value)
            return PGCFollowItem(card: card, status: i.follow_status?.value.flatMap(PGCFollowStatus.init(rawValue:)),
                                 watchProgress: PGCDecode.nonEmpty(i.progress))
        }
        let total = total?.value ?? items.count
        let more = !raw.isEmpty && pn * pageSize < total
        return PGCFollowPage(items: items, total: total, nextPage: more ? pn + 1 : nil)
    }
}

extension BiliClient {
    /// A user's 追番 or 追剧 list, in the site's order; `status` nil = all. `mid` is the logged-in user's
    /// (from ``nav()``); other users' lists answer 53013 unless they made them public.
    public func pgcFollowList(mid: Int, kind: PGCFollowKind, status: PGCFollowStatus? = nil,
                              page: Int = 1, pageSize: Int = 24) async throws -> PGCFollowPage {
        try await get(PGCFollowListDTO.self, "https://api.bilibili.com/x/space/bangumi/follow/list", query: [
            "vmid": String(mid), "type": String(kind.rawValue), "follow_status": String(status?.rawValue ?? 0),
            "pn": String(page), "ps": String(pageSize), "playform": "web",
        ]).page(requested: page, pageSize: pageSize)
    }

    /// 追番 / 取消追番 (`pgc/web/follow/add` / `del`). Unverified: never sent.
    public func pgcSetFollow(seasonID: Int, _ on: Bool) async throws {
        try await postAction("https://api.bilibili.com/pgc/web/follow/\(on ? "add" : "del")",
                             form: ["season_id": String(seasonID)])
    }

    /// Moves a followed season to 想看 / 在看 / 看过 (`pgc/web/follow/status/update`). Unverified: never sent.
    public func pgcSetFollowStatus(seasonID: Int, _ status: PGCFollowStatus) async throws {
        try await postAction("https://api.bilibili.com/pgc/web/follow/status/update",
                             form: ["season_id": String(seasonID), "status": String(status.rawValue)])
    }
}

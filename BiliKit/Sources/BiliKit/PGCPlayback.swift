import Foundation

// Playing PGC episodes: why an episode can't be played here, the playurl that says so, and
// progress reporting.
//
// Answers of `pgc/player/web/playurl` seen 2026-12-02 (anonymous, outside mainland China):
// - free episode: code 0, `result` with DASH (≤480P when logged out), `is_preview: 0`, `status: 2`;
// - 大会员 episode: code 0, `is_preview: 1`, `status: 13`, a 6-minute MP4 preview in `durl`, no DASH;
// - region-locked: code 6002003 "抱歉您所在地区不可观看！" (older docs: -10403);
// - unpublished or unknown episode: code -404 "啥都木有".

/// Why an episode can't be played in this app. ``message`` is the Chinese text for the UI.
public enum PGCPlaybackError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Not licensed for the user's region.
    case regionLocked
    /// 大会员 content; without membership only a preview is offered.
    case membershipRequired
    /// Sold content (单片付费 / 用券) not bought by this account.
    case paymentRequired
    /// Encrypted (DRM) streams, which this app doesn't play.
    case drmProtected
    /// Announced but not out yet; `releaseText` is e.g. "12月09日10:00上映".
    case notYetPublished(releaseText: String?)

    public var message: String {
        switch self {
        case .regionLocked: "抱歉，该内容在你所在的地区不可观看"
        case .membershipRequired: "该内容需要开通大会员后观看"
        case .paymentRequired: "该内容需要购买后观看"
        case .drmProtected: "该内容受版权保护（DRM），暂不支持播放"
        case let .notYetPublished(text): text.map { "尚未上线（\($0)）" } ?? "该内容尚未上线"
        }
    }

    public var description: String { message }

    /// A refusal from the PGC endpoints, or nil when the code means something else.
    init?(code: Int, message: String) {
        switch code {
        case 6002003: self = .regionLocked
        case -10403 where message.contains("地区"): self = .regionLocked
        case -10403 where message.contains("会员"): self = .membershipRequired
        default: return nil
        }
    }
}

/// The fields of a PGC playurl `result` that say whether the full episode is served.
struct PGCPlayProbe: Decodable {
    let is_preview: FlexBool?
    let is_drm: FlexBool?
    let status: FlexInt?

    var refusal: PGCPlaybackError? {
        if is_drm?.value == true { return .drmProtected }
        guard is_preview?.value == true else { return nil }
        return PGCAccess(status: status?.value ?? 0) == .membership ? .membershipRequired : .paymentRequired
    }
}

extension BiliClient {
    /// Streams of an episode (`pgc/player/web/playurl`: no WBI, payload under `result`). A refusal
    /// (region, 大会员, purchase, DRM) is thrown as ``PGCPlaybackError`` instead of returning a preview.
    public func pgcPlayURL(episodeID: Int) async throws -> PlayURLData {
        let data = try await getData("https://api.bilibili.com/pgc/player/web/playurl", query: [
            "ep_id": String(episodeID),
            "qn": String(Quality.uhd8K.rawValue),
            "fnval": String(FnVal.allDash.rawValue),
            "fnver": "0",
            "fourk": "1",
            "from_client": "BROWSER",
            "drm_tech_type": "2",
        ])
        return try Self.checkedPGCPlayURL(data, decoder: decoder)
    }

    static func checkedPGCPlayURL(_ data: Data, decoder: JSONDecoder) throws -> PlayURLData {
        let probe = try decoder.decode(Envelope<PGCPlayProbe>.self, from: data)
        guard probe.code == 0 else {
            let message = probe.message ?? ""
            if let reason = PGCPlaybackError(code: probe.code, message: message) { throw reason }
            throw BiliError.api(code: probe.code, message: message)
        }
        if let reason = probe.payload?.refusal { throw reason }
        return try decoder.decode(Envelope<PlayURLData>.self, from: data).unwrap()
    }

    /// Reports the playhead of an episode (`x/click-interface/web/heartbeat`, type 4 = 剧集) so it
    /// shows up in the user's history and 追番 progress. `seasonType` is the season's `season_type`.
    /// Unverified: never sent. The web player also WBI-signs a copy of the numbers as `w_*` query
    /// parameters; the documented form without them is used here.
    public func reportPGCProgress(aid: Int, cid: Int, episodeID: Int, seasonID: Int, seasonType: Int, seconds: Int) async throws {
        try await postAction("https://api.bilibili.com/x/click-interface/web/heartbeat", form: [
            "aid": String(aid), "cid": String(cid), "epid": String(episodeID), "sid": String(seasonID),
            "type": "4", "sub_type": String(seasonType), "dt": "2", "play_type": "0",
            "played_time": String(max(seconds, 0)),
        ])
    }
}

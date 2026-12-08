import BiliKit
import BTRCore
import Foundation

/// One entry point for the app and for `bili-play`: BV id → playurl → stream pick →
/// BTRCore session (sidx, HLS playlists, local proxy) → master playlist URL for AVPlayer.
public final class BiliPlayer: @unchecked Sendable {
    public let client: BiliClient
    public private(set) var session: BTRPlaybackSession
    public private(set) var settings: BTRSettings

    public struct Prepared: Sendable {
        public var masterURL: URL
        public var title: String
        public var duration: Double
        public var video: DashStream
        public var audio: [DashStream]
        /// URLs carry a `deadline`; re-prepare before it passes (PlayURLRefresher is P2 work).
        public var expires: Date?
        public var aid: Int = 0
        public var cid: Int = 0
        public var pageCount: Int = 1
        /// Every qn the DASH data offers (for an in-player quality menu), highest first.
        public var availableQualities: [Int] = []
    }

    /// Node speeds are remembered in the caches directory unless another `memory` (or nil) is given.
    public init(client: BiliClient, settings: BTRSettings = .defaults, memory: NodeMemory? = NodeMemory.inCaches()) {
        self.client = client
        self.settings = settings
        self.session = BTRPlaybackSession(settings: settings, memory: memory)
    }

    public func apply(_ settings: BTRSettings) async {
        self.settings = settings
        await session.apply(settings)
    }

    /// `startPosition`: where playback will start, when known (0 for the beginning, the resume point otherwise). The
    /// engine then starts that segment before AVPlayer asks for it; leave it nil when the start is not known yet.
    public func prepare(bvid: String, page: Int = 1, selection: StreamSelection = StreamSelection(),
                        startPosition: Double? = nil) async throws -> Prepared {
        let (view, play) = try await client.fetchPlayURL(bvid: bvid, page: page)
        return try await prepare(view: view, play: play, page: page, selection: selection, startPosition: startPosition)
    }

    /// The second half of ``prepare(bvid:page:selection:startPosition:)``: view and playurl already fetched.
    func prepare(view: VideoView, play: PlayURLData, page: Int, selection: StreamSelection,
                 startPosition: Double? = nil) async throws -> Prepared {
        guard let dash = play.dash else { throw StreamSelection.SelectionError.noDash }
        let picked = try selection.pick(from: dash)
        let url = try await session.prepare(tracks: StreamSelection.tracks(picked), startPosition: startPosition)
        let duration = Double(play.timelength ?? 0) / 1000
        let cid = view.pages?.first { $0.page == page }?.cid ?? view.cid
        return Prepared(masterURL: url, title: view.title, duration: duration, video: picked.video,
                        audio: picked.audio, expires: picked.video.deadline,
                        aid: view.aid, cid: cid, pageCount: max(view.pages?.count ?? 1, 1),
                        availableQualities: Array(Set(dash.video.map(\.id))).sorted(by: >))
    }

    /// A bangumi / film episode (ep id), played like ``prepare(bvid:page:selection:)``. When the
    /// episode can't be played here (region, 大会员, purchase, DRM) this throws `PGCPlaybackError`,
    /// whose `message` is ready for the UI.
    public func prepare(epID: Int, selection: StreamSelection = StreamSelection(), startPosition: Double? = nil) async throws -> Prepared {
        let play = try await client.pgcPlayURL(episodeID: epID)
        let season = try await client.pgcSeason(episodeID: epID)
        return try await prepare(epID: epID, play: play, season: season, selection: selection, startPosition: startPosition)
    }

    /// Same as ``prepare(epID:selection:)`` for a caller that already loaded the season, which
    /// saves the season request (large for long series) at the start of playback.
    public func prepare(epID: Int, season: PGCSeason, selection: StreamSelection = StreamSelection(),
                        startPosition: Double? = nil) async throws -> Prepared {
        let play = try await client.pgcPlayURL(episodeID: epID)
        return try await prepare(epID: epID, play: play, season: season, selection: selection, startPosition: startPosition)
    }

    /// The second half of ``prepare(epID:selection:)``: streams and season already fetched.
    public func prepare(epID: Int, play: PlayURLData, season: PGCSeason, selection: StreamSelection,
                 startPosition: Double? = nil) async throws -> Prepared {
        guard let dash = play.dash else { throw StreamSelection.SelectionError.noDash }
        let picked = try selection.pick(from: dash)
        let url = try await session.prepare(tracks: StreamSelection.tracks(picked), startPosition: startPosition)
        let episode = season.episode(id: epID)
        return Prepared(masterURL: url, title: episode.map { "\(season.title) \($0.displayTitle)" } ?? season.title,
                        duration: Double(play.timelength ?? 0) / 1000, video: picked.video, audio: picked.audio,
                        expires: picked.video.deadline, aid: episode?.aid ?? 0, cid: episode?.cid ?? 0,
                        availableQualities: Array(Set(dash.video.map(\.id))).sorted(by: >))
    }

    /// Feed AVPlayer's position so the proxy prefetches `bufferAheadSeconds` past the playhead.
    public func updatePlayback(position: Double, rate: Double) async {
        await session.proxy.updatePlayback(position: position, rate: rate)
    }

    public func stats() async -> ProxyStats { await session.proxy.stats() }

    public func stop() { session.proxy.stop() }
}

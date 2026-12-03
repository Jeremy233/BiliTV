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

    public init(client: BiliClient, settings: BTRSettings = .defaults) {
        self.client = client
        self.settings = settings
        self.session = BTRPlaybackSession(settings: settings)
    }

    public func apply(_ settings: BTRSettings) async {
        self.settings = settings
        await session.apply(settings)
    }

    public func prepare(bvid: String, page: Int = 1, selection: StreamSelection = StreamSelection()) async throws -> Prepared {
        let (view, play) = try await client.fetchPlayURL(bvid: bvid, page: page)
        guard let dash = play.dash else { throw StreamSelection.SelectionError.noDash }
        let picked = try selection.pick(from: dash)
        let url = try await session.prepare(tracks: StreamSelection.tracks(picked))
        let duration = Double(play.timelength ?? 0) / 1000
        let cid = view.pages?.first { $0.page == page }?.cid ?? view.cid
        return Prepared(masterURL: url, title: view.title, duration: duration, video: picked.video,
                        audio: picked.audio, expires: picked.video.deadline,
                        aid: view.aid, cid: cid, pageCount: max(view.pages?.count ?? 1, 1),
                        availableQualities: Array(Set(dash.video.map(\.id))).sorted(by: >))
    }

    /// Feed AVPlayer's position so the proxy prefetches `bufferAheadSeconds` past the playhead.
    public func updatePlayback(position: Double, rate: Double) async {
        await session.proxy.updatePlayback(position: position, rate: rate)
    }

    public func stats() async -> ProxyStats { await session.proxy.stats() }

    public func stop() { session.proxy.stop() }
}

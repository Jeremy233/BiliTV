import Foundation

// Priming the start (`prepare(tracks:startPosition:)`) is derived from BiliFast (GPL-3.0,
// https://github.com/KaiC5504/BiliFast, ripper_session.dart `prime`) — see THIRD_PARTY_NOTICES.md.

/// One DASH representation as the app hands it over (mapped from BiliKit's playurl model).
public struct DashTrack: Sendable {
    /// `iframe`: a low-resolution video stream used only for the scrubbing thumbnails
    /// (EXT-X-I-FRAME-STREAM-INF); never played or prefetched.
    public enum Kind: Sendable { case video, audio, iframe }
    public var id: String
    public var kind: Kind
    public var source: MediaSource
    public var codecs: String
    public var bandwidth: Int
    public var width = 0, height = 0
    public var frameRate: Double?
    public var dynamicRange: VideoDynamicRange = .sdr
    public var dolbyVision: DolbyVisionInfo?
    public var baseLayerCodecs: String?
    public var channels: Int? = 2
    /// Dolby Atmos (E-AC-3 JOC): advertised as `CHANNELS="16/JOC"`.
    public var isAtmos = false
    public var name: String?
    public var language: String?
    public var isDefault = false
    /// SegmentBase ranges from the manifest; located from the file head when nil.
    public var initRange: ByteRange?
    public var indexRange: ByteRange?

    public init(id: String, kind: Kind, source: MediaSource, codecs: String, bandwidth: Int) {
        self.id = id; self.kind = kind; self.source = source; self.codecs = codecs; self.bandwidth = bandwidth
    }
}

/// Glue: Downloader → sidx → HLS playlists → LocalProxy. Returns the master playlist URL to
/// hand to `AVPlayer(url:)`.
public final class BTRPlaybackSession: @unchecked Sendable {
    public let downloader: Downloader
    public let proxy: LocalProxy

    public init(downloader: Downloader = Downloader(), proxy: LocalProxy? = nil) {
        self.downloader = downloader
        self.proxy = proxy ?? LocalProxy(downloader: downloader)
    }

    /// From the user-facing settings (BTR defaults: mainland, auto threads, 45 s ahead, audio accelerated). Node
    /// speeds are remembered in the caches directory unless another `memory` (or nil) is given.
    public convenience init(settings: BTRSettings, transport: RangeTransport = URLSessionTransport(strategy: .perWorker),
                            memory: NodeMemory? = NodeMemory.inCaches()) {
        let s = settings.normalized()
        let downloader = Downloader(settings: s, transport: transport, memory: memory)
        self.init(downloader: downloader, proxy: LocalProxy(downloader: downloader, bufferAheadSeconds: s.bufferAheadSeconds))
    }

    /// Apply changed settings while playing.
    public func apply(_ settings: BTRSettings) async {
        let s = settings.normalized()
        await downloader.apply(s)
        proxy.bufferAheadSeconds = s.bufferAheadSeconds
    }

    struct Loaded: Sendable { var track: DashTrack; var initRange: ByteRange; var segments: [HLSSegment]; var total: Int? }

    /// Load every track's index (in parallel), publish playlists, return the master URL. With `startPosition`, the
    /// video segment playing there starts downloading at once, before AVPlayer asks for it (it joins the download
    /// when it does); pass it only when it is where playback really starts. Audio is left to the player: it reads one
    /// of the audio renditions, and which one is not known yet.
    public func prepare(tracks: [DashTrack], startPosition: Double? = nil) async throws -> URL {
        try await proxy.start()
        await proxy.removeAll()
        await downloader.newVideo()
        for t in tracks { await downloader.register(id: t.id, source: t.source, isAudio: t.kind == .audio) }
        let loaded = try await withThrowingTaskGroup(of: Loaded.self) { g in
            for t in tracks { g.addTask { try await self.load(t) } }
            var out: [Loaded] = []
            for try await l in g { out.append(l) }
            return out
        }
        var videos: [HLSVideoRendition] = [], audios: [HLSAudioRendition] = [], iframes: [HLSVideoRendition] = []
        for l in tracks.compactMap({ t in loaded.first { $0.track.id == t.id } }) {
            let t = l.track
            switch t.kind {
            case .video:
                var v = HLSVideoRendition(id: t.id, codecs: t.codecs, bandwidth: t.bandwidth, width: t.width, height: t.height,
                                          frameRate: t.frameRate, dynamicRange: t.dynamicRange, dolbyVision: t.dolbyVision,
                                          baseLayerCodecs: t.baseLayerCodecs, initRange: l.initRange, segments: l.segments)
                v.dynamicRange = HLSGenerator.videoCodecAttributes(v).range
                videos.append(v)
                await proxy.setPlaylist(path: v.playlistURI, body: HLSGenerator.mediaPlaylist(v))
                await proxy.addResource(path: v.mediaURI, ProxyResource(
                    source: DownloaderByteSource(downloader: downloader, id: t.id), contentType: "video/mp4",
                    totalLength: l.total, initRange: l.initRange, segments: l.segments))
            case .iframe:
                let v = HLSVideoRendition(id: t.id, codecs: t.codecs, bandwidth: t.bandwidth, width: t.width, height: t.height,
                                          initRange: l.initRange, segments: l.segments, playlistURI: "/iframe/\(t.id).m3u8")
                iframes.append(v)
                await proxy.setPlaylist(path: v.playlistURI, body: HLSGenerator.iFramePlaylist(v))
                await proxy.addResource(path: v.mediaURI, ProxyResource(
                    source: DownloaderByteSource(downloader: downloader, id: t.id), contentType: "video/mp4",
                    totalLength: l.total, initRange: l.initRange, segments: l.segments, prefetch: false))
            case .audio:
                let a = HLSAudioRendition(id: t.id, codecs: t.codecs, bandwidth: t.bandwidth, channels: t.channels, name: t.name,
                                          language: t.language, isDefault: t.isDefault, initRange: l.initRange, segments: l.segments)
                var atmos = a
                atmos.isAtmos = t.isAtmos
                audios.append(atmos)
                await proxy.setPlaylist(path: a.playlistURI, body: HLSGenerator.mediaPlaylist(a))
                await proxy.addResource(path: a.mediaURI, ProxyResource(
                    source: DownloaderByteSource(downloader: downloader, id: t.id), contentType: "audio/mp4",
                    totalLength: l.total, initRange: l.initRange, segments: l.segments))
            }
        }
        await proxy.setPlaylist(path: "/master.m3u8", body: HLSGenerator.masterPlaylist(videos: videos, audios: audios, iframes: iframes))
        if let start = startPosition {
            for l in loaded where l.track.kind == .video && !l.segments.isEmpty {
                // The segment playing at `start`: the last one starting at or before it.
                var at = 0, t = 0.0
                for (i, s) in l.segments.enumerated() { if t <= start { at = i }; t += s.duration }
                await downloader.prime(id: l.track.id, range: l.segments[at].range)
            }
        }
        // Closed while this was under way (the player left during loading): the proxy has stopped.
        try Task.checkCancellation()
        guard let master = proxy.url(for: "/master.m3u8") else { throw TransferFailure(.cancelled, "the proxy stopped") }
        return master
    }

    func load(_ t: DashTrack) async throws -> Loaded {
        var initRange = t.initRange, indexRange = t.indexRange
        var head: FetchResult
        if let ir = indexRange {
            // BTR fetches init + index as one small request.
            head = try await downloader.fetchMeta(id: t.id, range: ByteRange(start: 0, end: ir.end))
        } else {
            head = try await downloader.fetchMeta(id: t.id, range: ByteRange(start: 0, end: 64 * 1024 - 1))
            guard let layout = SIDXParser.locateLayout(head: head.data) else { throw TransferFailure(.invalid, "no sidx in head of \(t.id)") }
            initRange = initRange ?? layout.initRange
            indexRange = layout.indexRange
            if layout.indexRange.end >= head.data.count {
                let rest = try await downloader.fetchMeta(id: t.id, range: ByteRange(start: head.data.count, end: layout.indexRange.end))
                head = FetchResult(data: head.data + rest.data, total: head.total ?? rest.total, hosts: head.hosts, pieceCount: 2, fromCache: false)
            }
        }
        guard let ir = indexRange, ir.end < head.data.count,
              let sidx = SIDXParser.parse(head.data.subdata(in: ir.start..<(ir.end + 1)), absoluteStart: ir.start) else {
            throw TransferFailure(.invalid, "sidx parse failed for \(t.id)")
        }
        let initR = initRange ?? ByteRange(start: 0, end: ir.start - 1)
        var track = t
        if track.kind == .video, initR.end < head.data.count {
            let initData = head.data.prefix(initR.end + 1)
            // The API reports the same codec for HDR真彩 and 杜比视界: read the real transfer function…
            if let range = VideoRangeProbe.dynamicRange(initSegment: initData) { track.dynamicRange = range }
            // …and the Dolby Vision profile/level from the init segment.
            if track.dolbyVision == nil, let dv = DolbyVisionConfig.parse(initSegment: initData) {
                track.dolbyVision = dv
                if track.baseLayerCodecs == nil, !track.codecs.hasPrefix("dv") { track.baseLayerCodecs = track.codecs }
            }
        }
        return Loaded(track: track, initRange: initR, segments: [HLSSegment](sidx: sidx), total: head.total)
    }
}

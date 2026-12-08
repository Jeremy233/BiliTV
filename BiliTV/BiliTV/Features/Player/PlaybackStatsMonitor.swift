import AVFoundation
import CoreMedia
import Combine

/// Polls the current `AVPlayerItem` once a second and publishes human-readable stats, while someone
/// reads them: the overlay when it is shown and, in debug builds, the console.
@MainActor
final class PlaybackStatsMonitor: ObservableObject {
    struct Stats: Equatable {
        var requested = "—"
        var btr = "—"
        var frameRate = "—"
        var resolution = "—"
        var videoRange = "—"
        var codec = "—"
        /// Audio actually playing, e.g. "ec-3 6ch", "fLaC 2ch", "aac 2ch".
        var audio = "—"
        var indicatedBitrate = "—"
        var observedBitrate = "—"
        var stalls = 0
        var droppedFrames = 0
        var bufferAhead = "—"
        var displayCriteria = "—"
        var status = "—"
    }

    @Published private(set) var stats = Stats()

    /// The overlay is on screen. While it is not, a release build polls nothing: the access log, the
    /// tracks and a publish every second were all paid for a hidden view.
    var isShown = false {
        didSet { if isShown != oldValue { updatePolling() } }
    }

    private var wantsPolling: Bool {
        #if DEBUG
        true    // the `[Player]` console line and the A/B metrics
        #else
        isShown
        #endif
    }

    private weak var player: AVPlayer?
    private var pollTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var notifiedStalls = 0
    private var variants: [AVAssetVariant] = []
    private var trackRange: (range: String, codec: String)?
    /// Stream's nominal frame rate (from the video track), loaded once.
    private var nominalFPS: Float?

    func attach(to player: AVPlayer, requested: VideoQuality, sourceURL: URL, btrEnabled: Bool) {
        detach()
        self.player = player
        stats = Stats()
        ticks = 0; firstPlayTick = nil; stallSeconds = 0
        stats.requested = requested.label
        stats.btr = btrEnabled ? "on" : "off (pass-through)"
        notifiedStalls = 0

        observers.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.notifiedStalls += 1 }
        })

        if let asset = player.currentItem?.asset as? AVURLAsset {
            Task { [weak self] in
                let variants = (try? await asset.load(.variants)) ?? []
                self?.variants = variants
                if let criteria = try? await asset.load(.preferredDisplayCriteria) {
                    self?.stats.displayCriteria = Self.describe(criteria)
                }
            }
        }

        updatePolling()
    }

    private func updatePolling() {
        guard player != nil, wantsPolling else {
            pollTask?.cancel()
            pollTask = nil
            return
        }
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func detach() {
        pollTask?.cancel()
        pollTask = nil
        player = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        variants = []
        trackRange = nil
        nominalFPS = nil
    }

    private func refresh() async {
        guard let player, let item = player.currentItem else { return }
        var s = stats

        let size = item.presentationSize
        s.resolution = size == .zero ? "—" : "\(Int(size.width))×\(Int(size.height))"

        // Frame rate: what is being displayed now (currentVideoFrameRate) and the stream's own rate.
        if let track = item.tracks.first(where: { $0.assetTrack?.mediaType == .video }) {
            if nominalFPS == nil, let at = track.assetTrack {
                nominalFPS = try? await at.load(.nominalFrameRate)
            }
            let now = track.currentVideoFrameRate
            let nominal = nominalFPS.flatMap { $0 > 0 ? $0 : nil }
            switch (now > 0, nominal) {
            case (true, let n?): s.frameRate = String(format: "%.1f fps (stream %.0f)", now, n)
            case (true, nil): s.frameRate = String(format: "%.1f fps", now)
            case (false, let n?): s.frameRate = String(format: "— (stream %.0f)", n)
            default: s.frameRate = "—"
            }
        }

        let events = item.accessLog()?.events ?? []
        let event = events.last
        if let event {
            s.indicatedBitrate = Self.mbps(event.indicatedBitrate)
            s.observedBitrate = Self.mbps(event.observedBitrate)
            s.droppedFrames = max(0, event.numberOfDroppedVideoFrames)
        }
        let loggedStalls = events.reduce(0) { $0 + max(0, $1.numberOfStalls) }
        s.stalls = max(loggedStalls, notifiedStalls)

        if let range = item.loadedTimeRanges.first?.timeRangeValue {
            let ahead = CMTimeGetSeconds(CMTimeRangeGetEnd(range)) - CMTimeGetSeconds(item.currentTime())
            s.bufferAhead = String(format: "%.1f s", max(0, ahead))
        }

        // Video range: prefer the matching HLS variant (by indicated bitrate), else the track format.
        if let variant = matchingVariant(indicated: event?.indicatedBitrate),
           let attrs = variant.videoAttributes {
            s.videoRange = Self.describe(attrs.videoRange, codecs: attrs.codecTypes)
            s.codec = attrs.codecTypes.map(Self.fourCC).joined(separator: ", ")
        } else {
            if trackRange == nil { trackRange = await Self.rangeFromTracks(item) }
            if let trackRange { s.videoRange = trackRange.range; s.codec = trackRange.codec }
        }

        if let a = await Self.audioFromTracks(item) { s.audio = a }

        switch player.timeControlStatus {
        case .playing: s.status = "playing"
        case .paused: s.status = item.status == .failed ? "failed: \(item.error?.localizedDescription ?? "?")" : "paused"
        case .waitingToPlayAtSpecifiedRate: s.status = "buffering (\(player.reasonForWaitingToPlay?.rawValue ?? "?"))"
        @unknown default: s.status = "?"
        }

        #if DEBUG
        ticks += 1
        // A/B metrics: time to first playing, and seconds spent waiting after that.
        if firstPlayTick == nil, player.timeControlStatus == .playing { firstPlayTick = ticks }
        else if firstPlayTick != nil, player.timeControlStatus == .waitingToPlayAtSpecifiedRate { stallSeconds += 1 }
        if ticks % 5 == 0 {
            print("[Player] start=\(firstPlayTick.map { "\($0)s" } ?? "-") stallTime=\(stallSeconds)s t=\(Int(item.currentTime().seconds)) \(s.status) buf=\(s.bufferAhead) \(s.resolution) \(s.videoRange) \(s.codec) audio=\(s.audio) ind=\(s.indicatedBitrate) obs=\(s.observedBitrate) stalls=\(s.stalls) dropped=\(s.droppedFrames) fps=\(s.frameRate) btr=\(s.btr)")
        }
        #endif
        if s != stats { stats = s }
    }
    private var ticks = 0
    private var firstPlayTick: Int?
    private var stallSeconds = 0

    private func matchingVariant(indicated: Double?) -> AVAssetVariant? {
        guard let indicated, indicated > 0, !variants.isEmpty else { return nil }
        return variants.min {
            abs(($0.peakBitRate ?? $0.averageBitRate ?? 0) - indicated) <
            abs(($1.peakBitRate ?? $1.averageBitRate ?? 0) - indicated)
        }
    }

    /// Codec and channel count of the enabled audio track.
    private static func audioFromTracks(_ item: AVPlayerItem) async -> String? {
        for track in item.tracks where track.isEnabled {
            guard let assetTrack = track.assetTrack, assetTrack.mediaType == .audio,
                  let descs = try? await assetTrack.load(.formatDescriptions), let desc = descs.first else { continue }
            let codec = fourCC(CMFormatDescriptionGetMediaSubType(desc))
            let ch = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee.mChannelsPerFrame ?? 0
            return ch > 0 ? "\(codec) \(ch)ch" : codec
        }
        return nil
    }

    private static func rangeFromTracks(_ item: AVPlayerItem) async -> (String, String)? {
        for track in item.tracks {
            guard let assetTrack = track.assetTrack, assetTrack.mediaType == .video,
                  let descs = try? await assetTrack.load(.formatDescriptions),
                  let desc = descs.first else { continue }
            let codec = CMFormatDescriptionGetMediaSubType(desc)
            let transfer = CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            let range: String
            if [fourCC("dvh1"), fourCC("dvhe"), fourCC("dva1"), fourCC("dvav")].contains(codec) {
                range = "Dolby Vision"
            } else if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
                range = "HDR10 (PQ)"
            } else if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
                range = "HLG"
            } else {
                range = "SDR"
            }
            return (range, fourCC(codec))
        }
        return nil
    }

    // MARK: - Formatting

    private static func describe(_ range: AVVideoRange?, codecs: [CMVideoCodecType]) -> String {
        let isDV = codecs.contains { [fourCC("dvh1"), fourCC("dvhe"), fourCC("dva1"), fourCC("dvav")].contains($0) }
        switch range {
        case .pq?: return isDV ? "Dolby Vision (PQ)" : "HDR10 (PQ)"
        case .hlg?: return isDV ? "Dolby Vision (HLG)" : "HLG"
        case .sdr?: return "SDR"
        case let other?: return other.rawValue
        case nil: return isDV ? "Dolby Vision" : "unknown"
        }
    }

    private static func describe(_ criteria: AVDisplayCriteria) -> String {
        // AVDisplayCriteria is opaque (no public getters); AVKit applies it when Match Content is on.
        _ = criteria
        return "present (auto-applied)"
    }

    private static func mbps(_ bps: Double) -> String {
        bps > 0 ? String(format: "%.1f Mbps", bps / 1_000_000) : "—"
    }

    nonisolated static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "\(code)"
    }

    nonisolated static func fourCC(_ string: String) -> FourCharCode {
        string.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }
}

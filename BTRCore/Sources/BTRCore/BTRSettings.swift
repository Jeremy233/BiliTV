import Foundation

// Ported from Bilibili-thread-ripper (MIT, © 2026 Bilibili-thread-ripper contributors),
// https://github.com/MrTangLuyao/Bilibili-thread-ripper — see THIRD-PARTY-NOTICES.md.
//
// The user-facing settings, mirroring BTR's `DEFAULTS` (src/bridge.js) and `normalizeSettings`
// (src/range-core.js) where they mean something for a tvOS proxy. Left out as web-only:
// enabled, liveEnabled, episodeEnabled, blockInternational, takeover, theme, floatingButton*,
// guideDone and secondaryBuffer (the MSE second-level buffer; here the RangeCache plays that role).

public struct BTRSettings: Codable, Hashable, Sendable {
    /// BTR's thread choices.
    public static let threadOptions = [4, 8, 16, 32, 64, 128]
    /// 全接管预缓冲时长 choices, in seconds.
    public static let bufferAheadOptions: [Double] = [30, 45, 90, 180]
    /// 自动清晰度的最高档 choices (qn); 0 = no limit.
    public static let autoQualityOptions = [0, 32, 64, 80, 116, 120]
    /// Memory kept per video so seeking back is not downloaded again (BTR 2026.12.1.1 compat mode).
    public static let defaultMemoryLimitBytes = 256 * 1024 * 1024

    /// CDN node list: BTR default is mainland.
    public var mode: CDNMode = .mainland
    /// Custom-mode hosts (Bilibili media hosts only, at most 32).
    public var customHosts: [String] = []
    /// Fixed thread count when `autoConcurrency` is off.
    public var concurrency = 8
    /// 自动线程数: 8 → 64 on demand.
    public var autoConcurrency = true
    /// How far ahead of the playhead (or the last requested segment) the proxy prefetches.
    public var bufferAheadSeconds: Double = 45
    /// 音频加速: off → audio ranges go as one piece over one connection; only video is sped up.
    public var audioAcceleration = true
    /// Highest qn the app's automatic quality may pick; 0 = no limit. Read by the app, not by BTRCore.
    public var autoQualityMax = 0
    /// Byte cap of the per-video memory (RangeCache). Not a BTR setting: 256 MB is BTR's constant;
    /// lower it on memory pressure.
    public var memoryLimitBytes = BTRSettings.defaultMemoryLimitBytes
    /// BiliTV A/B switch. Off = plain pass-through like a normal player: each player range is one
    /// HTTP request to Bilibili's own base URL (backups only on failure), no host swapping,
    /// splitting, hedging or prefetch. See `DownloaderSettings.passthrough`.
    public var acceleration = true

    public init() {}

    public static let defaults = BTRSettings()

    /// BTR's normalization: out-of-range values fall back to the defaults.
    public func normalized() -> BTRSettings {
        var s = self
        if !Self.threadOptions.contains(s.concurrency) { s.concurrency = 8 }
        if !Self.bufferAheadOptions.contains(s.bufferAheadSeconds) { s.bufferAheadSeconds = 45 }
        if !Self.autoQualityOptions.contains(s.autoQualityMax) { s.autoQualityMax = 0 }
        var seen = Set<String>()
        s.customHosts = s.customHosts.map(RangeCore.normalizeCdnHost).filter { !$0.isEmpty && seen.insert($0).inserted }
        s.customHosts = Array(s.customHosts.prefix(32))
        s.memoryLimitBytes = max(0, s.memoryLimitBytes)
        return s
    }

    /// Lenient decoding: missing keys take the defaults (settings stored by an older build).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BTRSettings()
        mode = (try? c.decode(CDNMode.self, forKey: .mode)) ?? d.mode
        customHosts = (try? c.decode([String].self, forKey: .customHosts)) ?? d.customHosts
        concurrency = (try? c.decode(Int.self, forKey: .concurrency)) ?? d.concurrency
        autoConcurrency = (try? c.decode(Bool.self, forKey: .autoConcurrency)) ?? d.autoConcurrency
        bufferAheadSeconds = (try? c.decode(Double.self, forKey: .bufferAheadSeconds)) ?? d.bufferAheadSeconds
        audioAcceleration = (try? c.decode(Bool.self, forKey: .audioAcceleration)) ?? d.audioAcceleration
        autoQualityMax = (try? c.decode(Int.self, forKey: .autoQualityMax)) ?? d.autoQualityMax
        memoryLimitBytes = (try? c.decode(Int.self, forKey: .memoryLimitBytes)) ?? d.memoryLimitBytes
        acceleration = (try? c.decode(Bool.self, forKey: .acceleration)) ?? d.acceleration
        self = normalized()
    }

    /// Apply to downloader settings (keeps transport-level fields such as timeouts and headers).
    public func apply(to d: inout DownloaderSettings) {
        let s = normalized()
        d.mode = s.mode
        d.customHosts = s.customHosts
        d.concurrency = s.concurrency
        d.autoConcurrency = s.autoConcurrency
        d.audioAcceleration = s.audioAcceleration
        d.cacheBytes = s.memoryLimitBytes
        d.passthrough = !s.acceleration
    }

    public var downloaderSettings: DownloaderSettings {
        var d = DownloaderSettings()
        apply(to: &d)
        return d
    }
}

#if DEBUG
import Foundation
import BiliKit
import BTRCore

/// Debug-only bandwidth probe (`-probe BVxxxx [-qn 126]` launch argument). Measures raw CDN
/// throughput from the device itself: one connection per returned host, then N parallel
/// connections on the best host through each BTRCore transport. Prints hosts only, never URLs.
enum NetProbe {
    static func run(bvid: String, qn: Int, client: BiliClient) async {
        func log(_ s: String) { print("[Probe] \(s)") }
        do {
            let (_, play) = try await client.fetchPlayURL(bvid: bvid)
            guard let dash = play.dash else { return log("no dash") }
            let videos = dash.video.filter { $0.id == qn }
            guard let v = videos.first(where: { $0.codecs.hasPrefix("hvc") || $0.codecs.hasPrefix("hev") || $0.codecs.hasPrefix("dv") }) ?? videos.first
            else { return log("qn \(qn) not offered") }
            log("stream qn=\(v.id) \(v.codecs) \(v.bandwidth / 1000) kbps")
            var seen = Set<String>()
            let urls = ([v.baseURL] + v.backupURLs).filter { seen.insert(CDN.host(of: $0)).inserted }
            var best: (URL, Double)?
            for u in urls {
                let r = await measure([u], connections: 1, seconds: 6, transport: URLSessionTransport(strategy: .perWorker))
                log(String(format: "1 conn  %@: %.2f MB/s (ttfb %.0f ms)", CDN.host(of: u), r.mbps, r.ttfbMs))
                if r.mbps > (best?.1 ?? -1) { best = (u, r.mbps) }
            }
            guard let (top, _) = best else { return }
            for n in [4, 8, 16] {
                let a = await measure([top], connections: n, seconds: 8, transport: URLSessionTransport(strategy: .perWorker))
                log(String(format: "%2d conn urlsession-perWorker %@: %.2f MB/s", n, CDN.host(of: top), a.mbps))
                let b = await measure([top], connections: n, seconds: 8, transport: NWHTTP1Transport())
                log(String(format: "%2d conn nw-http1          %@: %.2f MB/s", n, CDN.host(of: top), b.mbps))
            }
            let all = await measure(urls, connections: 8, seconds: 8, transport: URLSessionTransport(strategy: .perWorker))
            log(String(format: " 8 conn spread over %d hosts: %.2f MB/s", urls.count, all.mbps))
            log("done")
        } catch {
            log("failed: \(error)")
        }
    }

    /// `connections` workers each loop 1 MiB ranges (distinct offsets) for `seconds`.
    static func measure(_ urls: [URL], connections: Int, seconds: Double, transport: RangeTransport) async -> (mbps: Double, ttfbMs: Double) {
        final class Acc: @unchecked Sendable {
            let lock = NSLock(); var bytes = 0; var ttfb: Double?
            func add(_ n: Int) { lock.lock(); bytes += n; lock.unlock() }
            func first(_ ms: Double) { lock.lock(); if ttfb == nil { ttfb = ms }; lock.unlock() }
        }
        let acc = Acc()
        let start = systemMilliseconds()
        let end = start + seconds * 1000
        await withTaskGroup(of: Void.self) { g in
            for w in 0..<connections {
                g.addTask {
                    var offset = 4 * 1024 * 1024 + w * 1024 * 1024
                    let url = urls[w % urls.count]
                    while systemMilliseconds() < end {
                        let rec = ByteRecorder()
                        let req = TransportRequest(url: url, range: ByteRange(start: offset, end: offset + 1024 * 1024 - 1),
                                                   worker: w, headers: defaultBilibiliHeaders)
                        let t0 = systemMilliseconds()
                        let fetch = Task { try await transport.fetch(req, into: rec) }
                        let guardTask = Task { try? await Task.sleep(nanoseconds: UInt64(max(0, end - t0) * 1e6)); fetch.cancel() }
                        _ = try? await fetch.value
                        guardTask.cancel()
                        if rec.count > 0 { acc.first(rec.lastProgressAt - t0) }
                        acc.add(rec.count)
                        offset += connections * 1024 * 1024
                    }
                }
            }
        }
        transport.invalidate()
        let elapsed = max(1, systemMilliseconds() - start)
        return (Double(acc.bytes) * 1000 / elapsed / 1_048_576, acc.ttfb ?? -1)
    }
}
#endif

import Foundation
import Network

// Jump detection (`ProxyState.plan`) is derived from BiliFast (GPL-3.0, https://github.com/KaiC5504/BiliFast,
// ripper_session.dart `_isSeek`) — see THIRD_PARTY_NOTICES.md.
//
// HTTP/1.1 server on 127.0.0.1:<random>. AVPlayer fetches playlists and byte ranges from it;
// media ranges are answered by a `ByteSource` (the BTR Downloader in the app, a file in tests).
//
// Priorities: a request AVPlayer is blocked on is urgent; the first `startupSegments` segments of
// a session (start or seek) are startup; after each segment request, every following sidx segment
// that starts within `bufferAheadSeconds` (BTR 预缓冲时长, default 45 s) of the playhead — or of the
// requested segment when the app reports no playhead — is prefetched at normal priority. When the
// sidx durations are unknown, the next `fallbackPrefetchSegments` segments are prefetched instead. A prefetch that AVPlayer then asks for is
// joined (not re-downloaded) and promoted to urgent by the Downloader.

/// Where the bytes of a proxied media file come from.
public protocol ByteSource: Sendable {
    /// Read `range`, delivering bytes in order. `total` is the file length when known.
    func read(_ range: ByteRange, priority: RequestPriority, deadline: Double?,
              onChunk: @escaping @Sendable (_ data: Data, _ total: Int?) async throws -> Void) async throws
    /// Warm the cache for `range` (best effort).
    func prefetch(_ range: ByteRange) async
    /// Of this file playback now needs `keep`: the segment just asked for and the prefetch window after it. Sent
    /// with every segment request; after a jump, downloads nobody reads outside it can stop.
    func retarget(_ keep: ByteRange) async
}

extension ByteSource {
    public func retarget(_ keep: ByteRange) async {}
}

/// Bytes from the BTR Downloader.
public struct DownloaderByteSource: ByteSource {
    public let downloader: Downloader
    public let id: String
    public init(downloader: Downloader, id: String) { self.downloader = downloader; self.id = id }

    public func read(_ range: ByteRange, priority: RequestPriority, deadline: Double?,
                     onChunk: @escaping @Sendable (Data, Int?) async throws -> Void) async throws {
        final class Failure: @unchecked Sendable { var error: Error? }
        let failure = Failure()
        _ = try await downloader.fetch(id: id, range: range, priority: priority, deadline: deadline) { _, data, total in
            guard failure.error == nil else { return }
            do { try await onChunk(data, total) } catch { failure.error = error }
        }
        if let e = failure.error { throw e }
    }

    public func prefetch(_ range: ByteRange) async { await downloader.prefetch(id: id, range: range) }
    public func retarget(_ keep: ByteRange) async { await downloader.retarget(id: id, keep: keep) }
}

/// Bytes from a local file (tests, offline cache).
public struct FileByteSource: ByteSource {
    public let url: URL
    public let chunkSize: Int
    public init(url: URL, chunkSize: Int = 64 * 1024) { self.url = url; self.chunkSize = chunkSize }

    public func read(_ range: ByteRange, priority: RequestPriority, deadline: Double?,
                     onChunk: @escaping @Sendable (Data, Int?) async throws -> Void) async throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let total = Int(try handle.seekToEnd())
        guard range.end < total else { throw TransferFailure(.http(416), "range beyond file") }
        try handle.seek(toOffset: UInt64(range.start))
        var remaining = range.length
        while remaining > 0 {
            let d = handle.readData(ofLength: min(chunkSize, remaining))
            guard !d.isEmpty else { throw TransferFailure(.invalid, "short read") }
            remaining -= d.count
            try await onChunk(d, total)
        }
    }

    public func prefetch(_ range: ByteRange) async {}
}

/// A media file served by the proxy.
public struct ProxyResource: Sendable {
    public var source: ByteSource
    public var contentType: String
    public var totalLength: Int?
    public var initRange: ByteRange?
    /// Media segments in file order (from sidx), used for priority / prefetch / deadlines.
    public var segments: [HLSSegment]
    /// Rewrite hev1→hvc1 / dvhe→dvh1 in the init segment.
    public var patchInitSegment: Bool
    /// Prefetch the following segments after a request (off for the scrubbing-thumbnail stream).
    public var prefetch: Bool

    public init(source: ByteSource, contentType: String = "video/mp4", totalLength: Int? = nil, initRange: ByteRange? = nil,
                segments: [HLSSegment] = [], patchInitSegment: Bool = true, prefetch: Bool = true) {
        self.source = source; self.contentType = contentType; self.totalLength = totalLength
        self.initRange = initRange; self.segments = segments; self.patchInitSegment = patchInitSegment
        self.prefetch = prefetch
    }
}

public struct ProxyStats: Sendable {
    public var requests: Int
    public var bytesServed: Int
    public var openClientConnections: Int
    public var lastSegment: [String: Int]
    /// Live downloader stats (speed, per-CDN status, active upstream connections).
    public var downloader: DownloaderStats?
}

struct HTTPRequest {
    var method: String
    var path: String
    var headers: [String: String]
    var keepAlive: Bool
}

public final class LocalProxy: @unchecked Sendable {
    public let startupSegments: Int
    /// Used only when segment durations are unknown.
    public let fallbackPrefetchSegments: Int
    private let settingsLock = NSLock()
    private var _bufferAheadSeconds: Double
    /// Seconds of media kept prefetched ahead (BTR `bufferAheadSeconds`). 0 disables prefetch.
    public var bufferAheadSeconds: Double {
        get { settingsLock.withLock { _bufferAheadSeconds } }
        set { settingsLock.withLock { _bufferAheadSeconds = max(0, newValue) } }
    }
    /// Called on a new session (first request / seek) so the Downloader can open with more threads.
    public var onNewSession: (@Sendable () async -> Void)?
    public var statsProvider: (@Sendable () async -> DownloaderStats)?

    private let queue = DispatchQueue(label: "btr.proxy")
    private var listener: NWListener?
    private let state = ProxyState()
    public private(set) var baseURL: URL?

    public init(bufferAheadSeconds: Double = BTRSettings.defaults.bufferAheadSeconds, fallbackPrefetchSegments: Int = 3,
                startupSegments: Int = 2) {
        _bufferAheadSeconds = max(0, bufferAheadSeconds)
        self.fallbackPrefetchSegments = fallbackPrefetchSegments
        self.startupSegments = startupSegments
    }

    public convenience init(downloader: Downloader, bufferAheadSeconds: Double = BTRSettings.defaults.bufferAheadSeconds,
                            fallbackPrefetchSegments: Int = 3, startupSegments: Int = 2) {
        self.init(bufferAheadSeconds: bufferAheadSeconds, fallbackPrefetchSegments: fallbackPrefetchSegments, startupSegments: startupSegments)
        onNewSession = { await downloader.newSession() }
        statsProvider = { await downloader.stats() }
    }

    /// Start listening on 127.0.0.1 with a random port; returns the base URL.
    @discardableResult
    public func start() async throws -> URL {
        if let baseURL { return baseURL }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        self.listener = listener
        final class Once: @unchecked Sendable { var done = false }
        let once = Once()
        let port: UInt16 = try await withCheckedThrowingContinuation { c in
            listener.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready: once.done = true; c.resume(returning: listener.port?.rawValue ?? 0)
                case let .failed(e): once.done = true; c.resume(throwing: e)
                case .cancelled: once.done = true; c.resume(throwing: TransferFailure(.cancelled, "listener cancelled"))
                default: break
                }
            }
            listener.start(queue: queue)
        }
        let url = URL(string: "http://127.0.0.1:\(port)")!
        baseURL = url
        return url
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        baseURL = nil
        Task { await state.closeAll() }
    }

    // MARK: Content

    public func setPlaylist(path: String, body: String) async { await state.setPlaylist(path, body) }
    public func addResource(path: String, _ resource: ProxyResource) async { await state.setResource(path, resource) }
    public func removeAll() async { await state.clear() }
    public func url(for path: String) -> URL? { baseURL.map { URL(string: path, relativeTo: $0)!.absoluteURL } }

    /// Current playhead, for deadlines. Call a few times a second (or on seek / rate change).
    public func updatePlayback(position: Double, rate: Double) async { await state.setPlayback(position: position, rate: rate) }

    public func stats() async -> ProxyStats {
        var s = await state.snapshot()
        s.downloader = await statsProvider?()
        return s
    }

    /// Live stats every `interval` seconds.
    public func statsStream(interval: Double = 1) -> AsyncStream<ProxyStats> {
        AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    continuation.yield(await self.stats())
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1e9))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Connections

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        Task {
            await state.opened(conn)
            await serve(conn)
            conn.cancel()
            await state.closed(conn)
        }
    }

    private func serve(_ conn: NWConnection) async {
        let client = ClientReader(conn)
        while let request = await client.nextRequest() {
            // AVPlayer hangs up on a segment it no longer wants (a seek, a switch): the handler is cancelled then,
            // which lets the Downloader stop or demote that download instead of finishing it at urgent priority.
            let handling = Task { await self.handle(request, conn) }
            client.onClose { handling.cancel() }
            let keep = await handling.value
            client.onClose(nil)
            if !keep || !request.keepAlive { return }
        }
    }

    static func parseRequest(_ head: Data) -> HTTPRequest? {
        let text = String(decoding: head, as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count >= 3 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let version = String(parts[2])
        let connection = headers["connection"]?.lowercased()
        let keepAlive = version == "HTTP/1.1" ? connection != "close" : connection == "keep-alive"
        let rawPath = String(parts[1])
        let path = URLComponents(string: rawPath)?.path ?? rawPath
        return HTTPRequest(method: String(parts[0]).uppercased(), path: path, headers: headers, keepAlive: keepAlive)
    }

    private func head(_ status: Int, _ reason: String, _ headers: [(String, String)], keepAlive: Bool) -> Data {
        var s = "HTTP/1.1 \(status) \(reason)\r\n"
        for (k, v) in headers { s += "\(k): \(v)\r\n" }
        s += "Connection: \(keepAlive ? "keep-alive" : "close")\r\nServer: BTRCore\r\n\r\n"
        return Data(s.utf8)
    }

    private func simple(_ conn: NWConnection, _ status: Int, _ reason: String, keepAlive: Bool) async -> Bool {
        let body = Data(reason.utf8)
        do {
            try await conn.sendAsync(head(status, reason, [("Content-Type", "text/plain"), ("Content-Length", "\(body.count)")], keepAlive: keepAlive) + body)
            return keepAlive
        } catch { return false }
    }

    /// Returns whether the connection may be kept.
    private func handle(_ req: HTTPRequest, _ conn: NWConnection) async -> Bool {
        guard req.method == "GET" || req.method == "HEAD" else { return await simple(conn, 405, "Method Not Allowed", keepAlive: req.keepAlive) }
        await state.countRequest()
        BTRLog.log("req \(req.method) \(req.path) \(req.headers["range"] ?? "")")
        if let playlist = await state.playlist(req.path) {
            let body = Data(playlist.utf8)
            do {
                try await conn.sendAsync(head(200, "OK", [("Content-Type", "application/vnd.apple.mpegurl"), ("Content-Length", "\(body.count)"),
                                                          ("Cache-Control", "no-cache")], keepAlive: req.keepAlive) + (req.method == "HEAD" ? Data() : body))
                return req.keepAlive
            } catch { return false }
        }
        if let kf = HLSGenerator.parseKeyframeURI(req.path), let resource = await state.resource(kf.mediaURI) {
            return await serveKeyframe(req, mediaURI: kf.mediaURI, index: kf.index, resource: resource, conn)
        }
        guard let resource = await state.resource(req.path) else {
            BTRLog.log("proxy 404 \(req.path)")
            return await simple(conn, 404, "Not Found", keepAlive: req.keepAlive)
        }
        return await serveMedia(req, path: req.path, resource: resource, conn)
    }

    /// Bytes read first for a keyframe (enough for the moof and most keyframes of a 360p stream).
    static let keyframeProbeBytes = 48 * 1024

    /// An I-frame playlist entry: fragment `index` of `mediaURI`, cut after its first sample.
    private func serveKeyframe(_ req: HTTPRequest, mediaURI: String, index: Int, resource: ProxyResource, _ conn: NWConnection) async -> Bool {
        guard resource.segments.indices.contains(index) else { return await simple(conn, 404, "Not Found", keepAlive: req.keepAlive) }
        let key = "\(mediaURI)#\(index)"
        let body: Data
        if let cached = await state.keyframe(key) {
            body = cached
        } else {
            let fragment = resource.segments[index].range
            final class Acc: @unchecked Sendable { var d = Data() }
            let acc = Acc()
            do {
                // The keyframe is usually the first 10–30 KB of a 100–250 KB fragment: read a
                // prefix, then only as much more as the moof says the first sample needs.
                let head = ByteRange(start: fragment.start, length: min(fragment.length, Self.keyframeProbeBytes))
                try await resource.source.read(head, priority: .urgent, deadline: nil) { d, _ in acc.d.append(d) }
                // Unreadable from the prefix (e.g. a moof bigger than the probe): read it all.
                let want = min(KeyframeTrimmer.keyframeLength(in: acc.d, fragmentOffset: fragment.start) ?? fragment.length, fragment.length)
                if want > acc.d.count {
                    try await resource.source.read(ByteRange(start: fragment.start + acc.d.count, end: fragment.start + want - 1),
                                                   priority: .urgent, deadline: nil) { d, _ in acc.d.append(d) }
                }
                let cut = want == fragment.length ? (KeyframeTrimmer.keyframeLength(in: acc.d, fragmentOffset: fragment.start) ?? want) : want
                body = acc.d.prefix(min(cut, acc.d.count))
            } catch {
                BTRLog.log("keyframe error \(key): \(error)")
                return await simple(conn, 502, "Bad Gateway", keepAlive: req.keepAlive)
            }
            await state.setKeyframe(key, body)
        }
        var slice = body
        var h = [("Content-Type", resource.contentType), ("Accept-Ranges", "bytes")]
        var status = (200, "OK")
        if let header = req.headers["range"], let r = RangeCore.parseRequestRange(header) {
            guard r.start < body.count else {
                _ = try? await conn.sendAsync(head(416, "Range Not Satisfiable", [("Content-Range", "bytes */\(body.count)"), ("Content-Length", "0")], keepAlive: req.keepAlive))
                return req.keepAlive
            }
            let end = min(r.end ?? body.count - 1, body.count - 1)
            slice = body.subdata(in: (body.startIndex + r.start)..<(body.startIndex + end + 1))
            h.append(("Content-Range", "bytes \(r.start)-\(end)/\(body.count)"))
            status = (206, "Partial Content")
        }
        h.append(("Content-Length", "\(slice.count)"))
        do {
            try await conn.sendAsync(head(status.0, status.1, h, keepAlive: req.keepAlive) + (req.method == "HEAD" ? Data() : slice))
            await state.served(slice.count)
            return req.keepAlive
        } catch { return false }
    }

    private func serveMedia(_ req: HTTPRequest, path: String, resource: ProxyResource, _ conn: NWConnection) async -> Bool {
        let total = resource.totalLength
        var range: ByteRange
        var partial = true
        if let header = req.headers["range"] {
            guard let r = RangeCore.parseRequestRange(header) else { return await simple(conn, 416, "Range Not Satisfiable", keepAlive: req.keepAlive) }
            if let total, r.start >= total {
                _ = try? await conn.sendAsync(head(416, "Range Not Satisfiable", [("Content-Range", "bytes */\(total)"), ("Content-Length", "0")], keepAlive: req.keepAlive))
                return req.keepAlive
            }
            var end = r.end ?? (total.map { $0 - 1 } ?? Self.openEndedFallback(start: r.start, segments: resource.segments))
            if let total { end = min(end, total - 1) }
            range = ByteRange(start: r.start, end: end)
        } else {
            guard let total, total > 0 else { return await simple(conn, 416, "Range Required", keepAlive: req.keepAlive) }
            range = ByteRange(start: 0, end: total - 1)
            partial = false
        }

        // Priority / deadline / prefetch from the sidx map.
        let segIndex = resource.segments.firstIndex { $0.range.contains(ByteRange(start: range.start, end: range.start)) }
        let plan = await state.plan(path: path, segment: segIndex, segments: resource.segments, startupSegments: startupSegments)
        if plan.newSession { await onNewSession?() }
        // The window moves with every request, not only on a jump: a read AVPlayer drops and asks again for later in
        // the film must not be judged against the window of the last jump.
        if let i = segIndex {
            await resource.source.retarget(Self.window(segments: resource.segments, from: i, bufferAheadSeconds: bufferAheadSeconds,
                                                       fallbackCount: fallbackPrefetchSegments))
        }

        if req.method == "HEAD" {
            var h = [("Content-Type", resource.contentType), ("Accept-Ranges", "bytes"), ("Content-Length", "\(range.length)")]
            if partial { h.append(("Content-Range", "bytes \(range.start)-\(range.end)/\(total.map(String.init) ?? "*")")) }
            do { try await conn.sendAsync(head(partial ? 206 : 200, partial ? "Partial Content" : "OK", h, keepAlive: req.keepAlive)) } catch { return false }
            return req.keepAlive
        }

        final class Writer: @unchecked Sendable {
            var headerSent = false
            var sent = 0
        }
        let writer = Writer()
        let requestStarted = Date()
        let contentType = resource.contentType
        let keepAlive = req.keepAlive
        let fixedRange = range, isPartial = partial
        let sendHeader: @Sendable (Int?) async throws -> Void = { [self] fileTotal in
            guard !writer.headerSent else { return }
            writer.headerSent = true
            var h = [("Content-Type", contentType), ("Accept-Ranges", "bytes"), ("Content-Length", "\(fixedRange.length)")]
            if isPartial { h.append(("Content-Range", "bytes \(fixedRange.start)-\(fixedRange.end)/\(fileTotal.map(String.init) ?? "*")")) }
            try await conn.sendAsync(self.head(isPartial ? 206 : 200, isPartial ? "Partial Content" : "OK", h, keepAlive: keepAlive))
        }
        let write: @Sendable (Data, Int?) async throws -> Void = { data, fileTotal in
            try await sendHeader(fileTotal ?? total)
            try await conn.sendAsync(data)
            writer.sent += data.count
        }

        do {
            // Answer at once: AVPlayer abandons a request with no response after ~5 s (-12889),
            // and the first bytes can take longer than that when a CDN node is slow.
            if let total { try await sendHeader(total) }
            var cursor = range.start
            // Init segment: fetch whole, patch the sample entry, serve the requested slice.
            if resource.patchInitSegment, let initRange = resource.initRange, range.start <= initRange.end, range.end >= initRange.start {
                let patched = try await state.patchedInit(path: path) {
                    final class Acc: @unchecked Sendable { var d = Data(); var total: Int? }
                    let acc = Acc()
                    try await resource.source.read(initRange, priority: .urgent, deadline: nil) { d, t in acc.d.append(d); acc.total = t }
                    return (InitSegmentPatcher.patch(acc.d).data, acc.total)
                }
                if range.start < initRange.start {
                    try await resource.source.read(ByteRange(start: range.start, end: initRange.start - 1), priority: .urgent, deadline: nil, onChunk: write)
                }
                let from = max(range.start, initRange.start), to = min(range.end, initRange.end)
                try await write(patched.data.subdata(in: (from - initRange.start)..<(to - initRange.start + 1)), patched.total)
                cursor = to + 1
            }
            if cursor <= range.end {
                // AVPlayer treats an error on a segment as fatal ("resource unavailable"), so as long
                // as it is still connected, retry downloader failures (resuming after the bytes
                // already sent) for up to `retryWindowSeconds` instead of answering 502.
                let bodyStart = cursor, sentBefore = writer.sent
                let began = Date()
                var attempt = 0
                while true {
                    let pos = bodyStart + (writer.sent - sentBefore)
                    if pos > range.end { break }
                    do {
                        try await resource.source.read(ByteRange(start: pos, end: range.end),
                                                       priority: attempt == 0 ? plan.priority : .urgent,
                                                       deadline: plan.deadline, onChunk: write)
                        break
                    } catch let f as TransferFailure where !f.isCancelled && f.status != 416
                                && Date().timeIntervalSince(began) < Self.retryWindowSeconds {
                        attempt += 1
                        BTRLog.log("proxy retry \(attempt) \(path) from \(pos): \(f)")
                        try await Task.sleep(nanoseconds: UInt64(min(2.0, 0.3 * Double(attempt)) * 1e9))
                    }
                }
            }
            await state.served(writer.sent)
            if range.length > 256 * 1024 {
                BTRLog.log(String(format: "served %@ %.1f MB in %.0f ms (%@)", path, Double(writer.sent) / 1_048_576,
                                  Date().timeIntervalSince(requestStarted) * 1000, "\(plan.priority)"))
            }
        } catch {
            BTRLog.log("proxy error \(path) bytes=\(range.start)-\(range.end) sent=\(writer.sent) headerSent=\(writer.headerSent): \(error)")
            if !writer.headerSent {
                let status = (error as? TransferFailure)?.status == 416 ? 416 : 502
                return await simple(conn, status, status == 416 ? "Range Not Satisfiable" : "Bad Gateway", keepAlive: req.keepAlive)
            }
            return false // mid-body failure: the only honest signal is closing the connection
        }

        // Keep `bufferAheadSeconds` prefetched ahead.
        if let i = segIndex, resource.prefetch {
            let indices = Self.prefetchIndices(segments: resource.segments, after: i, playhead: await state.playhead(),
                                               bufferAheadSeconds: bufferAheadSeconds, fallbackCount: fallbackPrefetchSegments)
            if !indices.isEmpty {
                let source = resource.source, segments = resource.segments
                // One task, in order: the downloader queues them in playback order (cached or
                // in-flight ranges are skipped there).
                Task { for j in indices { await source.prefetch(segments[j].range) } }
            }
        }
        return req.keepAlive
    }

    /// Segments to prefetch after segment `i` was requested: every later segment starting before
    /// `anchor + bufferAheadSeconds`, where anchor is the playhead when known, else segment `i`'s
    /// start. Falls back to the next `fallbackCount` segments when any duration is unknown (≤ 0).
    /// How long one request AVPlayer is waiting on is retried before the proxy gives up.
    public static let retryWindowSeconds: Double = 60

    public static func prefetchIndices(segments: [HLSSegment], after i: Int, playhead: Double?,
                                       bufferAheadSeconds: Double, fallbackCount: Int) -> [Int] {
        guard i >= 0, i + 1 < segments.count, bufferAheadSeconds > 0 else { return [] }
        guard segments.allSatisfy({ $0.duration > 0 && $0.duration.isFinite }) else {
            return Array((i + 1)..<min(segments.count, i + 1 + max(0, fallbackCount)))
        }
        var starts: [Double] = []
        starts.reserveCapacity(segments.count)
        var t = 0.0
        for s in segments { starts.append(t); t += s.duration }
        let anchor = playhead.flatMap { $0.isFinite ? $0 : nil } ?? starts[i]
        let horizon = anchor + bufferAheadSeconds
        return ((i + 1)..<segments.count).filter { starts[$0] < horizon }
    }

    /// What playback needs of the file around segment `i`: the segment before it (AVPlayer may still be reading it, as
    /// `plan` allows), the segment itself and the prefetch window after it.
    static func window(segments: [HLSSegment], from i: Int, bufferAheadSeconds: Double, fallbackCount: Int) -> ByteRange {
        let last = prefetchIndices(segments: segments, after: i, playhead: nil, bufferAheadSeconds: bufferAheadSeconds,
                                   fallbackCount: fallbackCount).last ?? i
        return ByteRange(start: segments[max(0, i - 1)].range.start, end: segments[last].range.end)
    }

    static func openEndedFallback(start: Int, segments: [HLSSegment]) -> Int {
        if let s = segments.first(where: { $0.range.end >= start }) { return max(start, s.range.end) }
        return start + 1024 * 1024 - 1
    }
}

/// Reads one client connection on its own, so the proxy hears at once when the client hangs up, even in the middle
/// of a response (a write would only fail on the next piece).
final class ClientReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var closed = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var closeHandler: (() -> Void)?

    init(_ conn: NWConnection) {
        Task {
            while let chunk = try? await conn.receiveChunk() {
                if !chunk.isEmpty { self.received(chunk) }
            }
            self.close()
        }
    }

    private func received(_ chunk: Data) {
        let w: CheckedContinuation<Void, Never>? = lock.withLock {
            buffer.append(chunk)
            let w = waiter; waiter = nil; return w
        }
        w?.resume()
    }

    private func close() {
        let (w, handler): (CheckedContinuation<Void, Never>?, (() -> Void)?) = lock.withLock {
            closed = true
            let w = waiter; waiter = nil
            return (w, closeHandler)
        }
        w?.resume()
        handler?()
    }

    /// Called once the client hangs up (at once if it already has); nil stops it.
    func onClose(_ handler: (() -> Void)?) {
        let now: Bool = lock.withLock { closeHandler = handler; return closed && handler != nil }
        if now { handler?() }
    }

    /// The next request head; nil once the client is gone or sent something that is not HTTP.
    func nextRequest() async -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        while true {
            let (head, done): (Data?, Bool) = lock.withLock {
                if let end = buffer.range(of: separator) {
                    let head = buffer[..<end.lowerBound]
                    buffer.removeSubrange(..<end.upperBound)
                    return (Data(head), false)
                }
                return (nil, closed || buffer.count > 32 * 1024)
            }
            if let head { return LocalProxy.parseRequest(head) }
            if done { return nil }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let ready: Bool = lock.withLock {
                    if closed || buffer.range(of: separator) != nil { return true }
                    waiter = c; return false
                }
                if ready { c.resume() }
            }
        }
    }
}

/// Mutable proxy state, isolated.
actor ProxyState {
    struct Plan { var priority: RequestPriority; var deadline: Double?; var newSession: Bool }

    private var playlists: [String: String] = [:]
    private var resources: [String: ProxyResource] = [:]
    private var patchedInits: [String: Task<(data: Data, total: Int?), Error>] = [:]
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var lastSegment: [String: Int] = [:]
    private var sessionServed = 0
    private var requests = 0, bytesServed = 0
    private var playback: (position: Double, rate: Double, at: Double)?

    func setPlaylist(_ p: String, _ b: String) { playlists[p] = b }
    func setResource(_ p: String, _ r: ProxyResource) { resources[p] = r; patchedInits[p] = nil }
    func clear() { playlists.removeAll(); resources.removeAll(); patchedInits.removeAll(); lastSegment.removeAll(); sessionServed = 0 }
    func playlist(_ p: String) -> String? { playlists[p] }
    func resource(_ p: String) -> ProxyResource? { resources[p] }

    /// Trimmed I-frame fragments, so scrubbing back over the same spot is instant.
    private var keyframes: [String: Data] = [:]
    private var keyframeBytes = 0
    func keyframe(_ k: String) -> Data? { keyframes[k] }
    func setKeyframe(_ k: String, _ d: Data) {
        if keyframeBytes + d.count > 24 * 1_048_576 { keyframes.removeAll(); keyframeBytes = 0 }
        keyframes[k] = d; keyframeBytes += d.count
    }
    func opened(_ c: NWConnection) { connections[ObjectIdentifier(c)] = c }
    func closed(_ c: NWConnection) { connections[ObjectIdentifier(c)] = nil }
    func closeAll() { connections.values.forEach { $0.cancel() }; connections.removeAll() }
    func countRequest() { requests += 1 }
    func served(_ n: Int) { bytesServed += n }
    func setPlayback(position: Double, rate: Double) { playback = (position, rate, systemMilliseconds()) }
    /// Current playhead extrapolated from the last report, nil when never reported.
    func playhead() -> Double? {
        guard let p = playback else { return nil }
        return p.position + max(0, systemMilliseconds() - p.at) / 1000 * max(0, p.rate)
    }

    func snapshot() -> ProxyStats {
        ProxyStats(requests: requests, bytesServed: bytesServed, openClientConnections: connections.count, lastSegment: lastSegment, downloader: nil)
    }

    func patchedInit(path: String, load: @escaping @Sendable () async throws -> (data: Data, total: Int?)) async throws -> (data: Data, total: Int?) {
        if let t = patchedInits[path] { return try await t.value }
        let t = Task { try await load() }
        patchedInits[path] = t
        do { return try await t.value } catch { patchedInits[path] = nil; throw error }
    }

    /// Classify a segment request: a jump starts a new session. AVPlayer may ask for a track's next segment before
    /// the last is in, and two such requests can arrive out of order, so a request within one segment back or two
    /// ahead of the previous one is not a jump (BiliFast `_isSeek`).
    func plan(path: String, segment: Int?, segments: [HLSSegment], startupSegments: Int) -> Plan {
        let now = systemMilliseconds()
        guard let segment else { return Plan(priority: .urgent, deadline: nil, newSession: false) }
        let previous = lastSegment[path]
        let newSession = previous.map { segment < $0 - 1 || segment > $0 + 2 } ?? lastSegment.isEmpty
        if newSession { sessionServed = 0 }
        lastSegment[path] = segment
        sessionServed += 1
        let start = segments[..<segment].reduce(0) { $0 + $1.duration }
        var deadline: Double
        if let p = playback, p.rate > 0 {
            let position = p.position + (now - p.at) / 1000 * p.rate
            deadline = now + max(0, (start - position) / p.rate * 1000)
        } else {
            // Without a playhead: AVPlayer asks for what it needs soon; treat it as ~3 s away
            // so hedging only kicks in when the transfer is close to stalling.
            deadline = now + 3_000
        }
        // The first segments of a session (counted over video + audio) are startup.
        let priority: RequestPriority = sessionServed <= startupSegments * 2 ? .startup : .urgent
        if priority == .startup { deadline = min(deadline, now + 2_000) }
        return Plan(priority: priority, deadline: deadline, newSession: newSession)
    }
}

extension NWConnection {
    func receiveChunk() async throws -> Data? {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Data?, Error>) in
            receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
                if let error { return c.resume(throwing: error) }
                if let data, !data.isEmpty { return c.resume(returning: data) }
                c.resume(returning: complete ? nil : Data())
            }
        }
    }

    func sendAsync(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            send(content: data, completion: .contentProcessed { e in if let e { c.resume(throwing: e) } else { c.resume() } })
        }
    }
}

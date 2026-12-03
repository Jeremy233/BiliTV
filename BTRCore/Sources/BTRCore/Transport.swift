import Foundation
import Network

// Connection strategies. BTR in the browser gets one TCP connection per fetch for free only
// over HTTP/1.1; over HTTP/2 Chrome multiplexes too, but Bilibili's upos nodes mostly speak
// h1 to browsers. URLSession negotiates h2 via ALPN and multiplexes every same-host request of
// a session onto one connection, which caps throughput at one TCP window. These transports
// give each downloader worker its own connection:
//
//  - `URLSessionTransport(.shared)`     baseline: one session, what a naive port would do.
//  - `URLSessionTransport(.perWorker)`  one URLSession per worker slot, 1 connection per host
//                                       each. Sessions do not share connection pools, so N
//                                       busy workers = N TCP connections even if h2 is chosen.
//  - `NWHTTP1Transport`                 Network.framework TLS with ALPN pinned to http/1.1 and
//                                       one keep-alive socket per worker+host. Guarantees h1.
//
// Verify with btr-bench (distinct local ports from URLSessionTaskMetrics / NWPath), Proxyman
// (one row per connection, "HTTP/1.1" vs "h2" column) or `nettop -p <pid> -m tcp`.

/// The TCP connection that carried a transfer.
public struct ConnectionInfo: Hashable, Sendable {
    public var localPort: Int?
    public var remoteAddress: String?
    public var remotePort: Int?
    public var protocolName: String?
    public var reused: Bool
    public init(localPort: Int? = nil, remoteAddress: String? = nil, remotePort: Int? = nil, protocolName: String? = nil, reused: Bool = false) {
        self.localPort = localPort; self.remoteAddress = remoteAddress; self.remotePort = remotePort
        self.protocolName = protocolName; self.reused = reused
    }
    /// Identity of the TCP connection (local port is unique per live socket on one host).
    public var key: String { "\(localPort ?? -1)>\(remoteAddress ?? "?"):\(remotePort ?? -1)" }
}

/// Collects body bytes as they arrive; survives a failed attempt so the next one can resume.
public final class ByteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [Data] = []
    private var _count = 0
    private var _lastProgressAt: Double
    private var _firstByteAt: Double?
    private let clock: MillisecondClock
    public let startedAt: Double

    public init(clock: @escaping MillisecondClock = systemMilliseconds) {
        self.clock = clock
        startedAt = clock()
        _lastProgressAt = startedAt
    }

    public func append(_ data: Data) {
        guard !data.isEmpty else { return }
        let t = clock()
        lock.lock(); chunks.append(data); _count += data.count; _lastProgressAt = t; if _firstByteAt == nil { _firstByteAt = t }; lock.unlock()
    }
    /// Bytes from `offset` on (for streaming a transfer while it runs).
    public func data(from offset: Int) -> Data {
        lock.lock(); defer { lock.unlock() }
        guard offset < _count else { return Data() }
        var d = Data(capacity: _count - offset); var pos = 0
        for c in chunks {
            if pos + c.count > offset { d.append(c.subdata(in: max(0, offset - pos)..<c.count)) }
            pos += c.count
        }
        return d
    }
    /// When the first body byte arrived (nil before).
    public var firstByteAt: Double? { lock.lock(); defer { lock.unlock() }; return _firstByteAt }
    public var count: Int { lock.lock(); defer { lock.unlock() }; return _count }
    public var lastProgressAt: Double { lock.lock(); defer { lock.unlock() }; return _lastProgressAt }
    public func data() -> Data {
        lock.lock(); defer { lock.unlock() }
        if chunks.count == 1 { return chunks[0] }
        var d = Data(capacity: _count); for c in chunks { d.append(c) }; return d
    }
}

public struct TransportRequest: Sendable {
    public var url: URL
    public var range: ByteRange
    /// Worker slot (0..<concurrency) that holds the semaphore for this request.
    public var worker: Int
    public var headers: [String: String]
    public init(url: URL, range: ByteRange, worker: Int, headers: [String: String] = [:]) {
        self.url = url; self.range = range; self.worker = worker; self.headers = headers
    }
}

public struct TransportResponse: Sendable {
    public var status: Int
    public var contentRange: ContentRange
    public var connection: ConnectionInfo?
    public init(status: Int, contentRange: ContentRange, connection: ConnectionInfo?) {
        self.status = status; self.contentRange = contentRange; self.connection = connection
    }
}

public protocol RangeTransport: AnyObject, Sendable {
    var name: String { get }
    /// Fetch `request.range`, appending body bytes to `recorder` as they arrive. Must throw
    /// `TransferFailure` (`.http(status)` for non-206 / mismatched Content-Range) and honour
    /// task cancellation promptly.
    func fetch(_ request: TransportRequest, into recorder: ByteRecorder) async throws -> TransportResponse
    func invalidate()
}

/// Bilibili's CDN wants these; without Referer most nodes answer 403.
public let defaultBilibiliHeaders: [String: String] = [
    "Referer": "https://www.bilibili.com/",
    "Origin": "https://www.bilibili.com",
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
]

func validateRangeResponse(status: Int, contentRange header: String?, expected: ByteRange) throws -> ContentRange {
    guard status == 206, let cr = RangeCore.parseContentRange(header), cr.range == expected else {
        throw TransferFailure(.http(status), "Range 校验失败：HTTP \(status) \(header ?? "-")")
    }
    return cr
}

// MARK: - URLSession

public final class URLSessionTransport: NSObject, RangeTransport, @unchecked Sendable {
    public enum Strategy: Sendable, Equatable {
        /// One session for everything (h2 multiplexing → usually 1 connection per host).
        case shared(maxConnectionsPerHost: Int)
        /// One session per worker slot, each limited to 1 connection per host.
        case perWorker
    }

    public let strategy: Strategy
    public var name: String {
        switch strategy { case .shared: return "urlsession-shared"; case .perWorker: return "urlsession-per-worker" }
    }

    private let lock = NSLock()
    private var sessions: [Int: URLSession] = [:]
    private var handlers: [String: TaskHandler] = [:]
    private let delegateQueue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.name = "btr.urlsession"; return q
    }()

    public init(strategy: Strategy = .perWorker) { self.strategy = strategy }

    final class TaskHandler {
        let recorder: ByteRecorder
        let expected: ByteRange
        var contentRange: ContentRange?
        var failure: TransferFailure?
        var metrics: ConnectionInfo?
        var continuation: CheckedContinuation<TransportResponse, Error>?
        init(recorder: ByteRecorder, expected: ByteRange) { self.recorder = recorder; self.expected = expected }
    }

    private func makeConfiguration(maxPerHost: Int) -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = maxPerHost
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpShouldUsePipelining = false
        c.timeoutIntervalForRequest = 30
        c.waitsForConnectivity = false
        // No public switch disables h2 ALPN in URLSession. Isolation comes from separate
        // sessions; NWHTTP1Transport is the strategy that pins http/1.1.
        return c
    }

    private func session(for worker: Int) -> URLSession {
        lock.lock(); defer { lock.unlock() }
        let key: Int
        let maxPerHost: Int
        switch strategy {
        case let .shared(n): key = 0; maxPerHost = max(1, n)
        case .perWorker: key = worker; maxPerHost = 1
        }
        if let s = sessions[key] { return s }
        let s = URLSession(configuration: makeConfiguration(maxPerHost: maxPerHost), delegate: self, delegateQueue: delegateQueue)
        s.sessionDescription = "btr-\(key)"
        sessions[key] = s
        return s
    }

    private func handlerKey(_ session: URLSession, _ task: URLSessionTask) -> String {
        "\(session.sessionDescription ?? "")#\(task.taskIdentifier)"
    }

    public func fetch(_ request: TransportRequest, into recorder: ByteRecorder) async throws -> TransportResponse {
        try Task.checkCancellation()
        let session = session(for: request.worker)
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = "GET"
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        for (k, v) in request.headers { urlRequest.setValue(v, forHTTPHeaderField: k) }
        urlRequest.setValue(request.range.rangeHeader, forHTTPHeaderField: "Range")
        let task = session.dataTask(with: urlRequest)
        let handler = TaskHandler(recorder: recorder, expected: request.range)
        let key = handlerKey(session, task)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<TransportResponse, Error>) in
                lock.lock(); handler.continuation = c; handlers[key] = handler; lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func handler(_ session: URLSession, _ task: URLSessionTask, remove: Bool = false) -> TaskHandler? {
        lock.lock(); defer { lock.unlock() }
        let key = handlerKey(session, task)
        return remove ? handlers.removeValue(forKey: key) : handlers[key]
    }

    public func invalidate() {
        lock.lock(); let all = sessions.values; sessions.removeAll(); lock.unlock()
        for s in all { s.invalidateAndCancel() }
    }
}

extension URLSessionTransport: URLSessionDataDelegate {
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let h = handler(session, dataTask) else { return completionHandler(.cancel) }
        let http = response as? HTTPURLResponse
        do {
            h.contentRange = try validateRangeResponse(status: http?.statusCode ?? 0,
                                                       contentRange: http?.value(forHTTPHeaderField: "Content-Range"),
                                                       expected: h.expected)
            completionHandler(.allow)
        } catch {
            h.failure = error as? TransferFailure
            completionHandler(.cancel)
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(session, dataTask)?.recorder.append(data)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let h = handler(session, task), let t = metrics.transactionMetrics.last(where: { $0.resourceFetchType == .networkLoad }) ?? metrics.transactionMetrics.last else { return }
        h.metrics = ConnectionInfo(localPort: t.localPort, remoteAddress: t.remoteAddress, remotePort: t.remotePort,
                                   protocolName: t.networkProtocolName, reused: t.isReusedConnection)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let h = handler(session, task, remove: true), let c = h.continuation else { return }
        if let f = h.failure { return c.resume(throwing: f) }
        if let error {
            let ns = error as NSError
            if ns.code == NSURLErrorCancelled { return c.resume(throwing: TransferFailure(.cancelled, "cancelled")) }
            if ns.code == NSURLErrorTimedOut { return c.resume(throwing: TransferFailure(.timeout, ns.localizedDescription)) }
            return c.resume(throwing: TransferFailure(.network, ns.localizedDescription))
        }
        guard let cr = h.contentRange else { return c.resume(throwing: TransferFailure(.invalid, "no response")) }
        c.resume(returning: TransportResponse(status: 206, contentRange: cr, connection: h.metrics))
    }
}

// MARK: - Network.framework HTTP/1.1

/// Minimal HTTP/1.1 client over NWConnection (TLS, ALPN = http/1.1). Supports what the CDN
/// sends for range requests: Content-Length bodies, keep-alive. One idle socket per
/// worker+host is pooled, so the number of live sockets equals the number of busy workers.
public final class NWHTTP1Transport: RangeTransport, @unchecked Sendable {
    public var name: String { "nw-http1" }
    private let lock = NSLock()
    private var idle: [String: NWSocket] = [:]
    private var counter = 0

    public init() {}

    public func invalidate() {
        lock.lock(); let all = idle.values; idle.removeAll(); lock.unlock()
        for s in all { s.connection.cancel() }
    }

    private func take(_ key: String) -> NWSocket? {
        lock.lock(); defer { lock.unlock() }
        return idle.removeValue(forKey: key)
    }

    private func give(_ key: String, _ socket: NWSocket) {
        lock.lock(); let old = idle.updateValue(socket, forKey: key); lock.unlock()
        old?.connection.cancel()
    }

    public func fetch(_ request: TransportRequest, into recorder: ByteRecorder) async throws -> TransportResponse {
        guard let host = request.url.host, let scheme = request.url.scheme?.lowercased() else {
            throw TransferFailure(.invalid, "bad url")
        }
        let tls = scheme == "https"
        let port = request.url.port ?? (tls ? 443 : 80)
        let key = "\(request.worker)|\(scheme)://\(host):\(port)"
        var socket = take(key)
        var reused = socket != nil
        if socket == nil {
            socket = NWSocket(host: host, port: port, tls: tls)
            try await socket!.start()
        }
        var path = request.url.path.isEmpty ? "/" : URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        if let q = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedQuery { path += "?" + q }
        var head = "GET \(path) HTTP/1.1\r\nHost: \(host)\(request.url.port.map { ":\($0)" } ?? "")\r\n"
        for (k, v) in request.headers where k.lowercased() != "host" && k.lowercased() != "range" { head += "\(k): \(v)\r\n" }
        head += "Range: \(request.range.rangeHeader)\r\nAccept: */*\r\nAccept-Encoding: identity\r\nConnection: keep-alive\r\n\r\n"

        do {
            return try await run(socket!, head: head, request: request, recorder: recorder, key: key, reused: reused)
        } catch let e as TransferFailure where reused && e.kind == .network && recorder.count == 0 {
            // A pooled keep-alive socket the server already closed: retry once on a fresh one.
            socket!.connection.cancel()
            socket = NWSocket(host: host, port: port, tls: tls)
            reused = false
            try await socket!.start()
            return try await run(socket!, head: head, request: request, recorder: recorder, key: key, reused: false)
        }
    }

    private func run(_ socket: NWSocket, head: String, request: TransportRequest, recorder: ByteRecorder,
                     key: String, reused: Bool) async throws -> TransportResponse {
        try await withTaskCancellationHandler {
            try await socket.send(Data(head.utf8))
            var buffer = Data()
            var headerEnd: Range<Data.Index>?
            while headerEnd == nil {
                guard let chunk = try await socket.receive() else { throw TransferFailure(.network, "closed before headers") }
                buffer.append(chunk)
                headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))
                if buffer.count > 64 * 1024 && headerEnd == nil { throw TransferFailure(.invalid, "header too large") }
            }
            let headerText = String(decoding: buffer[..<headerEnd!.lowerBound], as: UTF8.self)
            let lines = headerText.components(separatedBy: "\r\n")
            let statusParts = lines.first?.split(separator: " ") ?? []
            let status = statusParts.count > 1 ? Int(statusParts[1]) ?? 0 : 0
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let cr = try validateRangeResponse(status: status, contentRange: headers["content-range"], expected: request.range)
            if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
                throw TransferFailure(.invalid, "chunked range response not supported")
            }
            let length = Int(headers["content-length"] ?? "") ?? request.range.length
            var remaining = length
            let leftover = buffer[headerEnd!.upperBound...]
            if !leftover.isEmpty {
                let take = leftover.prefix(remaining)
                recorder.append(Data(take)); remaining -= take.count
            }
            while remaining > 0 {
                guard let chunk = try await socket.receive() else { throw TransferFailure(.network, "closed mid-body") }
                let take = chunk.prefix(remaining)
                recorder.append(Data(take)); remaining -= take.count
            }
            let info = ConnectionInfo(localPort: socket.localPort, remoteAddress: socket.remoteHost, remotePort: socket.remotePort,
                                      protocolName: "http/1.1", reused: reused)
            if headers["connection"]?.lowercased() != "close" { give(key, socket) } else { socket.connection.cancel() }
            return TransportResponse(status: status, contentRange: cr, connection: info)
        } onCancel: {
            socket.connection.cancel()
        }
    }
}

/// NWConnection with async start/send/receive.
final class NWSocket: @unchecked Sendable {
    let connection: NWConnection
    private let queue = DispatchQueue(label: "btr.nw.socket")

    init(host: String, port: Int, tls: Bool) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 6
        let params: NWParameters
        if tls {
            let t = NWProtocolTLS.Options()
            sec_protocol_options_add_tls_application_protocol(t.securityProtocolOptions, "http/1.1")
            sec_protocol_options_set_tls_server_name(t.securityProtocolOptions, host)
            params = NWParameters(tls: t, tcp: tcp)
        } else {
            params = NWParameters(tls: nil, tcp: tcp)
        }
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)), using: params)
    }

    var localPort: Int? {
        if case let .hostPort(_, port)? = connection.currentPath?.localEndpoint { return Int(port.rawValue) }
        return nil
    }
    var remoteHost: String? {
        if case let .hostPort(host, _)? = connection.currentPath?.remoteEndpoint { return "\(host)" }
        return nil
    }
    var remotePort: Int? {
        if case let .hostPort(_, port)? = connection.currentPath?.remoteEndpoint { return Int(port.rawValue) }
        return nil
    }

    func start() async throws {
        final class Once: @unchecked Sendable { var done = false }
        let once = Once()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                connection.stateUpdateHandler = { [queue] state in
                    dispatchPrecondition(condition: .onQueue(queue))
                    guard !once.done else { return }
                    switch state {
                    case .ready: once.done = true; c.resume()
                    case let .failed(e), let .waiting(e): once.done = true; c.resume(throwing: TransferFailure(.network, "\(e)"))
                    case .cancelled: once.done = true; c.resume(throwing: TransferFailure(.cancelled, "cancelled"))
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: { connection.cancel() }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { e in
                if let e { c.resume(throwing: TransferFailure(.network, "\(e)")) } else { c.resume() }
            })
        }
    }

    /// nil = EOF.
    func receive() async throws -> Data? {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, complete, error in
                if let error {
                    if case .posix(.ECANCELED) = error { return c.resume(throwing: TransferFailure(.cancelled, "cancelled")) }
                    return c.resume(throwing: TransferFailure(.network, "\(error)"))
                }
                if let data, !data.isEmpty { return c.resume(returning: data) }
                c.resume(returning: complete ? nil : Data())
            }
        }
    }
}

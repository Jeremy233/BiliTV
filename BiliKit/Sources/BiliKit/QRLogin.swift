import Foundation

/// Web QR-code login: generate → poll until confirmed / expired.
public struct QRLogin: Sendable {
    public enum State: Sendable, Equatable {
        /// Show `url` as a QR code.
        case generated(url: String)
        case waitingForScan
        case scannedAwaitingConfirm
        case expired
        /// Cookies are stored in the client's jar.
        case success
    }

    struct Generate: Decodable { let url: String; let qrcode_key: String }
    struct Poll: Decodable {
        let url: String
        let refresh_token: String
        let timestamp: Int64
        let code: Int
        let message: String
    }

    public let client: BiliClient
    /// Seconds between polls. Kept slow on purpose (QR is valid for 180 s).
    public var pollInterval: Duration = .seconds(2)
    public var timeout: Duration = .seconds(180)

    public init(client: BiliClient) { self.client = client }

    public func generate() async throws -> (url: String, key: String) {
        let g = try await client.get(Generate.self, "https://passport.bilibili.com/x/passport-login/web/qrcode/generate")
        return (g.url, g.qrcode_key)
    }

    /// One poll. Maps `data.code` (86101 / 86090 / 86038 / 0) to a ``State``.
    public func poll(key: String) async throws -> State {
        let p = try await client.get(Poll.self, "https://passport.bilibili.com/x/passport-login/web/qrcode/poll",
                                     query: ["qrcode_key": key])
        switch p.code {
        case 0:
            try await storeCookiesFromURLIfNeeded(p.url)
            try await client.storeRefreshToken(p.refresh_token)
            return .success
        case 86101: return .waitingForScan
        case 86090: return .scannedAwaitingConfirm
        case 86038: return .expired
        default: throw BiliError.api(code: p.code, message: p.message)
        }
    }

    /// Full flow. Emits `.generated` first, then each state change; finishes after `.success` or `.expired`.
    public func states() -> AsyncThrowingStream<State, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (url, key) = try await generate()
                    continuation.yield(.generated(url: url))
                    let clock = ContinuousClock()
                    let deadline = clock.now + timeout
                    var last: State?
                    while clock.now < deadline {
                        try await Task.sleep(for: pollInterval)
                        let s = try await poll(key: key)
                        if s != last { continuation.yield(s); last = s }
                        if s == .success || s == .expired { break }
                    }
                    if last != .success && last != .expired { continuation.yield(.expired) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Set-Cookie on the poll response normally carries the session; `data.url` holds the same
    /// values as query params – use them as a fallback if SESSDATA didn't arrive via headers.
    private func storeCookiesFromURLIfNeeded(_ url: String) async throws {
        guard await !client.cookies.isLoggedIn,
              // Raw (still percent-encoded) values: SESSDATA's cookie form keeps `%2C`.
              let items = URLComponents(string: url)?.percentEncodedQueryItems else { return }
        let names: Set = ["DedeUserID", "DedeUserID__ckMd5", "SESSDATA", "bili_jct", "sid"]
        // `Expires` is unix seconds when large, otherwise a relative lifetime.
        let expires = items.first { $0.name == "Expires" }?.value.flatMap(TimeInterval.init)
            .map { $0 > 1_000_000_000 ? Date(timeIntervalSince1970: $0) : Date().addingTimeInterval($0) }
        let cookies = items.compactMap { item -> StoredCookie? in
            guard names.contains(item.name), let raw = item.value else { return nil }
            return StoredCookie(name: item.name, value: raw, expires: expires,
                                secure: item.name == "SESSDATA", httpOnly: item.name == "SESSDATA")
        }
        try await client.cookies.merge(cookies)
    }
}

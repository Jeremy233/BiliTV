import Foundation

/// Thin URLSession wrapper for Bilibili web APIs.
///
/// - Cookies are kept in ``CookieJar`` (persisted to the Keychain by default), not HTTPCookieStorage.
/// - Every request carries `Referer: https://www.bilibili.com` and a desktop UA.
/// - The same headers must be used for media (CDN) requests: see ``mediaHeaders``.
public final class BiliClient: Sendable {
    public static let referer = "https://www.bilibili.com"
    public static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    /// Headers the BTR downloader must send to `*.bilivideo.com` / `*.bilivideo.cn`, or the CDN answers 403.
    public static let mediaHeaders: [String: String] = [
        "Referer": referer + "/",
        "User-Agent": userAgent,
    ]

    public let cookies: CookieJar
    let session: URLSession
    let decoder = JSONDecoder()
    let wbi: WBIKeyCache

    public init(persistence: CookiePersistence = KeychainCookiePersistence(),
                configuration: URLSessionConfiguration = .ephemeral) {
        let config = configuration
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpAdditionalHeaders = [
            "User-Agent": Self.userAgent,
            "Referer": Self.referer,
            "Origin": Self.referer,
            "Accept": "application/json, text/plain, */*",
        ]
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
        cookies = CookieJar(persistence: persistence)

        let session = self.session
        let jar = cookies
        wbi = WBIKeyCache {
            let nav: NavInfo = try await BiliClient.rawNav(session: session, jar: jar)
            return (WBISigner.key(fromURL: nav.wbiImg.imgURL), WBISigner.key(fromURL: nav.wbiImg.subURL))
        }
    }

    // MARK: - Low level

    static func makeURL(_ base: String, _ query: [String: String]) -> URL {
        var comps = URLComponents(string: base)!
        if !query.isEmpty {
            // Encode identically to the WBI canonical form so the signed string matches what is sent.
            comps.percentEncodedQuery = query.sorted { $0.key < $1.key }
                .map { "\(WBISigner.encode($0.key))=\(WBISigner.encode($0.value))" }
                .joined(separator: "&")
        }
        return comps.url!
    }

    static func send(session: URLSession, jar: CookieJar, url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        if let c = await jar.header(for: url) { req.setValue(c, forHTTPHeaderField: "Cookie") }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw BiliError.invalidResponse }
        try await jar.ingest(response: http, url: url)
        guard (200..<300).contains(http.statusCode) else { throw BiliError.http(status: http.statusCode) }
        return data
    }

    func getData(_ base: String, query: [String: String] = [:]) async throws -> Data {
        try await Self.send(session: session, jar: cookies, url: Self.makeURL(base, query))
    }

    func getEnvelope<T: Decodable>(_ type: T.Type, _ base: String, query: [String: String] = [:]) async throws -> Envelope<T> {
        let data = try await getData(base, query: query)
        return try decoder.decode(Envelope<T>.self, from: data)
    }

    func get<T: Decodable>(_ type: T.Type, _ base: String, query: [String: String] = [:]) async throws -> T {
        try await getEnvelope(type, base, query: query).unwrap()
    }

    /// GET a WBI-signed endpoint. On a `v_voucher` answer, refreshes keys and retries once.
    func getSigned<T: Decodable>(_ type: T.Type, _ base: String, query: [String: String]) async throws -> T {
        for attempt in 0..<2 {
            let keys = try await wbi.current()
            let signed = WBISigner.sign(query, imgKey: keys.img, subKey: keys.sub)
            let data = try await getData(base, query: signed)
            do {
                return try decoder.decode(Envelope<T>.self, from: data).unwrap()
            } catch {
                // A risk-control answer is `code:0, data:{v_voucher}` and won't decode as T.
                guard let probe = try? decoder.decode(VoucherProbe.self, from: data),
                      probe.code == 0, let v = probe.data?.v_voucher else { throw error }
                await wbi.invalidate()
                if attempt == 1 { throw BiliError.riskControl(voucher: v) }
            }
        }
        throw BiliError.invalidResponse
    }

    public func logout() async throws { try await cookies.clear() }
}

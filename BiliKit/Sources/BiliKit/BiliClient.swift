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
    /// `x/player/wbi/v2` answers, read by both ``playerExtras(aid:cid:)`` and ``danmakuMask(aid:cid:)``.
    let playerAnswers = RecentAnswers<PlayerV2Answer>(lifetime: .seconds(10))
    /// Video details, read by the detail page, the player it opens and 首页's top area.
    let detailAnswers = RecentAnswers<VideoDetail>(lifetime: .seconds(60))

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

    /// Part of a ``RecentAnswers`` key: answers that depend on the account (the resume point, which
    /// subtitles are offered) are not shared across a sign-in or a sign-out.
    func accountKey() async -> String {
        await cookies.value(named: "DedeUserID") ?? "-"
    }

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
        await jar.ingest(response: http, url: url)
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
        let data = try await getData(base, query: query)
        if let voucher = Self.voucher(in: data) { throw BiliError.riskControl(voucher: voucher) }
        return try decoder.decode(Envelope<T>.self, from: data).unwrap()
    }

    /// GET a WBI-signed endpoint. On a `v_voucher` answer, refreshes keys and retries once.
    func getSigned<T: Decodable>(_ type: T.Type, _ base: String, query: [String: String]) async throws -> T {
        for attempt in 0..<2 {
            let keys = try await wbi.current()
            let signed = WBISigner.sign(query, imgKey: keys.img, subKey: keys.sub)
            let data = try await getData(base, query: signed)
            guard let v = Self.voucher(in: data) else { return try decoder.decode(Envelope<T>.self, from: data).unwrap() }
            await wbi.invalidate()
            if attempt == 1 { throw BiliError.riskControl(voucher: v) }
        }
        throw BiliError.invalidResponse
    }

    /// The voucher of a risk-control answer, `code:0, data:{v_voucher}`; nil for any other answer.
    /// Looked for before the answer is decoded: a type whose every field is optional decodes the
    /// refusal as an empty result, and 综合 search said 没有找到 where it had been refused.
    static func voucher(in data: Data) -> String? {
        guard data.range(of: Data("v_voucher".utf8)) != nil,
              let probe = try? JSONDecoder().decode(VoucherProbe.self, from: data), probe.code == 0 else { return nil }
        return probe.data?.v_voucher
    }

    /// POST `application/x-www-form-urlencoded`. Write endpoints need `csrf` = the `bili_jct` cookie;
    /// pass `csrf: true` to add it.
    func postData(_ base: String, form: [String: String], csrf: Bool = true, referer: String? = nil) async throws -> Data {
        var form = form
        if csrf {
            guard let jct = await cookies.value(named: "bili_jct") else { throw BiliError.api(code: -101, message: "not logged in") }
            form["csrf"] = jct
        }
        let url = URL(string: base)!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        req.httpBody = Data(form.sorted { $0.key < $1.key }
            .map { "\(WBISigner.encode($0.key))=\(WBISigner.encode($0.value))" }
            .joined(separator: "&").utf8)
        if let c = await cookies.header(for: url) { req.setValue(c, forHTTPHeaderField: "Cookie") }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw BiliError.invalidResponse }
        await cookies.ingest(response: http, url: url)
        guard (200..<300).contains(http.statusCode) else { throw BiliError.http(status: http.statusCode) }
        return data
    }

    /// POST and check `code == 0`; the payload (often empty) is ignored.
    func postAction(_ base: String, form: [String: String], referer: String? = nil) async throws {
        let data = try await postData(base, form: form, referer: referer)
        let env = try decoder.decode(Envelope<IgnoredPayload>.self, from: data)
        guard env.code == 0 else { throw BiliError.api(code: env.code, message: env.message ?? "") }
    }

    func post<T: Decodable>(_ type: T.Type, _ base: String, form: [String: String]) async throws -> T {
        try decoder.decode(Envelope<T>.self, from: try await postData(base, form: form)).unwrap()
    }

    public func logout() async throws { try await cookies.clear() }
}

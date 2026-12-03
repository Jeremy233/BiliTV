import Foundation
import Security

/// Web login refresh. SESSDATA expires (and Bilibili may ask for an early refresh); the web
/// client then trades its `refresh_token` (from the QR login) for new cookies:
///
/// 1. `cookie/info` → `refresh` flag + server timestamp (ms)
/// 2. `correspond/1/<RSA-OAEP-SHA256("refresh_<ts>") hex>` → HTML with `refresh_csrf`
/// 3. `cookie/refresh` (old csrf, refresh_csrf, old refresh_token) → new cookies + new refresh_token
/// 4. `confirm/refresh` (new csrf, old refresh_token) → invalidates the old session
extension BiliClient {
    /// The QR login's `refresh_token`, kept in the cookie jar (Keychain) under a domain no
    /// request ever matches, so it is persisted but never sent as a cookie.
    static let refreshTokenCookie = (name: "ac_time_value", domain: "refresh-token.invalid")

    public var refreshToken: String? {
        get async {
            await cookies.all.first { $0.name == Self.refreshTokenCookie.name && $0.domain == Self.refreshTokenCookie.domain }?.value
        }
    }

    func storeRefreshToken(_ token: String) async throws {
        guard !token.isEmpty else { return }
        try await cookies.merge([StoredCookie(name: Self.refreshTokenCookie.name, value: token,
                                              domain: Self.refreshTokenCookie.domain, path: "/",
                                              expires: Date().addingTimeInterval(400 * 86400), secure: true, httpOnly: true)])
    }

    public enum RefreshResult: Sendable, Equatable {
        case notNeeded
        case refreshed
        /// Logged in, but there is no refresh_token (logged in before this existed): re-scan the QR to enable it.
        case noRefreshToken
        case notLoggedIn
    }

    /// Checks whether Bilibili wants the cookies refreshed and does it if so. Safe to call at launch.
    @discardableResult
    public func refreshLoginIfNeeded(force: Bool = false) async throws -> RefreshResult {
        guard let oldCSRF = await cookies.value(named: "bili_jct"), await cookies.isLoggedIn else { return .notLoggedIn }
        struct Info: Decodable { let refresh: Bool; let timestamp: Int64 }
        let info = try await get(Info.self, "https://passport.bilibili.com/x/passport-login/web/cookie/info",
                                 query: ["csrf": oldCSRF])
        guard info.refresh || force else { return .notNeeded }
        guard let oldToken = await refreshToken else { return .noRefreshToken }

        let path = try Self.correspondPath(timestamp: info.timestamp)
        let html = String(decoding: try await getData("https://www.bilibili.com/correspond/1/\(path)"), as: UTF8.self)
        guard let refreshCSRF = Self.extractRefreshCSRF(html) else { throw BiliError.invalidResponse }

        struct Refreshed: Decodable { let refresh_token: String }
        let new = try await post(Refreshed.self, "https://passport.bilibili.com/x/passport-login/web/cookie/refresh", form: [
            "refresh_csrf": refreshCSRF, "source": "main_web", "refresh_token": oldToken,
        ])
        // `post` added the *old* csrf; the response set the new cookies (incl. bili_jct).
        try await storeRefreshToken(new.refresh_token)
        try await postAction("https://passport.bilibili.com/x/passport-login/web/confirm/refresh",
                             form: ["refresh_token": oldToken])
        return .refreshed
    }

    /// Diagnostic, changes nothing: runs steps 1–2 only.
    public func checkRefreshHandshake() async throws -> (needed: Bool, csrfFound: Bool) {
        guard let csrf = await cookies.value(named: "bili_jct") else { throw BiliError.api(code: -101, message: "not logged in") }
        struct Info: Decodable { let refresh: Bool; let timestamp: Int64 }
        let info = try await get(Info.self, "https://passport.bilibili.com/x/passport-login/web/cookie/info", query: ["csrf": csrf])
        let html = String(decoding: try await getData("https://www.bilibili.com/correspond/1/\(try Self.correspondPath(timestamp: info.timestamp))"), as: UTF8.self)
        return (info.refresh, Self.extractRefreshCSRF(html) != nil)
    }

    /// Bilibili's published RSA-1024 key for the correspond path (SubjectPublicKeyInfo, base64).
    static let correspondKeyBase64 =
        "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDLgd2OAkcGVtoE3ThUREbio0Eg" +
        "Uc/prcajMKXvkCKFCWhJYJcLkcM2DKKcSeFpD/j6Boy538YXnR6VhcuUJOhH2x71" +
        "nzPjfdTcqMz7djHum0qSZA0AyCBDABUqCrfNgCiJ00Ra7GmRj+YCK1NJEuewlb40" +
        "JNrRuoEUXpabUzGB8QIDAQAB"

    static func correspondPath(timestamp: Int64) throws -> String {
        guard var der = Data(base64Encoded: correspondKeyBase64) else { throw BiliError.invalidResponse }
        // SecKeyCreateWithData wants PKCS#1 RSAPublicKey: drop the 22-byte SPKI header of a 1024-bit key.
        if der.count > 22, der.starts(with: [0x30, 0x81, 0x9F, 0x30, 0x0D]) { der = der.dropFirst(22) }
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
                                      kSecAttrKeySizeInBits: 1024]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(Data(der) as CFData, attrs as CFDictionary, &error),
              let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA256,
                                                     Data("refresh_\(timestamp)".utf8) as CFData, &error) as Data?
        else { throw BiliError.invalidResponse }
        return cipher.map { String(format: "%02x", $0) }.joined()
    }

    static func extractRefreshCSRF(_ html: String) -> String? {
        guard let r = html.range(of: #"<div id="1-name">([^<]+)</div>"#, options: .regularExpression) else { return nil }
        let div = String(html[r])
        return div.replacingOccurrences(of: #"<div id="1-name">"#, with: "").replacingOccurrences(of: "</div>", with: "")
    }
}

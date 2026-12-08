import Foundation

/// `x/web-interface/nav` – login state, VIP status and the WBI keys.
public struct NavInfo: Decodable, Sendable {
    public struct WbiImg: Decodable, Sendable {
        public let imgURL: String
        public let subURL: String
        enum CodingKeys: String, CodingKey { case imgURL = "img_url", subURL = "sub_url" }
    }

    public let isLogin: Bool
    public let mid: Int?
    public let uname: String?
    /// 0 none, 1 active.
    public let vipStatus: Int?
    /// 0 none, 1 monthly, 2 annual or longer.
    public let vipType: Int?
    /// Milliseconds since epoch.
    public let vipDueDate: Int64?
    public let wbiImg: WbiImg

    enum CodingKeys: String, CodingKey {
        case isLogin, mid, uname, vipStatus, vipType, vipDueDate
        case wbiImg = "wbi_img"
    }

    public var isVIP: Bool { (vipStatus ?? 0) == 1 }
    public var vipExpiry: Date? { vipDueDate.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }
}

extension BiliClient {
    static let navURL = "https://api.bilibili.com/x/web-interface/nav"

    /// Logged-out nav returns `code:-101` but still includes `wbi_img`; accept that.
    static func rawNav(session: URLSession, jar: CookieJar) async throws -> NavInfo {
        let data = try await send(session: session, jar: jar, url: URL(string: navURL)!)
        let env = try JSONDecoder().decode(Envelope<NavInfo>.self, from: data)
        if let p = env.payload, env.code == 0 || env.code == -101 { return p }
        return try env.unwrap()
    }

    /// The signed-in account's id as the login cookie has it (`DedeUserID`), without a request.
    /// Nil when signed out. Whether the server still accepts the login is for `nav()` to say.
    public func storedMID() async -> Int? {
        guard await cookies.isLoggedIn, let mid = Int(await cookies.value(named: "DedeUserID") ?? ""), mid > 0 else { return nil }
        return mid
    }

    /// Reads login + VIP state (also refreshes the WBI key cache as a side effect).
    public func nav() async throws -> NavInfo {
        let n = try await Self.rawNav(session: session, jar: cookies)
        await wbi.store(img: WBISigner.key(fromURL: n.wbiImg.imgURL), sub: WBISigner.key(fromURL: n.wbiImg.subURL))
        return n
    }
}

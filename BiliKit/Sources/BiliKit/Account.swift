import Foundation

// The "我的" page header: `x/web-interface/nav` (who, level, coins, membership) and
// `x/web-interface/nav/stat` (following, followers, dynamics). Both need login; logged out they
// answer -101, which surfaces as `BiliError.isNotLoggedIn`.

public struct AccountProfile: Sendable, Identifiable {
    public var id: Int { mid }
    public let mid: Int
    public let name: String
    public let face: URL?
    public let level: Int
    /// 硬币, may have one decimal.
    public let coins: Double
    public let isVIP: Bool
    /// "年度大会员", "大会员" …; `nil` without membership.
    public let vipLabel: String?
    public let vipExpiry: Date?
    public let following: Int
    public let followers: Int
    public let dynamicCount: Int

    public init(mid: Int, name: String, face: URL?, level: Int, coins: Double, isVIP: Bool, vipLabel: String?, vipExpiry: Date?,
                following: Int, followers: Int, dynamicCount: Int) {
        self.mid = mid; self.name = name; self.face = face; self.level = level; self.coins = coins; self.isVIP = isVIP
        self.vipLabel = vipLabel; self.vipExpiry = vipExpiry; self.following = following; self.followers = followers
        self.dynamicCount = dynamicCount
    }
}

struct AccountNavDTO: Decodable {
    struct Level: Decodable { let current_level: FlexInt? }
    struct VipLabel: Decodable { let text: String? }
    struct WbiImg: Decodable { let img_url: String?; let sub_url: String? }
    let mid: FlexInt?
    let uname: String?
    let face: String?
    let level_info: Level?
    let money: FlexDouble?
    let vipStatus: FlexInt?
    /// Milliseconds.
    let vipDueDate: FlexInt?
    let vip_label: VipLabel?
    let wbi_img: WbiImg?

    func profile(stat: NavStatDTO) -> AccountProfile {
        let isVIP = vipStatus?.value == 1
        let due = vipDueDate?.value ?? 0
        return AccountProfile(mid: mid?.value ?? 0, name: uname ?? "", face: BiliFormat.imageURL(face),
                              level: level_info?.current_level?.value ?? 0, coins: money?.value ?? 0, isVIP: isVIP,
                              vipLabel: isVIP ? vip_label?.text.flatMap { $0.isEmpty ? nil : $0 } : nil,
                              vipExpiry: isVIP && due > 0 ? Date(timeIntervalSince1970: TimeInterval(due) / 1000) : nil,
                              following: stat.following?.value ?? 0, followers: stat.follower?.value ?? 0,
                              dynamicCount: stat.dynamic_count?.value ?? 0)
    }
}

struct NavStatDTO: Decodable {
    let following: FlexInt?
    let follower: FlexInt?
    let dynamic_count: FlexInt?
}

/// Lenient number: `money` comes as `12`, `12.5` or `"12.5"`.
struct FlexDouble: Decodable, Sendable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else { value = nil }
    }
}

extension BiliClient {
    /// The logged-in user's header for the "我的" page. Throws `-101` when logged out.
    public func accountProfile() async throws -> AccountProfile {
        async let stat = get(NavStatDTO.self, "https://api.bilibili.com/x/web-interface/nav/stat")
        let nav = try await get(AccountNavDTO.self, Self.navURL)
        if let img = nav.wbi_img?.img_url, let sub = nav.wbi_img?.sub_url {
            await wbi.store(img: WBISigner.key(fromURL: img), sub: WBISigner.key(fromURL: sub))
        }
        return nav.profile(stat: try await stat)
    }
}

import Foundation
import BiliKit

/// Simulates the Bilibili TV QR flow: waiting → scanned (after ~6 s) → success (after ~12 s).
actor MockAuthService: AuthService {
    private var issuedAt: Date?
    /// Mocks start signed in so account screens can be checked; `-loggedOut` starts signed out.
    private var credentials: BiliCredentials? = LaunchOptions.flag("-loggedOut") ? nil : BiliCredentials(mid: 1, displayName: "阿澄")

    func createQRLogin() async throws -> QRLoginTicket {
        issuedAt = Date()
        let key = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return QRLoginTicket(
            url: "https://passport.bilibili.com/h5-app/passport/login/scan?navhide=1&qrcode_key=\(key)&from=",
            key: key
        )
    }

    func poll(key: String) async throws -> QRPollStatus {
        guard let issuedAt else { return .expired }
        let elapsed = Date().timeIntervalSince(issuedAt)
        switch elapsed {
        case ..<6: return .waitingForScan
        case ..<12: return .scannedWaitingForConfirm
        case ..<180:
            let creds = BiliCredentials(mid: 1, displayName: "Mock User")
            credentials = creds
            return .success(creds)
        default: return .expired
        }
    }

    func currentCredentials() async -> BiliCredentials? { credentials }
    func accountProfile() async -> AccountProfile? {
        guard let credentials else { return nil }
        return AccountProfile(mid: credentials.mid, name: credentials.displayName, face: URL(string: "mock://avatar/3"), level: 6,
                              coins: 233.5, isVIP: true, vipLabel: "年度大会员", vipExpiry: nil, following: 128, followers: 56,
                              dynamicCount: 12)
    }
    func logout() async { credentials = nil; issuedAt = nil }
}

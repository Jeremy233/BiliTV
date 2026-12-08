import Foundation
import os
import BiliKit

/// Simulates the Bilibili QR login: waiting → scanned (after about 6 s) → success (after about 12 s),
/// and the code expires after 180 s.
///
/// Mocks start signed in as 阿澄 (mid 1) so account screens can be checked; `-loggedOut` starts
/// signed out. `-loginState <waiting|scanned|expired|success>` starts signed out and holds the QR
/// login in that state, so each state of the login sheet can be opened directly:
/// `-useMocks -route login -loginState scanned`. `-state loading` and `-state error` apply to
/// fetching the code.
actor MockAuthService: AuthService {
    enum HeldState: String { case waiting, scanned, expired, success }

    static let heldState = LaunchOptions.value("-loginState").flatMap(HeldState.init(rawValue:))

    private static let mockAccount = BiliCredentials(mid: 1, displayName: "阿澄")
    /// Shared by every instance and readable by the other mocks, which answer "not logged in" (-101)
    /// while nobody is signed in, as the real service does.
    private static let signedIn = OSAllocatedUnfairLock<BiliCredentials?>(
        initialState: LaunchOptions.flag("-loggedOut") || heldState != nil ? nil : mockAccount)

    static var isSignedIn: Bool { signedIn.withLock { $0 != nil } }

    private var issuedAt: Date?
    private var ticketsIssued = 0

    func createQRLogin() async throws -> QRLoginTicket {
        try await MockState.gate()
        ticketsIssued += 1
        // A held expired code is never replaced, so the sheet stays on "expired, refreshing".
        if Self.heldState == .expired, ticketsIssued > 1 { try await Task.sleep(for: .seconds(3600)) }
        issuedAt = Date()
        let key = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return QRLoginTicket(url: "https://passport.bilibili.com/h5-app/passport/login/scan?navhide=1&qrcode_key=\(key)&from=",
                             key: key)
    }

    func poll(key: String) async throws -> QRPollStatus {
        if let held = Self.heldState {
            switch held {
            case .waiting: return .waitingForScan
            case .scanned: return .scannedWaitingForConfirm
            case .expired: return .expired
            case .success: return signIn()
            }
        }
        guard let issuedAt else { return .expired }
        switch Date().timeIntervalSince(issuedAt) {
        case ..<6: return .waitingForScan
        case ..<12: return .scannedWaitingForConfirm
        case ..<180: return signIn()
        default: return .expired
        }
    }

    private func signIn() -> QRPollStatus {
        Self.signedIn.withLock { $0 = Self.mockAccount }
        return .success(Self.mockAccount)
    }

    func currentCredentials() async -> BiliCredentials? { Self.signedIn.withLock { $0 } }

    func hasStoredLogin() async -> Bool { Self.isSignedIn }

    func accountProfile() async -> AccountProfile? {
        guard let credentials = await currentCredentials() else { return nil }
        return AccountProfile(mid: credentials.mid, name: credentials.displayName, face: URL(string: "mock://avatar/3"), level: 6,
                              coins: 233.5, isVIP: true, vipLabel: "年度大会员", vipExpiry: nil, following: 128, followers: 56,
                              dynamicCount: 12)
    }

    func logout() async {
        Self.signedIn.withLock { $0 = nil }
        issuedAt = nil
    }
}

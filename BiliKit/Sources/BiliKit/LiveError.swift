import Foundation

/// Live-room failures the UI can explain. `localizedDescription` is the Chinese message.
/// Transport and other API failures stay ``BiliError``.
public enum LiveError: Error, Sendable, Equatable, LocalizedError {
    case roomNotFound
    case offline
    case loginRequired
    /// Region or copyright restriction (code 60005).
    case regionBlocked
    /// The room was banned (封禁).
    case locked
    /// The room needs a password; BiliKit doesn't support those.
    case encrypted
    /// Live, but none of the streams is HLS that AVPlayer can play.
    case noPlayableStream

    public var errorDescription: String? {
        switch self {
        case .roomNotFound: "直播间不存在"
        case .offline: "主播暂未开播"
        case .loginRequired: "需要登录后才能观看"
        case .regionBlocked: "根据版权方要求，你所在的地区无法观看本直播"
        case .locked: "直播间已被封禁"
        case .encrypted: "该直播间已加密，暂不支持观看"
        case .noPlayableStream: "暂无可播放的直播流"
        }
    }

    /// The live meaning of an API error code, if it has one.
    static func from(code: Int) -> LiveError? {
        switch code {
        case -101: .loginRequired
        case 60005: .regionBlocked
        default: nil
        }
    }
}

extension BiliClient {
    /// Runs a live request, turning API codes with a live meaning into ``LiveError``.
    func live<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as BiliError {
            if case let .api(code, _) = error, let e = LiveError.from(code: code) { throw e }
            throw error
        }
    }
}

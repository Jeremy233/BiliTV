import Foundation
import Observation
import BiliKit

// Shared by 动态, 热门 and 分区.

/// A list that loads page by page: the first page, then more as the user nears the end, with the
/// state a screen shows around it. `FeedModel` does the same for `VideoCard`s only; this one holds
/// any item (dynamics, users, ranked videos). Items are de-duplicated by id across pages.
@MainActor @Observable
final class DiscoverPagedList<Item: Identifiable, Token> {
    typealias Loader = (Token?) async throws -> (items: [Item], next: Token?)

    enum Phase {
        case idle, loading, loaded, needsLogin
        case failed(DiscoverLoadFailure)
    }

    private(set) var items: [Item] = []
    private(set) var phase: Phase = .idle
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var next: Token?
    @ObservationIgnored private var seen = Set<Item.ID>()
    /// Bumped by every reload, so an answer to an older request is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let loader: Loader

    init(loader: @escaping Loader) { self.loader = loader }

    var isLoaded: Bool { if case .loaded = phase { true } else { false } }

    /// Loads the first page unless it is loaded or on its way.
    func loadIfNeeded() async {
        switch phase {
        case .idle, .needsLogin, .failed: await reload()
        case .loading, .loaded: break
        }
    }

    /// Loads the first page again. What is on screen stays until the answer arrives; if that fails,
    /// a toast says so and the old items stay.
    func reload() async {
        generation += 1
        let current = generation
        if items.isEmpty { phase = .loading }
        do {
            let page = try await fill(from: nil, excluding: [])
            guard current == generation else { return }
            seen = Set(page.items.map(\.id))
            items = page.items
            next = page.next
            phase = .loaded
        } catch {
            guard current == generation else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                if case .loading = phase { phase = .idle }
            } else if items.isEmpty {
                phase = Self.phase(for: error)
            } else {
                ToastCenter.shared.show("刷新失败：\(DiscoverLoadFailure(error).reason)", systemImage: "exclamationmark.triangle")
            }
        }
    }

    /// Loads the next page if there is one and none is loading. Call it as the end comes near.
    func loadMore() async {
        guard let token = next, !isLoadingMore, isLoaded else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let current = generation
        do {
            let page = try await fill(from: token, excluding: seen)
            guard current == generation else { return }
            items += page.items
            seen.formUnion(page.items.map(\.id))
            next = page.next
        } catch {
            // Keep what is shown; the next approach to the end tries again.
        }
    }

    /// A page without the items in `excluding`. Up to three pages that add nothing are skipped (a
    /// feed can have pages made only of posts the app does not show); they still say where the
    /// next page starts.
    private func fill(from token: Token?, excluding: Set<Item.ID>) async throws -> (items: [Item], next: Token?) {
        var known = excluding
        var page = try await loader(token)
        var fresh = page.items.filter { known.insert($0.id).inserted }
        var skipped = 0
        while fresh.isEmpty, let more = page.next, skipped < 3 {
            page = try await loader(more)
            fresh = page.items.filter { known.insert($0.id).inserted }
            skipped += 1
        }
        return (fresh, page.next)
    }

    static func phase(for error: Error) -> Phase {
        if let bili = error as? BiliError, bili.isNotLoggedIn { return .needsLogin }
        return .failed(DiscoverLoadFailure(error))
    }
}

/// Why a load failed, in words for the screen, with the code to quote when reporting it (SPEC 5.3).
struct DiscoverLoadFailure: Equatable {
    let reason: String
    let code: String

    init(_ error: Error) {
        switch error {
        case let bili as BiliError:
            switch bili {
            case let .api(code, message):
                reason = [-352, -412, -799].contains(code) ? "请求被风控拦下了，请稍后再试"
                    : message.isEmpty ? "服务器返回了错误" : message
                self.code = String(code)
            case let .http(status):
                reason = status == 412 ? "请求太频繁，被暂时拦下了，请稍后再试" : "服务器没有正常响应"
                code = "HTTP \(status)"
            case .emptyPayload:
                reason = "服务器返回了空内容"
                code = "empty"
            case .riskControl:
                reason = "请求被风控拦下了，请稍后再试"
                code = "v_voucher"
            case .invalidResponse:
                reason = "收到了无法识别的响应"
                code = "invalid"
            case let .keychain(status):
                reason = "读取登录信息失败"
                code = "keychain \(status)"
            }
        case let decoding as DecodingError:
            reason = "返回的数据和预期的格式不同，暂时无法显示"
            code = "解析失败" + Self.where(decoding)
        case let url as URLError:
            reason = switch url.code {
            case .notConnectedToInternet: "没有连接到网络"
            case .timedOut: "网络超时"
            default: "网络连接失败"
            }
            code = "URLError \(url.code.rawValue)"
        default:
            reason = error.localizedDescription
            code = String(describing: type(of: error))
        }
    }

    /// For `ErrorStateView`: the reason, then the code.
    var message: String { "\(reason)\n错误码 \(code)" }

    /// The last keys of the path where decoding stopped, e.g. " · items.modules".
    private static func `where`(_ error: DecodingError) -> String {
        let context: DecodingError.Context? = switch error {
        case let .typeMismatch(_, c), let .valueNotFound(_, c), let .keyNotFound(_, c), let .dataCorrupted(c): c
        @unknown default: nil
        }
        var keys = (context?.codingPath ?? []).map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
        if case let .keyNotFound(key, _) = error { keys.append(key.stringValue) }
        return keys.isEmpty ? "" : " · " + keys.suffix(3).joined(separator: ".")
    }
}

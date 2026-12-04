import Foundation
import Observation
import BiliKit

/// A list that loads page by page: search results of every kind, an uploader's videos and
/// collections. `FeedModel` does the same for `VideoCard`s keyed by `PageToken`; this one takes any
/// item and any cursor, because the uploader endpoints page with a cursor `PageToken` cannot hold.
@MainActor @Observable
final class SearchPagedList<Item: Identifiable & Sendable, Cursor: Sendable> {
    typealias Loader = @Sendable (Cursor?) async throws -> (items: [Item], next: Cursor?)

    enum Phase: Equatable {
        case idle, loading, loaded
        case failed(String)
    }

    private(set) var items: [Item] = []
    private(set) var phase: Phase = .idle
    private(set) var isLoadingMore = false
    private var next: Cursor?
    private var seen = Set<Item.ID>()
    @ObservationIgnored private let loader: Loader

    init(loader: @escaping Loader) { self.loader = loader }

    var hasMore: Bool { next != nil }

    /// Loaded, with nothing in it.
    var isEmpty: Bool { phase == .loaded && items.isEmpty }

    /// The first load has finished, whatever its outcome.
    var isSettled: Bool {
        switch phase {
        case .loaded, .failed: true
        case .idle, .loading: false
        }
    }

    func loadIfNeeded() async {
        if phase == .idle { await reload() }
    }

    func reload() async {
        phase = .loading
        do {
            let page = try await loader(nil)
            seen = []
            items = unique(page.items)
            next = page.next
            phase = .loaded
        } catch {
            // A view that went away cancels its load; it starts again when the view comes back.
            phase = Task.isCancelled ? .idle : .failed(searchLoadErrorText(error))
        }
    }

    /// Loads the next page; call it when the end of the list comes into view.
    func loadMore() async {
        guard let next, !isLoadingMore, phase == .loaded else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await loader(next)
            items += unique(page.items)
            self.next = page.next
        } catch {
            // Keep what is there; the next scroll tries again.
        }
    }

    private func unique(_ new: [Item]) -> [Item] {
        new.filter { seen.insert($0.id).inserted }
    }
}

/// Why a list failed to load, in words, with the service's code: "风控校验失败（-352）".
func searchLoadErrorText(_ error: Error) -> String {
    switch error {
    case let bili as BiliError:
        switch bili {
        case let .api(code, message):
            return "\(message.isEmpty ? "服务暂时不可用" : message)（\(code)）"
        case let .http(status):
            return status == 412 ? "请求过于频繁，请稍后再试（HTTP 412）" : "网络请求失败（HTTP \(status)）"
        case .riskControl:
            return "请求被风控拦截，请稍后再试（-352）"
        case .emptyPayload, .invalidResponse:
            return "返回的数据无法识别"
        case let .keychain(status):
            return "钥匙串错误（\(status)）"
        }
    case let url as URLError:
        return "网络连接失败（\(url.code.rawValue)）"
    default:
        return error.localizedDescription
    }
}

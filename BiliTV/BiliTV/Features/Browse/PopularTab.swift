import SwiftUI
import BiliKit

/// 热门: 综合热门 (paged) and the per-zone 排行榜 (top 100), switched with a chip row.
struct PopularTab: View {
    enum Source: Hashable {
        case popular
        case ranking(RankingZone)

        var title: String {
            switch self {
            case .popular: "综合热门"
            case .ranking(let z): z.rid == 0 ? "全站排行" : "\(z.name)排行"
            }
        }
    }

    @Environment(\.services) private var services
    @State private var source: Source = .popular
    /// One model per source, so switching back keeps the list and its scroll state.
    @State private var models: [Source: FeedModel] = [:]

    private var sources: [Source] { [.popular] + RankingZone.all.map(Source.ranking) }

    var body: some View {
        TrackedStack(key: "popular") {
            Group {
                if let model = models[source] {
                    VideoGrid(model: model, showsRefresh: true, header: AnyView(chips))
                        .id(source)
                } else {
                    ProgressView()
                }
            }
            .biliDestinations()
        }
        .task(id: source) {
            if models[source] == nil {
                let m = FeedModel(loader: loader(for: source))
                models[source] = m
                await m.reload()
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                ForEach(sources, id: \.self) { s in
                    Button { source = s } label: {
                        Text(s.title).font(.callout)
                            .foregroundStyle(s == source ? Color.pink : Color.primary)
                    }
                }
            }
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
    }

    private func loader(for source: Source) -> FeedModel.Loader {
        let browse = services.browse
        switch source {
        case .popular:
            return { token in
                let page = token?.page ?? 1
                let r = try await browse.popular(page: page)
                return (r.cards, r.hasMore ? .page(page + 1) : nil)
            }
        case .ranking(let z):
            return { _ in (try await browse.ranking(rid: z.rid), nil) }
        }
    }
}

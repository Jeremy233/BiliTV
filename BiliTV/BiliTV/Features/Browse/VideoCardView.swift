import SwiftUI
import BiliKit

/// 16:9 cover with a placeholder while loading.
struct CoverImage: View {
    let url: URL?

    var body: some View {
        Rectangle()
            .fill(Color.gray.opacity(0.25))
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil {
                        Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
            }
            .clipped()
    }
}

/// One grid cell: cover, duration, title, uploader and views (and watch progress for history).
struct VideoCardView: View {
    let card: VideoCard
    /// Off where every video is by followed uploaders anyway (动态, an uploader's own page).
    var showsFollowBadge = true
    @Environment(FollowStore.self) private var follows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CoverImage(url: card.coverURL(width: 672, height: 378))
                .overlay(alignment: .bottomTrailing) {
                    if let d = card.durationText {
                        Text(d)
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.white)
                            .padding(12)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let f = progressFraction {
                        GeometryReader { g in
                            Rectangle().fill(Color.pink).frame(width: g.size.width * f, height: 6)
                        }
                        .frame(height: 6)
                    }
                }

            VStack(alignment: .leading, spacing: 8) {
                Text(card.title)
                    .font(.callout)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 10) {
                    if showsFollowBadge && follows.isFollowed(card.ownerMID) {
                        Text("已关注")
                            .font(.caption2.bold())
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Color.pink.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(.white)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
    }

    private var subtitle: String {
        var parts = [card.ownerName]
        if let v = card.viewsText { parts.append("\(v) 播放") }
        if card.progress != nil, let d = card.published { parts.append(d.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh_CN")))) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// History: -1 means finished.
    private var progressFraction: Double? {
        guard let p = card.progress else { return nil }
        if p < 0 { return 1 }
        guard let d = card.durationSeconds, d > 0, p > 0 else { return nil }
        return min(1, Double(p) / Double(d))
    }
}

/// Scrolling 4-column grid of video cards backed by a ``FeedModel``, with loading / error /
/// login states. Cards push ``VideoDetailView``.
struct VideoGrid: View {
    let model: FeedModel
    var title: String? = nil
    var showsRefresh = false
    var refreshTitle = "刷新"
    /// Scrolls with the grid (e.g. the uploader header), so cards never slide over it.
    var header: AnyView? = nil
    var showsFollowBadge = true

    @FocusState private var focusedCard: String?
    @State private var atTop = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 48, alignment: .top), count: 4)

    var body: some View {
        Group {
            switch model.phase {
            case .loading where model.cards.isEmpty, .idle:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .needsLogin:
                message("需要登录", detail: "在「我的」页扫码登录后再来看。", systemImage: "person.crop.circle.badge.questionmark")
            case .failed(let m) where model.cards.isEmpty:
                message("加载失败", detail: m, systemImage: "exclamationmark.triangle")
            default:
                grid
            }
        }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
        ScrollView {
            Color.clear.frame(height: 0).id(Self.topID)
                .background(GeometryReader { g in
                    Color.clear.preference(key: ScrollTopOffsetKey.self, value: g.frame(in: .named(Self.topID)).minY)
                })
            if let header { header.padding(.bottom, 40) }
            if let title {
                Text(title).font(.title3.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 24)
            }
            if model.cards.isEmpty {
                Text("这里还没有内容").foregroundStyle(.secondary).padding(.top, 120)
            }
            LazyVGrid(columns: columns, spacing: 56) {
                ForEach(model.cards) { card in
                    NavigationLink(value: card) { VideoCardView(card: card, showsFollowBadge: showsFollowBadge) }
                        .buttonStyle(BiliCardStyle())
                        .focused($focusedCard, equals: card.bvid)
                        .onAppear { Task { await model.loadMore(after: card) } }
                }
            }
            if model.isLoadingMore { ProgressView().padding(40) }
        }
        .scrollClipDisabled()
        // 刷新 / 换一批 sits top-right, level with the tab bar, on every page that has it.
        .overlay(alignment: .topTrailing) {
            if showsRefresh {
                Button { Task { await model.reload() } } label: { Label(refreshTitle, systemImage: "arrow.clockwise") }
                    .font(.callout)
                    .padding(.top, 24)
                    .ignoresSafeArea(edges: .top)
            }
        }
        .coordinateSpace(name: Self.topID)
        .onPreferenceChange(ScrollTopOffsetKey.self) { atTop = $0 > -40 }
        // ⏯ scrolled down → back to the top (focus the first card so the focus engine doesn't
        // scroll straight back down); already at the top → refresh (where the page has 刷新).
        .onPlayPauseCommand {
            if atTop && showsRefresh {
                Task { await model.reload(); focusedCard = model.cards.first?.bvid }
                return
            }
            guard let first = model.cards.first else { return }
            focusedCard = first.bvid
            withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(Self.topID, anchor: .top) }
        }
        }
    }

    private static let topID = "grid-top"

    private func message(_ title: String, detail: String, systemImage: String) -> some View {
        VStack(spacing: 28) {
            Image(systemName: systemImage).font(.system(size: 90)).foregroundStyle(.secondary)
            Text(title).font(.title3)
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("重试") { Task { await model.reload() } }
        }
        .frame(maxWidth: 1000, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }
}

/// minY of a zero-height marker at the top of a scroll view, in the scroll view's own space:
/// ≈ 0 at the top, negative once scrolled down.
struct ScrollTopOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

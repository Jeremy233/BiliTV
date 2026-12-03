import SwiftUI
import BiliKit

/// An uploader's page. First version: profile header, follow button, and their videos. The
/// search-uploader agent replaces it (banner, sort orders, collections, live room).
struct UploaderScreen: View {
    let mid: Int
    let name: String

    @Environment(\.services) private var services
    @Environment(FollowStore.self) private var follows
    @State private var card: UploaderCard?

    var body: some View {
        VideoFeedScreen(title: "投稿", meta: { $0.viewsText.map { "\($0) 播放" } }, makeLoader: { services in
            { [mid] token in
                let page = token?.page ?? 1
                let result = try await services.interact.uploaderVideos(mid: mid, page: page)
                return (result.cards, result.nextPage.map(PageToken.page))
            }
        }, header: { header })
        .toolbar(.hidden, for: .tabBar)
        .screenID("uploader")
        .task { if card == nil { card = try? await services.interact.uploader(mid: mid) } }
    }

    private var header: some View {
        HStack(spacing: 36) {
            AvatarImage(url: card?.face.flatMap { URL(string: "\($0.absoluteString)@200w_200h_1c.webp") }, size: 140)
            VStack(alignment: .leading, spacing: 10) {
                Text(card?.name ?? name).font(.title3).bold()
                if let card {
                    Text("\(BiliFormat.count(card.fans)) 粉丝" + (card.archiveCount.map { " · \($0) 个视频" } ?? ""))
                        .font(.callout).foregroundStyle(.secondary)
                    if !card.sign.isEmpty { Text(card.sign).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
            }
            Spacer()
            if let card {
                Button { toggleFollow(card) } label: {
                    Label(card.following ? "已关注" : "关注", systemImage: card.following ? "checkmark" : "plus")
                }
            }
        }
    }

    private func toggleFollow(_ current: UploaderCard) {
        let on = !current.following
        Task {
            do {
                try await services.interact.setFollow(mid: current.mid, on)
                follows.set(current.mid, followed: on)
                card = UploaderCard(mid: current.mid, name: current.name, face: current.face, sign: current.sign,
                                    fans: current.fans + (on ? 1 : -1), archiveCount: current.archiveCount, following: on)
                ToastCenter.shared.show(on ? "已关注" : "已取消关注")
            } catch {
                ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
            }
        }
    }
}

/// The videos of one collection (合集) or series of an uploader. Stub; the search-uploader agent builds it.
struct CollectionScreen: View {
    let mid: Int
    let id: Int
    let title: String
    let isSeries: Bool

    var body: some View { PlaceholderScreen(title: title.isEmpty ? "合集" : title, name: "collection", systemImage: "rectangle.stack") }
}

import SwiftUI
import BiliKit

/// Uploader space: avatar, name, followers, signature, follow button, and their videos.
struct UploaderView: View {
    let route: UploaderRoute

    @Environment(\.services) private var services
    @Environment(FollowStore.self) private var follows
    @State private var card: UploaderCard?
    @State private var model: FeedModel?
    @State private var message: String?

    var body: some View {
        ZStack {
            Color(white: 0.06).ignoresSafeArea()
            if let model {
                VideoGrid(model: model, header: AnyView(header), showsFollowBadge: false)
            } else {
                VStack(alignment: .leading, spacing: 32) {
                    header
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .task {
            if model == nil {
                let interact = services.interact, mid = route.mid
                model = FeedModel { token in
                    let page = token?.page ?? 1
                    let r = try await interact.uploaderVideos(mid: mid, page: page)
                    return (r.cards, r.nextPage.map(PageToken.page))
                }
                await model?.reload()
            }
            if card == nil { card = try? await services.interact.uploader(mid: route.mid) }
        }
    }

    private var header: some View {
        HStack(spacing: 36) {
            AsyncImage(url: card?.face.flatMap { URL(string: "\($0.absoluteString)@200w_200h_1c.webp") }) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color.gray.opacity(0.3) }
            .frame(width: 140, height: 140)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 10) {
                Text(card?.name ?? route.name).font(.title3.bold())
                if let c = card {
                    Text("\(BiliFormat.count(c.fans)) 粉丝" + (c.archiveCount.map { " · \($0) 个视频" } ?? ""))
                        .font(.callout).foregroundStyle(.secondary)
                    if !c.sign.isEmpty { Text(c.sign).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                if let message { Text(message).font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            if let c = card {
                Button { toggleFollow(c) } label: {
                    Label(c.following ? "已关注" : "关注", systemImage: c.following ? "checkmark" : "plus")
                }
            }
        }
    }

    private func toggleFollow(_ c: UploaderCard) {
        let on = !c.following
        Task {
            do {
                try await services.interact.setFollow(mid: c.mid, on)
                follows.set(c.mid, followed: on)
                card = UploaderCard(mid: c.mid, name: c.name, face: c.face, sign: c.sign,
                                    fans: c.fans + (on ? 1 : -1), archiveCount: c.archiveCount, following: on)
                message = on ? "已关注" : "已取消关注"
            } catch { message = actionErrorText(error) }
        }
    }
}

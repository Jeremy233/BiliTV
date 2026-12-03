import SwiftUI
import BiliKit

/// An extra item for a long-press menu. `id` is short and ASCII: the item's accessibility
/// identifier is `menu.<id>`.
///
///     MenuAction(id: "dislike", title: "不感兴趣", systemImage: "hand.thumbsdown") { … }
struct MenuAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var isDestructive = false
    let perform: () -> Void
}

extension View {
    /// The standard long-press menu of a video: 稍后再看, 收藏, UP 主页, 查看详情, then `extra`
    /// (for example 不感兴趣 in a recommendation feed, 从历史中移除 in the history).
    func videoContextMenu(_ card: VideoCard, extra: [MenuAction] = []) -> some View {
        modifier(VideoContextMenu(card: card, extra: extra))
    }
}

private struct VideoContextMenu: ViewModifier {
    let card: VideoCard
    let extra: [MenuAction]

    private struct FavouriteTarget: Identifiable {
        let aid: Int
        var id: Int { aid }
    }

    @Environment(\.services) private var services
    @Environment(Navigator.self) private var navigator: Navigator?
    @Environment(AccountStore.self) private var account: AccountStore?
    @State private var favouriteTarget: FavouriteTarget?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("稍后再看", systemImage: "text.badge.plus") { addToWatchLater() }
                    .accessibilityIdentifier("menu.watchLater")
                Button("收藏", systemImage: "star") { chooseFolders() }
                    .accessibilityIdentifier("menu.favorite")
                if card.ownerMID > 0 {
                    Button("UP 主页", systemImage: "person.crop.circle") {
                        navigator?.push(.uploader(mid: card.ownerMID, name: card.ownerName))
                    }
                    .accessibilityIdentifier("menu.uploader")
                }
                Button("查看详情", systemImage: "info.circle") { navigator?.push(.videoDetail(bvid: card.bvid)) }
                    .accessibilityIdentifier("menu.detail")
                ForEach(extra) { action in
                    Button(action.title, systemImage: action.systemImage, role: action.isDestructive ? .destructive : nil, action: action.perform)
                        .accessibilityIdentifier("menu.\(action.id)")
                }
            }
            .fullScreenCover(item: $favouriteTarget) { target in
                FavFolderSheet(aid: target.aid) { isFavourite in
                    ToastCenter.shared.show(isFavourite ? "已收藏" : "已取消收藏")
                }
            }
    }

    private func addToWatchLater() {
        Task {
            do {
                try await services.interact.addToWatchLater(bvid: card.bvid)
                ToastCenter.shared.show("已加入稍后再看")
            } catch { report(error) }
        }
    }

    /// The favourite endpoints need the numeric id, which a card does not carry.
    private func chooseFolders() {
        Task {
            do { favouriteTarget = FavouriteTarget(aid: try await services.browse.detail(bvid: card.bvid).aid) }
            catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        if let bili = error as? BiliError, bili.isNotLoggedIn {
            account?.requireLogin()
        } else {
            ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
        }
    }
}

import SwiftUI
import BiliKit

// A first version that keeps what the app could already do. The library agent replaces it.

/// 收藏夹: the user's folders.
struct FavoritesScreen: View {
    @Environment(\.services) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(AccountStore.self) private var account
    @State private var folders: [FavFolder]?
    @State private var failure: Error?

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 36) {
                Text("收藏夹").font(.title3).bold()
                if let folders {
                    if folders.isEmpty {
                        EmptyStateView(title: "还没有收藏夹", systemImage: "star")
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Metrics.gutter), count: 4),
                                  alignment: .leading, spacing: Theme.Metrics.gutter) {
                            ForEach(folders) { folder in
                                Button { navigator.push(.favFolder(id: folder.id, title: folder.title)) } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Label(folder.title, systemImage: "star").lineLimit(1)
                                        Text("\(folder.mediaCount) 个内容").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
                                }
                            }
                        }
                    }
                } else if let failure {
                    if let bili = failure as? BiliError, bili.isNotLoggedIn {
                        LoginRequiredView()
                    } else {
                        ErrorStateView(message: actionErrorText(failure)) { Task { await load() } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.25)
        .screenID("favorites")
        .task(id: account.isLoggedIn) { await load() }
    }

    private func load() async {
        do {
            folders = try await services.interact.favFolders(aid: nil)
            failure = nil
        } catch {
            folders = nil
            failure = error
        }
    }
}

/// The videos in one favourites folder.
struct FolderScreen: View {
    let id: Int
    let title: String

    var body: some View {
        VideoFeedScreen(title: title.isEmpty ? "收藏夹" : title) { services in
            { [id] token in
                let page = token?.page ?? 1
                let result = try await services.interact.folderContents(id: id, page: page)
                return (result.cards, result.nextPage.map(PageToken.page))
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .screenID("favFolder")
    }
}

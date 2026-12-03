import SwiftUI
import BiliKit

/// 我的: login / account at the top, then 稍后再看 and the favourite folders.
struct MyTab: View {
    @Environment(\.services) private var services
    @Environment(FollowStore.self) private var follows
    @State private var folders: [FavFolder] = []
    @State private var loggedIn = false
    @State private var atTop = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 4)

    var body: some View {
        TrackedStack(key: "login") {
            ScrollViewReader { proxy in
            ScrollView {
                Color.clear.frame(height: 0).id("my-top")
                    .background(GeometryReader { g in
                        Color.clear.preference(key: ScrollTopOffsetKey.self, value: g.frame(in: .named("my-top")).minY)
                    })
                LoginView()
                if loggedIn {
                    VStack(alignment: .leading, spacing: 28) {
                        Text("我的收藏").font(.title3.bold())
                        LazyVGrid(columns: columns, spacing: 40) {
                            NavigationLink(value: LibraryRoute.watchLater) {
                                tile("稍后再看", detail: nil, systemImage: "clock")
                            }
                            .buttonStyle(BiliCardStyle())
                            ForEach(folders) { f in
                                NavigationLink(value: LibraryRoute.folder(f)) {
                                    tile(f.title, detail: "\(f.mediaCount) 个内容", systemImage: "star")
                                }
                                .buttonStyle(BiliCardStyle())
                            }
                        }
                    }
                    .padding(.top, 20)
                }
            }
            .scrollClipDisabled()
            .coordinateSpace(name: "my-top")
            .onPreferenceChange(ScrollTopOffsetKey.self) { atTop = $0 > -40 }
            // ⏯ scrolled down → back to the top; at the top → reload the folders.
            .onPlayPauseCommand {
                if atTop { Task { await refresh() } }
                else { withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("my-top", anchor: .top) } }
            }
            }
            .biliDestinations()
        }
        .task { await refresh() }
        // Pick up a login that just happened on this page.
        .task(id: loggedIn) {
            while !loggedIn && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await refresh()
            }
        }
    }

    private func refresh() async {
        guard await services.auth.currentCredentials() != nil else { loggedIn = false; follows.reset(); return }
        loggedIn = true
        await follows.loadIfNeeded(services)
        if let f = try? await services.interact.favFolders(aid: nil) { folders = f }
    }

    private func tile(_ title: String, detail: String?, systemImage: String) -> some View {
        HStack(spacing: 20) {
            Image(systemName: systemImage).font(.title2)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.callout).lineLimit(1)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
    }
}

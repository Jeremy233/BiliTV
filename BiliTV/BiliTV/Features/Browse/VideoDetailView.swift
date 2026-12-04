import SwiftUI
import BiliKit

/// Cover, title, stats, play / resume, like · coin · favourite · watch later · follow,
/// the part list of multi-part videos, description and comments.
struct VideoDetailView: View {
    let card: VideoCard

    @Environment(\.services) private var services
    @Environment(FollowStore.self) private var follows
    @AppStorage(SettingsKeys.preferredQuality) private var quality: VideoQuality = .dolbyVision
    @State private var detail: VideoView?
    @State private var loadError: String?
    @State private var request: PlayRequest?
    @State private var relation = VideoRelation()
    @State private var actionMessage: String?
    @State private var showCoinDialog = false
    @State private var showFavSheet = false
    @State private var showShare = false
    @State private var atTop = true
    private static let topID = "detail-top"
    @State private var available: [VideoQuality] = []
    @State private var chosenQuality: VideoQuality?
    /// Land on 播放 (not the description card) when the page opens.
    @FocusState private var playFocused: Bool
    @FocusState private var rowFocus: String?
    @State private var related: [VideoCard] = []
    @State private var recent: [VideoCard] = []
    @State private var rowsLoading = true
    /// Width of the page's content column (sizes the rows' cards).
    @State private var contentWidth: CGFloat = 0

    var body: some View {
        ZStack {
            // Full-screen blurred cover, darkened so white text stays readable.
            Color(white: 0.06).ignoresSafeArea()
            GeometryReader { g in
                AsyncImage(url: cover(480, 270)) { img in
                    img.resizable().scaledToFill()
                } placeholder: { Color.clear }
                .frame(width: g.size.width, height: g.size.height)
                .clipped()
                .blur(radius: 80)
                .overlay(Color.black.opacity(0.6))
            }
            .ignoresSafeArea()

            ScrollViewReader { proxy in
            ScrollView {
                // Marker for "at the top" and the scroll-to-top target.
                Color.clear.frame(height: 0).id(Self.topID)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: TopOffsetKey.self, value: g.frame(in: .named(Self.topID)).minY)
                    })
                VStack(alignment: .leading, spacing: 32) {
                    // Cover | title, stats, play row — the cover's height sets the block's height.
                    HStack(alignment: .top, spacing: 48) {
                        CoverImage(url: cover(960, 540))
                            .frame(width: 560)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .shadow(radius: 20)

                        VStack(alignment: .leading, spacing: 18) {
                            Text(detail?.title ?? card.title)
                                .font(.title3.bold())
                                .lineLimit(3)
                            Text(statsLine).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                            playButtons
                        }
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    // Uploader · follow · like · coin · favourite · watch later across the full width.
                    actionRow
                    if let actionMessage { Text(actionMessage).font(.caption).foregroundStyle(.orange) }
                    if let loadError { Text(loadError).font(.caption).foregroundStyle(.red) }

                    if let desc = detail?.desc, !desc.isEmpty, desc != "-" { DescriptionCard(text: desc) }

                    // 播放列表 / the uploader's latest videos / 相关推荐 (full width, cards scroll sideways).
                    // As wide as the blocks above (the insets hang into the margins).
                    VideoCardRows(content: rowsContent, focus: $rowFocus, currentLabel: "当前视频", navigatesToVideos: true,
                                  rowWidth: contentWidth > 0 ? contentWidth + 2 * VideoCardRows.inset : VideoCardRows.width) { target in
                        if case .page(let n) = target { play(page: n, from: nil) }
                    }
                    .padding(.horizontal, -VideoCardRows.inset)

                    if let aid = detail?.aid { CommentsSection(aid: aid) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
            }
            .scrollClipDisabled()
            .defaultFocus($playFocused, true)
            .coordinateSpace(name: Self.topID)
            .onPreferenceChange(TopOffsetKey.self) { atTop = $0 > -40 }
            // Back: scrolled down → return to the top (and 播放); at the top → leave the page.
            .onExitCommand(perform: atTop ? nil : {
                playFocused = true
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(Self.topID, anchor: .top) }
            })
            }
        }
        // The tab bar would float over the page (and its comments) while scrolling.
        .toolbar(.hidden, for: .tabBar)
        // ⏯ on the remote plays (or resumes) right away.
        .onPlayPauseCommand { playDefault() }
        .fullScreenCover(item: $request) { PlayerScreen(request: $0) }
        .confirmationDialog("投币", isPresented: $showCoinDialog) {
            Button("投 1 个硬币") { coin(1) }
            Button("投 2 个硬币") { coin(2) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("硬币会从你的账号里扣除，投出后不能撤回。")
        }
        .fullScreenCover(isPresented: $showShare) {
            ShareSheet(title: detail?.title ?? card.title, url: shareURL)
        }
        .fullScreenCover(isPresented: $showFavSheet) {
            if let aid = detail?.aid {
                FavFolderSheet(aid: aid) { isFav in relation.favorite = isFav }
            }
        }
        .task {
            do { detail = try await services.browse.detail(bvid: card.bvid) }
            catch { loadError = "详情加载失败：\(actionErrorText(error))" }
            if let r = try? await services.interact.relation(bvid: card.bvid) { relation = r }
            if let q = try? await services.browse.qualities(bvid: card.bvid, page: card.page ?? 1) { available = q }
        }
        .task {
            // Rows load on their own, so a slow 相关推荐 never holds up the page.
            async let rel = try? services.browse.related(bvid: card.bvid)
            var mid = ownerMID
            if mid == nil { mid = (try? await services.browse.detail(bvid: card.bvid))?.owner?.mid }
            recent = await VideoRowsLoader.recent(mid: mid, interact: services.interact)
            related = await rel ?? []
            rowsLoading = false
            #if DEBUG
            // `-detailrows`: focus the first card of the rows (screenshots of them without a remote).
            if ProcessInfo.processInfo.arguments.contains("-detailrows") {
                try? await Task.sleep(for: .seconds(1))
                rowFocus = rowsContent.initialFocus()
            }
            #endif
        }
    }

    // MARK: Play

    private var resumeSeconds: Double? {
        guard let p = card.progress, p > 5 else { return nil }
        if let d = card.durationSeconds, p >= d - 10 { return nil }
        return Double(p)
    }

    /// The quality that will be played: the user's pick here, else the best one this video has
    /// that is not above the preferred quality in settings.
    private var effectiveQuality: VideoQuality {
        if let chosenQuality { return chosenQuality }
        guard !available.isEmpty else { return quality }
        return available.first { $0.rawValue <= quality.rawValue } ?? available.last ?? quality
    }

    private var qualityMenu: some View {
        Menu {
            ForEach(available.isEmpty ? VideoQuality.allCases : available) { q in
                Button { chosenQuality = q } label: {
                    if q == effectiveQuality { Label(q.label, systemImage: "checkmark") } else { Text(q.label) }
                }
            }
        } label: {
            Label(effectiveQuality.label, systemImage: "sparkles.tv")
        }
    }

    @ViewBuilder private var playButtons: some View {
        HStack(spacing: 16) {
            if let r = resumeSeconds {
                Button { play(page: card.page ?? 1, from: r) } label: {
                    Label("继续播放 \(BiliFormat.duration(Int(r)))", systemImage: "play.fill")
                }
                .focused($playFocused)
                Button { play(page: card.page ?? 1, from: nil) } label: {
                    Label("从头播放", systemImage: "arrow.counterclockwise")
                }
            } else {
                Button { play(page: 1, from: nil) } label: { Label("播放", systemImage: "play.fill") }
                    .focused($playFocused)
            }
            qualityMenu
        }
        .font(.callout)
    }

    // MARK: Actions

    /// One row across the page: uploader, follow, like, coin, favourite, watch later — each
    /// button stretched so the row fills the width.
    private var actionRow: some View {
        HStack(spacing: 20) {
            if let mid = ownerMID, mid > 0 {
                NavigationLink(value: UploaderRoute(mid: mid, name: ownerName)) {
                    Text(ownerName).lineLimit(1).frame(maxWidth: .infinity)
                }
                Button { toggleFollow(mid) } label: {
                    wide(relation.attention ? "已关注" : "关注", relation.attention ? "checkmark" : "plus")
                }
            }
            Button { toggleLike() } label: {
                wide(relation.like ? "已赞" : "点赞", relation.like ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            Button { showCoinDialog = true } label: {
                wide(relation.coin > 0 ? "已投 \(relation.coin)" : "投币",
                     relation.coin > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle")
            }
            .disabled(relation.coin >= 2 || detail == nil)
            Button { showFavSheet = true } label: {
                wide(relation.favorite ? "已收藏" : "收藏", relation.favorite ? "star.fill" : "star")
            }
            .disabled(detail == nil)
            Button { addToWatchLater() } label: { wide("稍后再看", "clock") }
            Button { showShare = true } label: { wide("分享", "qrcode") }
        }
        .font(.callout)
    }

    private func wide(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).labelStyle(.titleAndIcon).lineLimit(1).frame(maxWidth: .infinity)
    }

    /// Plain video link (no tracking params such as `vd_source`); the last-watched part for multi-part videos.
    private var shareURL: String {
        let p = card.page ?? 1
        return "https://www.bilibili.com/video/\(card.bvid)/" + (p > 1 ? "?p=\(p)" : "")
    }

    private var ownerMID: Int? { detail?.owner?.mid ?? (card.ownerMID > 0 ? card.ownerMID : nil) }
    private var ownerName: String { detail?.owner?.name ?? card.ownerName }

    private func run(_ success: String, _ op: @escaping () async throws -> Void, then: @escaping () -> Void = {}) {
        Task {
            do { try await op(); then(); actionMessage = success }
            catch { actionMessage = actionErrorText(error) }
        }
    }

    private func toggleLike() {
        let on = !relation.like
        run(on ? "已点赞" : "已取消点赞", { try await services.interact.setLike(bvid: card.bvid, on) }) { relation.like = on }
    }

    private func coin(_ n: Int) {
        run("已投 \(n) 个硬币", {
            guard let aid = detail?.aid else { throw BiliError.invalidResponse }
            try await services.interact.addCoins(aid: aid, bvid: card.bvid, count: n)
        }) { relation.coin += n }
    }

    private func addToWatchLater() {
        run("已加入稍后再看", { try await services.interact.addToWatchLater(bvid: card.bvid) })
    }

    private func toggleFollow(_ mid: Int) {
        let on = !relation.attention
        run(on ? "已关注 \(ownerName)" : "已取消关注", { try await services.interact.setFollow(mid: mid, on) }) {
            relation.attention = on
            follows.set(mid, followed: on)
        }
    }

    private var rowsContent: VideoRowsContent {
        VideoRowsContent(info: detail, currentPage: nil, recent: recent, related: related, isLoading: rowsLoading)
    }

    private var statsLine: String {
        var parts: [String] = []
        if let v = detail?.stat?.view { parts.append("\(BiliFormat.count(v)) 播放") } else if let v = card.viewsText { parts.append("\(v) 播放") }
        if let d = detail?.stat?.danmaku { parts.append("\(BiliFormat.count(d)) 弹幕") }
        if let l = detail?.stat?.like { parts.append("\(BiliFormat.count(l)) 赞") }
        if let ts = detail?.pubdate {
            parts.append(Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
        }
        if let d = detail?.duration ?? card.durationSeconds { parts.append(BiliFormat.duration(d)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The card's cover, or the detail's when the card came without one.
    private func cover(_ w: Int, _ h: Int) -> URL? {
        if let u = card.coverURL(width: w, height: h) { return u }
        return BiliFormat.imageURL(detail?.pic).flatMap { URL(string: "\($0.absoluteString)@\(w)w_\(h)h_1c.webp") }
    }

    private func playDefault() {
        if let r = resumeSeconds { play(page: card.page ?? 1, from: r) } else { play(page: 1, from: nil) }
    }

    private func play(page: Int, from start: Double?) {
        request = PlayRequest(bvid: card.bvid, quality: effectiveQuality, page: page, startPosition: start)
    }
}

/// Pick the folders this video should be in.
struct FavFolderSheet: View {
    let aid: Int
    let onDone: (Bool) -> Void

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [FavFolder] = []
    @State private var selected = Set<Int>()
    @State private var original = Set<Int>()
    @State private var message: String?

    var body: some View {
        ZStack {
            Color(white: 0.08).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("收藏到").font(.title3.bold()).padding(.bottom, 12)
                    if folders.isEmpty && message == nil { ProgressView() }
                    ForEach(folders) { f in
                        Button {
                            if selected.contains(f.id) { selected.remove(f.id) } else { selected.insert(f.id) }
                        } label: {
                            HStack(spacing: 24) {
                                Image(systemName: selected.contains(f.id) ? "checkmark.circle.fill" : "circle")
                                Text(f.title)
                                Spacer()
                                Text("\(f.mediaCount)").monospacedDigit()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    if let message { Text(message).foregroundStyle(.orange) }
                    HStack(spacing: 32) {
                        Button("完成") { save() }.bold()
                        Button("取消") { dismiss() }
                    }
                    .padding(.top, 20)
                }
                .padding(80)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
        }
        .environment(\.colorScheme, .dark)
        .task {
            do {
                folders = try await services.interact.favFolders(aid: aid)
                original = Set(folders.filter { $0.favState == 1 }.map(\.id))
                selected = original
            } catch { message = actionErrorText(error) }
        }
    }

    private func save() {
        let add = Array(selected.subtracting(original)), remove = Array(original.subtracting(selected))
        guard !add.isEmpty || !remove.isEmpty else { dismiss(); return }
        Task {
            do {
                try await services.interact.setFavourite(aid: aid, add: add, remove: remove)
                onDone(!selected.isEmpty)
                dismiss()
            } catch { message = actionErrorText(error) }
        }
    }
}

/// Most-liked comments, paged. Rows are focusable so the remote can scroll through them;
/// pressing one shows the full text and its replies.
struct CommentsSection: View {
    let aid: Int

    @Environment(\.services) private var services
    @State private var comments: [Comment] = []
    @State private var total = 0
    @State private var nextPage: Int? = 1
    @State private var loading = false
    @State private var error: String?
    @State private var opened: Comment?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(total > 0 ? "评论（\(BiliFormat.count(total))）" : "评论").font(.headline)
            ForEach(comments) { c in
                Button { opened = c } label: { CommentRow(comment: c, lineLimit: 4) }
                    .buttonStyle(BiliCardStyle(focusedScale: 1.015))
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            if loading {
                ProgressView()
            } else if nextPage != nil, !comments.isEmpty {
                Button("加载更多评论") { Task { await load() } }
            } else if comments.isEmpty, error == nil {
                Text("还没有评论").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { if comments.isEmpty { await load() } }
        .sheet(item: $opened) { c in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    CommentRow(comment: c, lineLimit: nil)
                    ForEach(c.replies) { r in CommentRow(comment: r, lineLimit: nil).padding(.leading, 60) }
                    if c.replyCount > c.replies.count {
                        Text("共 \(c.replyCount) 条回复，这里只显示前 \(c.replies.count) 条").foregroundStyle(.secondary)
                    }
                }
                .padding(60)
                .focusable()
            }
        }
    }

    private func load() async {
        guard let page = nextPage, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await services.interact.comments(aid: aid, page: page)
            let seen = Set(comments.map(\.id))
            comments += r.comments.filter { !seen.contains($0.id) }
            total = r.total
            nextPage = r.nextPage
            error = nil
        } catch { self.error = "评论加载失败：\(actionErrorText(error))" }
    }
}

struct CommentRow: View {
    let comment: Comment
    let lineLimit: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            AsyncImage(url: comment.avatar.flatMap { URL(string: "\($0.absoluteString)@96w_96h_1c.webp") }) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color.gray.opacity(0.3) }
            .frame(width: 64, height: 64)
            .clipShape(Circle())
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    Text(comment.userName).font(.caption.bold())
                    Text(comment.time.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh_CN"))))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Text(comment.message).font(.callout).lineLimit(lineLimit).multilineTextAlignment(.leading)
                HStack(spacing: 24) {
                    Label(BiliFormat.count(comment.likes), systemImage: "hand.thumbsup")
                    if comment.replyCount > 0 { Label("\(comment.replyCount) 回复", systemImage: "bubble.left") }
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The description as a card like a comment: two comment rows tall when folded, pressing
/// unfolds / folds it.
struct DescriptionCard: View {
    let text: String
    @State private var expanded = false

    /// ≈ two one-line comment rows plus the gap between them.
    static let foldedHeight: CGFloat = 326

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("简介").font(.caption.bold())
                    Spacer()
                    Label(expanded ? "收起" : "展开", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Text(text)
                    .font(.callout)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(maxHeight: expanded ? nil : Self.foldedHeight, alignment: .top)
            .clipped()
            .mask {
                // Fade the cut-off text at the bottom while folded.
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: expanded ? 1 : 0.78),
                                       .init(color: .black.opacity(expanded ? 1 : 0.15), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .buttonStyle(BiliCardStyle(focusedScale: 1.015))
    }
}

/// tvOS has no clipboard, so "share" shows the video's b23.tv short link as a QR code: scanned
/// with a phone it opens the video in the Bilibili app. (A second "copy the share text" code was
/// dropped: iPhone's camera opened the link inside it and WeChat showed nothing.)
struct ShareSheet: View {
    let title: String
    let url: String
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var link: String?

    var body: some View {
        ZStack {
            Color(white: 0.06).ignoresSafeArea()
            HStack(spacing: 80) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24).fill(.white)
                    if let image = QRCode.image(for: link ?? url) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit().padding(28)
                    }
                }
                .frame(width: 520, height: 520)
                VStack(alignment: .leading, spacing: 28) {
                    Text("用手机扫码打开").font(.title2.bold())
                    Text(title).font(.callout).lineLimit(3)
                    Text(link ?? url).font(.callout.monospaced()).foregroundStyle(.secondary)
                    Text("扫码后会在 B站 App 里打开这个视频。").font(.caption).foregroundStyle(.secondary)
                    Button("完成") { dismiss() }
                }
                .frame(maxWidth: 800, alignment: .leading)
            }
            .padding(80)
        }
        .environment(\.colorScheme, .dark)
        .task { link = try? await services.interact.shortLink(url) }
    }
}

private struct TopOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

import SwiftUI
import Observation
import BiliKit

/// The comments of one video, 最热 or 最新, paged. Shared by the player and the detail page.
@MainActor @Observable
final class PlayerCommentsModel {
    enum Phase: Equatable { case idle, loading, loaded, failed(String) }

    private(set) var phase = Phase.idle
    private(set) var pinned: [CommentEntry] = []
    private(set) var comments: [CommentEntry] = []
    private(set) var total = 0
    private(set) var next: CommentCursor?
    private(set) var isLoadingMore = false
    var sort = CommentSort.hot
    private var aid: Int?

    var entries: [CommentEntry] { pinned + comments }

    /// Loads the first page of `aid`'s comments, unless they are loaded already. `force` loads them
    /// again, as after a login, which gives more of them.
    func load(aid: Int, services: AppServices, force: Bool = false) async {
        guard force || self.aid != aid || phase == .idle else { return }
        self.aid = aid
        await reload(services: services)
    }

    func reload(services: AppServices) async {
        guard let aid else { return }
        phase = .loading
        let sort = self.sort
        do {
            let feed = try await services.interact.videoComments(aid: aid, sort: sort, after: nil)
            guard aid == self.aid, sort == self.sort else { return }
            pinned = feed.pinned
            comments = feed.comments
            total = feed.total
            next = feed.next
            phase = .loaded
        } catch {
            phase = .failed(actionErrorText(error))
        }
    }

    func loadMore(services: AppServices) async {
        guard let aid, let cursor = next, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let feed = try? await services.interact.videoComments(aid: aid, sort: sort, after: cursor), aid == self.aid else { return }
        let seen = Set(entries.map(\.id))
        comments += feed.comments.filter { !seen.contains($0.id) }
        next = feed.next
    }
}

/// 评论: 最热 or 最新, and one readable column of comments. Select opens a comment with its replies.
struct PlayerCommentsTab: View {
    let session: PlaybackSession
    @State private var opened: CommentEntry?
    @State private var showsLogin = false

    var body: some View {
        PlayerPanelCard {
            PlayerPanelScroll {
                PlayerCommentsSection(model: session.comments, columns: 1, requireLogin: { showsLogin = true }) { opened = $0 }
                    .padding(PlayerPanelMetrics.inset)
            }
        }
        .playerLogin(isPresented: $showsLogin)
        .fullScreenCover(item: $opened) { entry in
            if let aid = session.aid { PlayerCommentDetail(entry: entry, aid: aid) { session.seek(to: Double($0)) } }
        }
        .task(id: session.aid) {
            if let aid = session.aid { await session.comments.load(aid: aid, services: session.services) }
        }
    }
}

/// The header with the count and 最热 · 最新, the comments, and what comes after them: more as the
/// list nears its end, or the note that logged-out viewers only get the first comments.
struct PlayerCommentsSection: View {
    let model: PlayerCommentsModel
    /// One column in the player; the detail page has the width for two.
    var columns = 1
    /// Opens the QR login (the player and the pages present it in different places).
    let requireLogin: () -> Void
    let open: (CommentEntry) -> Void

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            // 最热 · 最新 at the column's right end: Down from the tab row goes past it to the comments.
            HStack(alignment: .center, spacing: 40) {
                SectionHeader(title: "评论", note: model.total > 0 ? "\(BiliFormat.count(model.total)) 条" : nil)
                GlassSegmented(selection: sortBinding, choices: CommentSort.allCases.map { Choice($0, $0.title) })
                    .fixedSize()
                    .accessibilityIdentifier("player.comments.sort")
            }
            .focusSection()
            switch model.phase {
            case .idle, .loading:
                CommentSkeleton(columns: columns)
            case let .failed(message):
                ErrorStateView(message: message) { Task { await model.reload(services: services) } }
            case .loaded:
                if model.entries.isEmpty {
                    EmptyStateView(title: "还没有评论", systemImage: "bubble.left.and.bubble.right")
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: columns),
                              alignment: .leading, spacing: 8) {
                        ForEach(model.entries) { entry in
                            PlayerCommentRow(entry: entry) { open(entry) }
                                .onAppear {
                                    if entry.id == model.comments.last?.id { Task { await model.loadMore(services: services) } }
                                }
                        }
                    }
                    .focusSection()
                    footer
                }
            }
        }
        // One column reads best at about forty characters a line; two share the width.
        .frame(maxWidth: columns == 1 ? PlayerPanelMetrics.readingWidth : .infinity, alignment: .leading)
    }

    /// 最热 · 最新: moving focus switches, and the list loads again.
    private var sortBinding: Binding<CommentSort> {
        Binding(get: { model.sort }, set: { sort in
            guard model.sort != sort else { return }
            model.sort = sort
            Task { await model.reload(services: services) }
        })
    }

    @ViewBuilder private var footer: some View {
        if model.isLoadingMore {
            CommentSkeleton(columns: columns, rows: 1)
        } else if !account.isLoggedIn, model.next == nil {
            HStack(spacing: 32) {
                Text("扫码登录后查看全部评论")
                    .font(.body)
                    .foregroundStyle(Theme.Palette.secondaryText)
                Button("扫码登录", action: requireLogin)
                    .buttonStyle(PlayerPanelButtonStyle())
                    .accessibilityIdentifier("player.comments.login")
            }
            .padding(.top, 24)
            .focusSection()
        }
    }
}

/// One comment: the avatar beside a column with the name line, up to five lines of text and the
/// number of replies.
struct PlayerCommentRow: View {
    let entry: CommentEntry
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 22) {
                AvatarImage(url: entry.comment.avatar, size: 56)
                VStack(alignment: .leading, spacing: 10) {
                    PlayerCommentHeader(entry: entry)
                    PlayerCommentMessage(entry: entry)
                        .font(.body)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineSpacing(6)
                        .lineLimit(5)
                        .multilineTextAlignment(.leading)
                    if !entry.pictures.isEmpty { PlayerCommentPictures(urls: entry.pictures) }
                    if entry.comment.replyCount > 0 {
                        Text("\(BiliFormat.count(entry.comment.replyCount)) 条回复")
                            .font(Theme.Typography.meta)
                            .monospacedDigit()
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
        }
        .buttonStyle(PlayerPanelCardStyle(focusedScale: 1.01))
        // The avatars line up with the header; the fill reaches out past them when focused.
        .padding(.horizontal, -24)
        .accessibilityIdentifier("player.comment.\(entry.id)")
    }
}

/// Name, its tags, when, and the likes on the right.
struct PlayerCommentHeader: View {
    let entry: CommentEntry

    var body: some View {
        HStack(spacing: 14) {
            Text(entry.comment.userName)
                .font(Theme.Typography.meta.weight(.semibold))
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(1)
            if entry.isByUploader { Chip(text: "UP 主") }
            if entry.isPinned { Chip(text: "置顶") }
            if entry.upLiked { Chip(text: "UP 主觉得很赞") }
            if !entry.timeText.isEmpty {
                Text(entry.timeText).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.secondaryText)
            }
            Spacer(minLength: 12)
            Label(BiliFormat.count(entry.comment.likes), systemImage: "hand.thumbsup")
                .font(Theme.Typography.meta)
                .monospacedDigit()
                .foregroundStyle(Theme.Palette.secondaryText)
        }
    }

    private struct Chip: View {
        let text: String
        var body: some View {
            Text(text)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.primaryText)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(PlayerPanelPalette.fill, in: .capsule)
        }
    }
}

enum PlayerCommentText {
    /// The comment's text with its time marks in semibold, so they read as places to jump to (the
    /// comment's detail has a button for each).
    static func attributed(_ entry: CommentEntry) -> AttributedString {
        var text = AttributedString(entry.comment.message)
        for mark in entry.timestamps {
            var from = text.startIndex
            while let range = text[from...].range(of: mark.text) {
                text[range].font = .body.weight(.semibold)
                from = range.upperBound
            }
        }
        return text
    }
}

/// A comment's text with its time marks in semibold and its emotes as pictures: "[大哭]" read as code.
/// The text shows at once; the pictures take the codes' places as they arrive.
struct PlayerCommentMessage: View {
    let entry: CommentEntry
    @State private var emotes: [String: UIImage] = [:]

    var body: some View {
        Self.text(PlayerCommentText.attributed(entry), emotes: emotes)
            .task(id: entry.id) {
                guard !entry.emotes.isEmpty else { return }
                emotes = await Self.load(entry.emotes)
            }
    }

    /// As tall as a line of body text, sitting on its baseline.
    private static let emoteSide: CGFloat = 40

    private static func text(_ attributed: AttributedString, emotes: [String: UIImage]) -> Text {
        guard !emotes.isEmpty else { return Text(attributed) }
        var result = Text(verbatim: "")
        var rest = attributed[attributed.startIndex..<attributed.endIndex]
        while let (code, range) = emotes.keys
            .compactMap({ code in rest.range(of: code).map { (code, $0) } })
            .min(by: { $0.1.lowerBound < $1.1.lowerBound }),
            let image = emotes[code] {
            result = result + Text(AttributedString(rest[rest.startIndex..<range.lowerBound]))
                + Text(Image(uiImage: image)).baselineOffset(-8)
            rest = rest[range.upperBound..<rest.endIndex]
        }
        return result + Text(AttributedString(rest))
    }

    private static func load(_ urls: [String: URL]) async -> [String: UIImage] {
        var images: [String: UIImage] = [:]
        for (code, url) in urls {
            guard let loaded = await ImagePipeline.shared.image(for: url, maxPixel: 96) else { continue }
            let size = CGSize(width: emoteSide, height: emoteSide)
            images[code] = UIGraphicsImageRenderer(size: size).image { _ in loaded.image.draw(in: CGRect(origin: .zero, size: size)) }
        }
        return images
    }
}

/// Up to three of a comment's pictures, small, under its text; "+2" for more.
struct PlayerCommentPictures: View {
    let urls: [URL]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(urls.prefix(3), id: \.self) { url in
                RemoteImage(url: Self.thumbnail(url), maxPixel: 360)
                    .frame(width: 180, height: 120)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
            }
            if urls.count > 3 {
                Text("+\(urls.count - 3)")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
        .padding(.top, 4)
        .accessibilityHidden(true)
    }

    /// The picture at the size it is shown, from the site's image service.
    private static func thumbnail(_ url: URL) -> URL? {
        url.scheme == "mock" ? url : URL(string: "\(url.absoluteString)@360w_240h_1c.webp")
    }
}

/// Still rows in the shape of comments while they load.
private struct CommentSkeleton: View {
    let columns: Int
    var rows = 3

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: columns),
                  alignment: .leading, spacing: 44) {
            ForEach(0..<columns * rows, id: \.self) { _ in
                HStack(alignment: .top, spacing: 22) {
                    Circle().fill(Theme.Palette.placeholder).frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 14) {
                        RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 260, height: 26)
                        RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(maxWidth: 900).frame(height: 30)
                        RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 520, height: 30)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// One comment in full, with a button for each of its time marks and its replies under it: a
/// sheet at the right of the screen, over the list it came from.
struct PlayerCommentDetail: View {
    let entry: CommentEntry
    let aid: Int
    /// Jumps the video there; nil on the detail page, where nothing is playing.
    let seek: ((Int) -> Void)?

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var replies: [CommentEntry] = []
    @State private var nextPage: Int? = 1
    @State private var total = 0
    @State private var failed: String?

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 22) {
                        AvatarImage(url: entry.comment.avatar, size: 64)
                        PlayerCommentHeader(entry: entry)
                    }
                    PlayerCommentMessage(entry: entry)
                        .font(.body)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineSpacing(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Focusable, so a long comment scrolls with the remote.
                        .focusable()
                    if !entry.pictures.isEmpty { PlayerCommentPictures(urls: entry.pictures) }
                    if let seek, !entry.timestamps.isEmpty {
                        HStack(spacing: 20) {
                            ForEach(entry.timestamps, id: \.self) { mark in
                                Button {
                                    seek(mark.seconds)
                                    dismiss()
                                } label: { Label("跳到 \(mark.text)", systemImage: "play.fill") }
                                    .buttonStyle(PlayerPanelButtonStyle())
                            }
                        }
                        .focusSection()
                    }
                    if entry.comment.replyCount > 0 || !replies.isEmpty {
                        SectionHeader(title: "回复", note: total > 0 ? "\(BiliFormat.count(total)) 条" : nil)
                            .padding(.top, 24)
                        ForEach(replies) { reply in
                            ReplyRow(reply: reply)
                                .onAppear { if reply.id == replies.last?.id { Task { await loadReplies() } } }
                        }
                        if let failed {
                            Text(failed).font(.body).foregroundStyle(Theme.Palette.secondaryText)
                        }
                    }
                }
                .padding(60)
            }
            .frame(width: 1040, height: PlayerPanelMetrics.listHeight)
            .background(PlayerPanelPalette.sheet, in: .rect(cornerRadius: PlayerPanelMetrics.radius, style: .continuous))
            // Level with the card of the tab it opens from, over its right part.
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, PlayerPanelMetrics.top)
            .padding(.trailing, Theme.Metrics.safeH)
        }
        .ignoresSafeArea()
        .background { Color.black.opacity(0.55).ignoresSafeArea() }
        .presentationBackground(.clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comment.detail")
        .task { await loadReplies() }
    }

    private func loadReplies() async {
        guard let page = nextPage, entry.comment.replyCount > 0 else { return }
        nextPage = nil
        do {
            let result = try await services.interact.commentReplies(aid: aid, root: entry.id, page: page)
            let seen = Set(replies.map(\.id))
            replies += result.replies.filter { !seen.contains($0.id) }
            total = result.total
            nextPage = result.nextPage
        } catch {
            failed = "回复加载失败：\(actionErrorText(error))"
            nextPage = page
        }
    }

    /// A reply: quiet, focusable so the list scrolls one reply at a time.
    private struct ReplyRow: View {
        let reply: CommentEntry

        var body: some View {
            ReplyContent(reply: reply).focusable()
        }
    }

    /// Reads its row's focus from the environment, inside the row: only this row redraws.
    private struct ReplyContent: View {
        let reply: CommentEntry
        @Environment(\.isFocused) private var focused

        var body: some View {
            HStack(alignment: .top, spacing: 20) {
                AvatarImage(url: reply.comment.avatar, size: 48)
                VStack(alignment: .leading, spacing: 8) {
                    PlayerCommentHeader(entry: reply)
                    PlayerCommentMessage(entry: reply)
                        .font(.body)
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !reply.pictures.isEmpty { PlayerCommentPictures(urls: reply.pictures) }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(focused ? PlayerPanelPalette.fillFocused : .clear))
            .padding(.horizontal, -24)
            .animation(Theme.Motion.snap, value: focused)
        }
    }
}

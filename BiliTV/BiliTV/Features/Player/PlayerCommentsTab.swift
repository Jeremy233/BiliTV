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

    func load(aid: Int, services: AppServices) async {
        guard self.aid != aid || phase == .idle else { return }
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

/// 评论: 最热 / 最新 and two columns of comment cards. Select opens a comment with its replies and
/// its time marks.
struct PlayerCommentsTab: View {
    let session: PlaybackSession
    @State private var model = PlayerCommentsModel()
    @State private var opened: CommentEntry?

    var body: some View {
        PlayerPanelCard {
            ScrollView {
                PlayerCommentsSection(model: model, columns: 2, requireLogin: { session.showsLogin = true }) { opened = $0 }
                .padding(.horizontal, PlayerPanelMetrics.inset)
                .padding(.vertical, 40)
            }
        }
        .fullScreenCover(item: $opened) { entry in
            if let aid = session.aid { PlayerCommentDetail(entry: entry, aid: aid) { session.seek(to: Double($0)) } }
        }
        .task(id: session.aid) {
            if let aid = session.aid { await model.load(aid: aid, services: session.services) }
        }
    }
}

/// The header with the sort switch, the comment cards, and what comes after them: a "more" button,
/// or the note that logged-out viewers only get the first comments.
struct PlayerCommentsSection: View {
    let model: PlayerCommentsModel
    var columns = 2
    /// Opens the QR login (the player and the tabs present it in different places).
    let requireLogin: () -> Void
    let open: (CommentEntry) -> Void

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 18) {
                Text("评论").font(.headline)
                if model.total > 0 { Text(BiliFormat.count(model.total)).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                Spacer()
                ForEach(CommentSort.allCases, id: \.self) { sort in
                    Button(sort.title) {
                        guard model.sort != sort else { return }
                        model.sort = sort
                        Task { await model.reload(services: services) }
                    }
                    .buttonStyle(PlayerPanelButtonStyle(isOn: model.sort == sort, height: 58))
                    .accessibilityIdentifier("player.comments.\(sort == .hot ? "hot" : "newest")")
                }
            }
            .focusSection()
            switch model.phase {
            case .idle, .loading:
                CommentSkeleton(columns: columns)
            case let .failed(message):
                ErrorStateView(message: message) { Task { await model.reload(services: services) } }
                    .frame(minHeight: 280)
            case .loaded:
                if model.entries.isEmpty {
                    Text("还没有评论").font(.body).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22, alignment: .top), count: columns),
                              alignment: .leading, spacing: 22) {
                        ForEach(model.entries) { entry in
                            PlayerCommentCard(entry: entry) { open(entry) }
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
    }

    @ViewBuilder private var footer: some View {
        if model.isLoadingMore {
            ProgressView().frame(maxWidth: .infinity)
        } else if !account.isLoggedIn, model.next == nil {
            HStack(spacing: 24) {
                Text("扫码登录后查看全部评论").font(.callout).foregroundStyle(.secondary)
                Button("扫码登录", action: requireLogin)
                    .buttonStyle(PlayerPanelButtonStyle(height: 62))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }
}

/// One comment: avatar, name, likes, and up to four lines with the time marks in the accent.
struct PlayerCommentCard: View {
    let entry: CommentEntry
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                PlayerCommentHeader(entry: entry)
                Text(PlayerCommentText.attributed(entry))
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(4)
                    .lineSpacing(5)
                    .multilineTextAlignment(.leading)
                if let replies = entry.replyText {
                    Label(replies, systemImage: "bubble.left.and.bubble.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(PlayerPanelCardStyle())
        .accessibilityIdentifier("player.comment.\(entry.id)")
    }
}

struct PlayerCommentHeader: View {
    let entry: CommentEntry

    var body: some View {
        HStack(spacing: 14) {
            AvatarImage(url: entry.comment.avatar, size: 46)
            Text(entry.comment.userName).font(.callout.weight(.semibold)).lineLimit(1)
            if entry.isByUploader { Chip(text: "UP") }
            if entry.isPinned { Chip(text: "置顶") }
            if entry.upLiked { Chip(text: "UP 主觉得很赞") }
            Spacer(minLength: 12)
            Label(BiliFormat.count(entry.comment.likes), systemImage: "hand.thumbsup")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private struct Chip: View {
        let text: String
        var body: some View {
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.white.opacity(0.1), in: .capsule)
        }
    }
}

enum PlayerCommentText {
    /// The comment's text with its time marks in the accent, so they read as places to jump to.
    static func attributed(_ entry: CommentEntry) -> AttributedString {
        var text = AttributedString(entry.comment.message)
        for mark in entry.timestamps {
            var from = text.startIndex
            while let range = text[from...].range(of: mark.text) {
                text[range].foregroundColor = PlayerPanelPalette.timeMark
                text[range].font = .body.weight(.semibold)
                from = range.upperBound
            }
        }
        return text
    }
}

private struct CommentSkeleton: View {
    let columns: Int

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: columns), spacing: 22) {
            ForEach(0..<columns * 2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.Palette.placeholder).frame(height: 190)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One comment in full, with buttons for its time marks and the replies under it.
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
                VStack(alignment: .leading, spacing: 26) {
                    PlayerCommentHeader(entry: entry)
                    Text(PlayerCommentText.attributed(entry))
                        .font(.body)
                        .lineSpacing(6)
                        .focusable()
                    if let seek, !entry.timestamps.isEmpty {
                        HStack(spacing: 18) {
                            ForEach(entry.timestamps, id: \.self) { mark in
                                Button {
                                    seek(mark.seconds)
                                    dismiss()
                                } label: { Label("跳到 \(mark.text)", systemImage: "play.fill") }
                                    .buttonStyle(PlayerPanelButtonStyle(height: 62))
                            }
                        }
                        .focusSection()
                    }
                    if entry.comment.replyCount > 0 || !replies.isEmpty {
                        Text(total > 0 ? "回复 \(total)" : "回复").font(.headline).padding(.top, 10)
                        ForEach(replies) { reply in
                            VStack(alignment: .leading, spacing: 10) {
                                PlayerCommentHeader(entry: reply)
                                Text(PlayerCommentText.attributed(reply)).font(.callout).foregroundStyle(.white.opacity(0.9))
                            }
                            .padding(22)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.07), in: .rect(cornerRadius: 24, style: .continuous))
                            .focusable()
                            .onAppear { if reply.id == replies.last?.id { Task { await loadReplies() } } }
                        }
                        if let failed { Text(failed).font(.callout).foregroundStyle(.secondary) }
                    }
                }
                .padding(.horizontal, 56)
                .padding(.vertical, 60)
            }
            .frame(width: 980)
            .glassEffect(.regular, in: .rect(cornerRadius: 48, style: .continuous))
            .padding(40)
        }
        .background { LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.7)], startPoint: .leading, endPoint: .trailing).ignoresSafeArea() }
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
}

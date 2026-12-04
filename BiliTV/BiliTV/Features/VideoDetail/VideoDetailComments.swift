import SwiftUI
import BiliKit

/// 评论 at the bottom of the detail page: 最热 or 最新, then two columns of comments, read-only.
/// Select opens a comment with its replies. Signed out, the service gives only the first comments,
/// and the end of the list says how to see them all.
struct VideoDetailComments: View {
    let model: PlayerCommentsModel
    let focus: FocusState<VideoDetailFocus?>.Binding
    let tracker: FocusTracker<VideoDetailFocus>
    let open: (CommentEntry) -> Void

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Metrics.gutter, alignment: .top), count: 2)

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            HStack(alignment: .center, spacing: 24) {
                SectionHeader(title: "评论", note: model.total > 0 ? BiliFormat.count(model.total) : nil)
                GlassSegmented(selection: sort, choices: CommentSort.allCases.map { Choice($0, $0.title) })
                    .fixedSize()
                    .accessibilityIdentifier("videoDetail.commentSort")
            }
            .focusSection()
            content
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videoDetail.comments")
    }

    /// Moving focus to the other segment reloads in that order.
    private var sort: Binding<CommentSort> {
        Binding(get: { model.sort }, set: { sort in
            guard sort != model.sort else { return }
            model.sort = sort
            Task { await model.reload(services: services) }
        })
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Theme.Metrics.gutter) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.Palette.placeholder).frame(height: 230)
                }
            }
            .accessibilityHidden(true)
        case let .failed(message):
            ErrorStateView(message: message) { Task { await model.reload(services: services) } }
        case .loaded where model.entries.isEmpty:
            EmptyStateView(title: "还没有评论", systemImage: "bubble.left.and.bubble.right")
        case .loaded:
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Theme.Metrics.gutter) {
                ForEach(model.entries) { entry in
                    VideoDetailCommentCard(entry: entry) { open(entry) }
                        .focused(focus, equals: .comment(entry.id))
                        .tracksFocus(.comment(entry.id), in: tracker)
                        .onAppear {
                            if entry.id == model.comments.last?.id { Task { await model.loadMore(services: services) } }
                        }
                }
            }
            .focusSection()
            footer
        }
    }

    @ViewBuilder private var footer: some View {
        if model.isLoadingMore {
            ProgressView().frame(maxWidth: .infinity)
        } else if !account.isLoggedIn, model.next == nil {
            HStack(spacing: 28) {
                Text("扫码登录后查看全部评论").font(.body).foregroundStyle(Theme.Palette.secondaryText)
                Button("扫码登录") { account.requireLogin() }
                    .accessibilityIdentifier("videoDetail.commentsLogin")
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .focusSection()
        }
    }
}

/// One comment: the writer, the likes, and up to four lines of text.
private struct VideoDetailCommentCard: View {
    let entry: CommentEntry
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    AvatarImage(url: searchImageURL(entry.comment.avatar, width: 132, height: 132), size: 44)
                    Text(entry.comment.userName)
                        .font(Theme.Typography.cardTitle)
                        .lineLimit(1)
                    if entry.isByUploader { tag("UP") }
                    if entry.isPinned { tag("置顶") }
                    Spacer(minLength: 16)
                    Label(BiliFormat.count(entry.comment.likes), systemImage: "hand.thumbsup")
                        .font(Theme.Typography.meta)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(entry.comment.message)
                    .font(.body)
                    .lineLimit(4)
                    .lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let replies = entry.replyText {
                    Label(replies, systemImage: "bubble.left.and.bubble.right")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(30)
            .frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading)
            .reportsFocus()
        }
        // The system's card: a quiet platter at rest, lifted when focused.
        .buttonStyle(.card)
        .accessibilityIdentifier("videoDetail.comment.\(entry.id)")
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.chip)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Theme.Palette.surface, in: .capsule)
    }
}

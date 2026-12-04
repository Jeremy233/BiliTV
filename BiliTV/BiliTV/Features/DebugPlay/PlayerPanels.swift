import SwiftUI
import BiliKit

// MARK: - Down panel

/// Shown with Down while the transport bar is up: page 1 = 简介 · 评论, Right slides to page 2 =
/// the rows: 播放列表 (if any), the uploader's latest videos, 相关推荐. See-through, so the video
/// keeps playing behind.
/// Page 2 peeks in from the right of page 1, so the focus engine can reach it with Right.
struct PlayerPanelView: View {
    @ObservedObject var session: PlayerSession
    let initialPage: PlayerSession.Overlay.Page
    let onClose: () -> Void

    @FocusState private var cardFocus: String?
    @FocusState private var descFocused: Bool

    private static let infoWidth: CGFloat = 1100
    private static let gap: CGFloat = 60

    /// Showing the rows (page 2). Set when a card takes focus; cleared only by Left from a row's
    /// first card, so focus slipping elsewhere (Right past a row's last card) can't flip pages.
    @State private var onList = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Darkened, not blurred: the video stays watchable behind the text.
            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.62)], startPoint: .leading, endPoint: .trailing)
                .ignoresSafeArea()

            // Page 1 at the left; the rows peek in to its right, and centre on screen once
            // focused (page 1 slides out to the left).
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    infoPage
                        .frame(width: Self.infoWidth)
                        // Out of the focus engine's reach while the rows show.
                        .disabled(onList)
                        .offset(x: onList ? -(Self.infoWidth + Self.gap) : 0)
                        // Gone while the rows show; Left from a row's first card comes back
                        // (see onMoveCommand).
                        .opacity(onList ? 0 : 1)
                    ScrollView {
                        VideoCardRows(content: session.rowsContent, focus: $cardFocus) { session.play($0) }
                            .padding(.vertical, 20)
                    }
                    .scrollClipDisabled()
                    .frame(width: VideoCardRows.width)
                    .offset(x: onList ? (g.size.width - VideoCardRows.width) / 2 : Self.infoWidth + Self.gap)
                    .opacity(onList ? 1 : 0.6)
                }
                .animation(.easeOut(duration: 0.3), value: onList)
            }
        }
        .onExitCommand(perform: onClose)
        .onPlayPauseCommand { session.togglePause() }
        .onMoveCommand { direction in
            guard direction == .left, let id = cardFocus,
                  session.rowsContent.rows.contains(where: { $0.entries.first?.id == id }) else { return }
            onList = false
        }
        // Focus 简介 once page 1 is enabled again.
        .onChange(of: onList) { _, list in if !list { descFocused = true } }
        .onChange(of: cardFocus) { old, new in
            guard let new else {
                // Focus left the cards other than by Left from a first card (e.g. Right past a
                // row's last card): keep it where it was.
                if onList, let old { cardFocus = old }
                return
            }
            let wasList = onList
            onList = true
            // Coming over from 简介 · 评论: start on the playing playlist entry, not whichever
            // related card happened to be closest.
            guard !wasList, !new.hasPrefix(VideoRowsContent.playlistPrefix),
                  let first = session.rowsContent.initialFocus(), first != new else { return }
            cardFocus = first
        }
        .task {
            // Let the transport bar go away first, then take focus from AVKit.
            try? await Task.sleep(for: .milliseconds(150))
            if initialPage == .list { cardFocus = session.rowsContent.initialFocus() } else { descFocused = true }
            #if DEBUG
            await debugWalk()
            #endif
        }
    }

    private var infoPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(session.info?.title ?? "").font(.title3.bold()).lineLimit(2)
                    Text(statsLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                let desc = session.info?.desc.flatMap { $0 == "-" ? nil : $0 } ?? ""
                DescriptionCard(text: desc.isEmpty ? "这个视频没有简介" : desc)
                    .focused($descFocused)
                if let aid = session.info?.aid {
                    CommentsSection(aid: aid).id(aid)
                } else {
                    ProgressView()
                }
            }
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private var statsLine: String {
        guard let info = session.info else { return "" }
        var parts: [String] = []
        if let o = info.owner?.name { parts.append(o) }
        if let v = info.stat?.view { parts.append("\(BiliFormat.count(v)) 播放") }
        if let d = info.stat?.danmaku { parts.append("\(BiliFormat.count(d)) 弹幕") }
        if let ts = info.pubdate {
            parts.append(Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
        }
        parts.append(session.playlist.isEmpty ? "→ UP主投稿 · 相关推荐" : "→ 播放列表 · 相关推荐")
        return parts.joined(separator: " · ")
    }

    #if DEBUG
    /// `-walk`: with `-panel list`, step focus right along the first row, then down and along the
    /// second, printing each step (to reproduce focus / scrolling problems without a remote).
    private func debugWalk() async {
        guard ProcessInfo.processInfo.arguments.contains("-walk"), initialPage == .list else { return }
        let rows = session.rowsContent.rows
        for (r, row) in rows.prefix(2).enumerated() {
            for e in row.entries.prefix(8) {
                try? await Task.sleep(for: .seconds(1.5))
                cardFocus = e.id
                print("[Panel] walk row \(r) → \(e.id)")
            }
        }
    }
    #endif
}

// MARK: - End screen

/// When the video ends (no 循环播放, no next part to auto-play): replay, the playlist, related.
struct PlayerEndView: View {
    @ObservedObject var session: PlayerSession
    let onLeave: () -> Void

    @FocusState private var cardFocus: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 32) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("播放结束").font(.caption.bold()).foregroundStyle(.secondary)
                        Text(session.info?.title ?? "").font(.headline).lineLimit(1)
                    }
                    Spacer()
                    Button { session.replay() } label: { Label("重播", systemImage: "arrow.counterclockwise") }
                    Button(action: onLeave) { Label("返回", systemImage: "chevron.backward") }
                }
                .font(.callout)
                .padding(.horizontal, VideoCardRows.inset)
                ScrollView {
                    VideoCardRows(content: session.rowsContent, focus: $cardFocus) { session.play($0) }
                }
                .scrollClipDisabled()
            }
            .frame(width: VideoCardRows.width)
            .frame(maxWidth: .infinity)
        }
        .onExitCommand(perform: onLeave)
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            cardFocus = session.rowsContent.initialFocus(preferNext: true)
        }
    }
}

import SwiftUI
import BiliKit

/// The sheets the player shows over the picture.
struct PlayerSheetView: View {
    let session: PlaybackSession
    let sheet: PlaybackSession.Sheet

    var body: some View {
        Group {
            switch sheet {
            case let .favourite(aid):
                FavFolderSheet(aid: aid) { session.actions.favouriteChanged($0) }
            case let .share(title, url):
                ShareSheet(title: title, url: url)
            case let .comment(entry, aid):
                CommentDetail(entry: entry, aid: aid) { session.seek(to: Double($0)) }
            case .login:
                LoginSheet()
            }
        }
        .playerEnvironment(session)
    }
}

/// Pick the folders this video should be in. Also opened by the long-press menu of any video.
struct FavFolderSheet: View {
    let aid: Int
    let onDone: (Bool) -> Void

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [FavFolder]?
    @State private var selected = Set<Int>()
    @State private var original = Set<Int>()
    @State private var message: String?
    @State private var saving = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("收藏到").font(.title3.weight(.semibold))
                    Text("可以选多个收藏夹").font(.callout).foregroundStyle(.secondary)
                }
                Group {
                    if let folders {
                        ScrollView {
                            VStack(spacing: 14) {
                                ForEach(folders) { folder in folderRow(folder) }
                            }
                            .padding(.vertical, 18)
                        }
                        .scrollClipDisabled()
                        .frame(maxHeight: 520)
                    } else if message == nil {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                HStack(spacing: 24) {
                    Button(saving ? "正在保存" : "完成") { save() }
                        .primaryAction()
                        .disabled(folders == nil || saving)
                        .accessibilityIdentifier("favorite.done")
                    Button("取消") { dismiss() }
                }
                .focusSection()
            }
            .padding(56)
            .frame(width: 880, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 48, style: .continuous))
        }
        .presentationBackground(.clear)
        .accessibilityIdentifier("favorite.sheet")
        .task { await load() }
    }

    private func folderRow(_ folder: FavFolder) -> some View {
        let isOn = selected.contains(folder.id)
        return Button {
            if isOn { selected.remove(folder.id) } else { selected.insert(folder.id) }
        } label: {
            HStack(spacing: 22) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Theme.Palette.accent : .secondary)
                Text(folder.title).font(.body.weight(.semibold)).lineLimit(1)
                Spacer()
                Text("\(folder.mediaCount) 个内容").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)
            .frame(height: 86)
        }
        .buttonStyle(PanelCardStyle(cornerRadius: 26, focusedScale: 1.02))
        .accessibilityIdentifier("favorite.folder.\(folder.id)")
    }

    private func load() async {
        do {
            let list = try await services.interact.favFolders(aid: aid)
            original = Set(list.filter { $0.favState == 1 }.map(\.id))
            selected = original
            folders = list
            if list.isEmpty { message = "还没有收藏夹。在手机上新建一个后再来收藏。" }
        } catch { message = actionErrorText(error) }
    }

    private func save() {
        let add = Array(selected.subtracting(original)), remove = Array(original.subtracting(selected))
        guard !add.isEmpty || !remove.isEmpty else { dismiss(); return }
        saving = true
        Task {
            do {
                try await services.interact.setFavourite(aid: aid, add: add, remove: remove)
                onDone(!selected.isEmpty)
                dismiss()
            } catch {
                message = actionErrorText(error)
                saving = false
            }
        }
    }
}

/// tvOS has no clipboard, so "share" shows the video's b23.tv short link as a QR code: scanned with
/// a phone it opens the video in the Bilibili app.
struct ShareSheet: View {
    let title: String
    let url: String

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var link: String?

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            HStack(spacing: 64) {
                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white)
                    if let image = QRCode.image(for: link ?? url) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit().padding(28)
                    }
                }
                .frame(width: 440, height: 440)
                VStack(alignment: .leading, spacing: 22) {
                    Text("用手机扫码打开").font(.title3.weight(.semibold))
                    Text(title).font(.body).lineLimit(3)
                    Text(link ?? url).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                    Text("扫码后会在哔哩哔哩 App 里打开，可以在手机上分享给朋友。").font(.callout).foregroundStyle(.secondary)
                    Button("完成") { dismiss() }
                        .padding(.top, 12)
                        .accessibilityIdentifier("share.done")
                }
                .frame(width: 640, alignment: .leading)
            }
            .padding(56)
            .glassEffect(.regular, in: .rect(cornerRadius: 48, style: .continuous))
        }
        .presentationBackground(.clear)
        .accessibilityIdentifier("share.sheet")
        .task { link = try? await services.interact.shortLink(url) }
    }
}
